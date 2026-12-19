// ignore_for_file: constant_identifier_names

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/runtime_diagnostic_log.dart';
import 'package:coriander_player/src/bass/bass_wasapi.dart' as BASS;
import 'package:coriander_player/src/bass/output_mode_switch.dart';
import 'package:coriander_player/src/bass/source_preparer.dart';
import 'package:coriander_player/utils.dart';
import 'package:ffi/ffi.dart' as ffi;
import 'package:path/path.dart' as path;
import 'package:coriander_player/src/bass/bass.dart' as BASS;
import 'dart:ffi' as ffi;

enum PlayerState {
  /// stop() has been called or the end of an audio has been reached
  stopped,

  /// start() has been called
  playing,

  /// pause() has been called
  paused,

  /// BASS_Pause() has been called or stopping unexpectedly (eg. a USB soundcard being disconnected).
  /// In either case, playback will be resumed by BASS_Start.
  pausedDevice,

  ///Playback of the stream has been stalled due to a lack of sample data.
  ///Playback will automatically resume once there is sufficient data to do so.
  stalled,

  /// the end of an audio has been reached
  completed,

  unknown,
}

const BASS_PLUGINS = [
  "BASS\\bassape.dll",
  "BASS\\bassdsd.dll",
  "BASS\\bassflac.dll",
  "BASS\\bassmidi.dll",
  "BASS\\bassopus.dll",
  "BASS\\basswv.dll"
];

class PlaybackPositionUpdater {
  PlaybackPositionUpdater(this.onTick);
  final void Function() onTick;
  Timer? _timer;

  void start() {
    stop();
    _timer = Timer.periodic(const Duration(milliseconds: 33), (_) => onTick());
  }

  void stop() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Sampled with the existing progress timer; no extra polling or per-tick logs.
class PlaybackHealthMonitor {
  Duration? _lastSample;
  Duration? _lastAdvance;
  Duration? _lastReport;
  double? _lastPosition;
  PlayerState? _lastState;

  void reset() {
    _lastSample = _lastAdvance = _lastReport = null;
    _lastPosition = null;
    _lastState = null;
  }

  String? observe(PlayerState state, double position, Duration elapsed) {
    final reasons = <String>[];
    final previous = _lastSample;
    if (previous != null &&
        _lastState == PlayerState.playing &&
        elapsed - previous >= const Duration(milliseconds: 250)) {
      reasons.add('event-loop-gap=${(elapsed - previous).inMilliseconds}ms');
    }
    if ((state == PlayerState.stalled || state == PlayerState.pausedDevice) &&
        state != _lastState) {
      reasons.add('state=${state.name}');
    }
    if (state != PlayerState.playing ||
        _lastState != PlayerState.playing ||
        position != _lastPosition) {
      _lastAdvance = elapsed;
    } else if (elapsed - _lastAdvance! >= const Duration(milliseconds: 500)) {
      reasons.add('position-not-advancing');
    }
    _lastSample = elapsed;
    _lastPosition = position;
    _lastState = state;
    if (reasons.isEmpty ||
        (_lastReport != null &&
            elapsed - _lastReport! < const Duration(seconds: 5))) {
      return null;
    }
    _lastReport = elapsed;
    return reasons.join(', ');
  }
}

class BassPlayer implements OutputModeOperations {
  static const spectrumBinCount = 1024;
  final void Function(String) _diagnose;
  String? _libraryPath;
  BassSourcePreparer? _sourcePreparer;
  int _sourceRequest = 0;
  final _sourceTasks = <Future<bool>>{};

  static void _recordDiagnostic(String message) {
    unawaited(RuntimeDiagnosticLog.instance.record(message));
  }

  ffi.DynamicLibrary? _bassLib;
  ffi.DynamicLibrary? _bassWasapiLib;
  late final BASS.Bass _bass;
  late final BASS.BassWasapi _bassWasapi;

  String? _fPath;
  int? _fstream;
  bool _isDecodeStream = false;
  ffi.Pointer<ffi.Float>? _fftBuffer;
  Float32List? _fftView;
  bool _closed = false;
  bool _freed = false;
  bool _wantPlaying = false;
  bool _endSignalled = false;
  bool _deviceFailed = false;
  int _pendingEndTicks = 0;
  int _sourceGeneration = 0;
  int _recoveryAttempts = 0;
  Duration? _lastRecovery;
  PlayerState? _publishedState;
  final _nativeCallbacks = <ffi.NativeCallable<BASS.BassSyncProc>>[];
  ExclusiveFailureReason? lastOutputModeFailure;

  /// 是否启用 wasapi 独占模式
  bool wasapiExclusive = false;
  bool _wasapiInitialized = false;
  final _healthClock = Stopwatch()..start();
  final _health = PlaybackHealthMonitor();

  late final _positionUpdater = PlaybackPositionUpdater(_updatePosition);
  final _positionStreamController = StreamController<double>.broadcast();
  final _playerStateStreamController =
      StreamController<PlayerState>.broadcast();

  /// audio's length in seconds
  double get length => _fstream == null
      ? 1.0
      : _bass.BASS_ChannelBytes2Seconds(_fstream!,
          _bass.BASS_ChannelGetLength(_fstream!, BASS.BASS_POS_BYTE));

  /// current position in seconds
  double get position => _fstream == null
      ? 0.0
      : _bass.BASS_ChannelBytes2Seconds(_fstream!,
          _bass.BASS_ChannelGetPosition(_fstream!, BASS.BASS_POS_BYTE));

  void _publishState(PlayerState state) {
    if (_closed || state == _publishedState) return;
    _publishedState = state;
    _playerStateStreamController.add(state);
  }

  void _watchNativeEvents(int handle) {
    final generation = ++_sourceGeneration;
    for (final type in [
      BASS.BASS_SYNC_END,
      BASS.BASS_SYNC_STALL,
      BASS.BASS_SYNC_DEV_FAIL
    ]) {
      final callback = ffi.NativeCallable<BASS.BassSyncProc>.listener(
          (int sync, int channel, int data, ffi.Pointer<ffi.Void> user) {
        if (_closed ||
            user.address != _sourceGeneration ||
            channel != _fstream) {
          return;
        }
        if (type == BASS.BASS_SYNC_END) {
          _endSignalled = true;
        } else {
          if (type == BASS.BASS_SYNC_DEV_FAIL) _deviceFailed = true;
          final event = type == BASS.BASS_SYNC_DEV_FAIL
              ? 'device-failed'
              : data == 0
                  ? 'buffer-stalled'
                  : 'buffer-resumed';
          _diagnose('[native playback] $event; generation=$generation');
        }
      });
      final sync = _bass.BASS_ChannelSetSync(handle, type, 0,
          callback.nativeFunction, ffi.Pointer.fromAddress(generation));
      if (sync == 0) {
        callback.close();
      } else {
        _nativeCallbacks.add(callback);
      }
    }
  }

  PlayerState get playerState {
    if (_fstream == null) {
      return PlayerState.unknown;
    }

    switch (_bass.BASS_ChannelIsActive(_fstream!)) {
      case BASS.BASS_ACTIVE_STOPPED:
        return PlayerState.stopped;
      case BASS.BASS_ACTIVE_PLAYING:
        if (wasapiExclusive) {
          /// wasapi exclusive's channel is a decoding channel,
          /// will be BASS_ACTIVE_PLAYING as long as there is still data to decode.
          /// So here we check BASS_WASAPI_IsStarted to
          /// judge between BASS_ACTIVE_PLAYING and BASS_ACTIVE_PAUSED
          return _bassWasapi.BASS_WASAPI_IsStarted() == BASS.TRUE
              ? PlayerState.playing
              : PlayerState.paused;
        }
        return PlayerState.playing;
      case BASS.BASS_ACTIVE_PAUSED:
        return PlayerState.paused;
      case BASS.BASS_ACTIVE_PAUSED_DEVICE:
        return PlayerState.pausedDevice;
      case BASS.BASS_ACTIVE_STALLED:
        return PlayerState.stalled;
      default:
        return PlayerState.unknown;
    }
  }

  double get volumeDsp {
    if (_fstream == null) return 0;

    final volDsp = ffi.malloc.allocate<ffi.Float>(ffi.sizeOf<ffi.Float>());
    try {
      _bass.BASS_ChannelGetAttribute(
        _fstream!,
        BASS.BASS_ATTRIB_VOLDSP,
        volDsp,
      );
      return volDsp.value;
    } finally {
      ffi.malloc.free(volDsp);
    }
  }

  /// update every 33ms
  Stream<double> get positionStream => _positionStreamController.stream;

  Stream<PlayerState> get playerStateStream =>
      _playerStateStreamController.stream;

  /// Copies FFT magnitudes into a reusable [bins] buffer and returns the Hz
  /// sample rate. Never read a decoding channel: that would consume samples.
  double? readSharedSpectrum(Float32List bins) {
    final handle = _fstream;
    if (handle == null ||
        wasapiExclusive ||
        _isDecodeStream ||
        _positionStreamController.isClosed ||
        _bass.BASS_ChannelIsActive(handle) != BASS.BASS_ACTIVE_PLAYING) {
      return null;
    }
    final buffer = _fftBuffer ??= ffi.calloc<ffi.Float>(spectrumBinCount);
    if (_bass.BASS_ChannelGetAttribute(handle, BASS.BASS_ATTRIB_FREQ, buffer) ==
        BASS.FALSE) {
      return null;
    }
    final rate = buffer.value;
    if (!rate.isFinite || rate <= 0) return null;
    final bytes = _bass.BASS_ChannelGetData(
        handle, buffer.cast(), BASS.BASS_DATA_FFT2048);
    if (bytes <= 0 || bytes == 0xffffffff) return null;
    bins.setRange(
        0, spectrumBinCount, _fftView ??= buffer.asTypedList(spectrumBinCount));
    return rate;
  }

  // Some decoders stop a few PCM frames short of the advertised length.
  // Only infer EOF after STOPPED, never from the position of a playing track.
  bool _nearEnd(int bytes, int end) {
    if (bytes <= 0 || end <= bytes || end - bytes > end * .01) return false;
    final remaining = _bass.BASS_ChannelBytes2Seconds(_fstream!, end - bytes);
    return remaining.isFinite && remaining > 0 && remaining <= .25;
  }

  void _handleStopped(int error) {
    final bytes = _bass.BASS_ChannelGetPosition(_fstream!, BASS.BASS_POS_BYTE);
    final end = _bass.BASS_ChannelGetLength(_fstream!, BASS.BASS_POS_BYTE);
    final valid = _wantPlaying && !_deviceFailed && error == 0 && bytes >= 0;
    var completed = valid && (_endSignalled || (end > 0 && bytes >= end));
    if (valid && !completed && _nearEnd(bytes, end)) {
      // END and DEV_FAIL are delivered asynchronously. Keep the existing
      // progress timer alive for three more ticks (~99 ms), rechecking state.
      if (_pendingEndTicks++ < 3) return;
      completed = true;
    }
    stopProgressUpdates();
    _publishState(completed ? PlayerState.completed : PlayerState.stopped);
    if (!completed) {
      _diagnose('[playback stopped unexpectedly] error=$error; '
          'position=$bytes; length=$end; deviceFailed=$_deviceFailed');
    }
  }

  void _updatePosition() {
    if (_closed || _fstream == null) return;
    final progress = position;
    final state = playerState;
    final stateError =
        state == PlayerState.stopped ? _bass.BASS_ErrorGetCode() : 0;
    final anomaly = _health.observe(state, progress, _healthClock.elapsed);
    if (anomaly != null) {
      // BASS_DATA_AVAILABLE = 0 queries without consuming audio. Decoding
      // channels (exclusive mode) have no playback buffer, so never query them.
      final bytes = wasapiExclusive || _fstream == null
          ? null
          : _bass.BASS_ChannelGetData(_fstream!, ffi.nullptr, 0);
      final message = '[playback health] $anomaly; state=${state.name}; '
          'mode=${wasapiExclusive ? "exclusive" : "shared"}; '
          'position=${progress.toStringAsFixed(3)}s; '
          'bufferBytes=${bytes == 0xffffffff ? "unavailable" : bytes}; '
          'bassLoad=${_bass.BASS_GetCPU().toStringAsFixed(1)}%; '
          'file=${path.basename(_fPath ?? "")}';
      LOGGER.w(message);
      _diagnose(message);
    }
    _positionStreamController.add(progress);
    if (state == PlayerState.stopped) {
      _handleStopped(stateError);
    } else {
      _pendingEndTicks = 0;
      if (state == PlayerState.pausedDevice) _deviceFailed = true;
      if (state == PlayerState.playing &&
          _publishedState == PlayerState.pausedDevice) {
        _deviceFailed = false;
      }
      _publishState(state);
      if (state == PlayerState.playing) {
        _recoveryAttempts = 0;
        _lastRecovery = null;
      } else if (state == PlayerState.pausedDevice &&
          _wantPlaying &&
          (_lastRecovery == null ||
              _healthClock.elapsed - _lastRecovery! >=
                  const Duration(seconds: 1))) {
        _lastRecovery = _healthClock.elapsed;
        if (_recoveryAttempts++ < 3) {
          try {
            _startDevice();
          } catch (error) {
            _diagnose('[device recovery] attempt=$_recoveryAttempts; $error');
          }
        } else {
          _positionUpdater.stop();
        }
      }
    }
  }

  void _bassInit() {
    if (_bass.BASS_Init(
            1, 48000, BASS.BASS_DEVICE_REINIT, ffi.nullptr, ffi.nullptr) ==
        0) {
      switch (_bass.BASS_ErrorGetCode()) {
        case BASS.BASS_ERROR_DEVICE:
          throw const FormatException("device is invalid.");
        case BASS.BASS_ERROR_NOTAVAIL:
          throw const FormatException(
              "The BASS_DEVICE_REINIT flag cannot be used when device is -1. Use the real device number instead.");
        case BASS.BASS_ERROR_ALREADY:
          throw const FormatException(
              "The device has already been initialized. The BASS_DEVICE_REINIT flag can be used to request reinitialization.");
        case BASS.BASS_ERROR_ILLPARAM:
          throw const FormatException("win is not a valid window handle.");
        case BASS.BASS_ERROR_DRIVER:
          throw const FormatException("There is no available device driver.");
        case BASS.BASS_ERROR_BUSY:
          throw const FormatException(
              "Something else has exclusive use of the device.");
        case BASS.BASS_ERROR_FORMAT:
          throw const FormatException(
              "The specified format is not supported by the device. Try changing the freq parameter.");
        case BASS.BASS_ERROR_MEM:
          throw const FormatException("There is insufficient memory.");
        case BASS.BASS_ERROR_UNKNOWN:
          throw const FormatException(
              "Some other mystery problem! Maybe Something else has exclusive use of the device.");
      }
    }
  }

  void _startDevice({bool retry = true}) {
    if (_bass.BASS_Start() == BASS.FALSE) {
      switch (_bass.BASS_ErrorGetCode()) {
        case BASS.BASS_ERROR_INIT:
          if (!retry) throw StateError('Audio device could not be initialized');
          _bassInit();
          _startDevice(retry: false);
          break;
        case BASS.BASS_ERROR_BUSY:
          throw const FormatException(
              "The app's audio has been interrupted and cannot be resumed yet. (iOS only)");
        case BASS.BASS_ERROR_REINIT:
          throw const FormatException(
              "The device is currently being reinitialized or needs to be.");
        case BASS.BASS_ERROR_UNKNOWN:
          throw const FormatException(
              "Some other mystery problem! Maybe Something else has exclusive use of the device.");
      }
    }
  }

  /// load bass.dll from the exe's path\\BASS
  /// ensure that there's bass.dll at path of .exe\\BASS
  /// leave the device's output freq as it is
  BassPlayer() : _diagnose = _recordDiagnostic {
    final bassLibPath = path.join(
      path.dirname(Platform.resolvedExecutable),
      "BASS",
      "bass.dll",
    );
    _bassLib = ffi.DynamicLibrary.open(bassLibPath);
    _libraryPath = bassLibPath;
    _bass = BASS.Bass(_bassLib!);
    // Configure once before opening streams. Decode-only WASAPI streams
    // have no BASS playback buffer. Preserve a larger existing setting.
    if (_bass.BASS_GetConfig(BASS.BASS_CONFIG_BUFFER) < 1000 &&
        _bass.BASS_SetConfig(BASS.BASS_CONFIG_BUFFER, 1000) == BASS.FALSE) {
      _diagnose(
          '[playback buffer] configuration failed: ${_bass.BASS_ErrorGetCode()}');
    }

    final bassWasapiLibPath = path.join(
      path.dirname(Platform.resolvedExecutable),
      "BASS",
      "basswasapi.dll",
    );
    _bassWasapiLib = ffi.DynamicLibrary.open(bassWasapiLibPath);
    _bassWasapi = BASS.BassWasapi(_bassWasapiLib!);

    // load add-ons to avoid using os codec or support more format
    for (final plugin in BASS_PLUGINS) {
      final pluginPathP = plugin.toNativeUtf16() as ffi.Pointer<ffi.Char>;
      late final int hplugin;
      try {
        hplugin = _bass.BASS_PluginLoad(pluginPathP, BASS.BASS_UNICODE);
      } finally {
        ffi.malloc.free(pluginPathP);
      }

      if (hplugin == 0) {
        switch (_bass.BASS_ErrorGetCode()) {
          case BASS.BASS_ERROR_FILEOPEN:
            throw const FormatException("The file could not be opened.");
          case BASS.BASS_ERROR_FILEFORM:
            throw const FormatException("The file is not a plugin.");
          case BASS.BASS_ERROR_VERSION:
            throw const FormatException(
                "The plugin requires a different BASS version.");
          case BASS.BASS_ERROR_ALREADY:
            throw const FormatException("The plugin is already loaded.");
        }
      }
    }

    try {
      _bassInit();
    } catch (err) {
      LOGGER.e("[bass init] $err");
    }
  }

  BassPlayer.forTesting(BASS.Bass bass, BASS.BassWasapi wasapi,
      {void Function(String)? diagnostics, String? libraryPath})
      : _diagnose = diagnostics ?? _discardDiagnostic {
    _bass = bass;
    _bassWasapi = wasapi;
    _libraryPath = libraryPath;
  }

  static void _discardDiagnostic(String _) {}

  OutputModeSwitchResult useExclusiveMode(bool exclusive) {
    final result = OutputModeSwitchCoordinator(this).switchMode(exclusive);
    wasapiExclusive = result.actualExclusive;
    return result;
  }

  @override
  PlaybackSnapshot captureSnapshot() {
    final state = switch (playerState) {
      PlayerState.playing ||
      PlayerState.pausedDevice ||
      PlayerState.stalled =>
        PlaybackSnapshotState.playing,
      PlayerState.paused => PlaybackSnapshotState.paused,
      _ => PlaybackSnapshotState.idle,
    };
    return PlaybackSnapshot(
      path: _fPath,
      position: Duration(milliseconds: (position * 1000).round()),
      volume: _fstream == null
          ? AppPreference.instance.playbackPref.volumeDsp
          : volumeDsp,
      state: state,
    );
  }

  @override
  void rebuildFromSnapshot(
    PlaybackSnapshot snapshot, {
    required bool exclusive,
  }) {
    wasapiExclusive = exclusive;
    final sourcePath = snapshot.path;
    if (sourcePath == null) return;

    setSource(sourcePath);
    setVolumeDsp(snapshot.volume);
    seek(snapshot.position.inMilliseconds / 1000);

    if (exclusive) {
      _bassWasapiInit();
      if (snapshot.state == PlaybackSnapshotState.playing) {
        _startWasapiOutput();
      } else {
        _playerStateStreamController.add(playerState);
        _positionUpdater.stop();
      }
      return;
    }

    if (snapshot.state == PlaybackSnapshotState.playing) {
      start();
    } else if (snapshot.state == PlaybackSnapshotState.paused) {
      start();
      pause();
    }
  }

  /// if setSource has been called once,
  /// it will pause current channel and free current stream.
  void setSource(String path, {bool retryInitialization = true}) {
    if (_closed) throw StateError('Player is closed');
    _sourceRequest++;
    final timings = OperationTimings('audio source', report: _diagnose);
    final pathPointer = path.toNativeUtf16() as ffi.Pointer<ffi.Void>;

    /// 设置 flags 为 BASS_UNICODE 才可以找到文件。
    const flags =
        BASS.BASS_UNICODE | BASS.BASS_SAMPLE_FLOAT | BASS.BASS_ASYNCFILE;
    const exclusiveFlags = flags | BASS.BASS_STREAM_DECODE;
    final decode = wasapiExclusive;
    late final int handle;
    try {
      handle = timings.time(
          'open',
          () => _bass.BASS_StreamCreateFile(
                BASS.FALSE,
                pathPointer,
                0,
                0,
                decode ? exclusiveFlags : flags,
              ));
    } finally {
      ffi.malloc.free(pathPointer);
    }

    if (handle != 0) {
      _adoptSource(handle, path, decode, timings);
    } else {
      final error = _bass.BASS_ErrorGetCode();
      timings.finish(failed: true);
      switch (error) {
        case BASS.BASS_ERROR_INIT:
          if (!retryInitialization) {
            throw StateError('Audio initialization failed: $error');
          }
          _bassInit();
          setSource(path, retryInitialization: false);
          break;
        case BASS.BASS_ERROR_NOTAVAIL:
          throw const FormatException(
              "The BASS_STREAM_AUTOFREE flag cannot be combined with the BASS_STREAM_DECODE flag.");
        case BASS.BASS_ERROR_ILLPARAM:
          throw const FormatException(
              "The length must be specified when streaming from memory.");
        case BASS.BASS_ERROR_FILEOPEN:
          throw const FormatException("The file could not be opened.");
        case BASS.BASS_ERROR_FILEFORM:
          throw const FormatException(
              "The file's format is not recognised/supported.");
        case BASS.BASS_ERROR_NOTAUDIO:
          throw const FormatException(
              "The file does not contain audio, or it also contains video and videos are disabled.");
        case BASS.BASS_ERROR_CODEC:
          throw const FormatException(
              "The file uses a codec that is not available/supported. This can apply to WAV and AIFF files.");
        case BASS.BASS_ERROR_FORMAT:
          throw const FormatException("The sample format is not supported.");
        case BASS.BASS_ERROR_SPEAKER:
          throw const FormatException(
              "The specified SPEAKER flags are invalid.");
        case BASS.BASS_ERROR_MEM:
          throw const FormatException("There is insufficient memory.");
        case BASS.BASS_ERROR_NO3D:
          throw const FormatException("Could not initialize 3D support.");
        case BASS.BASS_ERROR_UNKNOWN:
          throw const FormatException("Some other mystery problem!");
        default:
          throw StateError('Cannot open audio: $error');
      }
    }
  }

  Future<bool> setSourceAsync(String path) {
    if (_closed) return Future.value(false);
    if (_libraryPath == null) {
      setSource(path);
      return Future.value(true);
    }
    final request = ++_sourceRequest;
    late final Future<bool> task;
    task = _prepareSource(path, request)
        .whenComplete(() => _sourceTasks.remove(task));
    _sourceTasks.add(task);
    return task;
  }

  void cancelPendingSources() => _sourceRequest++;

  Future<bool> _prepareSource(String path, int request) async {
    final preparer = _sourcePreparer ??= BassSourcePreparer(_libraryPath!);
    final decode = wasapiExclusive;
    const flags =
        BASS.BASS_UNICODE | BASS.BASS_SAMPLE_FLOAT | BASS.BASS_ASYNCFILE;
    final clock = Stopwatch()..start();
    final slow = Timer(const Duration(seconds: 3), () {
      _diagnose('[audio source background] still waiting; request=$request; '
          'latest=$_sourceRequest; closing=$_closed');
    });
    final result = await preparer
        .open(path, flags | (decode ? BASS.BASS_STREAM_DECODE : 0),
            _bass.BASS_GetDevice())
        .whenComplete(slow.cancel);
    if (result == null) return false;
    final (handle, error) = result;
    if (_closed || request != _sourceRequest) {
      if (handle != 0) await preparer.release(handle);
      return false;
    }
    if (handle == 0) throw FormatException('无法打开歌曲（BASS $error）：$path');
    final timings = OperationTimings('audio source', report: _diagnose);
    timings.stages['background open'] = clock.elapsedMilliseconds;
    _adoptSource(handle, path, decode, timings);
    if (clock.elapsedMilliseconds >= 100) {
      _diagnose(
          '[audio source background] open=${clock.elapsedMilliseconds}ms');
    }
    return true;
  }

  void _adoptSource(
      int handle, String path, bool decode, OperationTimings timings) {
    try {
      timings.time('release previous', () {
        if (_wasapiInitialized) disposeWasapi();
        _positionUpdater.stop();
        freeFStream();
      });
    } catch (_) {
      _bass.BASS_StreamFree(handle);
      timings.finish(failed: true);
      rethrow;
    }
    _fstream = handle;
    _isDecodeStream = decode;
    _fPath = path;
    _endSignalled = false;
    _deviceFailed = false;
    _pendingEndTicks = 0;
    _health.reset();
    _publishedState = null;
    _watchNativeEvents(handle);
    timings.finish();
  }

  Future<void> close() async {
    _closed = true;
    _sourceRequest++;
    stopProgressUpdates();
    await Future.wait(List.of(_sourceTasks))
        .timeout(const Duration(seconds: 2));
    free();
    await _sourcePreparer?.close().timeout(const Duration(seconds: 2));
    _sourcePreparer = null;
  }

  /// [BASS_ATTRIB_VOLDSP] attribute does have direct effect on decoding/recording channels.
  void setVolumeDsp(double volume) {
    if (_fstream == null) return;

    if (_bass.BASS_ChannelSetAttribute(
          _fstream!,
          BASS.BASS_ATTRIB_VOLDSP,
          volume,
        ) ==
        0) {
      switch (_bass.BASS_ErrorGetCode()) {
        case BASS.BASS_ERROR_HANDLE:
          throw const FormatException("handle is not a valid channel.");
        case BASS.BASS_ERROR_ILLTYPE:
          throw const FormatException("attrib is not valid.");
        case BASS.BASS_ERROR_ILLPARAM:
          throw const FormatException("value is not valid.");
      }
    }
  }

  void _bassWasapiInit({bool retry = true}) {
    if (_bassWasapi.BASS_WASAPI_Init(
          -1,
          0,
          0,
          BASS.BASS_WASAPI_EXCLUSIVE | BASS.BASS_WASAPI_EVENT,
          0.05,
          0,
          ffi.Pointer<BASS.WASAPIPROC>.fromAddress(-1),
          ffi.Pointer<ffi.Void>.fromAddress(_fstream!),
        ) ==
        BASS.FALSE) {
      final errorCode = _bass.BASS_ErrorGetCode();
      switch (errorCode) {
        case BASS.BASS_ERROR_ALREADY:
          if (!retry) {
            throw const WasapiInitializationException(
                ExclusiveFailureReason.initialization);
          }
          disposeWasapi();
          _bassWasapiInit(retry: false);
          return;
        case BASS.BASS_ERROR_INIT:
          if (!retry) {
            throw const WasapiInitializationException(
                ExclusiveFailureReason.initialization);
          }
          _bassInit();
          _bassWasapiInit(retry: false);
          return;
        default:
          throw WasapiInitializationException(
            _exclusiveFailureReasonForBassError(errorCode),
          );
      }
    }
    _wasapiInitialized = true;
  }

  void _startWasapiOutput() {
    if (_bassWasapi.BASS_WASAPI_Start() == BASS.FALSE) {
      throw WasapiInitializationException(
        _exclusiveFailureReasonForBassError(_bass.BASS_ErrorGetCode()),
      );
    }
    _beginProgress();
  }

  void _startWasapiExclusive() {
    if (!_wasapiInitialized) _bassWasapiInit();
    _startWasapiOutput();
  }

  ExclusiveFailureReason _exclusiveFailureReasonForBassError(int errorCode) {
    return switch (errorCode) {
      BASS.BASS_ERROR_FORMAT => ExclusiveFailureReason.unsupportedFormat,
      BASS.BASS_ERROR_WASAPI ||
      BASS.BASS_ERROR_DEVICE ||
      BASS.BASS_ERROR_NOTAVAIL ||
      BASS.BASS_ERROR_DRIVER ||
      BASS.BASS_ERROR_BUSY ||
      BASS.BASS_ERROR_WASAPI_DENIED =>
        ExclusiveFailureReason.deviceUnavailable,
      _ => ExclusiveFailureReason.initialization,
    };
  }

  @override
  void disposeWasapi() {
    _positionUpdater.stop();
    _bassWasapi.BASS_WASAPI_Stop(BASS.FALSE);
    _bassWasapi.BASS_WASAPI_Free();
    _wasapiInitialized = false;
  }

  /// start/resume channel
  ///
  /// do nothing if [setSource] hasn't been called
  void start({bool retryDevice = true}) {
    if (_fstream == null) return;
    lastOutputModeFailure = null;

    if (wasapiExclusive) {
      try {
        _startWasapiExclusive();
      } on WasapiInitializationException catch (error) {
        final snapshot = captureSnapshot();
        disposeWasapi();
        rebuildFromSnapshot(
            PlaybackSnapshot(
                path: snapshot.path,
                position: snapshot.position,
                volume: snapshot.volume,
                state: PlaybackSnapshotState.playing),
            exclusive: false);
        lastOutputModeFailure = error.reason;
      }
      return;
    }
    if (_bass.BASS_ChannelStart(_fstream!) == 0) {
      switch (_bass.BASS_ErrorGetCode()) {
        case BASS.BASS_ERROR_HANDLE:
          throw const FormatException("handle is not a valid channel.");
        case BASS.BASS_ERROR_DECODE:
          throw const FormatException(
              "handle is a decoding channel, so cannot be played.");
        case BASS.BASS_ERROR_START:
          if (!retryDevice) throw StateError('Audio device did not resume');
          _startDevice();
          return start(retryDevice: false);
        default:
          throw StateError('Audio start failed: ${_bass.BASS_ErrorGetCode()}');
      }
    }

    _beginProgress();
  }

  void _beginProgress() {
    _wantPlaying = true;
    _endSignalled = false;
    _pendingEndTicks = 0;
    _deviceFailed = false;
    _publishedState = null;
    _publishState(playerState);
    _health.reset();
    _positionUpdater.start();
  }

  void stopProgressUpdates() {
    _pendingEndTicks = 0;
    _wantPlaying = false;
    _positionUpdater.stop();
  }

  void _pause_wasapiExclusive() {
    if (_bassWasapi.BASS_WASAPI_Stop(BASS.FALSE) == BASS.TRUE) {
      _playerStateStreamController.add(playerState);
      _positionUpdater.stop();
    }
  }

  /// pause channel, call [start] to resume channel
  ///
  /// do nothing if [setSource] hasn't been called
  void pause() {
    if (_fstream == null) return;
    _wantPlaying = false;
    _health.reset();

    if (wasapiExclusive) {
      return _pause_wasapiExclusive();
    }

    if (_bass.BASS_ChannelPause(_fstream!) == 0) {
      switch (_bass.BASS_ErrorGetCode()) {
        case BASS.BASS_ERROR_HANDLE:
          throw const FormatException("handle is not a valid channel.");
        case BASS.BASS_ERROR_DECODE:
          throw const FormatException(
              "handle is a decoding channel, so cannot be played or paused.");
        case BASS.BASS_ERROR_NOPLAY:
          throw const FormatException("The channel is not playing.");
      }
    }

    _playerStateStreamController.add(playerState);
    _positionUpdater.stop();
  }

  /// set channel's position to given [position]
  /// don't check if the position is valid.
  ///
  /// do nothing if [setSource] hasn't been called
  void seek(double position) {
    if (_fstream == null) return;
    _health.reset();
    _endSignalled = false;
    _pendingEndTicks = 0;

    if (_bass.BASS_ChannelSetPosition(
          _fstream!,
          _bass.BASS_ChannelSeconds2Bytes(_fstream!, position),
          BASS.BASS_POS_BYTE,
        ) ==
        0) {
      switch (_bass.BASS_ErrorGetCode()) {
        case BASS.BASS_ERROR_HANDLE:
          throw const FormatException("handle is not a valid channel.");
        case BASS.BASS_ERROR_NOTFILE:
          throw const FormatException("The stream is not a file stream.");
        case BASS.BASS_ERROR_POSITION:
          throw const FormatException(
              "The requested position is invalid, eg. it is beyond the end or the download has not yet reached it.");
        case BASS.BASS_ERROR_NOTAVAIL:
          throw const FormatException(
              "The requested mode is not available. Invalid flags are ignored and do not result in this error.");
        case BASS.BASS_ERROR_UNKNOWN:
          throw const FormatException("Some other mystery problem!");
      }
    }
  }

  /// It is not necessary to individually free the samples/streams/musics
  /// as these are all automatically freed after [setSource] or [free] is called.
  ///
  /// do nothing if [setSource] hasn't been called
  void freeFStream() {
    if (_fstream == null) return;

    if (_bass.BASS_StreamFree(_fstream!) == 0) {
      switch (_bass.BASS_ErrorGetCode()) {
        case BASS.BASS_ERROR_HANDLE:
          LOGGER.w("StreamFree is called on a invalid handle.");
          break;
        case BASS.BASS_ERROR_NOTAVAIL:
          throw const FormatException(
              "Device streams (STREAMPROC_DEVICE) cannot be freed.");
      }
    }
    _fstream = null;
    _fPath = null;
    for (final callback in _nativeCallbacks) {
      callback.close();
    }
    _nativeCallbacks.clear();
  }

  /// Frees all resources used by the output device,
  /// including all its samples, streams and MOD musics.
  ///
  /// Also free the bass.dll.
  void free() {
    if (_freed) return;
    _closed = true;
    _wantPlaying = false;
    _positionUpdater.stop();
    if (_wasapiInitialized || wasapiExclusive) disposeWasapi();

    if (_bass.BASS_Free() == 0) {
      switch (_bass.BASS_ErrorGetCode()) {
        case BASS.BASS_ERROR_INIT:
          LOGGER.w("BASS_Free is called before BASS_Init complete normally.");
          break;
        case BASS.BASS_ERROR_BUSY:
          throw const FormatException(
              "The device is currently being reinitialized.");
      }
    }

    final fftBuffer = _fftBuffer;
    if (fftBuffer != null) {
      _fftBuffer = null;
      _fftView = null;
      ffi.calloc.free(fftBuffer);
    }

    _fstream = null;
    _fPath = null;
    for (final callback in _nativeCallbacks) {
      callback.close();
    }
    _nativeCallbacks.clear();
    if (_bassLib != null) _bass.BASS_PluginFree(0);
    _bassWasapiLib?.close();
    _bassLib?.close();

    _playerStateStreamController.close();
    _positionStreamController.close();
    _freed = true;
  }
}

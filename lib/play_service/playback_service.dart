import 'dart:async';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/application_shutdown.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/audio_path_key.dart';
import 'package:coriander_player/library/fm_learning.dart';
import 'package:coriander_player/play_service/fm_analyzer.dart';
import 'package:coriander_player/library/playlist.dart'
    show isLiked, playlistRevision;
import 'package:coriander_player/library/library_update_coordinator.dart';
import 'package:coriander_player/library/private_fm.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/media_timeline_updater.dart';
import 'package:coriander_player/play_service/playback_history_service.dart';
import 'package:coriander_player/play_service/playback_output_mode_message.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/src/bass/output_mode_switch.dart';
import 'package:coriander_player/src/rust/api/smtc_flutter.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:coriander_player/utils.dart';
import 'package:coriander_player/runtime_diagnostic_log.dart';
import 'package:flutter/foundation.dart';

void finalizePlaybackHistorySession(PlaybackHistoryService? historyService) {
  if (historyService == null) return;
  unawaited(historyService.endSession().catchError((err, trace) {
    LOGGER.e('[playback history] $err', stackTrace: trace);
  }));
}

enum PlayMode {
  /// 顺序播放到播放列表结尾
  forward,

  /// 循环整个播放列表
  loop,

  /// 循环播放单曲
  singleLoop;

  static PlayMode? fromString(String playMode) {
    for (var value in PlayMode.values) {
      if (value.name == playMode) return value;
    }
    return null;
  }
}

/// 只通知 now playing 变更
abstract class PlaybackPlaylistController implements Listenable {
  ValueListenable<List<Audio>> get playlist;
  int get playlistIndex;
  void playIndexOfPlaylist(int audioIndex);
  Object queueItemKey(int index);
  bool get canUndoQueueEdit;
  bool moveQueueItem(int oldIndex, int newIndex);
  bool removeQueueItem(int index);
  bool clearUpcomingQueue();
  bool undoQueueEdit();
}

class _QueueEntry {
  _QueueEntry(this.id, this.audio);
  final int id;
  Audio audio;
}

class PlaybackPlaylistContext {
  List<_QueueEntry> _items = [];
  final _undo = <List<_QueueEntry>>[];
  int _nextId = 0;
  int _currentIndex = 0;

  List<Audio> get items => List.unmodifiable(_items.map((item) => item.audio));
  int get currentIndex => _currentIndex;
  bool get canUndo => _undo.isNotEmpty;
  Object itemKey(int index) => _items[index].id;

  void play(int audioIndex, Iterable<Audio> playlist) {
    _items = [for (final audio in playlist) _QueueEntry(_nextId++, audio)];
    _undo.clear();
    _currentIndex = audioIndex;
  }

  void selectIndex(int index) {
    if (index >= 0 && index < _items.length) _currentIndex = index;
  }

  void _remember() {
    // Bounded undo; entry IDs distinguish repeated occurrences of one file.
    if (_undo.length == 20) _undo.removeAt(0);
    _undo.add(List.of(_items));
  }

  bool move(int oldIndex, int newIndex) {
    if (oldIndex < 0 ||
        oldIndex >= _items.length ||
        newIndex < 0 ||
        newIndex > _items.length) {
      return false;
    }
    if (oldIndex < newIndex) newIndex--;
    if (oldIndex == newIndex) return false;
    final current = _items[_currentIndex];
    _remember();
    final moving = _items.removeAt(oldIndex);
    _items.insert(newIndex, moving);
    _currentIndex = _items.indexOf(current);
    return true;
  }

  bool remove(int index) {
    if (index < 0 || index >= _items.length || index == _currentIndex) {
      return false;
    }
    _remember();
    _items.removeAt(index);
    if (index < _currentIndex) _currentIndex--;
    return true;
  }

  bool clearUpcoming() {
    if (_items.length <= 1) return false;
    _remember();
    _items = [_items[_currentIndex]];
    _currentIndex = 0;
    return true;
  }

  bool insertNext(Audio audio) {
    if (_items.isEmpty || _items.any((item) => identical(item.audio, audio))) {
      return false;
    }
    _remember();
    _items.insert(_currentIndex + 1, _QueueEntry(_nextId++, audio));
    return true;
  }

  bool undo() {
    if (_undo.isEmpty || _items.isEmpty) return false;
    final current = _items[_currentIndex];
    final restored = _undo.removeLast();
    // Undo order, not playback: keep a newly inserted song if it is now playing.
    if (!restored.contains(current)) {
      restored.insert(_currentIndex.clamp(0, restored.length), current);
    }
    _items = restored;
    _currentIndex = _items.indexOf(current);
    return true;
  }

  void reconcileLibrary(AudioLibrary library) {
    for (final entry in {..._items, ..._undo.expand((snapshot) => snapshot)}) {
      entry.audio = library.audioForPath(entry.audio.path) ?? entry.audio;
    }
  }
}

class PlaybackRequestGate {
  int _generation = 0;

  int begin() => ++_generation;

  bool isCurrent(int generation) => generation == _generation;
}

class PlaybackService extends ChangeNotifier
    implements PlaybackPlaylistController {
  final PlayService playService;

  late StreamSubscription _playerStateStreamSub;
  late StreamSubscription _smtcEventStreamSub;
  late StreamSubscription _positionStreamSub;

  PlaybackService(this.playService, {BassPlayer? player, SmtcFlutter? media})
      : _player = player ?? BassPlayer(),
        _smtc = media ?? SmtcFlutter() {
    playlistRevision.addListener(_favoriteChanged);
    _playerStateStreamSub = playerStateStream.listen((event) {
      if (_closed) return;
      if (event == PlayerState.completed) {
        _fmListen?.finish(completed: true);
        _fmListen = null;
        _endHistorySession();
        _autoNextAudio();
      } else if (event == PlayerState.stopped ||
          event == PlayerState.pausedDevice ||
          event == PlayerState.paused) {
        if (event == PlayerState.stopped) {
          _fmListen = null;
          _endHistorySession();
        }
        _updateMediaState(SMTCState.paused);
      } else if (event == PlayerState.playing) {
        _analyzer?.interrupt();
        _updateMediaState(SMTCState.playing);
      }
    });

    _smtcEventStreamSub = _smtc.subscribeToControlEvents().listen((event) {
      if (_closed) return;
      switch (event) {
        case SMTCControlEvent.play:
          start();
          break;
        case SMTCControlEvent.pause:
          pause();
          break;
        case SMTCControlEvent.previous:
          lastAudio();
          break;
        case SMTCControlEvent.next:
          nextAudio();
          break;
        case SMTCControlEvent.unknown:
      }
    });

    _positionStreamSub = positionStream.listen((progress) {
      _timeline.update((progress * 1000).floor());
      if (nowPlaying != null && playerState != PlayerState.unknown) {
        _fmListen?.progress(progress);
        _playbackHistoryService?.recordPosition(
          Duration(milliseconds: (progress * 1000).round()),
        );
      }
    });
  }

  final BassPlayer _player;
  final SmtcFlutter _smtc;
  late final _timeline = MediaTimelineUpdater(
    send: (progress) =>
        _runMedia(() => _smtc.updateTimeProperties(progress: progress)),
    onError: (error, trace) =>
        LOGGER.e('[media timeline] $error', stackTrace: trace),
  );
  final _pref = AppPreference.instance.playbackPref;
  final _playbackRequestGate = PlaybackRequestGate();
  bool _closed = false;
  Future<void>? _closing;
  Future<void>? _mediaClose;
  (Audio, int, int, bool)? _pendingMetadata;
  SMTCState? _reportedMediaState;
  bool _updatingMetadata = false;
  int _loadGeneration = 0;
  int? _requestedIndex;
  (String, String, String, String, int, int, int)? _displayedMetadata;
  final _mediaTasks = <Future<void>>{};

  void _updateMediaState(SMTCState state) {
    if (_closed || _reportedMediaState == state) return;
    _reportedMediaState = state;
    unawaited(_runMedia(() => _smtc.updateState(state: state)));
  }

  Future<void> _runMedia(Future<void> Function() action) {
    if (_closed) return Future.value();
    late final Future<void> task;
    task =
        Future<void>.sync(action).catchError((Object error, StackTrace trace) {
      LOGGER.e('[system media] $error', stackTrace: trace);
    }).whenComplete(() => _mediaTasks.remove(task));
    _mediaTasks.add(task);
    return task;
  }

  void _startPlayer() {
    final timings = OperationTimings('audio start');
    try {
      timings.time('start', _player.start);
    } finally {
      timings.finish();
    }
    _wasapiExclusive.value = _player.wasapiExclusive;
    final reason = _player.lastOutputModeFailure;
    if (reason != null) {
      showTextOnSnackBar(outputModeSwitchMessage(OutputModeSwitchResult(
          actualExclusive: false, failureReason: reason))!);
    }
  }

  late final _wasapiExclusive = ValueNotifier(_player.wasapiExclusive);
  ValueNotifier<bool> get wasapiExclusive => _wasapiExclusive;

  /// 独占模式
  void useExclusiveMode(bool exclusive) {
    if (_closed || ApplicationShutdown.production().isClosing) return;
    final result = _player.useExclusiveMode(exclusive);
    _wasapiExclusive.value = result.actualExclusive;
    final message = outputModeSwitchMessage(result);
    if (message != null) showTextOnSnackBar(message);
  }

  Audio? nowPlaying;

  PlaybackHistoryService? _playbackHistoryService;
  PlaybackHistoryService? get playbackHistoryService => _playbackHistoryService;

  void attachHistory(PlaybackHistoryService historyService) {
    _playbackHistoryService = historyService;
  }

  void _endHistorySession() {
    finalizePlaybackHistorySession(_playbackHistoryService);
  }

  void _startHistorySession(Audio audio,
      {Duration initialPosition = Duration.zero}) {
    _playbackHistoryService?.startSession(
      audio,
      initialPosition: initialPosition,
    );
  }

  int? _playlistIndex;
  @override
  int get playlistIndex => _playlistIndex ?? 0;

  @override
  final ValueNotifier<List<Audio>> playlist = ValueNotifier([]);
  List<Audio> _playlistBackup = [];
  final playbackContext = PlaybackPlaylistContext();

  @override
  Object queueItemKey(int index) => playbackContext.itemKey(index);
  @override
  bool get canUndoQueueEdit => playbackContext.canUndo;

  bool _applyQueueEdit(bool changed) {
    if (!changed) return false;
    _leaveFm();
    _playlistIndex = playbackContext.currentIndex;
    playlist.value = playbackContext.items;
    // Explicit edits become the new order, including when leaving shuffle mode.
    _playlistBackup = List.from(playlist.value);
    notifyListeners();
    return true;
  }

  @override
  bool moveQueueItem(int oldIndex, int newIndex) =>
      _applyQueueEdit(playbackContext.move(oldIndex, newIndex));
  @override
  bool removeQueueItem(int index) =>
      _applyQueueEdit(playbackContext.remove(index));
  @override
  bool clearUpcomingQueue() => _applyQueueEdit(playbackContext.clearUpcoming());
  @override
  bool undoQueueEdit() => _applyQueueEdit(playbackContext.undo());

  void _replacePlaylist(Iterable<Audio> audios, int currentIndex) {
    playbackContext.play(currentIndex, audios);
    _playlistIndex = currentIndex;
    playlist.value = playbackContext.items;
  }

  /// Rebind metadata only: do not reload the decoder, seek or restart history.
  void reconcileLibrary(AudioLibrary library) {
    _analyzer?.interrupt();
    _fmNext = null;
    playbackContext.reconcileLibrary(library);
    playlist.value = playbackContext.items;
    if (_fmQueue.isNotEmpty) {
      _fmQueue = [
        for (final (i, pick) in _fmQueue.indexed) pick.rebind(playlist.value[i])
      ];
    }
    _playlistBackup = _playlistBackup
        .map((audio) => library.audioForPath(audio.path) ?? audio)
        .toList();
    final current = nowPlaying;
    final refreshed =
        current == null ? null : library.audioForPath(current.path);
    if (refreshed != null) {
      nowPlaying = refreshed;
    }
    notifyListeners();
    if (refreshed != null) {
      playService.lyricService.updateLyric();
      ThemeProvider.instance.applyThemeFromAudio(refreshed);
      _updateNowPlayingMetadata(refreshed, force: true);
    }
  }

  void _updateNowPlayingMetadata(Audio audio, {bool force = false}) {
    if (_closed) return;
    final requestGeneration = _playbackRequestGate.begin();
    _pendingMetadata =
        (audio, (length * 1000).floor(), requestGeneration, force);
    if (!_updatingMetadata) {
      _updatingMetadata = true;
      unawaited(_runMedia(() async {
        try {
          while (!_closed && _pendingMetadata != null) {
            final (current, duration, generation, force) = _pendingMetadata!;
            _pendingMetadata = null;
            final signature = (
              current.path,
              current.title,
              current.artist,
              current.album,
              current.modified,
              current.created,
              duration
            );
            if (force || _displayedMetadata != signature) {
              await _smtc.updateDisplay(
                  title: current.title,
                  artist: current.artist,
                  album: current.album,
                  duration: duration,
                  path: current.path);
              _displayedMetadata = signature;
            }
            if (!_closed && _playbackRequestGate.isCurrent(generation)) {
              _timeline.update((position * 1000).floor(), immediate: true);
            }
          }
        } finally {
          _updatingMetadata = false;
        }
      }));
    }
    playService.desktopLyricService.canSendMessage.then((canSend) {
      if (!_playbackRequestGate.isCurrent(requestGeneration) || !canSend) {
        return;
      }
      playService.desktopLyricService
          .sendPlayerStateMessage(playerState == PlayerState.playing);
      playService.desktopLyricService.sendNowPlayingMessage(audio);
    });
  }

  late final _playMode = ValueNotifier(_pref.playMode);
  ValueNotifier<PlayMode> get playMode => _playMode;

  void setPlayMode(PlayMode playMode) {
    if (_fmQueue.isNotEmpty) stopFm();
    this.playMode.value = playMode;
    _pref.playMode = playMode;
  }

  late final _shuffle = ValueNotifier(false);
  ValueNotifier<bool> get shuffle => _shuffle;

  double get length => _player.length;

  double get position => _player.position;

  PlayerState get playerState => _player.playerState;

  double get volumeDsp => _player.volumeDsp;

  /// 修改解码时的音量（不影响 Windows 系统音量）
  void setVolumeDsp(double volume) {
    _player.setVolumeDsp(volume);
    _pref.volumeDsp = volume;
  }

  Stream<double> get positionStream => _player.positionStream;

  // Text changes only at second boundaries. The slider and lyrics retain
  // full-resolution progress, including during a seek.
  late final Stream<int> elapsedSeconds =
      positionStream.map((position) => position.floor()).distinct();

  Stream<PlayerState> get playerStateStream => _player.playerStateStream;

  double? readSharedSpectrum(Float32List bins) =>
      _player.readSharedSpectrum(bins);

  /// 1. 更新 [_playlistIndex] 为 [audioIndex]
  /// 2. 更新 [nowPlaying] 为 playlist[_nowPlayingIndex]
  /// 3. _bassPlayer.setSource
  /// 4. 设置解码音量
  /// 4. 获取歌词 **将 [_nextLyricLine] 置为0**
  /// 5. 播放
  /// 6. 通知并更新主题色
  Future<void> _loadAndPlay(
    int audioIndex,
    List<Audio> playlist, {
    Duration initialPosition = Duration.zero,
    bool manual = false,
    bool replay = false,
  }) async {
    if (_closed || ApplicationShutdown.production().isClosing) return;
    if (audioIndex < 0 || audioIndex >= playlist.length) return;
    final audio = playlist[audioIndex];
    if (libraryTagEditingPaths.contains(audioPathKey(audio.path))) {
      showTextOnSnackBar('这首歌曲正在写回标签，请稍后播放');
      return;
    }
    final generation = ++_loadGeneration;
    _analyzer?.interrupt();
    final previous = _fmListen;
    _requestedIndex = audioIndex;
    try {
      final playing =
          previous != null && manual && playerState == PlayerState.playing;
      final previousPosition = _player.position;
      if (!await _player.setSourceAsync(audio.path) ||
          _closed ||
          generation != _loadGeneration) {
        return;
      }
      _playbackHistoryService?.recordPosition(
          Duration(milliseconds: (previousPosition * 1000).round()));
      _endHistorySession();
      _playlistIndex = audioIndex;
      playbackContext.selectIndex(audioIndex);
      nowPlaying = audio;
      audio.prioritizeArtwork();
      setVolumeDsp(AppPreference.instance.playbackPref.volumeDsp);

      playService.lyricService.updateLyric();

      _startPlayer();
      if (previous != null && identical(previous, _fmListen)) {
        previous.progress(previousPosition);
        previous.finish(manual: playing, replay: replay);
      }
      _fmListen = null;
      if (_fmQueue.isNotEmpty && identical(playlist, this.playlist.value)) {
        final pick = _fmQueue[audioIndex];
        _fmListen = FmListen(_learning, audio.path, pick.features,
            DateTime.now(), audio.duration.toDouble());
        _fmLiked = isLiked(audio);
      }
      _startHistorySession(audio, initialPosition: initialPosition);
      notifyListeners();
      ThemeProvider.instance.applyThemeFromAudio(nowPlaying!);

      _updateMediaState(SMTCState.playing);
      _updateNowPlayingMetadata(audio);
      _prefetchFm();
    } catch (err) {
      LOGGER.e("[load and play] $err");
      if (!_closed && generation == _loadGeneration) {
        showTextOnSnackBar(err.toString());
      }
    } finally {
      if (generation == _loadGeneration) _requestedIndex = null;
    }
  }

  /// 播放当前播放列表的第几项，只能用在播放列表界面
  @override
  void playIndexOfPlaylist(int audioIndex) {
    unawaited(_loadAndPlay(audioIndex, playlist.value,
        manual: audioIndex > playlistIndex,
        replay: audioIndex == playlistIndex));
  }

  final _learning = FmLearning();
  FmAnalyzer? _analyzer;
  FmAnalyzer? get fmAnalyzer {
    final history = _playbackHistoryService;
    if (history == null || _closed) return null;
    return _analyzer ??= FmAnalyzer(
      directory: history.store.directory.path,
      canAnalyze: () =>
          !_closed &&
          _requestedIndex == null &&
          (nowPlaying == null ||
              playerState == PlayerState.paused ||
              playerState == PlayerState.stopped),
    );
  }

  FmListen? _fmListen;
  bool _fmLiked = false;
  FmSignal? get fmChoice => _fmListen?.choice;
  @visibleForTesting
  List<FmSample> get fmSamples => _learning.samples;

  void _favoriteChanged() {
    if (_closed || _fmListen == null || nowPlaying == null) return;
    final liked = isLiked(nowPlaying!);
    if (liked == _fmLiked) return;
    _fmLiked = liked;
    if (liked || fmChoice == FmSignal.favorite) {
      _chooseFm(liked ? FmSignal.favorite : null);
    }
  }

  void rateFm(bool more) {
    final signal = more ? FmSignal.more : FmSignal.less;
    _chooseFm(fmChoice == signal ? null : signal);
  }

  void _chooseFm(FmSignal? choice) {
    if (_closed || _fmListen == null || _requestedIndex != null) return;
    _fmListen!.choose(choice);
    _fmNext = null;
    _prefetchFm();
    notifyListeners();
  }

  List<FmPick> _fmQueue = const [];
  List<FmPick> get fmQueue => _fmQueue;
  Future<List<FmPick>>? _fmNext;
  bool _shuffleBeforeFm = false;
  int _fmExploration = 50;
  PlayMode? _modeBeforeFm;

  Future<List<FmPick>> recommendFm({List<String> previous = const []}) async {
    final history = _playbackHistoryService;
    if (history != null) await _learning.load(history.store);
    return loadPrivateFm(
      soundDirectory: history?.store.directory.path,
      soundMode: _pref.fmSound,
      feedback: _learning.samples,
      history: _playbackHistoryService?.events ?? const [],
      exploration: _pref.fmExploration,
      tail: [if (nowPlaying != null) nowPlaying!.path],
      previous: previous,
    );
  }

  void playFm(List<FmPick> picks, {int index = 0}) {
    if (index < 0 || index >= picks.length || _closed) return;
    _fmListen = null;
    if (_fmQueue.isEmpty) {
      _shuffleBeforeFm = shuffle.value;
      _modeBeforeFm = playMode.value;
    }
    shuffle.value = false;
    playMode.value = PlayMode.forward;
    _fmExploration = _pref.fmExploration;
    _setFmQueue(picks, index);
  }

  void _setFmQueue(List<FmPick> picks, int index, {bool manual = false}) {
    _fmNext = null;
    _fmQueue = List.unmodifiable(picks);
    _playlistBackup = [for (final pick in picks) pick.audio];
    _replacePlaylist(_playlistBackup, index);
    unawaited(_loadAndPlay(index, playlist.value, manual: manual));
  }

  void _leaveFm({bool restoreShuffle = false}) {
    if (_fmQueue.isEmpty) return;
    _fmListen = null;
    _fmNext = null;
    _fmQueue = const [];
    playMode.value = _modeBeforeFm!;
    if (restoreShuffle) shuffle.value = _shuffleBeforeFm;
  }

  void stopFm() {
    _leaveFm();
    notifyListeners();
  }

  // Prepare one batch off the playback path. The current queue stays intact
  // until the boundary, including when the user goes back or edits it.
  void _prefetchFm() {
    if (_fmQueue.isEmpty || _fmQueue.length - playlistIndex > 5) return;
    _fmNext ??= loadPrivateFm(
      soundDirectory: _playbackHistoryService?.store.directory.path,
      soundMode: _pref.fmSound,
      feedback: _learning.samples,
      history: _playbackHistoryService?.events ?? const [],
      exploration: _fmExploration,
      tail: [if (nowPlaying != null) nowPlaying!.path],
      upcoming: [
        for (final pick in _fmQueue.skip(playlistIndex + 1)) pick.audio.path
      ],
      previous: [
        for (final pick in _fmQueue.reversed.take(20)) pick.audio.path
      ],
    ).catchError((Object error, StackTrace trace) {
      LOGGER.e('[private fm] $error', stackTrace: trace);
      return <FmPick>[];
    });
  }

  Future<void> _advanceFm({bool manual = false}) async {
    _prefetchFm();
    final pending = _fmNext;
    final generation = _loadGeneration;
    final next = await pending;
    if (_closed ||
        generation != _loadGeneration ||
        pending != _fmNext ||
        next == null ||
        ApplicationShutdown.production().isClosing) {
      return;
    }
    if (next.isEmpty) {
      stopFm();
      return;
    }
    // Retain one page for Previous, without growing a queue indefinitely.
    final keep = _fmQueue
        .skip((_fmQueue.length - 20).clamp(0, _fmQueue.length))
        .toList();
    _setFmQueue([...keep, ...next], keep.length, manual: manual);
  }

  /// 播放playlist[audioIndex]并设置播放列表为playlist
  void play(int audioIndex, List<Audio> playlist) {
    _leaveFm(restoreShuffle: true);
    if (shuffle.value) {
      final shuffled = List<Audio>.from(playlist);
      final willPlay = shuffled.removeAt(audioIndex);
      shuffled.shuffle();
      shuffled.insert(0, willPlay);
      _playlistBackup = List.from(playlist);
      _replacePlaylist(shuffled, 0);
      unawaited(_loadAndPlay(0, shuffled));
    } else {
      final queue = List<Audio>.from(playlist);
      _playlistBackup = List.from(playlist);
      _replacePlaylist(queue, audioIndex);
      unawaited(_loadAndPlay(audioIndex, queue));
    }
  }

  void shuffleAndPlay(List<Audio> audios) {
    _leaveFm();
    final shuffled = List<Audio>.from(audios)..shuffle();
    _playlistBackup = List.from(audios);

    shuffle.value = true;

    if (shuffled.isEmpty) return;
    _replacePlaylist(shuffled, 0);
    unawaited(_loadAndPlay(0, shuffled));
  }

  /// 下一首播放
  void addToNext(Audio audio) {
    if (_playlistIndex != null) {
      _applyQueueEdit(playbackContext.insertNext(audio));
    }
  }

  void useShuffle(bool flag) {
    if (nowPlaying == null) return;
    if (flag == shuffle.value) return;
    if (_fmQueue.isNotEmpty) stopFm();

    if (flag) {
      _playlistBackup = List<Audio>.from(playlist.value);
      final shuffled = List<Audio>.from(playlist.value)..shuffle();
      shuffled.remove(nowPlaying!);
      shuffled.insert(0, nowPlaying!);
      _replacePlaylist(shuffled, 0);
      _playlistIndex = 0;
      shuffle.value = true;
    } else {
      final original = _playlistBackup.isEmpty
          ? List<Audio>.from(playlist.value)
          : List<Audio>.from(_playlistBackup);
      _replacePlaylist(original, original.indexOf(nowPlaying!));
      _playlistIndex = original.indexOf(nowPlaying!);
      shuffle.value = false;
    }
  }

  void _nextAudio_forward() {
    if (_playlistIndex == null) return;

    if (_playlistIndex! < playlist.value.length - 1) {
      unawaited(_loadAndPlay(_playlistIndex! + 1, playlist.value));
    } else if (_fmQueue.isNotEmpty) {
      unawaited(_advanceFm());
    }
  }

  void _nextAudio_loop({bool manual = false}) {
    if (_playlistIndex == null) return;

    int newIndex = (_requestedIndex ?? _playlistIndex!) + 1;
    if (newIndex >= playlist.value.length) {
      if (_fmQueue.isNotEmpty) {
        unawaited(_advanceFm(manual: manual));
        return;
      }
      newIndex = 0;
    }

    unawaited(_loadAndPlay(newIndex, playlist.value, manual: manual));
  }

  void _nextAudio_singleLoop() {
    if (_playlistIndex == null) return;

    unawaited(_loadAndPlay(_playlistIndex!, playlist.value));
  }

  void _autoNextAudio() {
    if (_requestedIndex != null) return;
    switch (playMode.value) {
      case PlayMode.forward:
        _nextAudio_forward();
        break;
      case PlayMode.loop:
        _nextAudio_loop();
        break;
      case PlayMode.singleLoop:
        _nextAudio_singleLoop();
        break;
    }
  }

  /// 手动下一曲时默认循环播放列表
  void nextAudio() => _nextAudio_loop(manual: true);

  /// 手动上一曲时默认循环播放列表
  void lastAudio() {
    if (_playlistIndex == null) return;

    int newIndex = (_requestedIndex ?? _playlistIndex!) - 1;
    if (newIndex < 0) {
      newIndex = playlist.value.length - 1;
    }

    unawaited(_loadAndPlay(newIndex, playlist.value));
  }

  /// 暂停
  void pause() {
    if (_closed) return;
    _loadGeneration++;
    _requestedIndex = null;
    _player.cancelPendingSources();
    try {
      _player.pause();
      _playbackHistoryService?.recordPosition(
        Duration(milliseconds: (_player.position * 1000).round()),
      );
      _endHistorySession();
      _updateMediaState(SMTCState.paused);
      _timeline.update((_player.position * 1000).floor(), immediate: true);
      playService.desktopLyricService.canSendMessage.then((canSend) {
        if (!canSend) return;

        playService.desktopLyricService.sendPlayerStateMessage(false);
      });
    } catch (err) {
      LOGGER.e("[pause] $err");
      showTextOnSnackBar(err.toString());
    }
  }

  /// 恢复播放
  void start() {
    if (_closed || ApplicationShutdown.production().isClosing) return;
    _analyzer?.interrupt();
    try {
      final state = _player.playerState;
      // A rebuilt button or a media key sees STOPPED after the one-shot
      // completion event. Reopen the source instead of resuming at EOF.
      if ((state == PlayerState.unknown || state == PlayerState.stopped) &&
          nowPlaying != null &&
          _playlistIndex != null) {
        if (_requestedIndex == null) {
          unawaited(_resumeFromSavedState(Duration.zero));
        }
        return;
      }
      final wasPlaying = state == PlayerState.playing;
      _startPlayer();
      final audio = nowPlaying;
      if (!wasPlaying && audio != null) {
        _startHistorySession(
          audio,
          initialPosition:
              Duration(milliseconds: (_player.position * 1000).round()),
        );
      }
      _updateMediaState(SMTCState.playing);
      _timeline.update((_player.position * 1000).floor(), immediate: true);
      playService.desktopLyricService.canSendMessage.then((canSend) {
        if (!canSend) return;

        playService.desktopLyricService.sendPlayerStateMessage(true);
      });
    } catch (err) {
      LOGGER.e("[start]: $err");
      showTextOnSnackBar(err.toString());
    }
  }

  Future<void> _resumeFromSavedState(Duration position) async {
    final index = _playlistIndex;
    if (index == null) return;
    await _loadAndPlay(index, playlist.value, initialPosition: position);
    if (position > Duration.zero && nowPlaying != null) {
      _player.seek(position.inMilliseconds / 1000);
    }
  }

  /// 再次播放。在顺序播放完最后一曲时再次按播放时使用。
  /// 与 [start] 的差别在于它会通知重绘组件
  void playAgain() {
    if (_playlistIndex != null) {
      unawaited(_loadAndPlay(playlistIndex, playlist.value, replay: true));
    }
  }

  void seek(double position) {
    if (_closed || ApplicationShutdown.production().isClosing) return;
    _fmListen?.progress(_player.position);
    _player.seek(position);
    _fmListen?.progress(position, seek: true);
    _timeline.update((position * 1000).floor(), immediate: true);
    _playbackHistoryService?.recordSeek(
      Duration(milliseconds: (position * 1000).round()),
    );
    playService.lyricService.findCurrLyricLine();
  }

  /// Stop progress changes and await the history write before the window exits.
  Future<void> prepareForShutdown() async {
    _analyzer?.interrupt();
    _fmListen = null;
    _loadGeneration++;
    _requestedIndex = null;
    _player.cancelPendingSources();
    if (_player.playerState == PlayerState.playing ||
        _player.playerState == PlayerState.stalled) {
      _player.pause();
    }
    _player.stopProgressUpdates();
    _playbackHistoryService?.recordPosition(
      Duration(milliseconds: (_player.position * 1000).round()),
    );
    await _playbackHistoryService?.endSession(flush: true);
  }

  Future<void> close() => _closing ??= _close().catchError((Object error) {
        _closing = null;
        throw error;
      });

  Future<void> _close() async {
    _closed = true;
    _analyzer?.close();
    playlistRevision.removeListener(_favoriteChanged);
    _fmListen = null;
    final saveLearning = _learning
        .flush()
        .timeout(const Duration(milliseconds: 350), onTimeout: () {});
    _fmNext = null;
    _loadGeneration++;
    _pendingMetadata = null;
    _playbackRequestGate.begin();
    _timeline.dispose();
    _playbackHistoryService?.recordPosition(
      Duration(milliseconds: (_player.position * 1000).round()),
    );
    await _playbackHistoryService?.endSession(flush: true);
    await Future.wait([
      saveLearning,
      _playerStateStreamSub.cancel(),
      _positionStreamSub.cancel(),
    ]);
    // A deadline retains the window for a retry; it never frees native resources
    // underneath an operation that only timed out on the Dart side.
    await Future.wait(List.of(_mediaTasks)).timeout(const Duration(seconds: 2));
    // The idle Rust stream awaits a port message even during cancellation.
    // Removing the native button handler releases its sink and wakes the port.
    // _closed already ignores any buttons delivered while draining updates.
    await (_mediaClose ??= _smtc.close()).timeout(const Duration(seconds: 2));
    await _smtcEventStreamSub.cancel().timeout(const Duration(seconds: 2));
    await _player.close();
  }
}

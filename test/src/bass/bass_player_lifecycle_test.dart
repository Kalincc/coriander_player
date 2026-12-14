// ignore_for_file: non_constant_identifier_names

import 'dart:async';
import 'dart:ffi';

import 'package:coriander_player/application_shutdown.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/lyric/lyric_source.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/src/bass/bass.dart' as bass;
import 'package:coriander_player/src/bass/bass_wasapi.dart' as wasapi;
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/src/rust/api/smtc_flutter.dart';
import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: _RustApi()));

  test(
      'early close prevents later initialization from creating native services',
      () async {
    final service = PlayService.forTesting();
    await service.close();
    await service.loadPlaybackHistory();
    expect(() => service.playbackService, throwsStateError);
    expect(() => service.lyricService, throwsStateError);
    expect(() => service.desktopLyricService, throwsStateError);
  });

  testWidgets('slow system media updates serialize and retain the latest song',
      (tester) async {
    final previousDynamic = AppSettings.instance.dynamicTheme;
    AppSettings.instance.dynamicTheme = false;
    final native = _Bass();
    final media = _Media()..displayGate = Completer<void>();
    final service = PlayService.forTesting(
        player: BassPlayer.forTesting(native, _Wasapi()), media: media);
    final songs = [
      for (var i = 0; i < 3; i++)
        Audio('Song $i', 'Artist', 'Album', 1, 180, 320, 44100,
            'D:/test-song-$i.flac', 0, 0, null)
    ];
    for (final song in songs) {
      setLyricSourceForPath(song.path, LyricSource(LyricSourceType.local));
    }
    try {
      service.playbackService.play(0, songs);
      await tester.pump();
      service.playbackService.playIndexOfPlaylist(1);
      await tester.pump();
      service.playbackService.playIndexOfPlaylist(2);
      await tester.pump();
      expect(media.displayTitles, ['Song 0']);
      media.displayGate!.complete();
      await tester.pump();
      expect(media.displayTitles, ['Song 0', 'Song 2']);
    } finally {
      if (!media.displayGate!.isCompleted) media.displayGate!.complete();
      media.closed.complete();
      await tester.runAsync(() async {
        await service.close().timeout(const Duration(seconds: 3));
        await media.events.close();
      });
      AppSettings.instance.dynamicTheme = previousDynamic;
      for (final song in songs) {
        LYRIC_SOURCES.remove(song.path);
      }
    }
  });

  testWidgets('failed source preparation preserves the playing stream',
      (tester) async {
    final native = _Bass();
    final player = BassPlayer.forTesting(native, _Wasapi());
    addTearDown(player.free);
    player.setSource('good.flac');
    player.start();
    native.failOpen = true;
    expect(() => player.setSource('bad.flac'), throwsFormatException);
    expect(native.released, isEmpty);
    expect(player.playerState, PlayerState.playing);
    expect(player.captureSnapshot().path, 'good.flac');
    native.failOpen = false;
    player.setSource('next.flac');
    expect(native.released, [1]);
    expect(player.captureSnapshot().path, 'next.flac');
  });

  for (final error in [0, bass.BASS_ERROR_HANDLE]) {
    testWidgets('unexpected stop ($error) never advances the queue',
        (tester) async {
      final native = _Bass();
      final player = BassPlayer.forTesting(native, _Wasapi());
      addTearDown(player.free);
      final events = <PlayerState>[];
      player.playerStateStream.listen(events.add);
      player.setSource('song.flac');
      player.start();
      native.active = bass.BASS_ACTIVE_STOPPED;
      native.error = error;
      native.positionBytes = error == 0 ? 50 : -1;
      await tester.pump(const Duration(milliseconds: 66));
      expect(events, contains(PlayerState.stopped));
      expect(events, isNot(contains(PlayerState.completed)));
    });
  }

  testWidgets('valid end advances once and released getters never call native',
      (tester) async {
    final native = _Bass();
    final player = BassPlayer.forTesting(native, _Wasapi());
    final events = <PlayerState>[];
    player.playerStateStream.listen(events.add);
    player.setSource('song.flac');
    player.start();
    native.active = bass.BASS_ACTIVE_STOPPED;
    native.positionBytes = 100;
    await tester.pump(const Duration(milliseconds: 99));
    expect(
        events.where((state) => state == PlayerState.completed), hasLength(1));
    player.free();
    native.failOnRead = true;
    expect(player.position, 0);
    expect(player.playerState, PlayerState.unknown);
    player.free();
    expect(native.freeCount, 1);
  });

  testWidgets('short native stalls are retained even between progress ticks',
      (tester) async {
    final native = _Bass();
    final messages = <String>[];
    final player =
        BassPlayer.forTesting(native, _Wasapi(), diagnostics: messages.add);
    addTearDown(player.free);
    player.setSource('song.flac');
    native.emit(bass.BASS_SYNC_STALL, 0);
    native.emit(bass.BASS_SYNC_STALL, 1);
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
    expect(messages.join(), contains('buffer-stalled'));
    expect(messages.join(), contains('buffer-resumed'));
  });

  testWidgets('device loss resumes with bounded retries and keeps the source',
      (tester) async {
    final native = _Bass();
    final player = BassPlayer.forTesting(native, _Wasapi());
    addTearDown(player.free);
    player.setSource('song.flac');
    player.start();
    native.active = bass.BASS_ACTIVE_PAUSED_DEVICE;
    await tester.pump(const Duration(milliseconds: 33));
    expect(native.deviceStarts, 1);
    expect(player.playerState, PlayerState.playing);
    expect(native.released, isEmpty);
    player.free();
  });

  testWidgets('unsupported exclusive track starts again in shared mode',
      (tester) async {
    final native = _Bass();
    final player = BassPlayer.forTesting(native, _Wasapi()..failInit = true);
    addTearDown(player.free);
    player.wasapiExclusive = true;
    player.setSource('song.flac');
    player.start();
    expect(player.wasapiExclusive, isFalse);
    expect(player.playerState, PlayerState.playing);
    expect(player.lastOutputModeFailure, isNotNull);
    player.free();
  });

  test('window close waits for the real media close before unloading audio',
      () async {
    final native = _Bass();
    final media = _Media();
    final service = PlayService.forTesting(
        player: BassPlayer.forTesting(native, _Wasapi()), media: media);
    var windowClosed = false;
    final shutdown = ApplicationShutdown(
      savePlaylists: () async {},
      saveLyricSources: () async {},
      saveSettings: () async {},
      savePreferences: () async {},
      closePlayback: service.close,
      unregisterHotkeys: () async {},
      closeWindow: () async => windowClosed = true,
    );
    final closing = shutdown.exitNormally();
    await Future<void>.delayed(Duration.zero);
    expect(media.closeCount, 1);
    expect(native.freeCount, 0);
    expect(windowClosed, isFalse);
    media.closed.complete();
    await closing;
    await shutdown.exitNormally();
    expect(native.freeCount, 1);
    expect(media.closeCount, 1);
    expect(windowClosed, isTrue);
    await media.events.close();
  });
}

class _Bass extends bass.Bass {
  _Bass()
      : super.fromLookup(
            <T extends NativeType>(String _) => throw UnimplementedError());
  int active = bass.BASS_ACTIVE_PLAYING, error = 0, positionBytes = 10;
  int nextHandle = 0, currentHandle = 0, freeCount = 0, deviceStarts = 0;
  bool failOpen = false, failOnRead = false;
  final released = <int>[];
  final callbacks =
      <int, (Pointer<NativeFunction<bass.BassSyncProc>>, Pointer<Void>)>{};
  void emit(int type, int data) {
    final (callback, user) = callbacks[type]!;
    callback.asFunction<void Function(int, int, int, Pointer<Void>)>()(
        1, currentHandle, data, user);
  }

  @override
  int BASS_StreamCreateFile(
      int mem, Pointer<Void> file, int offset, int length, int flags) {
    if (failOpen) {
      error = bass.BASS_ERROR_FILEOPEN;
      return 0;
    }
    error = 0;
    return currentHandle = ++nextHandle;
  }

  @override
  int BASS_ChannelSetSync(int channel, int type, int param,
      Pointer<NativeFunction<bass.BassSyncProc>> callback, Pointer<Void> user) {
    callbacks[type] = (callback, user);
    return type;
  }

  @override
  int BASS_StreamFree(int handle) {
    released.add(handle);
    return 1;
  }

  @override
  int BASS_ChannelIsActive(int handle) {
    if (failOnRead) throw StateError('read after free');
    return active;
  }

  @override
  int BASS_ErrorGetCode() => error;
  @override
  int BASS_ChannelGetPosition(int handle, int mode) => positionBytes;
  @override
  int BASS_ChannelGetLength(int handle, int mode) => 100;
  @override
  double BASS_ChannelBytes2Seconds(int handle, int pos) => pos / 100;
  @override
  int BASS_ChannelSeconds2Bytes(int handle, double pos) => (pos * 100).round();
  @override
  int BASS_ChannelGetAttribute(
      int handle, int attribute, Pointer<Float> value) {
    value.value = .7;
    return 1;
  }

  @override
  int BASS_ChannelSetAttribute(int handle, int attribute, double value) => 1;
  @override
  int BASS_ChannelSetPosition(int handle, int pos, int mode) {
    positionBytes = pos;
    return 1;
  }

  @override
  int BASS_ChannelStart(int handle) {
    active = bass.BASS_ACTIVE_PLAYING;
    return 1;
  }

  @override
  int BASS_ChannelPause(int handle) {
    active = bass.BASS_ACTIVE_PAUSED;
    return 1;
  }

  @override
  int BASS_Start() {
    deviceStarts++;
    active = bass.BASS_ACTIVE_PLAYING;
    return 1;
  }

  @override
  int BASS_Free() {
    freeCount++;
    return 1;
  }

  @override
  int BASS_ChannelGetData(int handle, Pointer<Void> buffer, int length) => 0;
  @override
  double BASS_GetCPU() => 0;
}

class _Wasapi extends wasapi.BassWasapi {
  _Wasapi()
      : super.fromLookup(
            <T extends NativeType>(String _) => throw UnimplementedError());
  bool failInit = false;
  @override
  int BASS_WASAPI_Init(
          int device,
          int freq,
          int chans,
          int flags,
          double buffer,
          double period,
          Pointer<wasapi.WASAPIPROC> proc,
          Pointer<Void> user) =>
      failInit ? 0 : 1;
  @override
  int BASS_WASAPI_Stop(int reset) => 1;
  @override
  int BASS_WASAPI_Free() => 1;
  @override
  int BASS_WASAPI_IsStarted() => 0;
}

class _Media implements SmtcFlutter {
  final events = StreamController<SMTCControlEvent>.broadcast();
  final closed = Completer<void>();
  int closeCount = 0;
  Completer<void>? displayGate;
  final displayTitles = <String>[];
  @override
  Future<void> updateDisplay(
      {required String title,
      required String artist,
      required String album,
      required int duration,
      required String path}) async {
    displayTitles.add(title);
    if (displayTitles.length == 1) await displayGate?.future;
  }

  @override
  Future<void> updateState({required SMTCState state}) async {}
  @override
  Future<void> updateTimeProperties({required int progress}) async {}
  @override
  Stream<SMTCControlEvent> subscribeToControlEvents() => events.stream;
  @override
  Future<void> close() {
    closeCount++;
    return closed.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

class _RustApi implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #crateApiTagReaderGetLyricFromPath) {
      return Future<String?>.value('[00:00]fixture');
    }
    if (invocation.memberName ==
        #crateApiSystemThemeSystemThemeGetSystemTheme) {
      return const SystemTheme(fore: (255, 0, 0, 0), accent: (255, 0, 0, 0));
    }
    throw UnimplementedError(invocation.memberName.toString());
  }
}

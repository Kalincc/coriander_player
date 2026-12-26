// ignore_for_file: non_constant_identifier_names

import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:coriander_player/application_shutdown.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/fm_learning.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/lyric/lyric_source.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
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

  testWidgets('elapsed label skips repeated ticks and follows backward seeks',
      (tester) async {
    final native = _Bass()..total = 30000;
    final media = _Media();
    final player = BassPlayer.forTesting(native, _Wasapi());
    final service = PlayService.forTesting(player: player, media: media);
    final seconds = <int>[];
    final playback = service.playbackService;
    final sub = playback.elapsedSeconds.listen(seconds.add);
    try {
      player.setSource('progress.flac');
      player.start();
      for (final pos in [0, 5, 38, 99, 100, 158, 200, 95]) {
        native.positionBytes = pos;
        await tester.pump(const Duration(milliseconds: 33));
      }
      expect(seconds, [0, 1, 2, 0]);
    } finally {
      player.stopProgressUpdates();
      unawaited(sub.cancel());
      await tester.pump();
      media.closed.complete();
      await tester.runAsync(() async {
        await service.close().timeout(const Duration(seconds: 3));
        await media.events.close();
      });
    }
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

  testWidgets('FM worker, end of batch, previous and normal playback handoff',
      (tester) async {
    final dynamicTheme = AppSettings.instance.dynamicTheme;
    AppSettings.instance.dynamicTheme = false;
    final native = _Bass()..bytesPerSecond = 352800;
    final media = _Media();
    final service = PlayService.forTesting(
        player: BassPlayer.forTesting(native, _Wasapi()), media: media);
    final player = service.playbackService;
    final songs = [
      for (var i = 0; i < 3; i++)
        Audio('FM $i', 'Artist $i', 'Album', 1, 180, 320, 44100,
            'D:/fm-$i.flac', 0, 0, null)
    ];
    for (final song in songs) {
      setLyricSourceForPath(song.path, LyricSource(LyricSourceType.local));
    }
    try {
      final result = await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('private_fm_');
        try {
          final file = File('${dir.path}/index.json');
          await file.writeAsString(jsonEncode({
            'folders': [
              {
                'path': 'D:/',
                'modified': 0,
                'latest': 0,
                'audios': songs.map((s) => s.toMap()).toList()
              }
            ]
          }));
          await AudioLibrary.initFromIndex(indexFile: file);
          return await player.recommendFm();
        } finally {
          await dir.delete(recursive: true);
        }
      });
      expect(result, hasLength(3));
      final picks = result!;
      expect(picks.first.audio,
          same(AudioLibrary.instance.audioForPath(picks.first.audio.path)));
      player.shuffle.value = true;
      player.playMode.value = PlayMode.singleLoop;
      player.playFm(picks, index: 2);
      await tester.pump();
      expect(player.nowPlaying, picks.last.audio);
      expect(player.shuffle.value, isFalse);
      expect(player.playMode.value, PlayMode.forward);
      native
        ..positionBytes = 203500432
        ..total = 203526608
        ..active = bass.BASS_ACTIVE_STOPPED;
      await tester.pump(const Duration(milliseconds: 33));
      await tester.pump(const Duration(milliseconds: 300));
      for (var i = 0; i < 100 && player.playlistIndex == 2; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 20)));
        await tester.pump();
      }
      expect(player.playlistIndex, 3);
      expect(player.fmSamples.single.signal, FmSignal.complete);
      expect(player.nowPlaying, isNot(picks.last.audio));
      player.lastAudio();
      await tester.pump();
      expect(player.nowPlaying, picks.last.audio);
      player.play(0, songs);
      await tester.pump();
      expect(player.fmQueue, isEmpty);
      expect(player.playMode.value, PlayMode.singleLoop);
      expect(player.shuffle.value, isTrue);
      expect(player.nowPlaying, songs.first);
      player.playFm(picks);
      await tester.pump();
      expect(player.fmSamples, hasLength(1));
      native.positionBytes = 352800;
      native.failOpen = true;
      player.nextAudio();
      await tester.pump();
      expect(player.nowPlaying, picks.first.audio);
      expect(player.fmSamples, hasLength(1));
      native.failOpen = false;
      native.active = bass.BASS_ACTIVE_PAUSED;
      player.nextAudio();
      await tester.pump();
      expect(player.nowPlaying, picks[1].audio);
      expect(player.fmSamples, hasLength(1));
      player.lastAudio();
      await tester.pump();
      player.nextAudio();
      await tester.pump();
      expect(player.fmSamples.last.signal, FmSignal.skip);
      expect(player.fmSamples, hasLength(2));
      player.playAgain();
      await tester.pump();
      expect(player.fmSamples.last.signal, FmSignal.replay);
      expect(player.fmSamples, hasLength(3));
      final liked = Playlist(likedPlaylistName, {}, isSystem: true);
      PLAYLISTS.add(liked);
      try {
        addAudioToPlaylist(liked, player.nowPlaying!);
        expect(player.fmChoice, FmSignal.favorite);
        removeAudioFromPlaylist(liked, player.nowPlaying!.path);
        expect(player.fmChoice, isNull);
      } finally {
        PLAYLISTS.remove(liked);
      }
      player.rateFm(true);
      player.rateFm(false);
      expect(player.fmSamples.last.signal, FmSignal.less);
      expect(player.fmSamples, hasLength(4));
      player.rateFm(false);
      expect(player.fmSamples, hasLength(3));
      player.playIndexOfPlaylist(0);
      await tester.pump();
      player.removeQueueItem(1);
      expect(player.fmQueue, isEmpty);
      expect(player.fmSamples, hasLength(3));
      expect(player.playlist.value, hasLength(2));
      player.playFm(picks);
      await tester.pump();
      await player.prepareForShutdown();
      expect(player.fmSamples, hasLength(3));
    } finally {
      media.closed.complete();
      await tester.runAsync(() async {
        await service.close().timeout(const Duration(seconds: 3));
        await media.events.close();
      });
      AppSettings.instance.dynamicTheme = dynamicTheme;
      for (final song in songs) {
        LYRIC_SOURCES.remove(song.path);
      }
    }
  });

  // Observed STOPPED positions and lengths from kalin.23, in PCM bytes.
  const tails = [
    (203500432, 203526608),
    (203501880, 203526608),
    (191212008, 191250016),
    (216567880, 216588176),
    (93171048, 93186240),
    (73761912, 73768128),
  ];
  for (final (mode, from, to) in [
    (PlayMode.forward, 0, 1),
    (PlayMode.forward, 2, null),
    (PlayMode.loop, 2, 0),
    (PlayMode.singleLoop, 1, 1),
  ]) {
    testWidgets('short end follows $mode at index $from exactly once',
        (tester) async {
      final oldDynamic = AppSettings.instance.dynamicTheme;
      AppSettings.instance.dynamicTheme = false;
      final native = _Bass()..bytesPerSecond = 352800;
      final media = _Media();
      final service = PlayService.forTesting(
          player: BassPlayer.forTesting(native, _Wasapi()), media: media);
      final playback = service.playbackService;
      final songs = [
        for (var i = 0; i < 3; i++)
          Audio('Track $i', 'Artist', 'Album', 1, 180, 320, 44100,
              'D:/tail-$i.m4a', 0, 0, null)
      ];
      for (final song in songs) {
        setLyricSourceForPath(song.path, LyricSource(LyricSourceType.local));
      }
      try {
        playback.playMode.value = mode;
        for (final (bytes, total) in tails) {
          playback.play(from, songs);
          await tester.pump();
          expect(playback.nowPlaying, songs[from]);
          final before = native.nextHandle;
          native
            ..positionBytes = bytes
            ..total = total
            ..active = bass.BASS_ACTIVE_STOPPED;
          await tester.pump(const Duration(milliseconds: 33));
          expect(native.nextHandle, before);
          await tester.pump(const Duration(milliseconds: 300));
          expect(playback.nowPlaying, songs[to ?? from],
              reason: '$bytes/$total');
          expect(native.nextHandle, before + (to == null ? 0 : 1));
        }
        if (to == null) {
          // A rebuilt control sees the native STOPPED state, not the earlier
          // completed event. Pressing Play must reopen the ended source.
          final previous = native.nextHandle;
          playback.start();
          await tester.pump();
          expect(native.nextHandle, previous + 1);
          expect(playback.nowPlaying, songs[from]);
          playback.nextAudio();
          await tester.pump();
          expect(playback.nowPlaying, songs.first);
        }
      } finally {
        media.closed.complete();
        await tester.runAsync(() async {
          await service.close().timeout(const Duration(seconds: 3));
          await media.events.close();
        });
        AppSettings.instance.dynamicTheme = oldDynamic;
        for (final song in songs) {
          LYRIC_SOURCES.remove(song.path);
        }
      }
    });
  }

  for (final action in [
    'delayed end',
    'device failure',
    'pause',
    'seek back',
    'replace',
    'shutdown',
    'resume',
    'error',
    'invalid',
    'short clip',
    'too far'
  ]) {
    testWidgets('pending end: $action', (tester) async {
      final native = _Bass()..total = 10000;
      final player = BassPlayer.forTesting(native, _Wasapi());
      addTearDown(player.free);
      final events = <PlayerState>[];
      player.playerStateStream.listen(events.add);
      player.setSource('song.m4a');
      player.start();
      player.seek(99.9);
      if (action == 'error') native.error = bass.BASS_ERROR_HANDLE;
      if (action == 'invalid') native.positionBytes = -1;
      if (action == 'short clip') {
        native
          ..total = 20
          ..positionBytes = 10;
      }
      if (action == 'too far') native.positionBytes = 9960;
      native.active = bass.BASS_ACTIVE_STOPPED;
      await tester.pump(const Duration(milliseconds: 33));
      expect(events, isNot(contains(PlayerState.completed)));
      switch (action) {
        case 'delayed end':
        case 'device failure':
          native.emit(
              action == 'delayed end'
                  ? bass.BASS_SYNC_END
                  : bass.BASS_SYNC_DEV_FAIL,
              0);
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)));
          await tester.pump(const Duration(milliseconds: 33));
          if (action == 'delayed end') {
            expect(events, contains(PlayerState.completed));
          }
        case 'pause':
          player.pause();
        case 'seek back':
          player.seek(2);
        case 'replace':
          player.setSource('next.flac');
        case 'shutdown':
          player.stopProgressUpdates();
        case 'resume':
          native.active = bass.BASS_ACTIVE_PLAYING;
      }
      await tester.pump(const Duration(milliseconds: 400));
      player.stopProgressUpdates();
      expect(events.where((e) => e == PlayerState.completed),
          hasLength(action == 'delayed end' ? 1 : 0));
      if (['device failure', 'error', 'invalid', 'short clip', 'too far']
          .contains(action)) {
        expect(events, contains(PlayerState.stopped));
      }
    });
  }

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

  test('idle media stream cancellation must not block native close', () async {
    final native = _Bass();
    final media = _IdleMedia();
    final service = PlayService.forTesting(
        player: BassPlayer.forTesting(native, _Wasapi()), media: media);
    var destroyed = false;
    final shutdown = ApplicationShutdown(
      savePlaylists: () async {},
      saveLyricSources: () async {},
      saveSettings: () async {},
      savePreferences: () async {},
      preparePlaybackShutdown: service.playbackService.prepareForShutdown,
      closePlayback: service.close,
      unregisterHotkeys: () async {},
      closeWindow: () async => destroyed = true,
    );
    final first = shutdown.exitNormally();
    final second = shutdown.exitNormally();
    await Future.wait([first, second]).timeout(const Duration(seconds: 1));
    expect(media.closeCount, 1);
    expect(media.cancelled, isTrue);
    expect(native.freeCount, 1);
    expect(destroyed, isTrue);
    await media.events.close();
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
  int total = 100, bytesPerSecond = 100;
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
  int BASS_ChannelGetLength(int handle, int mode) => total;
  @override
  double BASS_ChannelBytes2Seconds(int handle, int pos) => pos / bytesPerSecond;
  @override
  int BASS_ChannelSeconds2Bytes(int handle, double pos) =>
      (pos * bytesPerSecond).round();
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

// The idle Rust stream cannot complete cancellation until the native
// ButtonPressed handler releases its sink.
class _IdleMedia extends _Media {
  bool cancelled = false;
  late final _buttons = StreamController<SMTCControlEvent>(onCancel: () async {
    await closed.future;
    cancelled = true;
  });

  @override
  Stream<SMTCControlEvent> subscribeToControlEvents() => _buttons.stream;

  @override
  Future<void> close() async {
    closeCount++;
    closed.complete();
    await _buttons.close();
  }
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

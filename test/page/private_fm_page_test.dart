import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/fm_learning.dart';
import 'package:coriander_player/library/fm_sound.dart';
import 'package:coriander_player/play_service/fm_analyzer.dart';
import 'package:coriander_player/library/private_fm.dart';
import 'package:coriander_player/page/private_fm_page.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: _ThemeApi()));
  for (final size in [const Size(507, 459), const Size(1180, 700)]) {
    testWidgets('preview and exploration leave playback alone at $size',
        (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = size;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final pref = AppPreference.instance.playbackPref;
      final old = pref.fmExploration;
      addTearDown(() => pref.fmExploration = old);
      final playback = _Playback();
      await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: PrivateFmPage(playback: playback))));
      await tester.pumpAndSettle();
      expect(find.text('私人 FM'), findsOneWidget);
      expect(find.text('曾和最近听的歌一起播放'), findsOneWidget);
      expect(find.text('探索度 50%'), findsOneWidget);
      await tester.tap(find.text('换一批'));
      await tester.pumpAndSettle();
      expect(playback.excluded, hasLength(2));
      await tester.drag(find.byType(Slider), const Offset(80, 0));
      await tester.pumpAndSettle();
      expect(pref.fmExploration, greaterThan(50));
      expect(playback.requests, 3);
      expect(playback.fmQueue, isEmpty);
      await tester.tap(find.text('播放 FM'));
      await tester.pumpAndSettle();
      expect(playback.fmQueue, hasLength(2));
      expect(find.text('下一首'), findsOneWidget);
      final queue = playback.fmQueue;
      await tester.tap(find.byTooltip('多推荐类似'));
      await tester.pumpAndSettle();
      expect(find.text('已反馈 · 多推荐类似'), findsOneWidget);
      await tester.tap(find.byTooltip('减少推荐'));
      await tester.pumpAndSettle();
      expect(find.text('已反馈 · 减少推荐'), findsOneWidget);
      expect(playback.fmQueue, same(queue));
      await tester.tap(find.text('换一批'));
      await tester.pumpAndSettle();
      expect(playback.fmQueue, same(queue));
      await tester.tap(find.text('返回 FM 队列'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('停止自动推荐'));
      await tester.pumpAndSettle();
      expect(playback.fmQueue, isEmpty);
      expect(find.text('播放 FM'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('sound options fit the smallest window and do not start playback',
      (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(507, 459);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final prefs = AppPreference.instance.playbackPref;
    final old = prefs.fmSound;
    addTearDown(() => prefs.fmSound = old);
    final playback = _Playback();
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: PrivateFmPage(playback: playback))));
    await tester.pumpAndSettle();
    await tester.tap(find.text('听感'));
    await tester.pumpAndSettle();
    expect(find.text('下载模型并分析'), findsOneWidget);
    await tester.tap(find.text('音乐漫游'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用到 FM'));
    await tester.pumpAndSettle();
    expect(prefs.fmSound, FmSoundMode.roam);
    expect(playback.fmQueue, isEmpty);
    expect(playback.requests, 2);
    expect(tester.takeException(), isNull);
  });

  testWidgets('empty library can refresh after a scan', (tester) async {
    final playback = _Playback()..empty = true;
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: PrivateFmPage(playback: playback))));
    await tester.pumpAndSettle();
    expect(find.textContaining('曲库还是空的'), findsOneWidget);
    playback.empty = false;
    AudioLibrary.revision.value++;
    await tester.pumpAndSettle();
    await tester.tap(find.text('曾和最近听的歌一起播放'));
    await tester.pumpAndSettle();
    expect(playback.playlistIndex, 1);
    expect(playback.fmQueue, hasLength(2));
  });
}

class _Analyzer extends FmAnalyzer {
  _Analyzer() : super(directory: '', canAnalyze: () => false);
  @override
  Future<void> inspect(List<Audio> songs) async {}
}

class _Playback extends ChangeNotifier implements PlaybackService {
  @override
  final fmAnalyzer = _Analyzer();
  @override
  FmSignal? fmChoice;
  @override
  void rateFm(bool more) {
    fmChoice = more ? FmSignal.more : FmSignal.less;
    notifyListeners();
  }

  @override
  Audio? nowPlaying;
  bool empty = false;
  int requests = 0;
  List<String> excluded = [];
  @override
  int playlistIndex = 0;
  @override
  List<FmPick> fmQueue = const [];

  @override
  Future<List<FmPick>> recommendFm({List<String> previous = const []}) async {
    requests++;
    excluded = previous;
    return empty
        ? []
        : [
            FmPick(_Song(0), '来自「我喜欢」', const [1, 0, 0, 0, 0, 0, 0]),
            FmPick(_Song(1), '曾和最近听的歌一起播放', const [0, 0, 0, 0, 1, 0, 0]),
          ];
  }

  @override
  void playFm(List<FmPick> picks, {int index = 0}) {
    playlistIndex = index;
    fmQueue = picks;
    notifyListeners();
  }

  @override
  void stopFm() {
    fmQueue = const [];
    notifyListeners();
  }

  @override
  void nextAudio() {}
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _Song extends Audio {
  _Song(int index)
      : super('歌曲 $index', '歌手', '专辑', index, 150, 320, 44100,
            'D:/song$index.mp3', 0, 0, null);
  @override
  Future<ImageProvider?> get cover async => null;
  @override
  Future<ImageProvider?> get mediumCover async => null;
}

class _ThemeApi implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName ==
        #crateApiSystemThemeSystemThemeGetSystemTheme) {
      return const SystemTheme(fore: (255, 0, 0, 0), accent: (255, 0, 0, 0));
    }
    throw UnimplementedError(invocation.memberName.toString());
  }
}

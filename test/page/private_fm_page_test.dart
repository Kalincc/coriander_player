import 'dart:async';
import 'dart:ui' show PointerDeviceKind;

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/interaction_motion.dart';
import 'package:coriander_player/entry.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/fm_learning.dart';
import 'package:coriander_player/library/fm_sound.dart';
import 'package:coriander_player/play_service/fm_analyzer.dart';
import 'package:coriander_player/library/private_fm.dart';
import 'package:coriander_player/page/private_fm_page.dart';
import 'package:coriander_player/page/now_playing_page/component/cover_motion.dart';
import 'package:coriander_player/page/now_playing_page/component/vinyl.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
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
      expect(find.byTooltip('曾和最近听的歌一起播放'), findsNothing);
      expect(
          find.byWidgetPredicate(
              (w) => w is Semantics && w.properties.hint == '曾和最近听的歌一起播放'),
          findsOneWidget);
      expect(find.text('探索度 50%'), findsOneWidget);
      await tester.tap(find.text('换一批'));
      await tester.pumpAndSettle();
      expect(playback.excluded, hasLength(2));
      await tester.tap(find.text('探索度 50%'));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(Slider), const Offset(80, 0));
      await tester.pumpAndSettle();
      expect(playback.requests, 2);
      await tester.tap(find.text('应用'));
      await tester.pumpAndSettle();
      expect(pref.fmExploration, greaterThan(50));
      expect(playback.requests, 3);
      expect(playback.fmQueue, isEmpty);
      await tester.tap(find.text('播放 FM'));
      await tester.pumpAndSettle();
      expect(playback.fmQueue, hasLength(2));
      expect(find.byTooltip('下一首'), findsOneWidget);
      expect(find.text('沉浸播放'), findsOneWidget);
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

  testWidgets(
      'refresh staggers visible picks and quick switches keep only one live track',
      (tester) async {
    final pref = AppPreference.instance;
    final original = pref.fmListView;
    addTearDown(() => pref.fmListView = original);
    pref.fmListView = false;
    final playback = _Playback()..extra = 10;
    Widget app({bool reduce = false}) => MaterialApp(
        home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduce),
            child: Scaffold(body: PrivateFmPage(playback: playback))));
    double opacity(String title) => tester
        .widget<FadeTransition>(find
            .ancestor(
                of: find.text(title),
                matching: find.descendant(
                    of: find.byType(TrackReveal),
                    matching: find.byType(FadeTransition)))
            .first)
        .opacity
        .value;

    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(opacity('歌曲 0'), 1);
    await tester.tap(find.text('换一批'));
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 90));
    expect(opacity('歌曲 1'), lessThan(1));
    expect(opacity('歌曲 1'), greaterThan(opacity('歌曲 2')));
    expect(playback.fmQueue, isEmpty);
    await tester.tap(find.text('播放 FM'));
    await tester.pumpAndSettle();
    final queue = playback.fmQueue;
    await tester.tap(find.byTooltip('多推荐类似'));
    await tester.pump();
    expect(opacity('歌曲 0'), 1);
    expect(find.text('已反馈 · 多推荐类似'), findsOneWidget);
    for (final index in [1, 2, 3]) {
      await tester.tap(find.byTooltip('下一首'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));
      expect(playback.playlistIndex, index);
      expect(find.text('歌曲 ${index - 1}'), findsNothing);
      expect(opacity('歌曲 $index'), lessThan(1));
    }
    await tester.pumpWidget(app(reduce: true));
    expect(opacity('歌曲 3'), 1);
    await tester.tap(find.text('换一批'));
    await tester.pumpAndSettle();
    expect(playback.fmQueue, same(queue));
    expect(playback.requests, 3);
    expect(opacity('歌曲 0'), 1);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('FM controls remain usable while pressing and opening a menu',
      (tester) async {
    final playback = _Playback();
    final pref = AppPreference.instance.nowPlayingPagePref;
    final initialMode = pref.coverMotion.value;
    addTearDown(() => pref.coverMotion.value = initialMode);
    pref.coverMotion.value = CoverMotion.still;
    final theme = Entry(welcome: false).fromSchemeAndFontFamily(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.green));
    await tester.pumpWidget(MaterialApp(
        theme: theme, home: Scaffold(body: PrivateFmPage(playback: playback))));
    await tester.pumpAndSettle();
    final play = find.text('播放 FM');
    final touch = await tester.startGesture(tester.getCenter(play));
    await tester.pump(const Duration(milliseconds: 120));
    expect(
        tester
            .widget<AnimatedScale>(
                find.ancestor(of: play, matching: find.byType(AnimatedScale)))
            .scale,
        lessThan(1));
    expect(playback.fmQueue, isEmpty);
    await touch.up();
    await tester.pumpAndSettle();
    final queue = playback.fmQueue;
    expect(queue, isNotEmpty);
    await tester.tap(find.byIcon(Icons.album_outlined));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    final breathe = find.text('轻柔呼吸');
    final entrance =
        find.ancestor(of: breathe, matching: find.byType(MenuEntrance));
    expect(entrance, findsOneWidget);
    expect(
        tester
            .widget<Opacity>(find
                .descendant(of: entrance, matching: find.byType(Opacity))
                .first)
            .opacity,
        lessThan(1));
    await tester.tap(breathe);
    await tester.pumpAndSettle();
    expect(pref.coverMotion.value, CoverMotion.breathe);
    expect(playback.fmQueue, same(queue));
    expect(find.byType(MenuEntrance), findsNothing);
    expect(playback.requests, 1);
  });

  testWidgets('shelf pages, list and feedback preserve FM indices and queue',
      (tester) async {
    final pref = AppPreference.instance;
    final original = pref.fmListView;
    addTearDown(() => pref.fmListView = original);
    pref.fmListView = false;
    final playback = _Playback()..extra = 18;
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: PrivateFmPage(playback: playback))));
    await tester.pumpAndSettle();
    expect(find.text('歌曲 19'), findsNothing);
    await tester.tap(find.byTooltip('下一页'));
    await tester.pumpAndSettle();
    expect(playback.requests, 1);
    expect(playback.fmQueue, isEmpty);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(
        location: tester.getTopLeft(find.text('歌曲 6')) + const Offset(25, -40));
    addTearDown(mouse.removePointer);
    await tester.pumpAndSettle();
    expect(playback.fmQueue, isEmpty);
    await tester.tap(find.byTooltip('播放 · 歌曲 6'));
    await mouse.moveTo(Offset.zero);
    await tester.pumpAndSettle();
    expect(playback.playlistIndex, 6);
    final queue = playback.fmQueue;
    await tester.tap(find.byTooltip('列表视图'));
    await tester.pumpAndSettle();
    expect(pref.fmListView, isTrue);
    expect(find.text('歌曲 7  ·  歌手'), findsOneWidget);
    await tester.tap(find.text('歌曲 8  ·  歌手'));
    await tester.pumpAndSettle();
    expect(playback.playlistIndex, 8);
    await tester.tap(find.byTooltip('下一首'));
    await tester.pumpAndSettle();
    expect(playback.playlistIndex, 9);
    await tester.tap(find.byTooltip('封面视图'));
    await tester.pumpAndSettle();
    expect(find.text('歌曲 10'), findsOneWidget);
    expect(playback.fmQueue, same(queue));
    expect(playback.requests, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
      'only active FM animates, and only a visible needle uses position',
      (tester) async {
    final pref = AppPreference.instance.nowPlayingPagePref;
    final mode = pref.coverMotion.value;
    final needle = pref.showNeedle.value;
    final playback = _Playback();
    addTearDown(() {
      pref.coverMotion.value = mode;
      pref.showNeedle.value = needle;
      playback.states.close();
      playback.positions.close();
    });
    pref.coverMotion.value = CoverMotion.breathe;
    pref.showNeedle.value = true;
    Widget home(bool visible) => MaterialApp(
        home: TickerMode(
            enabled: visible,
            child: Scaffold(body: PrivateFmPage(playback: playback))));
    await tester.pumpWidget(home(true));
    await tester.pumpAndSettle();
    expect(find.byType(RecordInsert), findsOneWidget);
    expect(playback.states.hasListener, isFalse);
    await tester.tap(find.text('播放 FM'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('封面动效（轻柔呼吸）'), findsOneWidget);
    final cover = find.byType(PlaybackCoverMotion);
    final clip = find.descendant(of: cover, matching: find.byType(ClipOval));
    final side = tester.getRect(clip).width;
    playback.states.add(PlayerState.playing);
    await tester.pump(); // Deliver the playback event.
    await tester.pump(); // Start the animation on its first frame.
    await tester.pump(const Duration(seconds: 3));
    expect(tester.getRect(clip).width, closeTo(side * .8, .01));
    playback.states.add(PlayerState.paused);
    await tester.pumpAndSettle();
    final paused = tester.getRect(clip);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.getRect(clip), paused);
    for (final option in [CoverMotion.record, CoverMotion.zoom]) {
      pref.coverMotion.value = option;
      await tester.pumpAndSettle();
      expect(tester.widget<PlaybackCoverMotion>(cover).mode, option);
      expect(playback.positions.hasListener, isFalse);
    }
    pref.coverMotion.value = CoverMotion.vinyl;
    await tester.pumpAndSettle();
    expect(find.byType(Vinyl), findsOneWidget);
    expect(playback.positions.hasListener, isTrue);
    await tester.pumpWidget(home(false));
    await tester.pumpAndSettle();
    expect(playback.positions.hasListener, isFalse);
    await tester.pumpWidget(home(true));
    await tester.pumpAndSettle();
    expect(playback.positions.hasListener, isTrue);
    pref.showNeedle.value = false;
    await tester.pumpAndSettle();
    expect(playback.positions.hasListener, isFalse);
    pref.coverMotion.value = CoverMotion.still;
    await tester.pumpAndSettle();
    expect(find.byType(RecordInsert), findsOneWidget);
    expect(playback.states.hasListener, isFalse);
    expect(playback.requests, 1);
  });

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
    await tester.tap(find.text('歌曲 1'));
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
  final states = StreamController<PlayerState>.broadcast();
  final positions = StreamController<double>.broadcast();
  @override
  PlayerState get playerState => PlayerState.paused;
  @override
  Stream<PlayerState> get playerStateStream => states.stream;
  @override
  Stream<double> get positionStream => positions.stream;
  @override
  double get length => 150;
  @override
  double get position => 15;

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
  int extra = 0;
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
            for (var i = 0; i < extra; i++)
              FmPick(_Song(i + 2), '推荐理由 $i', const [0, 0, 0, 0, 1, 0, 0]),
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
  void nextAudio() => playIndexOfPlaylist(playlistIndex + 1);
  @override
  void playIndexOfPlaylist(int index) {
    playlistIndex = index;
    notifyListeners();
  }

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
  @override
  Future<ImageProvider?> get largeCover async => null;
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

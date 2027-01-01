import 'dart:async';

import 'package:coriander_player/app_paths.dart' as paths;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/home_playback_bar.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: _ThemeApi()));
  testWidgets('bar gaps open details while controls handle their own clicks',
      (tester) async {
    // Keep the singleton's completed future in this test's fake async zone.
    PlayService.instance.desktopLyricService.desktopLyric = Future.value(null);
    final player = _Playback()..load(1);
    addTearDown(player.dispose);
    final router = GoRouter(routes: [
      GoRoute(
          path: '/',
          builder: (_, __) =>
              Scaffold(bottomNavigationBar: HomePlaybackBar(playback: player))),
      GoRoute(
          path: paths.NOW_PLAYING_PAGE,
          builder: (_, __) => const Scaffold(body: Text('detail route'))),
    ]);
    addTearDown(router.dispose);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    for (final width in [1300.0, 800.0, 507.0 * .9]) {
      tester.view.physicalSize = Size(width, 680);
      await tester.pumpWidget(MaterialApp.router(routerConfig: router));
      await tester.pumpAndSettle();
      final bounds = tester.getRect(find.byType(HomePlaybackBar));
      await tester.tapAt(bounds.topRight + const Offset(-2, 2));
      await tester.pumpAndSettle();
      expect(find.text('detail route'), findsNothing);
      for (final point in [
        bounds.centerLeft + const Offset(4, 0),
        bounds.topRight + const Offset(-28, 4),
        if (width > 1000) bounds.center + const Offset(300, 0),
        tester.getCenter(find.text('歌曲 1')),
      ]) {
        await tester.tapAt(point);
        await tester.pumpAndSettle();
        expect(find.text('detail route'), findsOneWidget);
        router.pop();
        await tester.pumpAndSettle();
      }
      await tester.tap(find.byType(Slider).first);
      await tester.pumpAndSettle();
      expect(find.text('detail route'), findsNothing);
      expect(player.seeks.last, closeTo(75, 1));
    }
    await tester.pumpWidget(const SizedBox.shrink());
  });
  testWidgets('transport, queue, volume and seek operate on current playback',
      (tester) async {
    PlayService.instance.desktopLyricService.desktopLyric = Future.value(null);
    final player = _Playback();
    final pref = AppPreference.instance.playbackPref;
    final volume = pref.volumeDsp;
    pref.volumeDsp = .67;
    addTearDown(() {
      pref.volumeDsp = volume;
      player.dispose();
    });
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1200, 680);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    Widget app(bool visible) => MaterialApp(
        home: Scaffold(
            bottomNavigationBar: TickerMode(
                enabled: visible, child: HomePlaybackBar(playback: player))));
    await tester.pumpWidget(app(true));
    await tester.pumpAndSettle();
    expect(player.progress.hasListener, isFalse);
    player.load(1);
    await tester.pumpAndSettle();
    expect(find.text('歌曲 1'), findsOneWidget);
    expect(player.progress.hasListener, isTrue);
    player.progress.add(74.5);
    await tester.pumpAndSettle();
    expect(find.text('01:14'), findsOneWidget);
    final slider = find.byType(Slider).first;
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: tester.getCenter(slider));
    addTearDown(mouse.removePointer);
    await tester.pumpAndSettle();
    final preview = find.byKey(const ValueKey('seek-preview'));
    expect(tester.widget<Text>(preview).data, '01:15');
    final beforeHover = tester.widget<Slider>(slider);
    expect(player.seeks, isEmpty);
    await mouse.moveTo(tester.getTopRight(slider) + const Offset(-2, 10));
    await tester.pump();
    expect(tester.widget<Text>(preview).data, '02:30');
    expect(tester.widget<Slider>(slider), same(beforeHover));
    await mouse.moveTo(const Offset(100, 100));
    await tester.pumpAndSettle();
    expect(preview, findsNothing);
    expect(player.seeks, isEmpty);
    final gesture = await tester.startGesture(tester.getCenter(slider));
    await gesture.moveBy(const Offset(65, 0));
    await tester.pump();
    expect(preview, findsOneWidget);
    expect(player.seeks, isEmpty);
    await gesture.up();
    await tester.pumpAndSettle();
    expect(player.seeks.single, greaterThan(75));
    expect(preview, findsNothing);
    await tester.tap(find.byTooltip('暂停'));
    await tester.pumpAndSettle();
    expect(player.playerState, PlayerState.paused);
    await tester.tap(find.byTooltip('播放'));
    await tester.pumpAndSettle();
    expect(player.playerState, PlayerState.playing);
    await tester.tap(find.byTooltip('下一曲'));
    await tester.pumpAndSettle();
    expect(find.text('歌曲 2'), findsOneWidget);
    await tester.tap(find.byTooltip('上一曲'));
    await tester.pumpAndSettle();
    expect(find.text('歌曲 1'), findsOneWidget);
    await tester.tap(find.byTooltip('静音'));
    await tester.pumpAndSettle();
    expect(pref.volumeDsp, 0);
    await tester.tap(find.byTooltip('取消静音'));
    await tester.pumpAndSettle();
    expect(pref.volumeDsp, .67);
    Future<void> wheel(Finder target, double dy) async {
      await tester.sendEventToBinding(PointerScrollEvent(
          position: tester.getCenter(target), scrollDelta: Offset(0, dy)));
      await tester.pumpAndSettle();
    }

    await wheel(find.byTooltip('静音'), -120);
    expect(pref.volumeDsp, closeTo(.69, .0001));
    await wheel(find.byType(Slider).last, 120);
    expect(pref.volumeDsp, closeTo(.67, .0001));
    await wheel(slider, -120);
    expect(pref.volumeDsp, closeTo(.67, .0001));
    await tester.tap(find.byTooltip('随机；现在：禁用'));
    await tester.tap(find.byTooltip('播放模式；现在：顺序播放'));
    await tester.pumpAndSettle();
    expect(player.shuffle.value, isTrue);
    expect(player.playMode.value, PlayMode.loop);
    await tester.tap(find.byTooltip('播放队列'));
    await tester.pumpAndSettle();
    expect(find.text('播放队列 · 1 首'), findsOneWidget);
    await tester.tapAt(const Offset(2, 2));
    await tester.pumpAndSettle();
    await tester.pumpWidget(app(false));
    await tester.pumpAndSettle();
    expect(player.progress.hasListener, isFalse);
    await tester.pumpWidget(app(true));
    await tester.pumpAndSettle();
    expect(player.progress.hasListener, isTrue);
    for (final w in [980.0, 780.0, 507.0]) {
      tester.view.physicalSize = Size(w, 507);
      await tester.pumpAndSettle();
      if (w == 780) {
        await wheel(find.byTooltip('音量'), -120);
        expect(pref.volumeDsp, closeTo(.69, .0001));
      }
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.byTooltip('更多播放控制'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('静音'), findsOneWidget);
    await wheel(find.byTooltip('静音'), 120);
    expect(pref.volumeDsp, closeTo(.67, .0001));
    expect(find.byTooltip('播放详情'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(player.progress.hasListener, isFalse);
  });
}

class _Playback extends ChangeNotifier implements PlaybackService {
  final progress = StreamController<double>.broadcast();
  final states = StreamController<PlayerState>.broadcast();
  final seeks = <double>[];
  @override
  final playlist = ValueNotifier<List<Audio>>([]);
  @override
  final shuffle = ValueNotifier(false);
  @override
  final playMode = ValueNotifier(PlayMode.forward);
  @override
  Audio? nowPlaying;
  @override
  PlayerState playerState = PlayerState.unknown;
  @override
  Stream<PlayerState> get playerStateStream => states.stream;
  @override
  Stream<double> get positionStream => progress.stream;
  @override
  double get length => 150;
  @override
  double get position => 0;
  @override
  int get playlistIndex => 0;
  @override
  bool get canUndoQueueEdit => false;
  @override
  Object queueItemKey(int index) => index;
  void load(int index) {
    final song = _Song(index);
    nowPlaying = song;
    playlist.value = [song];
    start();
    notifyListeners();
  }

  @override
  void pause() => states.add(playerState = PlayerState.paused);
  @override
  void start() => states.add(playerState = PlayerState.playing);
  @override
  void nextAudio() => load(2);
  @override
  void lastAudio() => load(1);
  @override
  void seek(double position) => seeks.add(position);
  @override
  void useShuffle(bool value) => shuffle.value = value;
  @override
  void setPlayMode(PlayMode mode) => playMode.value = mode;
  @override
  void setVolumeDsp(double value) =>
      AppPreference.instance.playbackPref.volumeDsp = value;
  @override
  void dispose() {
    playlist.dispose();
    shuffle.dispose();
    playMode.dispose();
    progress.close();
    states.close();
    super.dispose();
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

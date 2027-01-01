import 'dart:ui' show PointerDeviceKind;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/audio_tile.dart';
import 'package:coriander_player/component/artist_tile.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/page/audios_page.dart';
import 'package:coriander_player/page/settings_page/page.dart';
import 'package:coriander_player/page/now_playing_page/component/immersive_stage.dart';
import 'package:coriander_player/page/now_playing_page/component/stage_layout.dart';
import 'package:coriander_player/page/uni_page.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: _TestRustLibApi()));

  void resize(WidgetTester tester, Size size, [double scale = 1]) {
    tester.view.physicalSize = size * scale;
    tester.view.devicePixelRatio = scale;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
  }

  testWidgets(
      'changing the current song only updates matching library rows; multi-select stays available',
      (tester) async {
    resize(tester, const Size(1100, 700));
    final songs = AudioLibrary.instance.audioCollection;
    final original = [...songs];
    final old = AppPreference.instance.audiosPagePref;
    addTearDown(() {
      songs
        ..clear()
        ..addAll(original);
      AppPreference.instance.audiosPagePref = old;
    });
    songs
      ..clear()
      ..addAll(List.generate(200, _Song.new));
    AppPreference.instance.audiosPagePref =
        PagePreference(0, SortOrder.ascending, ContentView.list);
    final player = _Player()..setSong(songs.first);
    await tester.pumpWidget(MaterialApp(
        home: ChangeNotifierProvider<PlaybackService>.value(
            value: player, child: const AudiosPage())));
    await tester.pumpAndSettle();
    expect(find.text('时长'), findsOneWidget);
    expect(find.byTooltip('Song 005'), findsNothing);
    expect(find.byTooltip('时长'), findsNothing);
    expect(find.byType(AudioTile).evaluate().length, lessThan(30));
    final marker = find.byIcon(Symbols.graphic_eq);
    final originalY = tester.getCenter(marker).dy;
    final untouched = tester.widget<Text>(find.text('Song 005'));
    player.setSong(songs[1]);
    await tester.pumpAndSettle();
    expect(tester.getCenter(marker).dy, originalY + 64);
    expect(tester.widget<Text>(find.text('Song 005')), same(untouched));
    await tester.tap(find.byTooltip('歌曲操作').first);
    await tester.pumpAndSettle();
    await tester.tap(find.text('多选'));
    await tester.pumpAndSettle();
    expect(find.text('已选 1 首'), findsOneWidget);
    await tester.tap(find.text('Song 001'));
    await tester.pump();
    expect(find.text('已选 2 首'), findsOneWidget);
    await tester.tap(find.byTooltip('退出多选视图'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('歌曲操作'), findsWidgets);
    await tester.pumpWidget(const SizedBox.shrink());
    expect(player.hasListenersForTest, isFalse);
    player.dispose();
  });

  for (final scale in [1.0, 1.5, 2.0]) {
    testWidgets('grid location uses logical viewport width at $scale',
        (tester) async {
      resize(tester, const Size(1010, 590), scale);
      final items = List.generate(300, (i) => i);
      await tester.pumpWidget(MaterialApp(
          home: UniPage<int>(
        pref: PagePreference(0, SortOrder.ascending, ContentView.table),
        title: 'Grid',
        contentList: items,
        contentBuilder: (_, item, i, __) => Text('Row $item'),
        enableShufflePlay: false,
        enableSortMethod: false,
        enableSortOrder: false,
        enableContentViewSwitch: false,
        locateTo: 154,
      )));
      await tester.pumpAndSettle();
      expect(tester.getTopLeft(find.text('Row 154')).dy,
          closeTo(tester.getTopLeft(find.byType(GridView)).dy, 1));
    });
  }

  testWidgets('settings jump reaches both ends on a narrow window',
      (tester) async {
    resize(tester, const Size(507, 459));
    await tester.pumpWidget(const MaterialApp(home: SettingsPage()));
    for (final title in ['更新', '播放']) {
      await tester.tap(find.byTooltip('跳转到设置分组'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(PopupMenuItem<int>, title));
      await tester.pumpAndSettle();
      expect(find.text(title).hitTestable(), findsOneWidget);
    }
  });

  testWidgets('artist portraits and rows do not echo the artist name',
      (tester) async {
    final artist = Artist(name: '孙燕姿');
    for (final portrait in [true, false]) {
      await tester.pumpWidget(MaterialApp(
          home:
              Scaffold(body: ArtistTile(artist: artist, portrait: portrait))));
      expect(find.text('孙燕姿'), findsOneWidget);
      expect(find.byTooltip('孙燕姿'), findsNothing);
    }
  });

  testWidgets('windowed transport fades independently and wakes at the bottom',
      (tester) async {
    resize(tester, const Size(1200, 680));
    Widget page({bool enabled = true, bool fullscreen = false}) => MaterialApp(
        home: Scaffold(
            body: ImmersiveStage(
                enabled: enabled,
                fullscreen: fullscreen,
                clock: true,
                child: Column(children: [
                  const StageHeading(
                      track: 'id', title: '我要的幸福', subtitle: '孙燕姿'),
                  const Spacer(),
                  StageControls(
                      compact: false,
                      leading: const [],
                      trailing: const [],
                      transport: const Text('transport'),
                      timeline: Slider(value: .5, onChanged: (_) {})),
                ]))));
    await tester.pumpWidget(page());
    final slider = find.byType(Slider);
    final title = find.text('我要的幸福');
    expect(find.byTooltip('孙燕姿'), findsNothing);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(200, 200));
    addTearDown(mouse.removePointer);
    await tester.pump(const Duration(milliseconds: 2999));
    expect(slider.hitTestable(), findsOneWidget);
    await tester.pump(const Duration(milliseconds: 1));
    await tester.pumpAndSettle();
    expect(slider.hitTestable(), findsNothing);
    expect(title.hitTestable(), findsOneWidget);
    expect(find.textContaining(RegExp(r'\d\d:\d\d')), findsNothing);
    await mouse.moveTo(const Offset(300, 200));
    await tester.pumpAndSettle();
    expect(slider.hitTestable(), findsNothing);
    await mouse.moveTo(const Offset(600, 679));
    await tester.pumpAndSettle();
    expect(slider.hitTestable(), findsOneWidget);
    await mouse.down(tester.getCenter(slider));
    await tester.pump(const Duration(seconds: 4));
    expect(slider.hitTestable(), findsOneWidget);
    await mouse.up();
    await tester.pump(const Duration(seconds: 3));
    expect(slider.hitTestable(), findsNothing);
    await tester.pumpWidget(page(fullscreen: true));
    expect(slider.hitTestable(), findsOneWidget);
    await tester.pump(const Duration(seconds: 4));
    expect(title.hitTestable(), findsNothing);
    await tester.pumpWidget(page(enabled: false));
    await tester.pump(const Duration(seconds: 4));
    expect(slider.hitTestable(), findsOneWidget);
  });

  for (final width in [507.0, 929.0, 1440.0]) {
    testWidgets(
        'stage controls at $width expose one seek target and hide together',
        (tester) async {
      resize(tester, Size(width, 507));
      final compact = width <= 928;
      final button =
          IconButton(onPressed: () {}, icon: const Icon(Icons.play_arrow));
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: ImmersiveStage(
        fullscreen: true,
        enabled: true,
        clock: false,
        child: Padding(
            padding: EdgeInsets.symmetric(horizontal: compact ? 16 : 32),
            child: Column(children: [
              StageHeading(
                  track: 'id',
                  title: 'Very long text ' * 12,
                  subtitle: 'Artist'),
              const Spacer(),
              StageControls(
                  compact: compact,
                  leading: List.filled(4, button),
                  trailing: List.filled(compact ? 3 : 4, button),
                  transport: SizedBox(width: 192, height: 58, child: button),
                  timeline: StageTimeline(
                      elapsed: const Text('01:00'),
                      length: 180,
                      slider: Slider(value: .3, onChanged: (_) {}))),
            ])),
      ))));
      final slider = find.byType(Slider);
      expect(slider, findsOneWidget);
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: tester.getCenter(slider));
      addTearDown(mouse.removePointer);
      await tester.pump();
      expect(find.text('01:30'), findsOneWidget);
      await tester.pump(const Duration(seconds: 4));
      await tester.pumpAndSettle();
      expect(slider.hitTestable(), findsNothing);
      await mouse.moveTo(const Offset(10, 10));
      await tester.pumpAndSettle();
      expect(slider.hitTestable(), findsOneWidget);
    });
  }
}

class _Player extends ChangeNotifier implements PlaybackService {
  @override
  Audio? nowPlaying;
  bool get hasListenersForTest => hasListeners;
  void setSong(Audio value) {
    nowPlaying = value;
    notifyListeners();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError(invocation.memberName.toString());
}

class _Song extends Audio {
  _Song(int i)
      : super('Song ${i.toString().padLeft(3, '0')}', 'Artist', 'Album', 1, 200,
            320, 44100, '$i.flac', 0, 0, null);
  @override
  Future<ImageProvider?> get cover async => null;
}

class _TestRustLibApi implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName ==
        #crateApiSystemThemeSystemThemeGetSystemTheme) {
      return const SystemTheme(
        fore: (255, 0, 0, 0),
        accent: (255, 0, 0, 0),
      );
    }
    throw UnimplementedError(invocation.memberName.toString());
  }
}

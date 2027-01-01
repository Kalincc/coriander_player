import 'dart:async';
import 'dart:typed_data';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/page/now_playing_page/component/cover_motion.dart';
import 'package:coriander_player/page/now_playing_page/component/lyric_view_controls.dart';
import 'package:coriander_player/page/now_playing_page/page.dart';
import 'package:coriander_player/page/now_playing_page/component/now_playing_spectrum.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('spectrum settings survive restart and reject invalid ranges', () {
    final pref = NowPlayingPagePreference.fromMap({
      'nowPlayingViewMode': 'withLyric',
      'lyricTextAlign': 'left',
      'spectrumStyle': 'frame',
      'spectrumSettings': {
        'stars': true,
        'density': 72,
        'palette': 'custom',
        'color': 0xff345678,
        'fps': 15,
        'gain': 170,
        'opacity': 75
      }
    });
    final restored = NowPlayingPagePreference.fromMap(pref.toMap());
    expect(restored.visual.value.toMap(), pref.visual.value.toMap());
    expect(restored.spectrum.value.style, SpectrumStyle.frame);
    expect(restored.visual.value.stars, isTrue);
    expect(restored.visual.value.color, 0xff345678);
    expect(
        SpectrumSettings.fromMap(
            {'density': 65, 'gain': 900, 'palette': 'oops'}).toMap(),
        const SpectrumSettings().toMap());
    pref.dispose();
    restored.dispose();
  });
  testWidgets('frame and sides grow outside cover and keep a single FFT read',
      (tester) async {
    final fixture = _SpectrumFixture();
    addTearDown(fixture.dispose);
    fixture.visual.value =
        const SpectrumSettings(density: 72, palette: SpectrumPalette.duo);
    fixture.options.value = (style: SpectrumStyle.frame, particles: false);
    await tester.pumpWidget(MaterialApp(home: fixture.page()));
    await tester.pump();
    fixture.positions.add(.1);
    await tester.pump();
    for (final style in [SpectrumStyle.frame, SpectrumStyle.sides]) {
      fixture.options.value = (style: style, particles: false);
      await tester.pump();
      final lines =
          _calls(_draw(tester), #drawRawPoints).single[1] as Float32List;
      expect(lines.length, 144 * 4);
      final cover = fixture.cover.value!.rect;
      for (int i = 0; i < lines.length; i += 4) {
        final a = Offset(lines[i], lines[i + 1]),
            b = Offset(lines[i + 2], lines[i + 3]);
        expect(cover.contains(a), isFalse);
        expect((b - cover.center).distance,
            greaterThan((a - cover.center).distance));
        if (style == SpectrumStyle.sides) expect(a.dy, b.dy);
      }
    }
    expect(fixture.reads, 1);
  });
  testWidgets('star background alone, rate cap, settings apply and reset',
      (tester) async {
    final fixture = _SpectrumFixture();
    addTearDown(fixture.dispose);
    await tester.pumpWidget(MaterialApp(home: fixture.page()));
    Future<void> choose(String name) async {
      await tester.tap(find.byTooltip('频谱可视化'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(name));
      await tester.pumpAndSettle();
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
    }

    await choose('粒子星海');
    expect(fixture.visual.value.stars, isTrue);
    await choose('高级设置');
    await tester.ensureVisible(find.text('主题色'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('主题色'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('自定义单色').last);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('15 FPS'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 FPS'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(fixture.visual.value.fps, 15);
    expect(fixture.visual.value.palette, SpectrumPalette.custom);
    fixture.positions.add(.1);
    fixture.positions.add(.11);
    await tester.pump();
    expect(fixture.reads, 1);
    expect(_calls(_draw(tester), #drawCircle), isNotEmpty);
    fixture.exclusive.value = true;
    await tester.pump();
    expect(fixture.positions.hasListener, isFalse);
    fixture.exclusive.value = false;
    await tester.pump();
    await choose('高级设置');
    await tester.tap(find.text('恢复默认'));
    await tester.pump();
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();
    expect(fixture.visual.value.stars, isFalse);
    expect(fixture.positions.hasListener, isFalse);
  });

  testWidgets(
      'wave and rotating cover share playback without extra FFT on animation frames',
      (tester) async {
    final pref = NowPlayingPagePreference(
        NowPlayingViewMode.onlyMain, LyricTextAlign.left, 22, 18,
        coverMotion: CoverMotion.record,
        spectrum: (style: SpectrumStyle.wave, particles: true));
    final fixture = _SpectrumFixture();
    addTearDown(pref.dispose);
    addTearDown(fixture.dispose);
    var reads = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Stack(
                key: fixture.cover.canvasKey,
                fit: StackFit.expand,
                children: [
          NowPlayingSpectrum(
              visual: pref.visual,
              options: pref.spectrum,
              exclusive: fixture.exclusive,
              positions: fixture.positions.stream,
              playerStates: fixture.states.stream,
              readSpectrum: (bins) {
                reads++;
                bins.fillRange(0, bins.length, .15);
                return 44100;
              },
              fallback: const SizedBox(),
              cover: fixture.cover),
          MovingCover(
              geometry: fixture.cover,
              preference: pref,
              exclusive: fixture.exclusive,
              states: fixture.states.stream,
              initialState: PlayerState.playing,
              child: const ColoredBox(color: Colors.blue))
        ]))));
    fixture.positions.add(.1);
    await tester.pump();
    expect(_calls(_draw(tester), #drawPath), hasLength(6));
    await tester.pump(const Duration(seconds: 2));
    expect(reads, 1);
    expect(
        tester
            .widget<RotationTransition>(find.descendant(
                of: find.byType(MovingCover),
                matching: find.byType(RotationTransition)))
            .turns
            .value,
        closeTo(.0625, .001));
  });
  test('ring gain doubles the peak and keeps adjacent levels distinct', () {
    expect(SpectrumRing.extension(1, .28), closeTo(.28, 1e-9));
    expect(SpectrumRing.extension(.5, .28), closeTo(.1568, 1e-9));
    for (final limit in [.195, .23, .28]) {
      var previous = 0.0;
      for (var i = 1; i <= 100; i++) {
        final value = SpectrumRing.extension(i / 100, limit);
        expect(value, greaterThan(previous));
        expect(value, greaterThan(.14 * i / 100));
        previous = value;
      }
      expect(previous, closeTo(limit, 1e-9));
    }
  });

  testWidgets('motion menu, pause, resume, stable ring and saved shape',
      (tester) async {
    final pref = NowPlayingPagePreference(
        NowPlayingViewMode.onlyMain, LyricTextAlign.left, 22, 18);
    addTearDown(pref.dispose);
    final fixture = _SpectrumFixture();
    addTearDown(fixture.dispose);
    pref.spectrum.value = (style: SpectrumStyle.circle, particles: true);
    const art = Key('art');
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Stack(
                key: fixture.cover.canvasKey,
                fit: StackFit.expand,
                children: [
          MovingCover(
              geometry: fixture.cover,
              preference: pref,
              exclusive: fixture.exclusive,
              states: fixture.states.stream,
              initialState: PlayerState.playing,
              child: const ColoredBox(key: art, color: Colors.blue)),
          Align(
              alignment: Alignment.topLeft,
              child: CoverMotionMenu(
                  mode: pref.coverMotion,
                  onChanged: (mode) => pref.coverMotion.value = mode)),
        ]))));
    final initial = fixture.cover.value!.rect;
    expect(fixture.cover.value!.round, isTrue);
    expect(initial.width * SpectrumRing.diameter(true), closeTo(600, .001));
    final disc =
        find.ancestor(of: find.byKey(art), matching: find.byType(ClipOval));
    final halo = find.byWidgetPredicate((w) =>
        w is DecoratedBox &&
        w.decoration is BoxDecoration &&
        (w.decoration as BoxDecoration).gradient is RadialGradient);
    expect(disc, findsOneWidget);
    expect(halo, findsOneWidget);
    double width() => tester.getRect(find.byKey(art)).width;
    await tester.pump(const Duration(seconds: 3));
    expect(width(), closeTo(initial.width * .8, .001));
    expect(tester.getRect(disc).width, closeTo(width(), .001));
    expect(tester.getRect(halo).width, closeTo(width() * 1.1, .001));
    await tester.pump(const Duration(seconds: 3));
    expect(width(), closeTo(initial.width, .001));
    expect(fixture.cover.value!.rect, initial);
    fixture.states.add(PlayerState.paused);
    await tester.pump();
    await tester.pump();
    final frozen = width();
    await tester.pump(const Duration(seconds: 2));
    expect(width(), frozen);
    await tester.tap(find.byIcon(Icons.album_outlined));
    await tester.pumpAndSettle();
    await tester.tap(find.text('唱片旋转'));
    await tester.pumpAndSettle();
    expect(fixture.cover.value!.round, isTrue);
    expect(fixture.cover.value!.rect.width, initial.width);
    final saved = NowPlayingPagePreference.fromMap(pref.toMap());
    addTearDown(saved.dispose);
    expect(saved.coverMotion.value, CoverMotion.record);
    final rotation = tester
        .widget<RotationTransition>(find.ancestor(
            of: find.byKey(art), matching: find.byType(RotationTransition)))
        .turns;
    expect(rotation.value, 0);
    fixture.states.add(PlayerState.playing);
    await tester.pump();
    await tester.pump();
    await tester.pump(const Duration(seconds: 8));
    expect(rotation.value, closeTo(.25, .001));
    pref.coverMotion.value = CoverMotion.zoom;
    await tester.pump();
    await tester.pump(const Duration(seconds: 3));
    expect(width(), closeTo(initial.width * 1.2, .001));
    expect(tester.getRect(disc), initial);
    expect(tester.getRect(halo).width, closeTo(initial.width * 1.1, .001));
    await tester.pump(const Duration(seconds: 3));
    expect(width(), closeTo(initial.width, .001));
    pref.coverMotion.value = CoverMotion.still;
    fixture.exclusive.value = true;
    await tester.pumpAndSettle();
    expect(width(), 400);
    expect(disc, findsNothing);
    expect(halo, findsNothing);
  });

  for (final mode in [CoverMotion.breathe, CoverMotion.zoom]) {
    testWidgets('$mode stays centred at fractional DPI across the cycle',
        (tester) async {
      tester.view.devicePixelRatio = 1.25;
      tester.view.physicalSize = const Size(1033, 731);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final pref = NowPlayingPagePreference(
          NowPlayingViewMode.onlyMain, LyricTextAlign.left, 22, 18,
          coverMotion: mode,
          spectrum: (style: SpectrumStyle.circle, particles: false));
      final fixture = _SpectrumFixture();
      addTearDown(pref.dispose);
      addTearDown(fixture.dispose);
      const art = Key('fixed-centre');
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Stack(
        key: fixture.cover.canvasKey,
        fit: StackFit.expand,
        children: [
          MovingCover(
              geometry: fixture.cover,
              preference: pref,
              exclusive: fixture.exclusive,
              states: fixture.states.stream,
              initialState: PlayerState.playing,
              child: const ColoredBox(key: art, color: Colors.blue)),
        ],
      ))));
      final image = find.byKey(art);
      final aperture =
          find.ancestor(of: image, matching: find.byType(ClipOval));
      final initial = tester.getRect(image);
      final bounds = fixture.cover.value;
      var last = initial.width;
      for (var frame = 1; frame <= 120; frame++) {
        await tester.pump(const Duration(milliseconds: 50));
        final rect = tester.getRect(image);
        expect((rect.center - initial.center).distance, lessThan(1e-6));
        expect((tester.getCenter(aperture) - initial.center).distance,
            lessThan(1e-6));
        expect(fixture.cover.value, bounds);
        final grow = (mode == CoverMotion.zoom) == (frame <= 60);
        expect(grow ? rect.width - last : last - rect.width,
            greaterThanOrEqualTo(0));
        last = rect.width;
      }
      expect(last, closeTo(initial.width, .001));
    });
  }

  testWidgets('only the enabled, visible shared page subscribes to playback',
      (tester) async {
    final fixture = _SpectrumFixture();
    final navigator = GlobalKey<NavigatorState>();
    addTearDown(fixture.dispose);
    await tester
        .pumpWidget(MaterialApp(navigatorKey: navigator, home: fixture.page()));

    final menu = find.byTooltip('频谱可视化');
    expect(fixture.positions.hasListener, isFalse);
    expect(find.text('原背景'), findsOneWidget);
    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('镜像反射'));
    await tester.pumpAndSettle();
    expect(fixture.options.value.style, SpectrumStyle.mirror);
    expect(fixture.positions.hasListener, isTrue);
    expect(fixture.reads, 0, reason: 'Do not start another timer');
    fixture.positions.add(.5);
    await tester.pump();
    expect(fixture.reads, 1);

    await tester.tap(menu);
    await tester.pumpAndSettle();
    await tester.tap(find.text('粒子效果'));
    await tester.pumpAndSettle();
    expect(fixture.options.value.particles, isFalse);
    await tester.tap(find.text('歌词与控件'));
    expect(fixture.foregroundTaps, 1);

    fixture.exclusive.value = true;
    await tester.pump();
    expect(find.text('原背景'), findsOneWidget);
    expect(fixture.positions.hasListener, isFalse);
    final disabledMenu = tester.widget<IconButton>(find.byWidgetPredicate(
        (widget) => widget is IconButton && widget.tooltip == '频谱可视化（仅共享模式）'));
    expect(disabledMenu.onPressed, isNull);
    fixture.positions.add(1);
    await tester.pump();
    expect(fixture.reads, 1);

    fixture.exclusive.value = false;
    await tester.pump();
    expect(
        fixture.options.value, (style: SpectrumStyle.mirror, particles: false));
    expect(fixture.positions.hasListener, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(fixture.positions.hasListener, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(fixture.positions.hasListener, isTrue);

    unawaited(navigator.currentState!.push<void>(MaterialPageRoute(
      builder: (_) => const Scaffold(body: Text('其他页面')),
    )));
    await tester.pumpAndSettle();
    expect(fixture.positions.hasListener, isFalse);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(fixture.positions.hasListener, isTrue);

    await tester.pumpWidget(const SizedBox.shrink());
    expect(fixture.positions.hasListener, isFalse);
    expect(fixture.states.hasListener, isFalse);
    expect(tester.takeException(), isNull);
  });

  testWidgets('paints five styles, caps dots, and clears on pause',
      (tester) async {
    final fixture = _SpectrumFixture();
    addTearDown(fixture.dispose);
    fixture.options.value = (style: SpectrumStyle.bars, particles: true);
    await tester.pumpWidget(MaterialApp(home: fixture.page()));
    fixture.positions.add(.5);
    await tester.pump();
    final bars = _draw(tester);
    final batches = _calls(bars, #drawRawPoints);
    expect(batches, hasLength(2));
    final lines = batches.first[1] as Float32List;
    final peaks = batches.last[1] as Float32List;
    expect(lines, hasLength(96 * 4));
    expect(peaks, hasLength(96 * 4));
    final particles = _calls(bars, #drawCircle);
    expect(particles, hasLength(24));
    expect(particles.first[1], inInclusiveRange(1.7, 4.5));
    expect(peaks[1], peaks[3]);
    expect(lines[0], lines[2]);
    expect(lines[1], greaterThan(lines[3]));

    fixture.options.value = (style: SpectrumStyle.mirror, particles: false);
    await tester.pump();
    final mirror = _draw(tester);
    final mirrored = _calls(mirror, #drawRawPoints);
    expect(mirrored, hasLength(2));
    final main = mirrored.first[1] as Float32List;
    final reflection = mirrored.last[1] as Float32List;
    expect(main, hasLength(96 * 4));
    expect(reflection, hasLength(96 * 4));
    expect(main[0], reflection[0]);
    expect(main[1], reflection[1]);
    expect(reflection[3] - main[1], closeTo((main[1] - main[3]) * .54, .001));
    expect(_calls(mirror, #drawCircle), isEmpty);

    fixture.options.value = (style: SpectrumStyle.circle, particles: true);
    await tester.pump();
    final circle = _calls(_draw(tester), #drawLine);
    expect(circle, hasLength(48));
    final side = fixture.cover.value!.rect.width;
    final reach =
        ((circle[12][1] as Offset) - (circle[12][0] as Offset)).distance;
    expect(reach, greaterThan(side * .14));
    expect(circle[12][0].dx, lessThan(circle[12][1].dx));
    expect(circle[12][0].dy, closeTo(circle[12][1].dy, 1e-8));

    for (final style in [SpectrumStyle.wave, SpectrumStyle.ripple]) {
      fixture.options.value = (style: style, particles: true);
      await tester.pump();
      final drawing = _draw(tester);
      expect(_calls(drawing, #drawPath),
          hasLength(style == SpectrumStyle.wave ? 6 : 4));
      expect(_calls(drawing, #drawCircle).length,
          lessThanOrEqualTo(style.surroundsCover ? 25 : 24));
      expect(fixture.reads, 1);
    }
    fixture.states.add(PlayerState.paused);
    await tester.pump();
    expect(_calls(_draw(tester), #drawPath), isEmpty);
    expect(_calls(_draw(tester), #drawLine), isEmpty);
    await tester.pump(const Duration(seconds: 1));
    expect(fixture.reads, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('circle follows the actual cover center after window resizing',
      (tester) async {
    final fixture = _SpectrumFixture();
    addTearDown(fixture.dispose);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1500, 950);
    fixture.options.value = (style: SpectrumStyle.circle, particles: false);
    await tester.pumpWidget(MaterialApp(home: fixture.page()));
    fixture.positions.add(.5);
    await tester.pumpAndSettle();

    void expectCoverCenter() {
      final lines = _calls(_draw(tester), #drawLine);
      expect(lines, hasLength(48));
      final center = ((lines[0][0] as Offset) + (lines[24][0] as Offset)) / 2;
      final paint = find.descendant(
          of: find.byType(NowPlayingSpectrum),
          matching: find.byType(CustomPaint));
      final expected =
          tester.getCenter(find.byKey(const Key('spectrum-cover'))) -
              tester.getTopLeft(paint);
      expect(center.dx, closeTo(expected.dx, 1e-7));
      expect(center.dy, closeTo(expected.dy, 1e-7));
      final side =
          tester.getRect(find.byKey(const Key('spectrum-cover'))).shortestSide;
      for (final line in lines) {
        expect(
            ((line[0] as Offset) - center).distance -
                (line[2] as Paint).strokeWidth / 2,
            greaterThan(side * .708));
      }
      expect((lines[12][0] as Offset).dx - center.dx,
          inInclusiveRange(side * .755, side * .769));
    }

    expectCoverCenter();
    tester.view.physicalSize = const Size(850, 600);
    await tester.pumpAndSettle();
    expectCoverCenter();
    fixture.showCover = false;
    await tester.pumpWidget(MaterialApp(home: fixture.page()));
    await tester.pumpAndSettle();
    expect(_calls(_draw(tester), #drawLine), isEmpty);
    fixture.options.value = (style: SpectrumStyle.ripple, particles: true);
    await tester.pump();
    expect(_calls(_draw(tester), #drawPath), isEmpty);
    final before = fixture.reads;
    fixture.positions.add(.8);
    await tester.pump();
    expect(fixture.reads, before);
    expect(tester.takeException(), isNull);
  });
}

TestRecordingCanvas _draw(WidgetTester tester) {
  final painting = find.descendant(
      of: find.byType(NowPlayingSpectrum), matching: find.byType(CustomPaint));
  final canvas = TestRecordingCanvas();
  tester
      .widget<CustomPaint>(painting)
      .painter!
      .paint(canvas, tester.getSize(painting));
  return canvas;
}

List<List<dynamic>> _calls(TestRecordingCanvas canvas, Symbol method) =>
    canvas.invocations
        .where((record) => record.invocation.memberName == method)
        .map((record) => record.invocation.positionalArguments)
        .toList();

class _SpectrumFixture {
  final visual = ValueNotifier(const SpectrumSettings());
  final options = ValueNotifier<SpectrumOptions>(
      (style: SpectrumStyle.off, particles: true));
  final exclusive = ValueNotifier(false);
  final positions = StreamController<double>.broadcast();
  final states = StreamController<PlayerState>.broadcast();
  final cover = SpectrumCoverGeometry();
  bool showCover = true;
  int reads = 0;
  int foregroundTaps = 0;

  Widget page() => Scaffold(
        appBar: AppBar(actions: [
          SpectrumMenu(
            visual: visual,
            onVisual: (v) => visual.value = v,
            options: options,
            exclusive: exclusive,
            onChanged: (value) => options.value = value,
          ),
        ]),
        body: LayoutBuilder(builder: (context, constraints) {
          cover.scheduleMeasure();
          final side = constraints.maxWidth > 928 ? 200.0 : 140.0;
          return Stack(key: cover.canvasKey, fit: StackFit.expand, children: [
            NowPlayingSpectrum(
              visual: visual,
              cover: cover,
              options: options,
              exclusive: exclusive,
              positions: positions.stream,
              playerStates: states.stream,
              readSpectrum: (Float32List bins) {
                reads++;
                bins.fillRange(0, bins.length, .15);
                return 192000;
              },
              fallback: const Text('原背景'),
            ),
            if (showCover)
              Positioned(
                left: constraints.maxWidth * .10,
                top: constraints.maxHeight * .18,
                width: side,
                height: side,
                child: SpectrumCoverAnchor(
                    geometry: cover,
                    child: const FittedBox(
                        child: SizedBox.square(
                            dimension: 400,
                            child: ColoredBox(
                                key: Key('spectrum-cover'),
                                color: Colors.blue)))),
              ),
            Center(
              child: TextButton(
                onPressed: () => foregroundTaps++,
                child: const Text('歌词与控件'),
              ),
            ),
          ]);
        }),
      );

  Future<void> dispose() async {
    visual.dispose();
    options.dispose();
    exclusive.dispose();
    cover.dispose();
    await positions.close();
    await states.close();
  }
}

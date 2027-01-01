import 'dart:async';
import 'dart:ui' show PointerDeviceKind;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/page/now_playing_page/component/album_light.dart';
import 'package:coriander_player/page/now_playing_page/component/cover_motion.dart';
import 'package:coriander_player/page/now_playing_page/component/immersive_stage.dart';
import 'package:coriander_player/page/now_playing_page/component/now_playing_spectrum.dart';
import 'package:coriander_player/page/now_playing_page/component/vinyl.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

NowPlayingPagePreference pref() => NowPlayingPagePreference.fromMap(
    {'nowPlayingViewMode': 'withLyric', 'lyricTextAlign': 'left'});

void main() {
  testWidgets('an open scene menu holds the controls visible', (tester) async {
    final settings = pref();
    addTearDown(settings.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ImmersiveStage(
                fullscreen: true,
                enabled: true,
                clock: false,
                child: PlayerChrome(
                    child: Center(
                        child: SceneMenu(pref: settings, save: () {})))))));
    await tester.tap(find.byIcon(Icons.gradient_rounded));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    double opacity() => tester
        .widget<AnimatedOpacity>(find
            .descendant(
                of: find.byType(PlayerChrome),
                matching: find.byType(AnimatedOpacity))
            .first)
        .opacity;
    expect(opacity(), 1);
    await tester.tap(find.text('极光'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 4));
    expect(opacity(), 0);
  });
  testWidgets(
      'fullscreen fades after idle, waits for release and wakes on mouse',
      (tester) async {
    Widget page(bool enabled) => MaterialApp(
        home: ImmersiveStage(
            fullscreen: true,
            enabled: enabled,
            clock: true,
            child: const PlayerChrome(child: Text('controls'))));
    await tester.pumpWidget(page(true));
    double opacity() =>
        tester.widget<AnimatedOpacity>(find.byType(AnimatedOpacity)).opacity;
    await tester.pump(const Duration(milliseconds: 2990));
    expect(opacity(), 1);
    final touch = await tester.startGesture(const Offset(300, 300));
    await tester.pump(const Duration(seconds: 4));
    expect(opacity(), 1);
    await touch.up();
    await tester.pump(const Duration(seconds: 3));
    expect(opacity(), 0);
    expect(find.textContaining(RegExp(r'\d\d:\d\d')), findsOneWidget);
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse.moveTo(const Offset(50, 50));
    await tester.pump();
    expect(opacity(), 1);
    await tester.pumpWidget(page(false));
    await tester.pump(const Duration(seconds: 5));
    expect(opacity(), 1);
    await mouse.removePointer();
  });
  testWidgets(
      'old defaults, backdrop selection, vinyl and needle are persisted',
      (tester) async {
    final value = pref();
    addTearDown(value.dispose);
    expect(value.backdrop.value, PlaybackBackdrop.automatic);
    expect(value.coverMotion.value, CoverMotion.breathe);
    var saves = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Row(children: [
      SceneMenu(pref: value, save: () => saves++),
      CoverMotionMenu(
          mode: value.coverMotion,
          needle: value.showNeedle,
          onChanged: (v) => value.coverMotion.value = v,
          onNeedle: (v) => value.showNeedle.value = v)
    ]))));
    Future<void> choose(IconData button, String item) async {
      await tester.tap(find.byIcon(button));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text(item));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
    }

    await choose(Icons.gradient_rounded, '专辑流光');
    await choose(Icons.gradient_rounded, '沉浸时钟');
    await choose(Icons.album_outlined, '黑胶唱片');
    await choose(Icons.album_outlined, '显示唱针');
    final restored = NowPlayingPagePreference.fromMap(value.toMap());
    addTearDown(restored.dispose);
    expect(restored.backdrop.value, PlaybackBackdrop.flow);
    expect(restored.showClock.value, true);
    expect(saves, 2);
    expect(restored.coverMotion.value, CoverMotion.vinyl);
    expect(restored.showNeedle.value, false);
  });
  testWidgets('vinyl rotates, coasts to a stop and detaches the needle',
      (tester) async {
    final stream = StreamController<double>.broadcast();
    addTearDown(stream.close);
    Widget page(bool playing, {bool needle = true, int track = 0}) =>
        MaterialApp(
            home: Center(
                child: SizedBox.square(
                    dimension: 320,
                    child: Vinyl(
                        playing: playing,
                        animate: true,
                        track: track,
                        positions: stream.stream,
                        length: 200,
                        position: 0,
                        needle: needle,
                        child: const ColoredBox(color: Colors.red)))));
    await tester.pumpWidget(page(true));
    await tester.pump(const Duration(seconds: 8));
    double rotation() => tester
        .widget<RotationTransition>(find
            .descendant(
                of: find.byType(Vinyl),
                matching: find.byType(RotationTransition))
            .last)
        .turns
        .value;
    expect(rotation(), closeTo(.25, .001));
    expect(stream.hasListener, true);
    stream.add(170);
    await tester.pump();
    await tester.pumpWidget(page(false));
    await tester.pump(const Duration(seconds: 1));
    final stop = rotation();
    expect(stop, greaterThan(.25));
    await tester.pump(const Duration(seconds: 1));
    expect(rotation(), stop);
    await tester.pumpWidget(page(true, needle: false, track: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(stream.hasListener, false);
    expect(rotation(), closeTo(1 / 32, .001));
  });
  testWidgets('light motion is suspended when paused or offstage',
      (tester) async {
    final states = StreamController<PlayerState>.broadcast();
    addTearDown(states.close);
    Widget page(bool active) => MaterialApp(
        home: TickerMode(
            enabled: active,
            child: AlbumLight(
                mode: PlaybackBackdrop.flow,
                art: null,
                states: states.stream,
                initialState: PlayerState.playing)));
    await tester.pumpWidget(page(true));
    final painter = tester
        .widget<CustomPaint>(find.descendant(
            of: find.byType(AlbumLight), matching: find.byType(CustomPaint)))
        .painter! as AlbumLightPainter;
    await tester.pump(const Duration(milliseconds: 500));
    expect(painter.phase.value, greaterThan(0));
    states.add(PlayerState.paused);
    await tester.pump();
    final held = painter.phase.value;
    await tester.pump(const Duration(seconds: 1));
    expect(painter.phase.value, held);
    states.add(PlayerState.playing);
    await tester.pump();
    await tester.pumpWidget(page(false));
    await tester.pump(const Duration(seconds: 1));
    expect(painter.phase.value, held);
    await tester.pumpWidget(const SizedBox());
  });
  testWidgets('pulse needs only one FFT and never reads exclusive channels',
      (tester) async {
    final value = pref();
    addTearDown(value.dispose);
    final geometry = SpectrumCoverGeometry();
    addTearDown(geometry.dispose);
    final exclusive = ValueNotifier(false);
    addTearDown(exclusive.dispose);
    final pos = StreamController<double>.broadcast();
    addTearDown(pos.close);
    var count = 0;
    await tester.pumpWidget(MaterialApp(
        home: NowPlayingSpectrum(
            pulse: true,
            visual: value.visual,
            options: value.spectrum,
            exclusive: exclusive,
            positions: pos.stream,
            playerStates: const Stream.empty(),
            readSpectrum: (bins) {
              count++;
              bins.fillRange(0, bins.length, .3);
              return 48000;
            },
            fallback: const SizedBox(),
            cover: geometry)));
    pos.add(1);
    await tester.pump();
    expect(count, 1);
    value.spectrum.value = (style: SpectrumStyle.wave, particles: true);
    await tester.pump();
    pos.add(2);
    await tester.pump();
    expect(count, 2);
    exclusive.value = true;
    await tester.pump();
    expect(pos.hasListener, false);
  });
}

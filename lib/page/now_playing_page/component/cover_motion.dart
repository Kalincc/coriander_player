import 'dart:async';
import 'dart:math' as math;

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'immersive_stage.dart';

import 'now_playing_spectrum.dart';
import 'vinyl.dart';

class CoverMotionMenu extends StatelessWidget {
  const CoverMotionMenu(
      {super.key,
      required this.mode,
      this.needle,
      this.onNeedle,
      required this.onChanged});
  factory CoverMotionMenu.preferences() {
    final pref = AppPreference.instance.nowPlayingPagePref;
    return CoverMotionMenu(
      needle: pref.showNeedle,
      onNeedle: (value) {
        pref.showNeedle.value = value;
        unawaited(AppPreference.instance.save());
      },
      mode: pref.coverMotion,
      onChanged: (mode) {
        pref.coverMotion.value = mode;
        unawaited(AppPreference.instance.save());
      },
    );
  }

  final ValueListenable<bool>? needle;
  final ValueChanged<bool>? onNeedle;
  final ValueListenable<CoverMotion> mode;
  final ValueChanged<CoverMotion> onChanged;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: mode,
        builder: (context, current, _) => MenuAnchor(
          onOpen: ImmersiveStage.menuEvent(context, true),
          onClose: ImmersiveStage.menuEvent(context, false),
          menuChildren: [
            for (final option in CoverMotion.values)
              MenuItemButton(
                leadingIcon: Icon(
                    current == option ? Icons.check : Icons.circle_outlined),
                onPressed: () {
                  if (option != current) onChanged(option);
                },
                child: Text(option.label),
              ),
            if (current == CoverMotion.vinyl && needle != null)
              ValueListenableBuilder(
                  valueListenable: needle!,
                  builder: (_, v, __) => CheckboxMenuButton(
                      value: v,
                      onChanged: (v) => onNeedle?.call(v == true),
                      child: const Text('显示唱针'))),
          ],
          builder: (_, controller, child) => IconButton(
            tooltip: '封面动效（${current.label}）',
            icon: const Icon(Icons.album_outlined),
            onPressed: () =>
                controller.isOpen ? controller.close() : controller.open(),
          ),
        ),
      );
}

class MovingCover extends StatelessWidget {
  const MovingCover(
      {super.key,
      this.positions,
      this.position = 0,
      this.length = 0,
      this.track,
      required this.geometry,
      required this.preference,
      required this.exclusive,
      required this.states,
      required this.initialState,
      required this.child});
  final Stream<double>? positions;
  final double length, position;
  final Object? track;
  final SpectrumCoverGeometry geometry;
  final NowPlayingPagePreference preference;
  final ValueListenable<bool> exclusive;
  final Stream<PlayerState> states;
  final PlayerState initialState;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([
          preference.coverMotion,
          preference.showNeedle,
          preference.spectrum,
          exclusive
        ]),
        builder: (context, _) {
          final mode = preference.coverMotion.value;
          final round = mode != CoverMotion.still;
          final style = preference.spectrum.value.style;
          final ring = !exclusive.value && style.surroundsCover;
          final diameter =
              style == SpectrumStyle.frame || style == SpectrumStyle.sides
                  ? 1.52
                  : SpectrumRing.diameter(round);
          return LayoutBuilder(builder: (context, constraints) {
            final side = math.min(400.0,
                constraints.biggest.shortestSide / (ring ? diameter : 1));
            return Center(
                child: SizedBox.square(
              dimension: side,
              child: SpectrumCoverAnchor(
                geometry: geometry,
                round: round,
                availableRadius: constraints.biggest.shortestSide / 2,
                child: PlaybackCoverMotion(
                  mode: mode,
                  needle: preference.showNeedle.value,
                  states: states,
                  initialState: initialState,
                  track: track,
                  positions: positions,
                  length: length,
                  position: position,
                  child: child,
                ),
              ),
            ));
          });
        },
      );
}

/// Playback-driven artwork, independent of the detail page's spectrum layout.
class PlaybackCoverMotion extends StatelessWidget {
  const PlaybackCoverMotion({
    super.key,
    required this.mode,
    required this.needle,
    required this.states,
    required this.initialState,
    required this.track,
    required this.positions,
    required this.length,
    required this.position,
    required this.child,
  });

  final CoverMotion mode;
  final bool needle;
  final Stream<PlayerState> states;
  final PlayerState initialState;
  final Object? track;
  final Stream<double>? positions;
  final double length, position;
  final Widget child;

  @override
  Widget build(BuildContext context) => StreamBuilder<PlayerState>(
        stream: states,
        initialData: initialState,
        builder: (context, snapshot) {
          final animate = !MediaQuery.disableAnimationsOf(context) &&
              TickerMode.of(context) &&
              (ModalRoute.isCurrentOf(context) ?? true);
          if (mode == CoverMotion.vinyl) {
            return Vinyl(
                playing: snapshot.data == PlayerState.playing,
                animate: animate,
                needle: needle,
                track: track,
                positions: positions,
                length: length,
                position: position,
                child: child);
          }
          return _Motion(
            key: ValueKey(mode),
            mode: mode,
            playing: snapshot.data == PlayerState.playing && animate,
            child: child,
          );
        },
      );
}

class _Motion extends StatefulWidget {
  const _Motion(
      {super.key,
      required this.mode,
      required this.playing,
      required this.child});
  final CoverMotion mode;
  final bool playing;
  final Widget child;
  @override
  State<_Motion> createState() => _MotionState();
}

class _MotionState extends State<_Motion>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final _controller = AnimationController(
      vsync: this,
      duration: Duration(seconds: widget.mode == CoverMotion.record ? 32 : 6));

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sync(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void didUpdateWidget(_Motion oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing != oldWidget.playing) {
      _sync(WidgetsBinding.instance.lifecycleState);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync(state);

  void _sync(AppLifecycleState? state) {
    final active = widget.playing &&
        widget.mode != CoverMotion.still &&
        state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached;
    if (active == _controller.isAnimating) return;
    if (active) {
      _controller.repeat();
    } else {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.mode == CoverMotion.still) {
      return ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: RepaintBoundary(child: widget.child));
    }
    if (widget.mode == CoverMotion.record) {
      return _DiscFrame(
          child: RotationTransition(
              turns: _controller, child: RepaintBoundary(child: widget.child)));
    }
    final zoom = widget.mode == CoverMotion.zoom;
    final scaled = AnimatedBuilder(
      animation: _controller,
      child: zoom
          ? widget.child
          : _DiscFrame(isolateHalo: false, child: widget.child),
      builder: (_, child) {
        final wave = (1 - math.cos(_controller.value * 2 * math.pi)) / 2;
        return Transform.scale(
            alignment: Alignment.center,
            scale: 1 + (zoom ? .2 : -.2) * wave,
            child: child);
      },
    );
    // Keep the composited layer stationary. Fractional scaling inside one
    // picture avoids independent pixel snapping of the artwork and its rim.
    return RepaintBoundary(child: zoom ? _DiscFrame(child: scaled) : scaled);
  }
}

/// Keep the halo outside the clip. The breathing transform scales both layers,
/// while zoom and rotation move only the artwork inside the fixed aperture.
class _DiscFrame extends StatelessWidget {
  const _DiscFrame({required this.child, this.isolateHalo = true});
  final Widget child;
  final bool isolateHalo;

  @override
  Widget build(BuildContext context) {
    final tint = Theme.of(context).colorScheme.primary;
    final halo = Transform.scale(
      scale: 1.10,
      child: DecoratedBox(
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(
            // The artwork edge sits at 1 / 1.10 of the halo radius.
            stops: const [0.90, 0.92, 0.955, 1],
            colors: [
              Colors.white.withAlpha(170),
              Color.lerp(Colors.white, tint, .32)!.withAlpha(110),
              tint.withAlpha(38),
              tint.withAlpha(0),
            ],
          ),
        ),
      ),
    );
    return Stack(
      fit: StackFit.expand,
      clipBehavior: Clip.none,
      children: [
        if (isolateHalo) RepaintBoundary(child: halo) else halo,
        ClipOval(child: child),
      ],
    );
  }
}

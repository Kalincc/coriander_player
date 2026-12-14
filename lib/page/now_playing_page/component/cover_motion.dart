import 'dart:math' as math;

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'now_playing_spectrum.dart';

class CoverMotionMenu extends StatelessWidget {
  const CoverMotionMenu(
      {super.key, required this.mode, required this.onChanged});
  final ValueListenable<CoverMotion> mode;
  final ValueChanged<CoverMotion> onChanged;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: mode,
        builder: (context, current, _) => MenuAnchor(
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
      required this.geometry,
      required this.preference,
      required this.exclusive,
      required this.states,
      required this.initialState,
      required this.child});
  final SpectrumCoverGeometry geometry;
  final NowPlayingPagePreference preference;
  final ValueListenable<bool> exclusive;
  final Stream<PlayerState> states;
  final PlayerState initialState;
  final Widget child;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge(
            [preference.coverMotion, preference.spectrum, exclusive]),
        builder: (context, _) {
          final mode = preference.coverMotion.value;
          final round = mode == CoverMotion.record;
          final ring = !exclusive.value &&
              preference.spectrum.value.style.surroundsCover;
          return LayoutBuilder(builder: (context, constraints) {
            final side = math.min(
                400.0,
                constraints.biggest.shortestSide /
                    (ring ? SpectrumRing.diameter(round) : 1));
            return Center(
                child: SizedBox.square(
              dimension: side,
              child: SpectrumCoverAnchor(
                geometry: geometry,
                round: round,
                child: StreamBuilder<PlayerState>(
                  stream: states,
                  initialData: initialState,
                  builder: (context, snapshot) => _Motion(
                    key: ValueKey(mode),
                    mode: mode,
                    playing: snapshot.data == PlayerState.playing &&
                        !MediaQuery.disableAnimationsOf(context) &&
                        TickerMode.of(context) &&
                        (ModalRoute.isCurrentOf(context) ?? true),
                    child: RepaintBoundary(child: child),
                  ),
                ),
              ),
            ));
          });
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
      duration: Duration(
          seconds: switch (widget.mode) {
        CoverMotion.record => 32,
        CoverMotion.zoom => 18,
        _ => 10,
      }));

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
    if (widget.mode == CoverMotion.record) {
      return ClipOval(
          child: RotationTransition(turns: _controller, child: widget.child));
    }
    Widget frame(Widget image) =>
        ClipRRect(borderRadius: BorderRadius.circular(8), child: image);
    if (widget.mode == CoverMotion.still) return frame(widget.child);
    final zoom = widget.mode == CoverMotion.zoom;
    final scaled = AnimatedBuilder(
      animation: _controller,
      child: zoom ? widget.child : frame(widget.child),
      builder: (_, child) {
        final wave = (1 - math.cos(_controller.value * 2 * math.pi)) / 2;
        return Transform.scale(
            scale: 1 + (zoom ? .065 : -.035) * wave, child: child);
      },
    );
    return zoom ? frame(scaled) : scaled;
  }
}

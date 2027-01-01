import 'dart:math' as math;

import 'package:flutter/material.dart';

abstract final class InteractionMotion {
  static const button = Duration(milliseconds: 130);
  static const feedback = Duration(milliseconds: 220);
  static const track = Duration(milliseconds: 240);
  static const refresh = Duration(milliseconds: 380);

  static bool enabled(BuildContext context) =>
      TickerMode.of(context) && !MediaQuery.disableAnimationsOf(context);

  // Animate only the glyph/label. The target stays put during a press.
  static Widget press(
      BuildContext context, Set<WidgetState> states, Widget? child) {
    if (child == null) return const SizedBox.shrink();
    if (!enabled(context)) return child;
    return AnimatedScale(
        scale: states.contains(WidgetState.pressed) ? .93 : 1,
        duration: button,
        curve: Curves.easeOutCubic,
        child: child);
  }

  static Widget menuItem(
          BuildContext context, Set<WidgetState> states, Widget? child) =>
      MenuEntrance(child: child);
}

class MenuEntrance extends StatelessWidget {
  const MenuEntrance({super.key, required this.child});
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    if (!InteractionMotion.enabled(context)) {
      return child ?? const SizedBox.shrink();
    }
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: .35, end: 1),
      duration: InteractionMotion.button,
      curve: Curves.easeOutCubic,
      builder: (_, t, content) => Opacity(opacity: t, child: content),
      child: child,
    );
  }
}

class FeedbackIcon extends StatelessWidget {
  const FeedbackIcon(
      {super.key,
      required this.track,
      required this.selected,
      required this.icon,
      this.size});
  final String? track;
  final bool selected;
  final IconData icon;
  final double? size;

  @override
  Widget build(BuildContext context) {
    final glyph = Icon(icon, size: size, fill: selected ? 1 : 0);
    if (!InteractionMotion.enabled(context)) return glyph;
    // No initial pulse when entering the page or changing tracks.
    return TweenAnimationBuilder<double>(
        key: ValueKey(track),
        tween: Tween(end: selected ? 1 : 0),
        duration: InteractionMotion.feedback,
        curve: Curves.easeInOut,
        child: glyph,
        builder: (_, t, child) => Transform.scale(
            scale: 1 + .18 * math.sin(math.pi * t), child: child));
  }
}

/// One timeline per surface. Keep only the current content and its listeners.
class TrackReveal extends StatefulWidget {
  const TrackReveal(
      {super.key, required this.track, this.batch, required this.builder});
  TrackReveal.fade({super.key, required this.track, required Widget child})
      : batch = null,
        builder =
            ((opacity, _) => FadeTransition(opacity: opacity, child: child));
  final String? track;
  final Object? batch;
  final Widget Function(Animation<double> opacity, Animation<double>? batch)
      builder;

  @override
  State<TrackReveal> createState() => _TrackRevealState();
}

class _TrackRevealState extends State<TrackReveal>
    with SingleTickerProviderStateMixin {
  late final _progress = AnimationController(vsync: this, value: 1);
  late final _opacity = _progress
      .drive(CurveTween(curve: Curves.easeOutCubic))
      .drive(Tween<double>(begin: .36, end: 1));
  bool _enabled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _enabled = InteractionMotion.enabled(context);
    if (!_enabled && !_progress.isCompleted) _progress.value = 1;
  }

  @override
  void didUpdateWidget(TrackReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_enabled) return;
    final refresh = widget.batch != null && widget.batch != oldWidget.batch;
    if (refresh || widget.track != oldWidget.track) {
      _progress.duration =
          refresh ? InteractionMotion.refresh : InteractionMotion.track;
      _progress.forward(from: 0);
    }
  }

  @override
  Widget build(BuildContext context) =>
      widget.builder(_opacity, widget.batch == null ? null : _progress.view);

  @override
  void dispose() {
    _progress.dispose();
    super.dispose();
  }
}

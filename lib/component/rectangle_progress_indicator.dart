import 'dart:async';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:flutter/material.dart';

class RectangleProgressIndicator extends StatefulWidget {
  const RectangleProgressIndicator({
    super.key,
    required this.size,
    required this.child,
  });

  final Size size;
  final Widget child;

  @override
  State<RectangleProgressIndicator> createState() =>
      _RectangleProgressIndicatorState();
}

class _RectangleProgressIndicatorState extends State<RectangleProgressIndicator>
    with WidgetsBindingObserver {
  /// [positionStream] 的订阅，在dispose取消订阅
  StreamSubscription<double>? _subscription;
  bool _visible = false;

  /// position / length, [0, 1]
  final progress = ValueNotifier<double>(0);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.of(context);
    _syncVisibility(WidgetsBinding.instance.lifecycleState);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) =>
      _syncVisibility(state);

  void _syncVisibility(AppLifecycleState? state) {
    if (!_visible ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _subscription?.cancel();
      _subscription = null;
      return;
    }
    if (_subscription != null) return;
    final player = PlayService.instance.playbackService;
    void update(double position) {
      final length = player.length;
      progress.value = length > 0 ? (position / length).clamp(0.0, 1.0) : 0;
    }

    update(player.position);
    _subscription = player.positionStream.listen(update);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return CustomPaint(
      size: widget.size,
      painter: RectangleProgressPainter(progress: progress, scheme: scheme),
      child: RepaintBoundary(child: widget.child),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _subscription?.cancel();
    progress.dispose();
    super.dispose();
  }
}

class RectangleProgressPainter extends CustomPainter {
  /// position / length, [0, 1]
  final ValueNotifier<double> progress;

  final ColorScheme scheme;

  RectangleProgressPainter({required this.progress, required this.scheme})
      : super(repaint: progress);

  @override
  void paint(Canvas canvas, Size size) {
    final progressPainter = Paint();
    progressPainter.color = scheme.secondaryContainer;

    final trackPainter = Paint();
    trackPainter.color = scheme.surfaceContainer;

    /// 进度条背景
    canvas.drawRect(
      Rect.fromLTWH(0.0, 0.0, size.width, size.height),
      trackPainter,
    );

    /// 进度
    canvas.drawRect(
      Rect.fromLTWH(0.0, 0.0, size.width * progress.value, size.height),
      progressPainter,
    );
  }

  @override
  bool shouldRepaint(RectangleProgressPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.scheme != scheme;

  @override
  bool shouldRebuildSemantics(RectangleProgressPainter oldDelegate) => false;
}

import 'dart:async';
import 'package:flutter/material.dart';

class Vinyl extends StatefulWidget {
  const Vinyl(
      {super.key,
      required this.playing,
      required this.animate,
      required this.track,
      required this.positions,
      required this.length,
      required this.position,
      required this.needle,
      required this.child});
  final bool playing, animate, needle;
  final Object? track;
  final Stream<double>? positions;
  final double length, position;
  final Widget child;
  @override
  State<Vinyl> createState() => _VinylState();
}

class _VinylState extends State<Vinyl>
    with TickerProviderStateMixin, WidgetsBindingObserver {
  late final _turns = AnimationController.unbounded(vsync: this);
  late final _lift = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 580));
  late final _progress = ValueNotifier<double>(0);
  StreamSubscription<double>? _positions;
  bool _active = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sync(reset: true);
  }

  @override
  void didUpdateWidget(Vinyl old) {
    super.didUpdateWidget(old);
    _sync(
        reset: old.track != widget.track,
        refresh: widget.positions != old.positions ||
            widget.length != old.length ||
            widget.needle != old.needle);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();
  void _seek(double seconds) {
    if (widget.length <= 0 || !seconds.isFinite) return;
    _progress.value = (seconds / widget.length).clamp(0.0, 1.0);
  }

  void _sync({bool reset = false, bool refresh = false}) {
    final state = WidgetsBinding.instance.lifecycleState;
    final active = widget.animate &&
        state != AppLifecycleState.hidden &&
        state != AppLifecycleState.paused &&
        state != AppLifecycleState.detached;
    if (!active || reset || refresh || !widget.needle) {
      _positions?.cancel();
      _positions = null;
    }
    if (reset) {
      _turns.value = 0;
      _lift.value = 0;
      _progress.value = 0;
    }
    if (widget.needle && active && _positions == null) {
      _seek(widget.position);
      _positions = widget.positions?.listen(_seek);
    }
    if (!active) {
      _turns.stop();
      _lift.stop();
      _active = false;
      return;
    }
    if (!reset && _active == widget.playing) return;
    _active = widget.playing;
    if (_active) {
      _turns.repeat(min: 0, max: 1, period: const Duration(seconds: 32));
      _lift.forward();
    } else {
      if (!reset) {
        _turns.animateTo(_turns.value + .009,
            duration: const Duration(milliseconds: 560),
            curve: Curves.easeOutQuad);
      }
      _lift.reverse();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _positions?.cancel();
    _turns.dispose();
    _lift.dispose();
    _progress.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final disc = Stack(fit: StackFit.expand, children: [
      const RepaintBoundary(child: CustomPaint(painter: _Grooves())),
      Center(
          child: FractionallySizedBox(
              widthFactor: .455,
              heightFactor: .455,
              child: ClipOval(child: widget.child))),
    ]);
    return Stack(fit: StackFit.expand, children: [
      AnimatedSwitcher(
          duration: widget.animate
              ? const Duration(milliseconds: 520)
              : Duration.zero,
          transitionBuilder: (child, a) => FadeTransition(
              opacity: a,
              child: SlideTransition(
                  position: Tween(begin: const Offset(.24, 0), end: Offset.zero)
                      .animate(CurvedAnimation(
                          parent: a, curve: Curves.easeOutCubic)),
                  child: child)),
          child: RotationTransition(
              key: ValueKey(widget.track),
              turns: _turns,
              child: RepaintBoundary(child: disc))),
      const IgnorePointer(
          child: RepaintBoundary(child: CustomPaint(painter: _Reflection()))),
      if (widget.needle)
        IgnorePointer(
            child: RepaintBoundary(
                child: CustomPaint(painter: _Needle(_lift, _progress))))
    ]);
  }
}

/// Static sleeve insert. Shares the playback disc's paints without its ticker.
class RecordInsert extends StatelessWidget {
  const RecordInsert({super.key});

  @override
  Widget build(BuildContext context) => RepaintBoundary(
        child: CustomPaint(
          painter: const _Grooves(),
          foregroundPainter: const _Reflection(),
          child: Center(
            child: FractionallySizedBox(
              widthFactor: .45,
              heightFactor: .45,
              child: DecoratedBox(
                  decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Theme.of(context).colorScheme.primary,
                      border: Border.all(
                          color: const Color(0xff202022), width: 2))),
            ),
          ),
        ),
      );
}

class _Grooves extends CustomPainter {
  const _Grooves();
  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero), r = size.shortestSide / 2;
    canvas.drawCircle(
        center,
        r,
        Paint()
          ..shader = const RadialGradient(colors: [
            Color(0xff25232a),
            Color(0xff101015),
            Color(0xff39383c),
            Color(0xff111114)
          ], stops: [
            0,
            .965,
            .987,
            1
          ]).createShader(Offset.zero & size));
    final line = Paint()..style = PaintingStyle.stroke;
    for (int i = 0; i < 83; i++) {
      line
        ..strokeWidth = r * .003
        ..color = Colors.white.withAlpha(i % 17 == 0 ? 48 : 12 + (i * 11) % 17);
      canvas.drawCircle(center, r * (.48 + i * .0058), line);
    }
    canvas.drawCircle(
        center,
        r * .459,
        line
          ..strokeWidth = r * .008
          ..color = const Color(0xff565352));
  }

  @override
  bool shouldRepaint(_Grooves old) => false;
}

class _Reflection extends CustomPainter {
  const _Reflection();
  @override
  void paint(Canvas canvas, Size size) {
    final c = size.center(Offset.zero), r = size.shortestSide / 2;
    final track = Path()
      ..fillType = PathFillType.evenOdd
      ..addOval(Rect.fromCircle(center: c, radius: r * .985))
      ..addOval(Rect.fromCircle(center: c, radius: r * .465));
    const shine = Color(0x49dce6fa), clear = Color(0x00ced8ef);
    canvas.drawPath(
        track,
        Paint()
          ..shader = const SweepGradient(colors: [
            clear,
            clear,
            shine,
            clear,
            clear,
            clear,
            shine,
            clear,
            clear
          ], stops: [
            0,
            .02,
            .09,
            .16,
            .48,
            .52,
            .59,
            .66,
            1
          ]).createShader(Offset.zero & size));
    canvas.drawCircle(c, r * .055, Paint()..color = const Color(0x99000000));
    canvas.drawCircle(
        c,
        r * .036,
        Paint()
          ..shader = const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Colors.white, Color(0xff6e7078), Color(0xffe6e1db)])
              .createShader(Rect.fromCircle(center: c, radius: r * .036)));
  }

  @override
  bool shouldRepaint(_Reflection old) => false;
}

class _Needle extends CustomPainter {
  _Needle(this.lift, this.progress)
      : super(repaint: Listenable.merge([lift, progress]));
  final Animation<double> lift;
  final ValueNotifier<double> progress;
  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    final engage = Curves.easeInOut.transform(lift.value);
    canvas.save();
    canvas.scale(s);
    canvas.translate(.84, .17);
    canvas.rotate(-.285 + engage * (.135 + .395 * progress.value));
    final metal = Paint()
      ..shader = const LinearGradient(colors: [
        Color(0xff5f6066),
        Color(0xfff9f5eb),
        Color(0xffa7a6a6),
        Color(0xff484850)
      ]).createShader(const Rect.fromLTWH(-.012, 0, .024, .45));
    final dark = Paint()..color = const Color(0xff28282e);
    final shadow = Paint()..color = Colors.black.withAlpha(90);
    RRect bar(double x, double y, double w, double h) =>
        RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, w, h), const Radius.circular(.007));
    canvas.drawRRect(bar(-.003, .01, .034, .48), shadow);
    canvas.drawRRect(bar(-.015, -.084, .03, .56), dark);
    canvas.drawRRect(bar(-.012, -.08, .024, .55), metal);
    canvas.drawRRect(bar(-.028, -.098, .056, .064), dark);
    canvas.drawRRect(bar(-.024, -.096, .048, .014), metal);
    canvas.drawRRect(bar(-.025, .41, .05, .078), dark);
    canvas.drawRRect(bar(-.019, .427, .038, .032), metal);
    canvas.drawRRect(
        bar(-.018, .471, .036, .011), Paint()..color = const Color(0xffee9a55));
    canvas.drawCircle(Offset.zero, .069, shadow);
    canvas.drawCircle(Offset.zero, .059, dark);
    canvas.drawCircle(
        Offset.zero,
        .048,
        Paint()
          ..shader = const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Colors.white, Color(0xff787982), Color(0xff36363d)])
              .createShader(const Rect.fromLTWH(-.05, -.05, .1, .1)));
    canvas.drawCircle(Offset.zero, .03, dark);
    canvas.drawCircle(Offset.zero, .014, metal);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_Needle old) =>
      lift != old.lift || progress != old.progress;
}

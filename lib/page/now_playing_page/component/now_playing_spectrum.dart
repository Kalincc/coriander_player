import 'dart:async';
import 'dart:ui' show PointMode;
import 'dart:math' as math;

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

/// Cover bounds in the background Stack's coordinates, not screen coordinates.
/// Re-measure only on layout changes; spectrum ticks never rebuild the page.
typedef SpectrumCoverBounds = ({Rect rect, bool round, double availableRadius});

class SpectrumCoverGeometry extends ValueNotifier<SpectrumCoverBounds?> {
  SpectrumCoverGeometry() : super(null);
  final canvasKey = GlobalKey();
  SpectrumCoverBounds? Function()? _measure;
  int _owner = 0;
  bool _scheduled = false;
  bool _disposed = false;

  int attach(SpectrumCoverBounds? Function() measure) {
    _measure = measure;
    scheduleMeasure();
    return ++_owner;
  }

  void detach(int owner) {
    if (owner != _owner) return;
    _measure = null;
    scheduleMeasure();
  }

  void scheduleMeasure() {
    if (_disposed || _scheduled) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduled = false;
      if (!_disposed) value = _measure?.call();
    });
  }

  @override
  void dispose() {
    _disposed = true;
    _measure = null;
    super.dispose();
  }
}

// Fractions of the untransformed cover side. Leave space for rounded
// stroke caps and particles even at peak amplitude.
abstract final class SpectrumRing {
  static double innerRadius(bool round) => round ? .55 : .755;
  // Keep the original cover layout independent of the visual gain.
  static const _layoutLength = .14;
  static const maxLength = _layoutLength * 2;
  static const drift = .055;
  static double diameter(bool round) =>
      2 * (innerRadius(round) + _layoutLength + drift + .035);

  // Lift midrange levels without flattening peaks. If space is tight,
  // compress the upper range smoothly instead of clipping adjacent bands.
  static double extension(double level, double limit) {
    final boosted = maxLength * level * (1 + .24 * (1 - level));
    if (limit >= maxLength || boosted <= limit * .5) return boosted;
    final knee = limit * .5;
    final t = (boosted - knee) / (maxLength - knee);
    return knee + (boosted - knee) / (1 + t * (maxLength / knee - 2));
  }
}

class SpectrumCoverAnchor extends StatefulWidget {
  const SpectrumCoverAnchor(
      {super.key,
      required this.geometry,
      this.round = false,
      this.availableRadius = double.infinity,
      required this.child});
  final SpectrumCoverGeometry geometry;
  final bool round;
  final double availableRadius;
  final Widget child;
  @override
  State<SpectrumCoverAnchor> createState() => _SpectrumCoverAnchorState();
}

class _SpectrumCoverAnchorState extends State<SpectrumCoverAnchor> {
  final _boundsKey = GlobalKey();
  late int _owner;

  SpectrumCoverBounds? _measure() {
    if (!mounted) return null;
    final cover = _boundsKey.currentContext?.findRenderObject() as RenderBox?;
    final canvas = widget.geometry.canvasKey.currentContext?.findRenderObject()
        as RenderBox?;
    if (cover == null || canvas == null || !cover.attached || !cover.hasSize) {
      return null;
    }
    return (
      round: widget.round,
      availableRadius: widget.availableRadius,
      rect: Rect.fromPoints(
          cover.localToGlobal(Offset.zero, ancestor: canvas),
          cover.localToGlobal(cover.size.bottomRight(Offset.zero),
              ancestor: canvas))
    );
  }

  @override
  void initState() {
    super.initState();
    _owner = widget.geometry.attach(_measure);
  }

  @override
  Widget build(BuildContext context) {
    widget.geometry.scheduleMeasure();
    return SizedBox(key: _boundsKey, child: widget.child);
  }

  @override
  void dispose() {
    widget.geometry.detach(_owner);
    super.dispose();
  }
}

class SpectrumMenu extends StatelessWidget {
  const SpectrumMenu({
    super.key,
    required this.options,
    required this.exclusive,
    required this.onChanged,
  });

  final ValueListenable<SpectrumOptions> options;
  final ValueListenable<bool> exclusive;
  final ValueChanged<SpectrumOptions> onChanged;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([options, exclusive]),
        builder: (context, _) {
          final current = options.value;
          final enabled = !exclusive.value;
          return MenuAnchor(
            menuChildren: [
              for (final style in SpectrumStyle.values)
                MenuItemButton(
                  leadingIcon: Icon(
                      style == current.style ? Symbols.check : Symbols.circle),
                  onPressed: enabled
                      ? () => onChanged(
                          (style: style, particles: current.particles))
                      : null,
                  child: Semantics(
                      selected: style == current.style,
                      child: Text(style.label)),
                ),
              CheckboxMenuButton(
                value: current.particles,
                onChanged: enabled && current.style != SpectrumStyle.off
                    ? (checked) => onChanged(
                        (style: current.style, particles: checked == true))
                    : null,
                child: const Text('粒子效果'),
              ),
            ],
            builder: (context, controller, _) => IconButton(
              tooltip: enabled ? '频谱可视化' : '频谱可视化（仅共享模式）',
              isSelected: current.style != SpectrumStyle.off && enabled,
              onPressed: enabled
                  ? () =>
                      controller.isOpen ? controller.close() : controller.open()
                  : null,
              icon: const Icon(Symbols.equalizer),
              selectedIcon: Icon(Symbols.equalizer,
                  color: Theme.of(context).colorScheme.primary),
            ),
          );
        },
      );
}

class NowPlayingSpectrum extends StatelessWidget {
  const NowPlayingSpectrum({
    super.key,
    required this.options,
    required this.exclusive,
    required this.positions,
    required this.playerStates,
    required this.readSpectrum,
    required this.fallback,
    required this.cover,
  });

  final ValueListenable<SpectrumOptions> options;
  final ValueListenable<bool> exclusive;
  final Stream<double> positions;
  final Stream<PlayerState> playerStates;
  final double? Function(Float32List bins) readSpectrum;
  final Widget fallback;
  final SpectrumCoverGeometry cover;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([options, exclusive]),
        child: fallback,
        builder: (context, child) {
          final current = options.value;
          if (exclusive.value || current.style == SpectrumStyle.off) {
            return child!;
          }
          return _SpectrumSurface(
            options: current,
            positions: positions,
            playerStates: playerStates,
            readSpectrum: readSpectrum,
            cover: cover,
          );
        },
      );
}

class _SpectrumSurface extends StatefulWidget {
  const _SpectrumSurface({
    required this.options,
    required this.positions,
    required this.playerStates,
    required this.readSpectrum,
    required this.cover,
  });

  final SpectrumOptions options;
  final Stream<double> positions;
  final Stream<PlayerState> playerStates;
  final double? Function(Float32List bins) readSpectrum;
  final SpectrumCoverGeometry cover;

  @override
  State<_SpectrumSurface> createState() => _SpectrumSurfaceState();
}

class _SpectrumSurfaceState extends State<_SpectrumSurface>
    with WidgetsBindingObserver {
  final _bins = Float32List(BassPlayer.spectrumBinCount);
  final _motion = _SpectrumMotion();
  StreamSubscription<double>? _positions;
  StreamSubscription<PlayerState>? _playerStates;
  bool _pageVisible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _pageVisible =
        (ModalRoute.isCurrentOf(context) ?? true) && TickerMode.of(context);
    _watchPlayback();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _watchPlayback();

  void _watchPlayback() {
    final state = WidgetsBinding.instance.lifecycleState;
    if (!_pageVisible ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _unsubscribe();
      _motion.clear();
      return;
    }
    // Reuse the player's existing 33 ms tick. No separate animation timer.
    _positions ??= widget.positions.listen((_) {
      if (widget.options.style.surroundsCover && widget.cover.value == null) {
        _motion.clear();
        return;
      }
      final rate = widget.readSpectrum(_bins);
      if (rate == null) {
        _motion.clear();
      } else {
        _motion.update(_bins, rate);
      }
    });
    _playerStates ??= widget.playerStates.listen((state) {
      if (state != PlayerState.playing) _motion.clear();
    });
  }

  void _unsubscribe() {
    unawaited(_positions?.cancel());
    unawaited(_playerStates?.cancel());
    _positions = null;
    _playerStates = null;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _unsubscribe();
    _motion.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IgnorePointer(
      child: ColoredBox(
        color: scheme.secondaryContainer,
        child: RepaintBoundary(
          child: CustomPaint(
            painter: _SpectrumPainter(_motion, widget.options,
                scheme.onSecondaryContainer, widget.cover),
            willChange: true,
          ),
        ),
      ),
    );
  }
}

class _SpectrumMotion extends ChangeNotifier {
  static const _bandCount = 48;
  final levels = Float32List(_bandCount);
  final mid = Float32List(_bandCount);
  final slow = Float32List(_bandCount);
  final peaks = Float32List(_bandCount);
  final _edges = Int32List(_bandCount + 1);
  double _rate = 0;
  int frame = 0;
  bool hasSignal = false;

  void update(Float32List bins, double rate) {
    if (_rate != rate) {
      _rate = rate;
      final binHz = rate / (2 * bins.length);
      final first = (45 / binHz).clamp(1.0, bins.length - 1.0);
      final end = (16000 / binHz + 1).clamp(first + 1, bins.length.toDouble());
      // Log-spaced bands keep most of the canvas useful on high-rate FLACs.
      for (var i = 0; i <= _bandCount; i++) {
        _edges[i] = (first * math.pow(end / first, i / _bandCount)).round();
      }
    }

    var active = false;
    for (var i = 0; i < _bandCount; i++) {
      final start = math.min(_edges[i], bins.length - 1);
      final end = math.max(start + 1, _edges[i + 1]);
      var peak = 0.0;
      for (var j = start; j < end; j++) {
        final bin = bins[j];
        if (bin.isFinite && bin > peak) peak = bin;
      }
      // Map -60 dB to silence; fast attack and slower decay reduce flicker.
      final target = peak <= 0.001
          ? 0.0
          : (1 + math.log(peak) / math.log(1000)).clamp(0.0, 1.0);
      final previous = levels[i];
      final level =
          previous + (target - previous) * (target > previous ? .7 : .25);
      levels[i] = level < .006 ? 0 : level;
      mid[i] += (levels[i] - mid[i]) * .26;
      slow[i] += (mid[i] - slow[i]) * .16;
      peaks[i] = math.max(levels[i], peaks[i] - .022);
      active |= levels[i] > 0 || slow[i] > .006 || peaks[i] > 0;
    }
    if (active || hasSignal) {
      hasSignal = active;
      frame++;
      notifyListeners();
    }
  }

  void clear() {
    if (!hasSignal) return;
    for (final values in [levels, mid, slow, peaks]) {
      values.fillRange(0, values.length, 0);
    }
    hasSignal = false;
    notifyListeners();
  }
}

// Two symmetric columns per band. Each line needs two (x, y) pairs.
class _LineBatch {
  final _data = Float32List(_SpectrumMotion._bandCount * 2 * 4);
  int _used = 0;

  void add(double x1, double y1, double x2, double y2) {
    _data[_used++] = x1;
    _data[_used++] = y1;
    _data[_used++] = x2;
    _data[_used++] = y2;
  }

  void draw(Canvas canvas, Paint paint) {
    if (_used == 0) return;
    canvas.drawRawPoints(
        PointMode.lines,
        _used == _data.length
            ? _data
            : Float32List.sublistView(_data, 0, _used),
        paint);
    _used = 0;
  }
}

class _SpectrumPainter extends CustomPainter {
  _SpectrumPainter(this.motion, this.options, this.ink, this.cover)
      : super(repaint: Listenable.merge([motion, cover]));

  final _SpectrumMotion motion;
  final SpectrumOptions options;
  final Color ink;
  final SpectrumCoverGeometry cover;
  final _dot = Paint();
  late final _bars = _LineBatch();
  late final _accents = _LineBatch();
  static final _directions = List.generate(_SpectrumMotion._bandCount, (i) {
    final angle = (i / _SpectrumMotion._bandCount - .25) * math.pi * 2;
    return Offset(math.cos(angle), math.sin(angle));
  }, growable: false);
  late final _points =
      List<Offset>.filled(_SpectrumMotion._bandCount, Offset.zero);
  final _gradients = <(int, int), Paint>{};
  Size? _paintSize;
  late final _peak = Paint()
    ..color = ink.withAlpha(93)
    ..strokeCap = StrokeCap.round;
  late final _ringLine = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.2
    ..color = ink.withAlpha(30);
  late final _ringBar = Paint()..strokeCap = StrokeCap.round;
  late final _outline = Paint()..style = PaintingStyle.stroke;
  late final _fill = Paint();

  @override
  void paint(Canvas canvas, Size size) {
    if (!motion.hasSignal || size.isEmpty) return;
    if (size != _paintSize) {
      _paintSize = size;
      _gradients.clear();
    }
    switch (options.style) {
      case SpectrumStyle.off:
        return;
      case SpectrumStyle.bars:
      case SpectrumStyle.mirror:
        _columns(canvas, size, options.style == SpectrumStyle.mirror);
      case SpectrumStyle.circle:
      case SpectrumStyle.ripple:
        final bounds = cover.value;
        if (bounds != null && !bounds.rect.isEmpty) _ring(canvas, bounds);
      case SpectrumStyle.wave:
        _waves(canvas, size);
    }
  }

  // A painter has a fixed theme and style. Only a size change moves the fades.
  Paint _fade(double start, double end, int from, int to) => _gradients
      .putIfAbsent(
          (from, to),
          () => Paint()
            ..shader = LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [ink.withAlpha(from), ink.withAlpha(to)])
                .createShader(Rect.fromLTRB(0, start, 1, end)));

  void _columns(Canvas canvas, Size size, bool mirror) {
    final n = motion.levels.length;
    final step = size.width * .92 / (2 * n);
    final y = size.height * (mirror ? .57 : .815);
    final height = size.height * (mirror ? .32 : .38);
    final stroke = (step * .52).clamp(.8, 9.0);
    final bar = _fade(y - height, y, 116, mirror ? 50 : 15)
      ..strokeCap = StrokeCap.round
      ..strokeWidth = stroke;
    final echo = mirror
        ? (_fade(y, y + height * .54, 53, 0)
          ..strokeCap = StrokeCap.round
          ..strokeWidth = stroke)
        : null;
    final peak = _peak..strokeWidth = math.min(stroke, 3.0);
    if (mirror) {
      final axis = Rect.fromCenter(
          center: Offset(size.width / 2, y),
          width: size.width * .94,
          height: 10);
      canvas.drawRect(
          axis,
          _gradients.putIfAbsent(
              (0, 0),
              () => Paint()
                ..shader = LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      ink.withAlpha(0),
                      ink.withAlpha(28),
                      ink.withAlpha(0)
                    ]).createShader(axis)));
    }
    for (var i = 0; i < n * 2; i++) {
      final band = i < n ? n - i - 1 : i - n;
      final level = motion.levels[band];
      final x = size.width * .04 + (i + .5) * step;
      if (!mirror && motion.peaks[band] > .025) {
        final top = y - height * motion.peaks[band] - stroke * .65 - 4;
        _accents.add(x - stroke * .22, top, x + stroke * .22, top);
      }
      if (level == 0) continue;
      _bars.add(x, y, x, y - height * level);
      if (mirror) {
        final sway = math.sin(motion.frame * .09 + band * .4) *
            step *
            .25 *
            (i < n ? -1 : 1);
        _accents.add(x, y, x + sway, y + height * level * .54);
      }
    }
    _bars.draw(canvas, bar);
    _accents.draw(canvas, echo ?? peak);
    if (!options.particles) return;
    for (var i = 0; i < n * 2; i += 4) {
      final level = motion.levels[i < n ? n - i - 1 : i - n];
      final tip =
          Offset(size.width * .04 + (i + .5) * step, y - height * level);
      _particle(canvas, i ~/ 4, tip, const Offset(0, -1), level,
          size.shortestSide * .07);
    }
  }

  // Average pairs so both halves display the entire frequency range.
  double _fold(Float32List values, int i) {
    final j = math.min(i, values.length - i) * 2;
    return (values[math.max(0, j - 1)] +
            values[math.min(j, values.length - 1)]) *
        .5;
  }

  void _ring(Canvas canvas, SpectrumCoverBounds bounds) {
    final center = bounds.rect.center;
    final side = bounds.rect.shortestSide;
    final bass = (motion.mid[0] + motion.mid[2] + motion.mid[4]) / 3;
    final radius =
        side * (SpectrumRing.innerRadius(bounds.round) + bass * .014);
    // Reserve space for the rounded stroke ends. Particles use the remaining
    // gap outside each individual tip.
    final limit = (bounds.availableRadius / side -
            SpectrumRing.innerRadius(bounds.round) -
            .035)
        .clamp(0.0, SpectrumRing.maxLength);
    if (limit == 0) return;
    final n = motion.levels.length;
    final wave = options.style == SpectrumStyle.ripple;
    final bar = _ringBar..strokeWidth = (side * .036).clamp(1.0, 10.0);
    canvas.drawCircle(center, radius, _ringLine);
    for (var layer = wave ? 0 : 1; layer <= 1; layer++) {
      final front = layer == 1;
      final values = front ? motion.levels : motion.slow;
      for (var i = 0; i < n; i++) {
        final dir = _directions[i];
        final level = _fold(values, i);
        final root = center + dir * radius;
        final extension = side * SpectrumRing.extension(level, limit);
        final tip = root + dir * extension;
        if (wave) {
          _points[i] = tip;
        } else if (level > 0) {
          bar.color = ink.withAlpha((45 + level * 86).round());
          canvas.drawLine(root, tip, bar);
        }
        if (front && i.isEven) {
          final room = bounds.availableRadius - radius - extension;
          _particle(canvas, i ~/ 2, tip, dir, level,
              math.min(side * SpectrumRing.drift, room * .72));
        }
      }
      if (wave) {
        final path = _smooth(_points, closed: true);
        canvas.drawPath(
            path,
            _outline
              ..strokeWidth = front ? 2.4 : 1.6
              ..color = ink.withAlpha(front ? 112 : 55));
        path
          ..fillType = PathFillType.evenOdd
          ..addOval(Rect.fromCircle(center: center, radius: radius));
        canvas.drawPath(path, _fill..color = ink.withAlpha(front ? 19 : 12));
      }
    }
  }

  void _waves(Canvas canvas, Size size) {
    final base = size.height * .825;
    final height = size.height * .34;
    for (var k = 0; k < 3; k++) {
      final values =
          switch (k) { 0 => motion.slow, 1 => motion.mid, _ => motion.levels };
      for (var i = 0; i < values.length; i++) {
        final t = i / (values.length - 1);
        final phase =
            t * math.pi * 5 + k * 2.1 - motion.frame * (.035 + .009 * k);
        final sample =
            (i + 3 * math.sin(phase * .5)).clamp(0.0, values.length - 1.0);
        final band = sample.floor();
        final level = values[band] +
            (values[math.min(values.length - 1, band + 1)] - values[band]) *
                (sample - band);
        final amp = level * (.74 + .26 * math.sin(phase)) * (1 - k * .115);
        final point = Offset(t * size.width, base - height * amp);
        _points[i] = point;
        if (k == 2 && i.isEven) {
          _particle(
              canvas, i ~/ 2, point, const Offset(0, -1), level, height * .22);
        }
      }
      final path = _smooth(_points, closed: false);
      canvas.drawPath(
          path,
          _outline
            ..strokeWidth = 1 + k * .5
            ..color = ink.withAlpha(32 + k * 19));
      path
        ..lineTo(size.width, base)
        ..lineTo(0, base)
        ..close();
      canvas.drawPath(path, _fade(base - height, base, 47 + k * 17, 0));
    }
  }

  Path _smooth(List<Offset> points, {required bool closed}) {
    final start = closed ? (points.last + points.first) * .5 : points.first;
    final path = Path()..moveTo(start.dx, start.dy);
    for (var i = 0; i < points.length; i++) {
      final p = points[i];
      final next = i + 1 < points.length
          ? points[i + 1]
          : closed
              ? points.first
              : p;
      path.quadraticBezierTo(
          p.dx, p.dy, (p.dx + next.dx) * .5, (p.dy + next.dy) * .5);
    }
    if (closed) path.close();
    return path;
  }

  void _particle(Canvas canvas, int i, Offset tip, Offset dir, double level,
      double distance) {
    if (!options.particles || level <= .07) return;
    final age = (motion.frame * (.016 + (i % 5) * .004) + i * .137) % 1;
    final tangent = Offset(-dir.dy, dir.dx);
    final dot = tip +
        dir * (distance * age) +
        tangent * ((i % 3 - 1) * distance * .3 * age);
    _dot.color = ink.withAlpha((145 * level * (1 - age)).round());
    canvas.drawCircle(dot,
        math.min(distance * .32, 1.7 + level * 2.8) * (1 - age * .45), _dot);
  }

  @override
  bool shouldRepaint(_SpectrumPainter oldDelegate) =>
      motion != oldDelegate.motion ||
      options != oldDelegate.options ||
      ink != oldDelegate.ink ||
      cover != oldDelegate.cover;
}

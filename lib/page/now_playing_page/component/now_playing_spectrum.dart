import 'dart:async';
import 'dart:ui' show PointMode;
import 'dart:math' as math;

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/runtime_diagnostic_log.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:flex_color_picker/flex_color_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'immersive_stage.dart';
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
  static double extension(double level, double limit, [double scale = 1]) {
    final ceiling = maxLength * scale;
    final boosted = ceiling * level * (1 + .24 * (1 - level));
    if (limit >= ceiling || boosted <= limit * .5) return boosted;
    final knee = limit * .5;
    final t = (boosted - knee) / (ceiling - knee);
    return knee + (boosted - knee) / (1 + t * (ceiling / knee - 2));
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

Future<SpectrumSettings?> _configure(
    BuildContext context, SpectrumSettings current) {
  var data = current.toMap();
  return showDialog<SpectrumSettings>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, change) {
            void set(String key, Object value) =>
                change(() => data[key] = value);
            Widget slider(
                String key, String label, int min, int max, int step) {
              final value = data[key] as int;
              return Row(children: [
                Text(label),
                Expanded(
                    child: Slider(
                        min: min.toDouble(),
                        max: max.toDouble(),
                        value: value.toDouble(),
                        divisions: (max - min) ~/ step,
                        onChanged: (v) => set(key, v.round()))),
                SizedBox(
                    width: 48,
                    child: Text(key == 'density' ? '$value' : '$value%',
                        textAlign: TextAlign.end))
              ]);
            }

            return AlertDialog(
                scrollable: true,
                title: const Text('频谱高级设置'),
                content: SizedBox(
                    width: 390,
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      slider('height', '频谱高度', 40, 180, 5),
                      slider('density', '频谱密度', 24, 72, 12),
                      slider('gain', '灵敏度', 50, 200, 5),
                      slider('smoothing', '平滑程度', 0, 100, 5),
                      slider('opacity', '不透明度', 10, 150, 5),
                      Row(children: [
                        const Text('颜色模式'),
                        const Spacer(),
                        DropdownButton<String>(
                            value: data['palette'] as String,
                            items: [
                              for (final v in SpectrumPalette.values)
                                DropdownMenuItem(
                                    value: v.name, child: Text(v.label))
                            ],
                            onChanged: (v) => set('palette', v!))
                      ]),
                      if (data['palette'] == 'custom')
                        ColorPicker(
                            color: Color(data['color'] as int),
                            onColorChanged: (v) => set('color', v.toARGB32()),
                            pickersEnabled: const {
                              ColorPickerType.primary: false,
                              ColorPickerType.accent: false,
                              ColorPickerType.wheel: true
                            }),
                      Row(children: [
                        const Text('帧率上限'),
                        const Spacer(),
                        SegmentedButton<int>(segments: const [
                          ButtonSegment(value: 15, label: Text('15 FPS')),
                          ButtonSegment(value: 30, label: Text('30 FPS'))
                        ], selected: {
                          data['fps'] as int
                        }, onSelectionChanged: (v) => set('fps', v.first))
                      ]),
                      for (final item in [
                        ('peaks', '柱状图峰值'),
                        ('symmetric', '柱状图、镜像与环形对称排列')
                      ])
                        SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: Text(item.$2),
                            value: data[item.$1] as bool,
                            onChanged: (v) => set(item.$1, v)),
                    ])),
                actions: [
                  TextButton(
                      onPressed: () =>
                          change(() => data = const SpectrumSettings().toMap()),
                      child: const Text('恢复默认')),
                  TextButton(
                      onPressed: () => Navigator.pop(context),
                      child: const Text('取消')),
                  FilledButton(
                      onPressed: () => Navigator.pop(
                          context, SpectrumSettings.fromMap(data)),
                      child: const Text('应用'))
                ]);
          }));
}

class SpectrumMenu extends StatelessWidget {
  const SpectrumMenu({
    super.key,
    required this.visual,
    required this.options,
    required this.exclusive,
    required this.onVisual,
    required this.onChanged,
  });

  final ValueListenable<SpectrumSettings> visual;
  final ValueListenable<SpectrumOptions> options;
  final ValueListenable<bool> exclusive;
  final ValueChanged<SpectrumSettings> onVisual;
  final ValueChanged<SpectrumOptions> onChanged;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([options, exclusive, visual]),
        builder: (context, _) {
          final current = options.value;
          final enabled = !exclusive.value;
          return MenuAnchor(
            onOpen: ImmersiveStage.menuEvent(context, true),
            onClose: ImmersiveStage.menuEvent(context, false),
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
              CheckboxMenuButton(
                  value: visual.value.stars,
                  onChanged: enabled
                      ? (v) => onVisual(SpectrumSettings.fromMap(
                          {...visual.value.toMap(), 'stars': v}))
                      : null,
                  child: const Text('粒子星海')),
              MenuItemButton(
                  leadingIcon: const Icon(Icons.tune),
                  onPressed: enabled
                      ? () async {
                          final result =
                              await _configure(context, visual.value);
                          if (context.mounted && result != null) {
                            onVisual(result);
                          }
                        }
                      : null,
                  child: const Text('高级设置')),
            ],
            builder: (context, controller, _) => IconButton(
              tooltip: enabled ? '频谱可视化' : '频谱可视化（仅共享模式）',
              isSelected:
                  (current.style != SpectrumStyle.off || visual.value.stars) &&
                      enabled,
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
    this.pulse = false,
    required this.visual,
    required this.options,
    required this.exclusive,
    required this.positions,
    required this.playerStates,
    required this.readSpectrum,
    required this.fallback,
    required this.cover,
  });

  final bool pulse;
  final ValueListenable<SpectrumSettings> visual;
  final ValueListenable<SpectrumOptions> options;
  final ValueListenable<bool> exclusive;
  final Stream<double> positions;
  final Stream<PlayerState> playerStates;
  final double? Function(Float32List bins) readSpectrum;
  final Widget fallback;
  final SpectrumCoverGeometry cover;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge([options, exclusive, visual]),
        child: fallback,
        builder: (context, child) {
          final current = options.value;
          if (exclusive.value ||
              (current.style == SpectrumStyle.off &&
                  !visual.value.stars &&
                  !pulse)) {
            return child!;
          }
          return _SpectrumSurface(
            key: ValueKey(visual.value.density),
            pulse: pulse,
            visual: visual.value,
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
    super.key,
    required this.pulse,
    required this.visual,
    required this.options,
    required this.positions,
    required this.playerStates,
    required this.readSpectrum,
    required this.cover,
  });

  final bool pulse;
  final SpectrumSettings visual;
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
  late final _motion = _SpectrumMotion(widget.visual.density);
  final _clock = Stopwatch()..start();
  int _nextReport = 0;
  int _last = -1, _coolUntil = 0;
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
      final now = _clock.elapsedMilliseconds;
      final gap = now - _last;
      if (_last >= 0 && gap > 250) _coolUntil = now + 3000;
      final slow = widget.visual.fps == 15 || now < _coolUntil;
      if (_last >= 0 && slow && gap < 60) return;
      _last = now;
      if (!widget.pulse &&
          !widget.visual.stars &&
          widget.options.style.surroundsCover &&
          widget.cover.value == null) {
        _motion.clear();
        return;
      }
      final rate = widget.readSpectrum(_bins);
      final elapsed = _clock.elapsedMilliseconds - now;
      if (elapsed >= 12) _coolUntil = now + elapsed + 3000;
      if (elapsed >= 100 && now >= _nextReport) {
        _nextReport = now + 5000;
        unawaited(RuntimeDiagnosticLog.instance.record(
            '[slow FFT] elapsed=${elapsed}ms; style=${widget.options.style.name}'));
      }
      if (rate == null) {
        _motion.clear();
      } else {
        _motion.update(_bins, rate, widget.visual, slow ? 2 : 1);
      }
    });
    _playerStates ??= widget.playerStates.listen((state) {
      if (state != PlayerState.playing) {
        _last = -1;
        _motion.clear();
      }
    });
  }

  void _unsubscribe() {
    _last = -1;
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
      child: RepaintBoundary(
        child: CustomPaint(
          painter: _SpectrumPainter(_motion, widget.options, widget.visual,
              scheme, widget.cover, widget.pulse),
          willChange: true,
        ),
      ),
    );
  }
}

class _SpectrumMotion extends ChangeNotifier {
  _SpectrumMotion(this._bandCount);
  final int _bandCount;
  late final levels = Float32List(_bandCount);
  late final mid = Float32List(_bandCount);
  late final slow = Float32List(_bandCount);
  late final peaks = Float32List(_bandCount);
  late final _edges = Int32List(_bandCount + 1);
  double _rate = 0;
  int frame = 0;
  bool hasSignal = false;

  double travel = 0;
  void update(
      Float32List bins, double rate, SpectrumSettings settings, int ticks) {
    final response = 1.5 - settings.smoothing / 100;
    double filter(double factor) {
      final a = (factor * response).clamp(.0, 1.0);
      return ticks == 1 ? a : a * (2 - a);
    }

    final attack = filter(.7),
        release = filter(.25),
        middle = filter(.26),
        tail = filter(.16);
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
          : ((1 + math.log(peak) / math.log(1000)) * settings.gain / 100)
              .clamp(0.0, 1.0);
      final previous = levels[i];
      final level = previous +
          (target - previous) * (target > previous ? attack : release);
      levels[i] = level < .006 ? 0 : level;
      mid[i] += (levels[i] - mid[i]) * middle;
      slow[i] += (mid[i] - slow[i]) * tail;
      peaks[i] = math.max(levels[i], peaks[i] - .022 * ticks);
      active |= levels[i] > 0 || slow[i] > .006 || peaks[i] > 0;
    }
    if (active || hasSignal) {
      hasSignal = active;
      frame += ticks;
      travel = (travel + ticks * (.0007 + .004 * mid[2])) % 1;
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
  final _data = Float32List(72 * 2 * 4);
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
  _SpectrumPainter(this.motion, this.options, this.visual, this.scheme,
      this.cover, this.pulse)
      : super(repaint: Listenable.merge([motion, cover]));

  final _SpectrumMotion motion;
  final bool pulse;
  final SpectrumSettings visual;
  final SpectrumOptions options;
  final ColorScheme scheme;
  late final Color ink = switch (visual.palette) {
    SpectrumPalette.custom => Color(visual.color),
    SpectrumPalette.mono => scheme.secondaryContainer.computeLuminance() > .45
        ? Colors.black
        : Colors.white,
    _ => scheme.onSecondaryContainer
  };
  late final List<Color> colors = switch (visual.palette) {
    SpectrumPalette.duo => [ink, scheme.tertiary],
    SpectrumPalette.rainbow => const [
        Color(0xffed536c),
        Color(0xffffa22b),
        Color(0xff2cb596),
        Color(0xff3782ff),
        Color(0xffa05bd7)
      ],
    _ => [ink]
  };
  int _alpha(int alpha) => (alpha * visual.opacity / 100).round().clamp(0, 255);
  Color _tone(int alpha) => ink.withAlpha(_alpha(alpha));
  final _shaderRects = <Paint, Rect>{};
  Paint _tint(Paint paint, Rect rect) {
    if (colors.length > 1 && _shaderRects[paint] != rect) {
      _shaderRects[paint] = rect;
      paint.shader = LinearGradient(colors: colors).createShader(rect);
    }
    return paint;
  }

  final SpectrumCoverGeometry cover;
  final _dot = Paint();
  late final _bars = _LineBatch();
  late final _accents = _LineBatch();
  late final _directions = List.generate(motion.levels.length, (i) {
    final angle = (i / motion.levels.length - .25) * math.pi * 2;
    return Offset(math.cos(angle), math.sin(angle));
  }, growable: false);
  late final _points = List<Offset>.filled(motion.levels.length, Offset.zero);
  final _gradients = <(int, int), Paint>{};
  Size? _paintSize;
  late final _peak = Paint()
    ..color = _tone(93)
    ..strokeCap = StrokeCap.round;
  late final _ringLine = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 1.2
    ..color = _tone(30);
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
    if (pulse) {
      final energy = (motion.mid[0] + motion.mid[3] + motion.mid[6]) / 3;
      canvas.drawColor(
          scheme.primary.withAlpha((energy * 45).round()), BlendMode.srcOver);
    }
    if (visual.stars) _stars(canvas, size);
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
      case SpectrumStyle.frame:
      case SpectrumStyle.sides:
        final bounds = cover.value;
        if (bounds != null && !bounds.rect.isEmpty) {
          _surround(canvas, size, bounds);
        }
      case SpectrumStyle.wave:
        _waves(canvas, size);
    }
  }

  // A painter has a fixed theme and style. Only a size change moves the fades.
  Paint _fade(double start, double end, int from, int to) =>
      _gradients.putIfAbsent(
          (from, to),
          () => Paint()
            ..shader = LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: colors.length == 1
                        ? [_tone(from), _tone(to)]
                        : [
                            for (var i = 0; i < colors.length; i++)
                              colors[i].withAlpha(_alpha(
                                  (from + (to - from) * i / (colors.length - 1))
                                      .round()))
                          ])
                .createShader(Rect.fromLTRB(0, start, 1, end)));

  void _columns(Canvas canvas, Size size, bool mirror) {
    final n = motion.levels.length;
    final step = size.width * .92 / (2 * n);
    final y = size.height * (mirror ? .57 : .815);
    final height = size.height * (mirror ? .32 : .38) * visual.height / 100;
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
                        colors: [_tone(0), _tone(28), _tone(0)])
                    .createShader(axis)));
    }
    for (var i = 0; i < n * 2; i++) {
      final band = visual.symmetric ? (i < n ? n - i - 1 : i - n) : i ~/ 2;
      final level = motion.levels[band];
      final x = size.width * .04 + (i + .5) * step;
      if (!mirror && visual.peaks && motion.peaks[band] > .025) {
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
      final level = motion
          .levels[visual.symmetric ? (i < n ? n - i - 1 : i - n) : i ~/ 2];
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
        .clamp(0.0, SpectrumRing.maxLength * visual.height / 100);
    if (limit == 0) return;
    final n = motion.levels.length;
    final wave = options.style == SpectrumStyle.ripple;
    final bar = _tint(_ringBar, bounds.rect.inflate(side * .22))
      ..strokeWidth = (side * .036).clamp(1.0, 10.0);
    if (wave) {
      _tint(_outline, bounds.rect);
      _tint(_fill, bounds.rect);
    }
    canvas.drawCircle(center, radius, _ringLine);
    for (var layer = wave ? 0 : 1; layer <= 1; layer++) {
      final front = layer == 1;
      final values = front ? motion.levels : motion.slow;
      for (var i = 0; i < n; i++) {
        final dir = _directions[i];
        final level = visual.symmetric ? _fold(values, i) : values[i];
        final root = center + dir * radius;
        final extension =
            side * SpectrumRing.extension(level, limit, visual.height / 100);
        final tip = root + dir * extension;
        if (wave) {
          _points[i] = tip;
        } else if (level > 0) {
          bar.color = _tone((45 + level * 86).round());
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
              ..color = _tone(front ? 112 : 55));
        path
          ..fillType = PathFillType.evenOdd
          ..addOval(Rect.fromCircle(center: center, radius: radius));
        canvas.drawPath(path, _fill..color = _tone(front ? 19 : 12));
      }
    }
  }

  void _stars(Canvas canvas, Size size) {
    final center =
        cover.value?.rect.center ?? Offset(size.width * .3, size.height * .5);
    final n = motion.mid.length;
    final light = motion.mid[n ~/ 2], spark = motion.levels[n * 3 ~/ 4];
    for (var i = 0; i < 80; i++) {
      // Keep radius independent of the golden-angle directions.
      final age = (i * .41421356 + motion.travel) % 1;
      final angle = i * 2.39996;
      final p =
          center + Offset.fromDirection(angle, age * size.longestSide * .75);
      if (p.dx < 0 || p.dy < 0 || p.dx >= size.width || p.dy >= size.height) {
        continue;
      }
      final fade = (1.2 - p.dx / size.width * 1.45).clamp(.18, 1.0);
      final glint =
          spark * math.pow(math.max(0.0, math.sin(i + motion.frame * .14)), 6);
      _dot.color = _tone(
          ((68 + 96 * light + 86 * glint) * fade * math.sin(age * math.pi))
              .round());
      canvas.drawCircle(p, .9 + i % 4 * .38 + glint, _dot);
    }
  }

  Rect? _track;
  final _rays = <(Offset, Offset)>[];
  void _surround(Canvas canvas, Size size, SpectrumCoverBounds bounds) {
    final rect = bounds.rect;
    final side = rect.shortestSide;
    final center = rect.center;
    final n = motion.levels.length;
    final sides = options.style == SpectrumStyle.sides;
    final gap = side * .05;
    final track = rect.inflate(gap);
    final space = [
      bounds.availableRadius,
      center.dx,
      size.width - center.dx,
      if (!sides) center.dy,
      if (!sides) size.height - center.dy
    ].reduce(math.min);
    final room = math.min(side * .34, space - track.width / 2);
    if (room <= 2) return;
    final radius = Radius.circular(side * .09);
    if (!sides) {
      if (_track != track) {
        _track = track;
        _rays.clear();
        final metric = (Path()
              ..addRRect(RRect.fromRectAndRadius(track, radius)))
            .computeMetrics()
            .first;
        for (int i = 0; i < n * 2; i++) {
          final tangent =
              metric.getTangentForOffset(metric.length * (i + .5) / (2 * n))!;
          final v = tangent.vector;
          final normal = Offset(v.dy, -v.dx);
          final delta = tangent.position - center;
          _rays.add((
            tangent.position,
            normal.dx * delta.dx + normal.dy * delta.dy < 0 ? -normal : normal
          ));
        }
      }
      canvas.drawRRect(RRect.fromRectAndRadius(track, radius), _ringLine);
    }
    final stroke =
        math.min(room * .32, (side / n * (sides ? .48 : 1.03)).clamp(1.0, 9.0));
    final length = (room - stroke) * math.min(1.0, visual.height / 140);
    final paint = _tint(_ringBar, track.inflate(room))
      ..strokeWidth = stroke
      ..color = _tone(105);
    for (int i = 0; i < 2 * n; i++) {
      final j = i % n;
      final band = sides ? j : (visual.symmetric && i >= n ? n - 1 - j : j);
      final level = motion.levels[band];
      if (level <= 0) continue;
      final (root, dir) = sides
          ? (
              Offset(i < n ? track.left : track.right,
                  rect.top + (j + .5) * side / n),
              Offset(i < n ? -1 : 1, 0)
            )
          : _rays[i];
      final tip = root + dir * (length * level);
      _bars.add(root.dx, root.dy, tip.dx, tip.dy);
      if (i % 4 == 0) {
        _particle(canvas, i ~/ 4, tip, dir, level,
            math.min(room * .22, room - length * level));
      }
    }
    _bars.draw(canvas, paint);
  }

  void _waves(Canvas canvas, Size size) {
    _tint(_outline, Offset.zero & size);
    final base = size.height * .825;
    final height = size.height * .34 * visual.height / 100;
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
            ..color = _tone(32 + k * 19));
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
    if (!options.particles || level <= .07 || distance <= 0) return;
    final age = (motion.frame * (.016 + (i % 5) * .004) + i * .137) % 1;
    final tangent = Offset(-dir.dy, dir.dx);
    final dot = tip +
        dir * (distance * age) +
        tangent * ((i % 3 - 1) * distance * .3 * age);
    _dot.color = _tone((145 * level * (1 - age)).round());
    canvas.drawCircle(dot,
        math.min(distance * .32, 1.7 + level * 2.8) * (1 - age * .45), _dot);
  }

  @override
  bool shouldRepaint(_SpectrumPainter oldDelegate) =>
      pulse != oldDelegate.pulse ||
      motion != oldDelegate.motion ||
      options != oldDelegate.options ||
      visual != oldDelegate.visual ||
      scheme != oldDelegate.scheme ||
      cover != oldDelegate.cover;
}

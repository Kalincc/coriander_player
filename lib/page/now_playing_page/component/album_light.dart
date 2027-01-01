import 'dart:async';
import 'dart:math' as math;

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:flutter/material.dart';
import 'immersive_stage.dart';

class SceneMenu extends StatelessWidget {
  const SceneMenu({super.key, required this.pref, required this.save});
  final NowPlayingPagePreference pref;
  final VoidCallback save;
  @override
  Widget build(BuildContext context) => ListenableBuilder(
      listenable:
          Listenable.merge([pref.backdrop, pref.autoHide, pref.showClock]),
      builder: (context, _) => MenuAnchor(
          onOpen: ImmersiveStage.menuEvent(context, true),
          onClose: ImmersiveStage.menuEvent(context, false),
          menuChildren: [
            for (final mode in PlaybackBackdrop.values)
              MenuItemButton(
                  leadingIcon: Icon(mode == pref.backdrop.value
                      ? Icons.check
                      : Icons.circle_outlined),
                  onPressed: () {
                    pref.backdrop.value = mode;
                    save();
                  },
                  child: Text(mode.label)),
            const Divider(height: 1),
            CheckboxMenuButton(
                value: pref.autoHide.value,
                onChanged: (v) {
                  pref.autoHide.value = v == true;
                  save();
                },
                child: const Text('3 秒无操作自动隐藏播放栏')),
            CheckboxMenuButton(
                value: pref.showClock.value,
                onChanged: pref.autoHide.value
                    ? (v) {
                        pref.showClock.value = v == true;
                        save();
                      }
                    : null,
                child: const Text('沉浸时钟')),
          ],
          builder: (_, menu, __) => IconButton(
              tooltip: '播放背景与全屏',
              onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              icon: const Icon(Icons.gradient_rounded))));
}

class AlbumLight extends StatefulWidget {
  const AlbumLight(
      {super.key,
      required this.mode,
      required this.art,
      required this.states,
      required this.initialState});
  final PlaybackBackdrop mode;
  final Future<ImageProvider?>? art;
  final Stream<PlayerState> states;
  final PlayerState initialState;
  @override
  State<AlbumLight> createState() => _AlbumLightState();
}

class _AlbumLightState extends State<AlbumLight> with WidgetsBindingObserver {
  final _phase = ValueNotifier<double>(0);
  Timer? _timer;
  StreamSubscription<PlayerState>? _sub;
  late bool _playing;
  bool _visible = false;
  int _generation = 0;
  List<Color> _palette = const [];
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _subscribe();
    _load();
  }

  void _subscribe() {
    _playing = widget.initialState == PlayerState.playing;
    _sub = widget.states.listen((state) {
      _playing = state == PlayerState.playing;
      _sync();
    });
  }

  @override
  void didUpdateWidget(AlbumLight old) {
    super.didUpdateWidget(old);
    if (old.states != widget.states) {
      _sub?.cancel();
      _subscribe();
    }
    if (old.art != widget.art) _load();
    _sync();
  }

  Future<void> _load() async {
    final id = ++_generation;
    List<Color> colors = const [];
    try {
      final image = await widget.art;
      if (!mounted || id != _generation) return;
      if (image != null) {
        final values = await ThemeProvider.instance.paletteFor(image);
        colors = values.map(Color.new).toList(growable: false);
      }
    } catch (_) {/* Missing artwork uses the current scheme. */}
    if (mounted && id == _generation) setState(() => _palette = colors);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.of(context) &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        !MediaQuery.disableAnimationsOf(context);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();
  void _sync() {
    final state = WidgetsBinding.instance.lifecycleState;
    final active = _playing &&
        _visible &&
        state != AppLifecycleState.hidden &&
        state != AppLifecycleState.detached &&
        state != AppLifecycleState.paused;
    if (!active) {
      _timer?.cancel();
      _timer = null;
      return;
    }
    _timer ??= Timer.periodic(const Duration(milliseconds: 80),
        (_) => _phase.value = (_phase.value + math.pi / 250) % (2 * math.pi));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    _sub?.cancel();
    _phase.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = [
      ..._palette,
      scheme.primary,
      scheme.tertiary,
      scheme.secondary,
      scheme.primaryContainer
    ].take(4).toList();
    return IgnorePointer(
        child: RepaintBoundary(
            child: CustomPaint(
                painter: AlbumLightPainter(_phase, widget.mode, scheme, colors),
                willChange: _timer != null)));
  }
}

class AlbumLightPainter extends CustomPainter {
  AlbumLightPainter(this.phase, this.mode, this.scheme, this.colors)
      : super(repaint: phase);
  final ValueNotifier<double> phase;
  final PlaybackBackdrop mode;
  final ColorScheme scheme;
  final List<Color> colors;
  static const _field = Rect.fromLTWH(-1, -1, 2, 2);
  late final _lights = List.generate(4, (i) {
    final color = HSLColor.fromColor(colors[i]);
    final light = color
        .withSaturation(color.saturation.clamp(.38, .86))
        .withLightness(scheme.brightness == Brightness.dark ? .50 : .59)
        .toColor();
    final alpha = mode == PlaybackBackdrop.night
        ? 60
        : mode == PlaybackBackdrop.aurora
            ? 102
            : 88;
    return Paint()
      ..shader = RadialGradient(colors: [
        light.withAlpha(alpha),
        light.withAlpha(alpha ~/ 2),
        light.withAlpha(0)
      ], stops: const [
        0,
        .52,
        1
      ]).createShader(_field);
  });
  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final t = phase.value;
    final aurora = mode == PlaybackBackdrop.aurora;
    canvas.save();
    canvas.clipRect(Offset.zero & size);
    canvas.drawColor(
        mode == PlaybackBackdrop.night
            ? const Color(0xff0c101b)
            : scheme.secondaryContainer,
        BlendMode.srcOver);
    for (int i = 0; i < _lights.length; i++) {
      final a = t + i * math.pi * .5;
      final x = .45 + .38 * math.cos(a),
          y = .5 + .42 * math.sin(a * 2 + i * .8);
      canvas.save();
      canvas.translate(size.width * x, size.height * y);
      canvas.rotate(aurora ? -.46 + .22 * math.cos(a) : .38 * math.sin(a));
      canvas.scale(size.width * (aurora ? .89 : .69),
          size.height * (aurora ? .21 + .09 * math.sin(a) : .67));
      canvas.drawRect(_field, _lights[i]);
      canvas.restore();
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(AlbumLightPainter old) =>
      old.mode != mode ||
      old.scheme != scheme ||
      old.colors != colors ||
      old.phase != phase;
}

import 'dart:async';
import 'dart:ui' show PointerDeviceKind;
import 'package:flutter/material.dart';

class ImmersiveStage extends StatefulWidget {
  const ImmersiveStage(
      {super.key,
      required this.enabled,
      required this.fullscreen,
      required this.clock,
      required this.child});
  final bool enabled, fullscreen, clock;
  final Widget child;
  static bool hidden(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_Visibility>()?.hidden ??
      false;
  static VoidCallback? menuEvent(BuildContext context, bool open) {
    final stage = context.findAncestorStateOfType<ImmersiveStageState>();
    if (stage == null) return null;
    return () => stage._menu(context, open);
  }

  @override
  State<ImmersiveStage> createState() => ImmersiveStageState();
}

class ImmersiveStageState extends State<ImmersiveStage> {
  final _menus = <BuildContext>{};
  bool get hasMenu => _menus.any((context) => context.mounted);
  void _menu(BuildContext anchor, bool open) {
    if (!mounted) return;
    _menus.removeWhere((item) => !item.mounted);
    if (open) {
      _menus.add(anchor);
    } else {
      _menus.remove(anchor);
    }
    if (!_hidden || widget.fullscreen) _activity();
  }

  Timer? _timer;
  bool _hidden = false;
  int _pressed = 0;
  bool _current = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final current = ModalRoute.isCurrentOf(context) ?? true;
    if (current != _current) {
      _current = current;
      _reset();
    }
  }

  @override
  void didUpdateWidget(ImmersiveStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.enabled != oldWidget.enabled ||
        widget.fullscreen != oldWidget.fullscreen) {
      _reset();
    }
  }

  void _reset() {
    _hidden = false;
    _timer?.cancel();
    _timer = null;
    _pressed = 0;
    if (widget.enabled && _current) _activity();
  }

  void _activity() {
    if (!widget.enabled || !_current) return;
    if (_hidden) setState(() => _hidden = false);
    _timer?.cancel();
    _timer = Timer(const Duration(seconds: 3), () {
      if (!mounted || _pressed > 0) return;
      if (hasMenu) {
        _activity();
        return;
      }
      setState(() => _hidden = true);
    });
  }

  void _pageActivity(PointerEvent event) {
    // In a window, reading lyrics or browsing the queue shouldn't bring
    // back the transport. Touch and keyboard users have no hover target.
    if (_hidden &&
        !widget.fullscreen &&
        event.kind == PointerDeviceKind.mouse) {
      return;
    }
    _activity();
  }

  void _release(PointerEvent e) {
    if (_pressed > 0) _pressed--;
    _pageActivity(e);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Visibility(
      hidden: _hidden && widget.fullscreen,
      controlsHidden: _hidden,
      child: MouseRegion(
          cursor: _hidden && widget.fullscreen
              ? SystemMouseCursors.none
              : MouseCursor.defer,
          onHover: _pageActivity,
          child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (event) {
                _pressed++;
                _pageActivity(event);
              },
              onPointerMove: _pageActivity,
              onPointerUp: _release,
              onPointerCancel: _release,
              onPointerSignal: _pageActivity,
              child: Focus(
                  canRequestFocus: false,
                  onKeyEvent: (_, __) {
                    _activity();
                    return KeyEventResult.ignored;
                  },
                  child: Stack(fit: StackFit.expand, children: [
                    widget.child,
                    if (_hidden && widget.fullscreen && widget.clock)
                      const Positioned(
                          top: 26,
                          right: 36,
                          child: IgnorePointer(child: _Clock())),
                  ])))));
}

class _Visibility extends InheritedWidget {
  const _Visibility(
      {required this.hidden,
      required this.controlsHidden,
      required super.child});
  final bool hidden, controlsHidden;
  @override
  bool updateShouldNotify(_Visibility old) =>
      hidden != old.hidden || controlsHidden != old.controlsHidden;
}

class PlayerChrome extends StatelessWidget {
  const PlayerChrome({super.key, required this.child, this.controls = false});
  final Widget child;
  final bool controls;
  @override
  Widget build(BuildContext context) {
    final visibility =
        context.dependOnInheritedWidgetOfExactType<_Visibility>();
    final hidden =
        (controls ? visibility?.controlsHidden : visibility?.hidden) ?? false;
    final chrome = IgnorePointer(
        ignoring: hidden,
        child: ExcludeFocus(
            excluding: hidden,
            child: AnimatedOpacity(
                opacity: hidden ? 0 : 1,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 260),
                child: child)));
    if (!controls) return chrome;
    // Keep the reveal target in place even while its buttons ignore taps.
    void reveal(PointerEvent event) =>
        context.findAncestorStateOfType<ImmersiveStageState>()?._activity();
    return MouseRegion(
        onEnter: hidden ? reveal : null,
        onHover: hidden ? reveal : null,
        child: chrome);
  }
}

class _Clock extends StatefulWidget {
  const _Clock();
  @override
  State<_Clock> createState() => _ClockState();
}

class _ClockState extends State<_Clock> {
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _schedule();
  }

  void _schedule() {
    final now = DateTime.now();
    _timer = Timer(
        Duration(milliseconds: 60000 - now.second * 1000 - now.millisecond),
        () {
      setState(() {});
      _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final now = TimeOfDay.now();
    return Text(
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
        style: TextStyle(
            fontFamily: Theme.of(context).textTheme.titleLarge?.fontFamily,
            fontFeatures: const [FontFeature.tabularFigures()],
            fontWeight: FontWeight.w300,
            fontSize: 26,
            letterSpacing: 2,
            color: Theme.of(context)
                .colorScheme
                .onSecondaryContainer
                .withAlpha(175),
            decoration: TextDecoration.none));
  }
}

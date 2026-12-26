import 'dart:async';
import 'package:flutter/material.dart';

class ImmersiveStage extends StatefulWidget {
  const ImmersiveStage(
      {super.key,
      required this.enabled,
      required this.clock,
      required this.child});
  final bool enabled, clock;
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
    _activity();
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
    if (widget.enabled != oldWidget.enabled) _reset();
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

  void _release(PointerEvent e) {
    if (_pressed > 0) _pressed--;
    _activity();
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _Visibility(
      hidden: _hidden,
      child: MouseRegion(
          cursor: _hidden ? SystemMouseCursors.none : MouseCursor.defer,
          onHover: (_) => _activity(),
          child: Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (_) {
                _pressed++;
                _activity();
              },
              onPointerMove: (_) => _activity(),
              onPointerUp: _release,
              onPointerCancel: _release,
              onPointerSignal: (_) => _activity(),
              child: Focus(
                  canRequestFocus: false,
                  onKeyEvent: (_, __) {
                    _activity();
                    return KeyEventResult.ignored;
                  },
                  child: Stack(fit: StackFit.expand, children: [
                    widget.child,
                    if (_hidden && widget.clock)
                      const Positioned(
                          top: 26,
                          right: 36,
                          child: IgnorePointer(child: _Clock())),
                  ])))));
}

class _Visibility extends InheritedWidget {
  const _Visibility({required this.hidden, required super.child});
  final bool hidden;
  @override
  bool updateShouldNotify(_Visibility old) => hidden != old.hidden;
}

class PlayerChrome extends StatelessWidget {
  const PlayerChrome({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) {
    final hidden = ImmersiveStage.hidden(context);
    return IgnorePointer(
        ignoring: hidden,
        child: ExcludeFocus(
            excluding: hidden,
            child: AnimatedOpacity(
                opacity: hidden ? 0 : 1,
                duration: MediaQuery.disableAnimationsOf(context)
                    ? Duration.zero
                    : const Duration(milliseconds: 260),
                child: child)));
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

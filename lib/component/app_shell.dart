import 'dart:async';

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/mini_now_playing.dart';
import 'package:coriander_player/component/responsive_builder.dart';
import 'package:coriander_player/component/side_nav.dart';
import 'package:coriander_player/component/title_bar.dart';
import 'package:coriander_player/page/search_page/search_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.navigation,
    this.nowPlaying = const MiniNowPlaying(),
  });

  final StatefulNavigationShell navigation;
  final Widget nowPlaying;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell>
    with SingleTickerProviderStateMixin {
  final _query = TextEditingController();
  final _focus = FocusNode();
  final _pinned = AppPreference.instance.navigationPinned;
  late final AnimationController _slide;
  late final _width = _slide.drive(CurveTween(curve: Curves.easeOutCubic));
  Timer? _delay;
  bool _revealed = false;

  @override
  void initState() {
    super.initState();
    _revealed = _pinned.value;
    _slide = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
      value: _revealed ? 1 : 0,
    );
    _pinned.addListener(_pinChanged);
  }

  void _pinChanged() => _reveal(_pinned.value);

  void _reveal(bool show) {
    _delay?.cancel();
    setState(() => _revealed = show);
    if (show) {
      _slide.forward();
    } else {
      _slide.reverse();
    }
  }

  void _hover(bool inside) {
    _delay?.cancel();
    if (_pinned.value || inside == _revealed) return;
    _delay =
        Timer(Duration(milliseconds: inside ? 90 : 320), () => _reveal(inside));
  }

  @override
  void dispose() {
    _pinned.removeListener(_pinChanged);
    _delay?.cancel();
    _slide.dispose();
    _focus.dispose();
    _query.dispose();
    super.dispose();
  }

  void _select(int index) {
    _focus.unfocus();
    if (index != widget.navigation.currentIndex) {
      widget.navigation.goBranch(index);
    }
  }

  void _openSearch({bool selectAll = false, bool clear = false}) {
    if (clear || widget.navigation.currentIndex != searchBranch) {
      widget.navigation.goBranch(searchBranch, initialLocation: clear);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _focus.requestFocus();
      if (selectAll) {
        _query.selection =
            TextSelection(baseOffset: 0, extentOffset: _query.text.length);
      }
    });
    // Ctrl+F can target the already visible route without scheduling a frame.
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _submit(String text) {
    final term = text.trim();
    _query.value = TextEditingValue(
      text: term,
      selection: TextSelection.collapsed(offset: term.length),
    );
    if (term.isEmpty) {
      _openSearch(clear: true);
      return;
    }
    _focus.unfocus();
    AppPreference.instance.rememberSearch(term);
    context.go(app_paths.SEARCH_RESULT_PAGE, extra: term);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            _openSearch(selectAll: true),
      },
      child: Focus(
        autofocus: true,
        child: ShellSearch(
          controller: _query,
          submit: _submit,
          child: ResponsiveBuilder(builder: (context, screenType) {
            final small = screenType == ScreenType.small;
            final nav = SideNav(
                selected: widget.navigation.currentIndex, onSelected: _select);
            return Scaffold(
              backgroundColor: scheme.surfaceContainer,
              appBar: PreferredSize(
                preferredSize: const Size.fromHeight(48),
                child: TitleBar(
                  onToggleNavigation:
                      _pinned.value ? null : () => _reveal(!_revealed),
                  search: LocalSearchField(
                    controller: _query,
                    focusNode: _focus,
                    onTap: _openSearch,
                    onSubmitted: _submit,
                  ),
                ),
              ),
              drawer: small
                  ? Drawer(width: SideNav.widthFor(screenType), child: nav)
                  : null,
              body: Stack(fit: StackFit.expand, children: [
                Row(children: [
                  if (!small)
                    ClipRect(
                      child: AnimatedBuilder(
                        animation: _width,
                        builder: (context, child) => Align(
                          alignment: Alignment.centerRight,
                          widthFactor: _width.value,
                          child: child,
                        ),
                        child: ExcludeFocus(excluding: !_revealed, child: nav),
                      ),
                    ),
                  Expanded(
                    child: Listener(
                      onPointerDown: (_) {
                        if (!small && !_pinned.value && _revealed) {
                          _reveal(false);
                        }
                      },
                      child: Stack(children: [
                        ClipRRect(
                          borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(8)),
                          child: widget.navigation,
                        ),
                        widget.nowPlaying,
                      ]),
                    ),
                  ),
                ]),
                if (!small && !_pinned.value)
                  Positioned(
                    top: 0,
                    bottom: 0,
                    left: 0,
                    width: _revealed ? SideNav.widthFor(screenType) : 14,
                    child: MouseRegion(
                      opaque: false,
                      hitTestBehavior: HitTestBehavior.translucent,
                      onEnter: (_) => _hover(true),
                      onExit: (_) => _hover(false),
                      child: IgnorePointer(
                        child: Center(
                          child: AnimatedOpacity(
                            duration: const Duration(milliseconds: 120),
                            opacity: _revealed ? 0 : 1,
                            child: Container(
                              width: 4,
                              height: 48,
                              decoration: BoxDecoration(
                                color: scheme.outlineVariant,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
              ]),
            );
          }),
        ),
      ),
    );
  }
}

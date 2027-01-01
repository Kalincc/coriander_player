import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/home_playback_bar.dart';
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
    this.nowPlaying,
  });

  final StatefulNavigationShell navigation;
  final Widget? nowPlaying;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  final _query = TextEditingController();
  final _focus = FocusNode();
  @override
  void dispose() {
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
          child: Builder(builder: (context) {
            // Never shrink a page below the desktop window's minimum width.
            final small =
                MediaQuery.sizeOf(context).width < 507 + SideNav.fullWidth;
            final index = widget.navigation.currentIndex;
            final nav =
                SideNav(selected: index, onSelected: _select, drawer: small);
            final content = Column(children: [
              TitleBar(
                  search: LocalSearchField(
                controller: _query,
                focusNode: _focus,
                onTap: _openSearch,
                onSubmitted: _submit,
              )),
              Expanded(child: widget.navigation),
            ]);
            return Stack(fit: StackFit.expand, children: [
              ValueListenableBuilder(
                valueListenable: AppPreference.instance.navigationPinned,
                child: Scaffold(
                  backgroundColor: scheme.surface,
                  drawer: small
                      ? Drawer(width: SideNav.fullWidth, child: nav)
                      : null,
                  body: content,
                  bottomNavigationBar: Padding(
                    padding: MediaQuery.sizeOf(context).height < 632
                        ? const EdgeInsets.only(top: 4, bottom: 6)
                        : const EdgeInsets.only(top: 8, bottom: 12),
                    child: FractionallySizedBox(
                      widthFactor: .9,
                      child: widget.nowPlaying ?? const HomePlaybackBar(),
                    ),
                  ),
                ),
                builder: (_, pinned, child) => Padding(
                  padding: EdgeInsets.only(
                      left: small
                          ? 0
                          : pinned
                              ? SideNav.fullWidth
                              : SideNav.railWidth),
                  child: child,
                ),
              ),
              if (!small)
                Positioned(
                    left: 0,
                    top: 0,
                    bottom: 0,
                    child: RepaintBoundary(child: nav)),
            ]);
          }),
        ),
      ),
    );
  }
}

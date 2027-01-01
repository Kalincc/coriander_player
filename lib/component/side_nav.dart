import 'dart:async';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

class DestinationDesc {
  final IconData icon;
  final String label;
  final String desPath;
  DestinationDesc(this.icon, this.label, this.desPath);
}

final destinations = <DestinationDesc>[
  DestinationDesc(Symbols.sensors, "私人 FM", app_paths.PRIVATE_FM_PAGE),
  DestinationDesc(Symbols.music_note, "音乐", app_paths.AUDIOS_PAGE),
  DestinationDesc(Symbols.artist, "艺术家", app_paths.ARTISTS_PAGE),
  DestinationDesc(Symbols.album, "专辑", app_paths.ALBUMS_PAGE),
  DestinationDesc(Symbols.queue_music, "歌单", app_paths.PLAYLISTS_PAGE),
  DestinationDesc(Symbols.bar_chart, "听歌报告", app_paths.LISTENING_REPORT_PAGE),
  DestinationDesc(Symbols.search, "搜索", app_paths.SEARCH_PAGE),
  DestinationDesc(Symbols.settings, "设置", app_paths.SETTINGS_PAGE),
];

// Branch indices follow StatefulShellRoute, including the two separate controls.
final searchBranch =
    destinations.indexWhere((item) => item.desPath == app_paths.SEARCH_PAGE);
final settingsBranch =
    destinations.indexWhere((item) => item.desPath == app_paths.SETTINGS_PAGE);
final _menuBranches = List.generate(destinations.length, (i) => i)
    .where((i) => i != searchBranch && i != settingsBranch)
    .toList();

class SideNav extends StatefulWidget {
  const SideNav(
      {super.key,
      required this.selected,
      required this.onSelected,
      this.drawer = false});
  final int selected;
  final ValueChanged<int> onSelected;
  final bool drawer;

  static const railWidth = 84.0;
  static const fullWidth = 218.0;

  @override
  State<SideNav> createState() => _SideNavState();
}

class _SideNavState extends State<SideNav> {
  final _pinned = AppPreference.instance.navigationPinned;
  bool _hovered = false;
  Timer? _delay;

  void _hover(bool show) {
    _delay?.cancel();
    if (widget.drawer || show == _hovered) return;
    _delay = Timer(Duration(milliseconds: show ? 110 : 260), () {
      setState(() => _hovered = show);
    });
  }

  @override
  void dispose() {
    _delay?.cancel();
    super.dispose();
  }

  // Only icons start a reveal. Once open, the whole rail keeps it open.
  Widget _trigger(Widget child) => MouseRegion(
        onEnter: (_) => _hover(true),
        onExit: (_) {
          if (!_hovered) _delay?.cancel();
        },
        child: child,
      );

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return ValueListenableBuilder(
      valueListenable: _pinned,
      builder: (context, pinned, _) {
        final expanded = widget.drawer || pinned || _hovered;
        final duration =
            reduce ? Duration.zero : const Duration(milliseconds: 190);
        return MouseRegion(
          onEnter: (_) {
            if (_hovered) _delay?.cancel();
          },
          onExit: (_) => _hover(false),
          child: AnimatedContainer(
            duration: duration,
            curve: Curves.easeOutCubic,
            width: expanded ? SideNav.fullWidth : SideNav.railWidth,
            decoration: BoxDecoration(
              color: scheme.surfaceContainerLow,
              boxShadow: expanded && !pinned && !widget.drawer
                  ? const [
                      BoxShadow(
                          color: Color(0x24000000),
                          blurRadius: 18,
                          offset: Offset(5, 2))
                    ]
                  : const [],
              border: Border(
                  right:
                      BorderSide(color: scheme.outlineVariant.withAlpha(96))),
            ),
            child: Material(
              type: MaterialType.transparency,
              child: _items(context, expanded, duration),
            ),
          ),
        );
      },
    );
  }

  // Keep hit targets still when entering or leaving the FM playback bar.
  Widget _items(BuildContext context, bool expanded, Duration duration) {
    final scheme = Theme.of(context).colorScheme;
    final compact = MediaQuery.sizeOf(context).height < 632;
    final rowHeight = compact ? 46.0 : 58.0;
    Widget entry(int i) {
      final item = destinations[i];
      final selected = i == widget.selected;
      final ink = selected ? scheme.primary : scheme.onSurfaceVariant;
      final shape = BorderRadius.circular(expanded ? 12 : 16);
      void select() {
        if (widget.drawer) Scaffold.of(context).closeDrawer();
        widget.onSelected(i);
      }

      return Padding(
        padding: EdgeInsets.symmetric(
            horizontal: 18, vertical: (rowHeight - 44) / 2),
        child: Semantics(
          selected: selected,
          button: true,
          label: item.label,
          onTap: select,
          excludeSemantics: true,
          child: AnimatedContainer(
            duration: duration,
            decoration: BoxDecoration(
              color: selected
                  ? scheme.primary
                      .withAlpha(scheme.brightness == Brightness.dark ? 44 : 26)
                  : Colors.transparent,
              borderRadius: shape,
              border: Border.all(
                  color: selected
                      ? scheme.primary.withAlpha(64)
                      : Colors.transparent),
            ),
            child: InkWell(
              borderRadius: shape,
              hoverColor: scheme.primary.withAlpha(17),
              onTap: select,
              child: Row(children: [
                _trigger(SizedBox(
                    width: 45,
                    height: 42,
                    child: Icon(item.icon,
                        size: 22, color: ink, fill: selected ? 1 : 0))),
                if (expanded)
                  Expanded(
                      child: Text(item.label,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.clip,
                          style: TextStyle(
                              fontSize: 15,
                              color: ink,
                              fontWeight: selected
                                  ? FontWeight.w700
                                  : FontWeight.w500))),
              ]),
            ),
          ),
        ),
      );
    }

    return Column(children: [
      SizedBox(
          height: compact ? 52 : 76,
          child: Row(children: [
            const SizedBox(width: 18),
            _trigger(const SizedBox.square(
                dimension: 46, child: Center(child: CorianderMark()))),
            if (expanded)
              Expanded(
                  child: Text('Coriander',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.clip,
                      style: TextStyle(
                          color: scheme.onSurface,
                          fontSize: 23,
                          fontWeight: FontWeight.bold,
                          fontFamily: 'Georgia'))),
          ])),
      Expanded(
          child: ListView(
        primary: false,
        padding: EdgeInsets.only(top: compact ? 0 : 18),
        children: [for (final i in _menuBranches) entry(i)],
      )),
      entry(settingsBranch),
      SizedBox(height: compact ? 4 : 12),
    ]);
  }
}

class CorianderMark extends StatelessWidget {
  const CorianderMark({super.key});
  @override
  Widget build(BuildContext context) => CustomPaint(
        size: const Size.square(34),
        painter: _MarkPainter(Theme.of(context).colorScheme.primary),
      );
}

class _MarkPainter extends CustomPainter {
  const _MarkPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 38);
    final paint = Paint()..color = color;
    final leaves = Path()
      ..moveTo(15, 32)
      ..relativeCubicTo(-3, -8, -10, -8, -13, -18)
      ..relativeCubicTo(6, -2, 13, 2, 15, 11)
      ..relativeCubicTo(0, -7, -5, -9, -2, -18)
      ..relativeCubicTo(1, -3, 4, -5, 5, -5)
      ..relativeCubicTo(4, 2, 7, 8, 4, 14)
      ..relativeCubicTo(-2, 4, -4, 6, -4, 11)
      ..relativeCubicTo(5, -9, 4, -15, 16, -16)
      ..relativeCubicTo(0, 8, -4, 13, -13, 17)
      ..relativeLineTo(-4, 6)
      ..close();
    canvas.drawPath(leaves, paint);
    canvas.drawCircle(const Offset(11, 30), 5.1, paint);
  }

  @override
  bool shouldRepaint(_MarkPainter oldDelegate) => color != oldDelegate.color;
}

import 'package:coriander_player/component/responsive_builder.dart';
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
  DestinationDesc(Symbols.radio, "私人 FM", app_paths.PRIVATE_FM_PAGE),
  DestinationDesc(Symbols.library_music, "音乐", app_paths.AUDIOS_PAGE),
  DestinationDesc(Symbols.artist, "艺术家", app_paths.ARTISTS_PAGE),
  DestinationDesc(Symbols.album, "专辑", app_paths.ALBUMS_PAGE),
  DestinationDesc(Symbols.list, "歌单", app_paths.PLAYLISTS_PAGE),
  DestinationDesc(Symbols.insights, "听歌报告", app_paths.LISTENING_REPORT_PAGE),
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

class SideNav extends StatelessWidget {
  const SideNav({super.key, required this.selected, required this.onSelected});

  final int selected;
  final ValueChanged<int> onSelected;

  static double widthFor(ScreenType type) =>
      type == ScreenType.medium ? 80 : 264;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    void select(int index) {
      final scaffold = Scaffold.of(context);
      if (scaffold.hasDrawer) scaffold.closeDrawer();
      if (index != selected) onSelected(index);
    }

    Widget iconButton(int index) {
      final item = destinations[index];
      return IconButton(
        tooltip: item.label,
        isSelected: index == selected,
        style: index == selected
            ? IconButton.styleFrom(
                backgroundColor: scheme.secondaryContainer,
                foregroundColor: scheme.onSecondaryContainer,
              )
            : null,
        icon: Icon(item.icon),
        onPressed: () => select(index),
      );
    }

    return ResponsiveBuilder(builder: (context, type) {
      final compact = type == ScreenType.medium;
      return SizedBox(
        width: widthFor(type),
        child: Material(
          color: scheme.surfaceContainer,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: ListView(
                  primary: false,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  children: [
                    for (final index in _menuBranches)
                      if (compact)
                        SizedBox(
                            height: 56, child: Center(child: iconButton(index)))
                      else
                        ListTile(
                          shape: const StadiumBorder(),
                          selected: index == selected,
                          selectedTileColor: scheme.secondaryContainer,
                          selectedColor: scheme.onSecondaryContainer,
                          leading: Icon(destinations[index].icon),
                          title: Text(destinations[index].label),
                          onTap: () => select(index),
                        ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 8, 20, 16),
                child: iconButton(settingsBranch),
              ),
            ],
          ),
        ),
      );
    });
  }
}

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/page/page_scaffold.dart';
import 'package:coriander_player/page/settings_page/check_update.dart';
import 'package:coriander_player/page/settings_page/create_issue.dart';
import 'package:coriander_player/page/settings_page/other_settings.dart';
import 'package:coriander_player/page/settings_page/theme_settings.dart';
import 'package:flutter/material.dart';

import 'package:material_symbols_icons/symbols.dart';
import 'package:coriander_player/component/interaction_motion.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const sections = [
    _Section('播放', Symbols.play_circle, [
      ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('播放快捷键'),
          subtitle: Text('空格：播放 / 暂停　 Ctrl + ← / →：上一首 / 下一首')),
    ]),
    _Section('歌词', Symbols.lyrics, [DefaultLyricSourceControl()]),
    _Section('外观', Symbols.palette, [
      NavigationPinSwitch(),
      DynamicThemeSwitch(),
      UseSystemThemeSwitch(),
      ThemeSelector(),
      UseSystemThemeModeSwitch(),
      ThemeModeControl(),
      SelectFontCombobox(),
    ]),
    _Section('音乐库', Symbols.library_music, [LibrarySettings()]),
    _Section('存储与诊断', Symbols.hard_drive, [
      ListTile(
          contentPadding: EdgeInsets.zero,
          title: Text('本地数据'),
          subtitle: Text('歌单、播放历史和索引保存在「文档」中的 coriander_player 文件夹。')),
      CreateIssueTile(),
    ]),
    _Section('更新', Symbols.system_update_alt, [CheckForUpdate()]),
  ];
  final anchors = List.generate(sections.length, (_) => GlobalKey());

  @override
  Widget build(BuildContext context) {
    final animate = InteractionMotion.enabled(context);
    return PageScaffold(
      title: '设置',
      actions: [
        PopupMenuButton<int>(
          tooltip: '跳转到设置分组',
          popUpAnimationStyle: animate
              ? const AnimationStyle(duration: InteractionMotion.button)
              : AnimationStyle.noAnimation,
          onSelected: (i) {
            final target = anchors[i].currentContext;
            if (target != null) {
              Scrollable.ensureVisible(target,
                  duration: animate ? InteractionMotion.track : Duration.zero,
                  curve: Curves.easeOutCubic);
            }
          },
          itemBuilder: (_) => [
            for (var i = 0; i < sections.length; i++)
              PopupMenuItem(
                  value: i,
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(sections[i].icon, size: 19),
                    const SizedBox(width: 12),
                    Text(sections[i].title)
                  ]))
          ],
          child: const Padding(
              padding: EdgeInsets.all(10),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Symbols.format_list_bulleted, size: 19),
                SizedBox(width: 8),
                Text('快速定位'),
                Icon(Symbols.expand_more, size: 18)
              ])),
        )
      ],
      // Six fixed anchors allow jumping directly to variable-height sections.
      body: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 24),
        child: Column(children: [
          for (var i = 0; i < sections.length; i++)
            Padding(
                key: anchors[i],
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: sections[i]),
        ]),
      ),
    );
  }
}

class NavigationPinSwitch extends StatelessWidget {
  const NavigationPinSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final preference = AppPreference.instance;
    return ValueListenableBuilder<bool>(
      valueListenable: preference.navigationPinned,
      builder: (context, pinned, _) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: const Text('固定左侧导航栏'),
        subtitle: const Text('关闭后，悬停在左侧标志或导航图标上可展开文字。窄窗口可点击左上角标志。'),
        value: pinned,
        onChanged: (value) {
          preference.navigationPinned.value = value;
          preference.save();
        },
      ),
    );
  }
}

class _Section extends StatelessWidget {
  const _Section(this.title, this.icon, this.settings);
  final String title;
  final IconData icon;
  final List<Widget> settings;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final heading = Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 21, color: colors.primary),
      const SizedBox(width: 10),
      Text(title,
          style: TextStyle(
              fontSize: 17,
              fontWeight: FontWeight.w600,
              color: colors.primary)),
    ]);
    final controls =
        Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      for (var i = 0; i < settings.length; i++) ...[
        if (i != 0)
          Divider(height: 17, color: colors.outlineVariant.withAlpha(128)),
        settings[i],
      ]
    ]);
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= MediaQuery.textScalerOf(context).scale(860);
      return Material(
          color: colors.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
              padding: EdgeInsets.symmetric(
                  horizontal: wide ? 26 : 16, vertical: 16),
              child: wide
                  ? Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                          SizedBox(
                              width: 208,
                              child: Padding(
                                  padding: const EdgeInsets.only(top: 10),
                                  child: heading)),
                          Expanded(child: controls),
                        ])
                  : Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                          heading,
                          const SizedBox(height: 12),
                          controls
                        ])));
    });
  }
}

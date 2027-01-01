import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

/// Shared library heading. Use the space left by pinned navigation.
class PageScaffold extends StatelessWidget {
  const PageScaffold({
    super.key,
    required this.title,
    this.subtitle,
    required this.actions,
    required this.body,
  });

  final String title;
  final String? subtitle;
  final List<Widget> actions;
  final Widget body;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Material(
      color: colors.surface,
      child: LayoutBuilder(builder: (context, box) {
        final compact = box.maxWidth < 720;
        final inset = compact
            ? 18.0
            : box.maxWidth < 1000
                ? 28.0
                : 44.0;
        final short = box.maxHeight < 500;
        final fold = actions.length > 1 &&
            (compact ||
                box.maxWidth < MediaQuery.textScalerOf(context).scale(690));
        final heading = Text(title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: compact || short ? 28 : 36,
                height: 1.22,
                fontFamily: 'STZhongsong',
                fontFamilyFallback: const ['SimSun', 'Microsoft YaHei'],
                letterSpacing: 1,
                color: colors.onSurface));
        final caption = subtitle == null
            ? null
            : Text(subtitle!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant));
        return Center(
            child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1400),
                child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: inset),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                              padding: EdgeInsets.only(
                                  top: short ? 5 : 18, bottom: short ? 9 : 19),
                              child: Row(children: [
                                Expanded(
                                    child: Semantics(
                                        header: true,
                                        child: compact || caption == null
                                            ? Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                    heading,
                                                    if (caption != null) caption
                                                  ])
                                            : Wrap(
                                                spacing: 16,
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                children: [heading, caption]))),
                                if (fold) ...[
                                  ConstrainedBox(
                                      constraints: BoxConstraints(
                                          maxWidth: box.maxWidth * .45),
                                      child: actions.first),
                                  const SizedBox(width: 4),
                                  MenuAnchor(
                                      menuChildren: [
                                        for (final action in actions.skip(1))
                                          Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 2),
                                              child: action),
                                      ],
                                      builder: (_, controller, __) =>
                                          IconButton(
                                              tooltip: '更多',
                                              onPressed: () => controller.isOpen
                                                  ? controller.close()
                                                  : controller.open(),
                                              icon: const Icon(
                                                  Symbols.more_horiz)))
                                ] else
                                  for (final action in actions) ...[
                                    const SizedBox(width: 6),
                                    action
                                  ],
                              ])),
                          Divider(
                              height: 1,
                              color: colors.outlineVariant.withAlpha(160)),
                          const SizedBox(height: 8),
                          Expanded(child: body),
                        ]))));
      }),
    );
  }
}

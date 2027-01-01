import 'package:coriander_player/component/interaction_motion.dart';
import 'package:coriander_player/component/playback_interaction.dart';
import 'package:coriander_player/page/now_playing_page/component/immersive_stage.dart';
import 'package:flutter/material.dart';

class StageHeading extends StatelessWidget {
  const StageHeading(
      {super.key,
      required this.track,
      required this.title,
      required this.subtitle});
  final String? track;
  final String title, subtitle;

  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSecondaryContainer;
    final compact = MediaQuery.sizeOf(context).height < 640;
    return PlayerChrome(
        child: TrackReveal.fade(
            track: track,
            child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Text(title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: compact ? 23 : 31,
                          height: 1.25,
                          fontFamily: 'STZhongsong',
                          fontFamilyFallback: const [
                            'SimSun',
                            'Microsoft YaHei'
                          ],
                          color: ink,
                          letterSpacing: .6)),
                  SizedBox(height: compact ? 2 : 6),
                  Text(subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          color: ink.withAlpha(191),
                          fontSize: compact ? 13 : 15)),
                ]))));
  }
}

/// Keep a single seek target and one set of controls at all window sizes.
class StageControls extends StatelessWidget {
  const StageControls(
      {super.key,
      required this.timeline,
      required this.transport,
      required this.leading,
      required this.trailing,
      required this.compact});
  final Widget timeline, transport;
  final List<Widget> leading, trailing;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget cluster(List<Widget> buttons) =>
        Row(mainAxisSize: MainAxisSize.min, children: [
          for (final button in buttons)
            Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: button),
        ]);
    return PlayerChrome(
        controls: true,
        child: Padding(
            padding: EdgeInsets.only(bottom: compact ? 16 : 22),
            child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 1190),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                      color: scheme.surface.withAlpha(
                          scheme.brightness == Brightness.dark ? 126 : 118),
                      borderRadius: BorderRadius.circular(26),
                      border: Border.all(
                          color: scheme.onSecondaryContainer.withAlpha(22))),
                  child: Padding(
                      padding: EdgeInsets.fromLTRB(compact ? 12 : 22, 0,
                          compact ? 12 : 22, compact ? 4 : 14),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        timeline,
                        if (compact) ...[
                          transport,
                          Row(
                              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                              children: [...leading, ...trailing]),
                        ] else
                          Row(children: [
                            Expanded(
                                child: Align(
                                    alignment: Alignment.centerLeft,
                                    child: cluster(leading))),
                            transport,
                            Expanded(
                                child: Align(
                                    alignment: Alignment.centerRight,
                                    child: cluster(trailing))),
                          ]),
                      ])),
                ))));
  }
}

class StageTimeline extends StatelessWidget {
  const StageTimeline(
      {super.key,
      required this.elapsed,
      required this.length,
      required this.slider});
  final Widget elapsed, slider;
  final double length;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const inset = 16.0;
    return DefaultTextStyle(
        style: Theme.of(context).textTheme.labelMedium!.copyWith(
            color: scheme.onSecondaryContainer.withAlpha(201),
            fontFeatures: const [FontFeature.tabularFigures()],
            fontSize: 12),
        child: Row(children: [
          elapsed,
          Expanded(
              child: SeekPreview(
                  length: length,
                  inset: inset,
                  bottom: 38,
                  child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 4,
                        trackShape: const RoundedRectSliderTrackShape(),
                        padding: const EdgeInsets.symmetric(
                            horizontal: inset, vertical: 13),
                        overlayShape:
                            const RoundSliderOverlayShape(overlayRadius: 16),
                        thumbShape:
                            const RoundSliderThumbShape(enabledThumbRadius: 5),
                        showValueIndicator: ShowValueIndicator.onDrag,
                      ),
                      child: slider))),
          Text(playbackTime(length)),
        ]));
  }
}

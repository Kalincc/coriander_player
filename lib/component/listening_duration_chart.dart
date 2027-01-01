import 'package:coriander_player/library/listening_report.dart';
import 'package:flutter/material.dart';

/// A single fixed-height series. Zero days stay on the baseline.
class ListeningTrendChart extends StatelessWidget {
  const ListeningTrendChart(
      {super.key,
      required this.range,
      required this.buckets,
      required this.byPlays,
      required this.onChanged});
  final ReportRange range;
  final List<ListeningBucket> buckets;
  final bool byPlays;
  final ValueChanged<bool> onChanged;

  String _label(ListeningBucket b) => switch (range) {
        ReportRange.week => '周${'一二三四五六日'[b.date.weekday - 1]}',
        ReportRange.month => '${b.date.day}',
        ReportRange.year => b == buckets.first || b == buckets.last
            ? '${b.date.year % 100}/${b.date.month}'
            : '${b.date.month}月',
      };

  String _date(ListeningBucket b) => range == ReportRange.year
      ? '${b.date.year}年${b.date.month}月'
      : '${b.date.month}月${b.date.day}日';

  @override
  Widget build(BuildContext context) {
    if (buckets.isEmpty) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    int value(ListeningBucket b) =>
        byPlays ? b.plays : b.listened.inMilliseconds;
    String amount(ListeningBucket b) =>
        byPlays ? '${b.plays} 次' : formatListeningDuration(b.listened);
    final peak = buckets.reduce((a, b) => value(a) >= value(b) ? a : b);
    final max = value(peak);
    return Column(children: [
      Row(children: [
        Text('听歌轨迹', style: theme.textTheme.titleLarge),
        const SizedBox(width: 14),
        Expanded(
            child: Text('峰值  ${_date(peak)}  ·  ${amount(peak)}',
                overflow: TextOverflow.ellipsis,
                maxLines: 1,
                style:
                    TextStyle(color: colors.onSurfaceVariant, fontSize: 13))),
        for (final count in [false, true])
          Padding(
              padding: const EdgeInsets.only(left: 4),
              child: ChoiceChip(
                  label: Text(count ? '次数' : '时长'),
                  showCheckmark: false,
                  selected: byPlays == count,
                  onSelected: (_) => onChanged(count))),
      ]),
      const SizedBox(height: 6),
      LayoutBuilder(builder: (_, box) {
        final slot = box.maxWidth / buckets.length;
        final stride = (MediaQuery.textScalerOf(context).scale(32) / slot)
            .ceil()
            .clamp(1, 5);
        final showValues = slot >= MediaQuery.textScalerOf(context).scale(78);
        return Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
          for (final (i, b) in buckets.indexed)
            Expanded(
                child: Tooltip(
                    message:
                        '${_date(b)}   ${formatListeningDuration(b.listened)} · ${b.plays} 次',
                    child: Column(children: [
                      if (showValues)
                        Text(b.plays == 0 ? '' : amount(b),
                            maxLines: 1,
                            style: TextStyle(
                                fontSize: 12,
                                color: b == peak
                                    ? colors.primary
                                    : colors.onSurfaceVariant)),
                      const SizedBox(height: 4),
                      SizedBox(
                          height: 66,
                          child: Align(
                              alignment: Alignment.bottomCenter,
                              child: Container(
                                  key: ValueKey('trend-bar-$i'),
                                  width: (slot * .55).clamp(3.0, 44.0),
                                  height: value(b) == 0 || max == 0
                                      ? 2
                                      : (66 * value(b) / max).clamp(3.0, 66.0),
                                  decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(6),
                                      color:
                                          colors.primary.withAlpha(value(b) == 0
                                              ? 36
                                              : b == peak
                                                  ? 255
                                                  : 128))))),
                      const SizedBox(height: 5),
                      FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(i % stride == 0 ? _label(b) : '',
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.clip,
                              style: TextStyle(
                                  fontSize: 12,
                                  color: b == peak
                                      ? colors.primary
                                      : colors.onSurfaceVariant))),
                    ]))),
        ]);
      })
    ]);
  }
}

String formatListeningDuration(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60);
  final seconds = duration.inSeconds.remainder(60);
  if (hours > 0) return '$hours小时$minutes分';
  if (minutes > 0) return '$minutes分$seconds秒';
  return '$seconds秒';
}

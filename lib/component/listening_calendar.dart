import 'dart:math' as math;
import 'package:coriander_player/component/listening_duration_chart.dart';
import 'package:coriander_player/library/listening_footprints.dart';
import 'package:flutter/material.dart';

class ListeningCalendar extends StatefulWidget {
  const ListeningCalendar({super.key, required this.data, required this.open});
  final ListeningFootprints data;
  final ValueChanged<ListeningDay> open;
  @override
  State<ListeningCalendar> createState() => _CalendarState();
}

class _CalendarState extends State<ListeningCalendar> {
  int? selected;
  @override
  void didUpdateWidget(ListeningCalendar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.data != widget.data) selected = null;
  }

  @override
  Widget build(BuildContext context) {
    final data = widget.data;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final days = data.days;
    final peak = data.peak;
    final day = selected == null ? peak : days[selected!];
    final small =
        theme.textTheme.bodySmall!.copyWith(color: colors.onSurfaceVariant);
    return Container(
        padding: const EdgeInsets.fromLTRB(18, 14, 18, 10),
        decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(20)),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text('听歌日历', style: theme.textTheme.titleLarge),
            const SizedBox(width: 10),
            Text('近 12 个月', style: small),
            const Spacer(),
            Text('少', style: small),
            for (final alpha in _levels)
              Container(
                  margin: const EdgeInsets.symmetric(horizontal: 2),
                  width: 11,
                  height: 11,
                  decoration: BoxDecoration(
                      color: colors.primary.withAlpha(alpha),
                      borderRadius: BorderRadius.circular(3))),
            Text('多', style: small),
          ]),
          const SizedBox(height: 12),
          LayoutBuilder(builder: (_, box) {
            final grid = _Grid(box.maxWidth, days);
            void hover(Offset point) {
              final index = grid.indexAt(point);
              if (index != selected) setState(() => selected = index);
            }

            return MouseRegion(
                cursor: day != null && selected != null && day.plays > 0
                    ? SystemMouseCursors.click
                    : MouseCursor.defer,
                onHover: (e) => hover(e.localPosition),
                onExit: (_) {
                  if (mounted && selected != null) {
                    setState(() => selected = null);
                  }
                },
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: (e) {
                    final i = grid.indexAt(e.localPosition);
                    if (i != null && days[i].plays > 0) widget.open(days[i]);
                  },
                  child: RepaintBoundary(
                      child: CustomPaint(
                          key: const ValueKey('listening-calendar'),
                          size: Size(box.maxWidth, grid.height),
                          painter: _CalendarPainter(grid, colors, small,
                              peak?.duration.inMilliseconds ?? 0, selected))),
                ));
          }),
          const SizedBox(height: 6),
          Wrap(
              spacing: 24,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('听歌 ${data.activeDays} 天'),
                Text('连续 ${data.streak} 天'),
                Text('最长连续 ${data.longest} 天'),
                if (day != null)
                  // Keep the button and chart below stationary during hover.
                  SizedBox(
                      width: 330,
                      child: Text(
                          '${selected == null ? '最久的一天  ' : ''}${day.date.year}.${day.date.month}.${day.date.day}   ·   ${day.plays} 次   ·   ${formatListeningDuration(day.duration)}',
                          style: TextStyle(
                              color: colors.primary,
                              fontWeight: FontWeight.w600))),
                TextButton(
                    onPressed: peak == null ? null : () => widget.open(peak),
                    child: const Text('查看峰值日')),
              ]),
        ]));
  }
}

const _levels = [22, 65, 112, 170, 218, 255];

/// Share geometry between painting and hit-testing. Narrow windows wrap after
/// half a year so all dates stay reachable without a horizontal scroll bar.
class _Grid {
  _Grid(this.width, this.days);
  final double width;
  final List<ListeningDay> days;
  static const left = 30.0, top = 22.0;
  late final offset = days.first.date.weekday - 1;
  late final bands = width < 780 ? 2 : 1;
  late final columns = ((days.length + offset) / (7 * bands)).ceil();
  late final dx = (width - left) / columns;
  late final dy = math.min(dx, 20.0);
  late final bandHeight = top + 7 * dy + 5;
  double get height => bands * bandHeight;
  int? indexAt(Offset p) {
    if (p.dx < left || p.dx >= width || p.dy < 0 || p.dy >= height) return null;
    final band = (p.dy / bandHeight).floor();
    final y = p.dy - band * bandHeight - top;
    if (y < 0 || y >= 7 * dy) return null;
    final column = ((p.dx - left) / dx).floor();
    final index = (band * columns + column) * 7 + (y / dy).floor() - offset;
    return index >= 0 && index < days.length ? index : null;
  }
}

class _CalendarPainter extends CustomPainter {
  _CalendarPainter(
      this.grid, this.colors, this.style, this.maxMs, this.selected);
  final _Grid grid;
  final ColorScheme colors;
  final TextStyle style;
  final int maxMs;
  final int? selected;
  @override
  void paint(Canvas canvas, Size size) {
    final pen = Paint();
    final label = TextPainter(textDirection: TextDirection.ltr);
    void write(String text, double x, double y) {
      label.text = TextSpan(text: text, style: style);
      label.layout();
      label.paint(canvas, Offset(x, y - label.height / 2));
    }

    final outline = Paint()
      ..color = colors.onSurface
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    var lastLabel = -100.0;
    for (var b = 0; b < grid.bands; b++) {
      final y = b * grid.bandHeight + _Grid.top;
      for (final i in [0, 2, 4, 6]) {
        write('周${'一二三四五六日'[i]}', 0, y + (i + .5) * grid.dy);
      }
    }
    for (final (index, day) in grid.days.indexed) {
      final n = grid.offset + index;
      final week = n ~/ 7;
      final col = week % grid.columns;
      final x = _Grid.left + col * grid.dx;
      final bandTop = (week ~/ grid.columns) * grid.bandHeight;
      final y = bandTop + _Grid.top + (n % 7) * grid.dy;
      final firstInBand = index == 0 || (col == 0 && n % 7 == 0);
      if (firstInBand) lastLabel = -100;
      if ((day.date.day == 1 || (firstInBand && day.date.day < 15)) &&
          x - lastLabel > 35 &&
          x + 28 <= size.width) {
        write('${day.date.month}月', x, bandTop + 9);
        lastLabel = x;
      }
      final strength = day.plays == 0
          ? 0
          : 1 +
              (4 *
                      math.sqrt(day.duration.inMilliseconds.clamp(0, maxMs) /
                          math.max(1, maxMs)))
                  .round();
      pen.color = colors.primary.withAlpha(_levels[strength]);
      final rect = RRect.fromRectAndRadius(
          Rect.fromLTWH(x + 1.4, y + 1.4, grid.dx - 2.8, grid.dy - 2.8),
          const Radius.circular(3));
      canvas.drawRRect(rect, pen);
      if (index == selected) canvas.drawRRect(rect.inflate(.6), outline);
    }
    label.dispose();
  }

  @override
  bool shouldRepaint(_CalendarPainter old) =>
      old.grid.days != grid.days ||
      old.grid.width != grid.width ||
      old.selected != selected ||
      old.colors != colors ||
      old.style != style;
}

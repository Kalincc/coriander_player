import 'package:coriander_player/component/listening_duration_chart.dart';
import 'package:coriander_player/library/listening_report.dart';
import 'package:coriander_player/library/playback_history_models.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final now = DateTime(2026, 8, 3);
  final events = [
    for (final day in [3, 4, 4])
      PlaybackHistoryEvent(
          path: 'a',
          startedAt: DateTime(2026, 8, day),
          listened: Duration(seconds: day == 3 ? 120 : 30),
          qualified: true)
  ];
  testWidgets('trend scales to time or count and names the right peak',
      (tester) async {
    final report =
        buildListeningReport(events, ReportPeriod.currentWeek(now), {});
    bool counts = false;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatefulBuilder(
                builder: (_, setState) => ListeningTrendChart(
                    range: ReportRange.week,
                    buckets: report.trend,
                    byPlays: counts,
                    onChanged: (v) => setState(() => counts = v))))));
    double height(int day) =>
        tester.getSize(find.byKey(ValueKey('trend-bar-$day'))).height;
    expect(height(0), 2 * height(1));
    expect(find.textContaining('峰值  8月3日'), findsOneWidget);
    await tester.tap(find.text('次数'));
    await tester.pumpAndSettle();
    expect(height(1), 2 * height(0));
    expect(find.textContaining('峰值  8月4日'), findsOneWidget);
    expect(find.byTooltip('8月4日   1分0秒 · 2 次'), findsOneWidget);
  });
  testWidgets(
      'month and rolling year fit narrow screens without horizontal scrolling',
      (tester) async {
    for (final range in [ReportRange.month, ReportRange.year]) {
      final report = buildListeningReport(events, range.period(now), {});
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: SizedBox(
                  width: 430,
                  child: ListeningTrendChart(
                      range: range,
                      buckets: report.trend,
                      byPlays: false,
                      onChanged: (_) {})))));
      expect(find.byKey(ValueKey('trend-bar-${report.trend.length - 1}')),
          findsOneWidget);
      expect(find.byType(Scrollable), findsNothing);
      expect(tester.takeException(), isNull);
    }
    expect(find.text('25/8'), findsOneWidget);
    expect(find.text('26/8'), findsOneWidget);
  });
}

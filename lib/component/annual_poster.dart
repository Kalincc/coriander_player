import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:coriander_player/component/listening_duration_chart.dart';
import 'package:coriander_player/library/annual_report.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

/// The same artwork is painted for the preview and the exported PNG. No
/// screenshot of the window, paths, album artwork or platform controls.
class AnnualPoster extends CustomPainter {
  const AnnualPoster(this.report, this.colors, this.font);
  final AnnualReport report;
  final ColorScheme colors;
  final String? font;
  static const size = Size(360, 480);

  @override
  void paint(Canvas canvas, Size bounds) {
    canvas.save();
    canvas.scale(bounds.width / size.width, bounds.height / size.height);
    canvas.clipRect(Offset.zero & size);
    final ink = colors.onSurface;
    final accent = colors.primary;
    final fill = Paint()
      ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            colors.surface,
            Color.alphaBlend(accent.withAlpha(43), colors.surface)
          ]).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, fill);
    paintRecord(canvas, const Offset(304, 44), 107, colors);
    void line(String value, double x, double y, double width, double height,
        {bool strong = false, Color? color, bool serif = false}) {
      final text = TextPainter(
          text: TextSpan(
              text: value.replaceAll(RegExp(r'[\r\n]+'), ' '),
              style: TextStyle(
                  fontFamily: serif ? 'STZhongsong' : font,
                  fontFamilyFallback: const ['SimSun', 'Microsoft YaHei'],
                  fontWeight: strong ? FontWeight.w700 : FontWeight.w400,
                  fontSize: height,
                  color: color ?? ink,
                  height: 1.16)),
          textDirection: TextDirection.ltr,
          maxLines: 1,
          ellipsis: '…')
        ..layout(maxWidth: width);
      text.paint(canvas, Offset(x, y));
      text.dispose();
    }

    line('CORIANDER   /   年度听歌报告', 23, 23, 180, 10,
        strong: true, color: accent);
    line('${report.year}', 20, 41, 176, 53, serif: true);
    line(report.keyword, 24, 111, 158, 17, color: accent, strong: true);
    line(formatListeningDuration(report.duration), 22, 161, 313, 32,
        serif: true);
    line(
        '听歌 ${report.activeDays} 天    ·    ${report.songCount} 首歌    ·    ${report.artistCount} 位歌手',
        24,
        209,
        316,
        12);
    canvas.save();
    canvas.translate(23, 238);
    YearCalendarPainter(report, colors, font)
        .paint(canvas, const Size(314, 106));
    canvas.restore();
    final rows = [
      ('年度歌曲', report.songs.first.title),
      ('年度歌手', report.artist),
      ('年度专辑', report.album)
    ];
    for (final (i, row) in rows.indexed) {
      line(row.$1, 24, 355 + i * 24, 62, 11, color: accent);
      line(row.$2.isEmpty ? '暂无记录' : row.$2, 94, 353 + i * 24, 242, 14,
          strong: true);
    }
    canvas.drawLine(const Offset(24, 434), const Offset(336, 434),
        Paint()..color = accent.withAlpha(80));
    line('记录范围   ${report.span}', 24, 448, 310, 10,
        color: colors.onSurfaceVariant);
    canvas.restore();
  }

  Future<File> export(Directory directory) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    paint(canvas, size * 3);
    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(1080, 1440);
      try {
        final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
        if (bytes == null) {
          throw const FileSystemException('PNG encoding failed');
        }
        final dir = await Directory(p.join(directory.path, 'posters'))
            .create(recursive: true);
        final file = File(p.join(dir.path,
            'Coriander-${report.year}-${DateTime.now().microsecondsSinceEpoch}.png'));
        await file.create(exclusive: true);
        return await file.writeAsBytes(
            bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes),
            flush: true);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  @override
  bool shouldRepaint(AnnualPoster old) =>
      old.report != report || old.colors != colors || old.font != font;
}

void paintRecord(
    Canvas canvas, Offset center, double radius, ColorScheme colors) {
  final paint = Paint()..color = colors.primary;
  canvas.drawCircle(center, radius, paint);
  paint
    ..style = PaintingStyle.stroke
    ..strokeWidth = radius * .005
    ..color = colors.onPrimary.withAlpha(72);
  for (var i = 0; i < 22; i++) {
    canvas.drawCircle(center, radius * (.43 + i * .025), paint);
  }
  paint
    ..style = PaintingStyle.fill
    ..color = colors.primaryContainer;
  canvas.drawCircle(center, radius * .39, paint);
  canvas.drawCircle(center, radius * .055, paint..color = colors.primary);
}

/// Twelve Monday-first mini calendars. No widget per day.
class YearCalendarPainter extends CustomPainter {
  const YearCalendarPainter(this.report, this.colors, this.font,
      {this.columns = 6});
  final AnnualReport report;
  final ColorScheme colors;
  final String? font;
  final int columns;

  @override
  void paint(Canvas canvas, Size size) {
    final width = size.width / columns;
    final height = size.height / (12 / columns);
    final step = math.min(width / 8, height / 9);
    final pen = Paint();
    final max = math.max(1, report.days[report.peak]);
    var index = 0;
    final label = TextPainter(textDirection: TextDirection.ltr);
    for (var m = 0; m < 12; m++) {
      final x = m % columns * width + (width - 7 * step) / 2;
      final y = m ~/ columns * height;
      label.text = TextSpan(
          text: '${m + 1} 月',
          style: TextStyle(
              fontFamily: font,
              fontSize: step * 1.23,
              color: colors.onSurfaceVariant));
      label.layout();
      label.paint(canvas, Offset(x, y));
      final offset = report.date(index).weekday - 1;
      final count = DateTime.utc(report.year, m + 2, 0).day;
      for (var d = 0; d < count; d++) {
        final n = offset + d;
        final duration = report.days[index++];
        pen.color = colors.primary.withAlpha(duration == 0
            ? 24
            : 60 + (195 * math.sqrt(duration / max)).round());
        final rect = Rect.fromLTWH(
            x + n % 7 * step, y + (2 + n ~/ 7) * step, step * .81, step * .81);
        canvas.drawRRect(
            RRect.fromRectAndRadius(rect, Radius.circular(step * .19)), pen);
      }
    }
    label.dispose();
  }

  @override
  bool shouldRepaint(YearCalendarPainter old) =>
      old.report != report ||
      old.colors != colors ||
      old.columns != columns ||
      old.font != font;
}

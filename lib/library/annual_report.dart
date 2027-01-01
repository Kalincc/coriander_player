import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/listening_report.dart';
import 'package:coriander_player/library/local_json_store.dart';
import 'package:coriander_player/library/playback_history_models.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

class YearSong {
  const YearSong(
      this.path, this.title, this.artist, this.plays, this.listenedMs);
  final String path, title, artist;
  final int plays, listenedMs;

  List<Object> toJson() => [path, title, artist, plays, listenedMs];
}

class AnnualReport {
  const AnnualReport(this.year, this.plays, this.songCount, this.artistCount,
      this.artist, this.album, this.days, this.songs, this.peakHour);
  final int year, plays, songCount, artistCount, peakHour;
  final String artist, album;
  final List<YearSong> songs;
  // One duration per calendar day. No timestamps or cover bytes in the archive.
  final List<int> days;
  int get activeDays => days.where((d) => d > 0).length;
  Duration get duration =>
      Duration(milliseconds: days.fold<int>(0, (a, b) => a + b));
  DateTime date(int index) => DateTime.utc(year, 1, index + 1);
  int get peak => days.indexOf(days.reduce((a, b) => a > b ? a : b));
  String get keyword => switch (peakHour) {
        < 6 => '深夜听众',
        < 9 => '清晨听众',
        < 12 => '上午听众',
        < 14 => '午间听众',
        < 18 => '午后听众',
        _ => '夜间听众'
      };
  String get span {
    String stamp(int i) => '${date(i).month} 月 ${date(i).day} 日';
    final first = days.indexWhere((d) => d > 0);
    final last = days.lastIndexWhere((d) => d > 0);
    if (first < 0) return '暂无记录';
    return first == last ? stamp(first) : '${stamp(first)} 至 ${stamp(last)}';
  }

  Map<String, Object> toJson() => {
        'year': year,
        'plays': plays,
        'songCount': songCount,
        'artistCount': artistCount,
        'artist': artist,
        'album': album,
        'days': days,
        'songs': songs.map((s) => s.toJson()).toList(),
        'peakHour': peakHour
      };

  factory AnnualReport.fromJson(Map data) {
    final year = data['year'] as int;
    final days = List<int>.from(data['days']);
    final songs = [
      for (final row in data['songs'])
        YearSong(row[0], row[1], row[2], row[3], row[4])
    ];
    final hour = data['peakHour'] as int;
    if (year < 1 ||
        year > 9999 ||
        hour < 0 ||
        hour >= 24 ||
        days.length != _length(year) ||
        days.any((d) => d < 0) ||
        !days.any((d) => d > 0) ||
        songs.isEmpty ||
        songs.length > 10 ||
        songs.any((s) => s.plays < 1 || s.listenedMs < 0) ||
        data['plays'] < 1 ||
        data['songCount'] < 1 ||
        data['artistCount'] < 0) {
      throw const FormatException('Invalid annual report');
    }
    return AnnualReport(year, data['plays'], data['songCount'],
        data['artistCount'], data['artist'], data['album'], days, songs, hour);
  }
}

int _length(int year) =>
    DateTime.utc(year + 1).difference(DateTime.utc(year)).inDays;

/// Reuse the overview's duration ranking and cooperative scheduling.
Iterable<AnnualReport?> annualReportSteps(List<PlaybackHistoryEvent> events,
    int year, DateTime now, Map<String, Audio> library) sync* {
  final start = now.isUtc ? DateTime.utc(year) : DateTime(year);
  final end = year == now.year
      ? now.add(const Duration(microseconds: 1))
      : now.isUtc
          ? DateTime.utc(year + 1)
          : DateTime(year + 1);
  final period = ReportPeriod.range(start, end);
  final days = List.filled(_length(year), 0);
  final hours = List.filled(24, 0);
  final origin = DateTime.utc(year);
  var n = 0;
  for (final event in events) {
    if (++n % 256 == 0) yield null;
    if (!event.qualified || !period.contains(event.startedAt)) continue;
    final t = now.isUtc ? event.startedAt.toUtc() : event.startedAt.toLocal();
    days[DateTime.utc(year, t.month, t.day).difference(origin).inDays] +=
        event.listened.inMilliseconds;
    hours[t.hour]++;
  }
  if (!hours.any((count) => count > 0)) {
    yield AnnualReport(year, 0, 0, 0, '', '', days, const [], 0);
    return;
  }
  for (final report in listeningReportSteps(events, period, library)) {
    if (report == null) {
      yield null;
      continue;
    }
    final songs = <YearSong>[];
    for (final item in report.songRanks) {
      final audio = library[item.key];
      final title = audio?.title.trim();
      songs.add(YearSong(
          item.key,
          title == null || title.isEmpty
              ? p.windows.basenameWithoutExtension(item.key)
              : title,
          audio?.displayArtist ?? '',
          item.playCount,
          item.listened.inMilliseconds));
    }
    yield AnnualReport(
        year,
        report.qualifiedPlayCount,
        report.songCount,
        report.artistCount,
        report.artistRanks.firstOrNull?.name ?? '',
        report.albumRanks.firstOrNull?.name ?? '',
        days,
        songs,
        hours.indexOf(hours.reduce((a, b) => a > b ? a : b)));
  }
}

class AnnualArchive {
  AnnualArchive(this.store, this.library);
  final LocalJsonStore store;
  final List<Audio> Function() library;
  static const file = 'annual_reports.json';
  Future<void> _pending = Future.value();
  bool failed = false;

  static Map<int, AnnualReport> _parse(Object? raw) {
    try {
      if (raw is Map && raw['version'] == 1 && raw['years'] is List) {
        final list =
            (raw['years'] as List).map((e) => AnnualReport.fromJson(e));
        return {for (final report in list) report.year: report};
      }
    } catch (_) {
      // LocalJsonStore retries the backup for a format error.
    }
    throw const FormatException('Invalid annual archive');
  }

  Future<Map<int, AnnualReport>> _read() async =>
      await store.readValidated(file, _parse) ?? {};

  Future<Map<int, AnnualReport>> read() async {
    await _pending;
    return _read();
  }

  // Called at history load and year rollover only. The input is an owned
  // snapshot taken BEFORE retention, independent of playback and shutdown.
  void capture(List<PlaybackHistoryEvent> snapshot, DateTime now) {
    if (snapshot.isEmpty) return;
    _pending = _pending.then((_) async {
      try {
        await Future<void>.delayed(Duration.zero);
        await _capture(snapshot, now);
        failed = false;
      } catch (e) {
        failed = true;
        debugPrint('[annual archive] $e');
      }
    });
  }

  Future<void> _capture(List<PlaybackHistoryEvent> events, DateTime now) async {
    final counts = <int, int>{};
    var i = 0;
    for (final event in events) {
      if (++i % 2048 == 0) await Future<void>.delayed(Duration.zero);
      if (!event.qualified) continue;
      final y =
          (now.isUtc ? event.startedAt.toUtc() : event.startedAt.toLocal())
              .year;
      if (y < now.year) counts[y] = (counts[y] ?? 0) + 1;
    }
    if (counts.isEmpty) return;
    final saved = await _read();
    // A later launch may only see a shrinking tail of a previously saved year.
    counts.removeWhere((year, count) => count <= (saved[year]?.plays ?? 0));
    if (counts.isEmpty) return;
    final metadata = <String, Audio>{};
    for (final audio in List<Audio>.of(library())) {
      if (++i % 1024 == 0) await Future<void>.delayed(Duration.zero);
      metadata[audio.path] = audio;
    }
    for (final year in counts.keys) {
      final report = await runReportBatches(
          annualReportSteps(events, year, now, metadata), () => true);
      if (report != null && report.activeDays > 0) saved[year] = report;
    }
    await store.writeAtomically(file, {
      'version': 1,
      'years': [for (final r in saved.values) r.toJson()]
    });
  }
}

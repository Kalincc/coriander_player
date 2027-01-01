import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playback_history_models.dart';

class ReportPeriod {
  ReportPeriod({required this.start, required this.end, this.range})
      : assert(end.isAfter(start));

  final DateTime start;
  final DateTime end;
  final ReportRange? range;

  factory ReportPeriod.currentWeek(DateTime now) {
    final start = _calendarDate(
      now,
      now.year,
      now.month,
      now.day - now.weekday + DateTime.monday,
    );
    return ReportPeriod(
        start: start,
        end: _calendarDate(now, start.year, start.month, start.day + 7),
        range: ReportRange.week);
  }

  factory ReportPeriod.currentMonth(DateTime now) {
    final start = _calendarDate(now, now.year, now.month, 1);
    return ReportPeriod(
        range: ReportRange.month,
        start: start,
        end: _calendarDate(now, now.year, now.month + 1, 1));
  }

  factory ReportPeriod.recentTwelveMonths(DateTime now) => ReportPeriod(
        range: ReportRange.year,
        start: _calendarDate(now, now.year - 1, now.month, now.day),
        end: now.add(const Duration(microseconds: 1)),
      );

  factory ReportPeriod.range(DateTime start, DateTime end) =>
      ReportPeriod(start: start, end: end);

  bool contains(DateTime timestamp) =>
      !timestamp.isBefore(start) && timestamp.isBefore(end);
}

enum ReportRange {
  week('本周'),
  month('本月'),
  year('近12个月');

  const ReportRange(this.label);
  final String label;
  ReportPeriod period(DateTime now) => switch (this) {
        week => ReportPeriod.currentWeek(now),
        month => ReportPeriod.currentMonth(now),
        year => ReportPeriod.recentTwelveMonths(now),
      };
}

class ListeningBucket {
  ListeningBucket(this.date);
  final DateTime date;
  int _plays = 0;
  Duration _listened = Duration.zero;
  int get plays => _plays;
  Duration get listened => _listened;
}

List<ListeningBucket> _timeline(ReportPeriod period) {
  if (period.range == null) return const [];
  final start = period.start;
  final monthly = period.range == ReportRange.year;
  // A rolling year can straddle two partial months with the same name.
  return List.unmodifiable([
    for (var date = start;
        date.isBefore(period.end);
        date = monthly
            ? _calendarDate(start, date.year, date.month + 1, 1)
            : _calendarDate(start, date.year, date.month, date.day + 1))
      ListeningBucket(date)
  ]);
}

class ListeningRank {
  const ListeningRank({
    required this.key,
    required this.name,
    required this.playCount,
    required this.listened,
  });

  final String key;
  final String name;
  final int playCount;
  final Duration listened;
}

class ListeningReport {
  const ListeningReport({
    required this.totalListened,
    required this.qualifiedPlayCount,
    required this.songCount,
    required this.artistCount,
    required this.albumCount,
    required this.songRanks,
    required this.artistRanks,
    required this.albumRanks,
    required this.songsByPlays,
    required this.artistsByPlays,
    required this.albumsByPlays,
    required this.trend,
    required this.recent,
  });

  final Duration totalListened;
  final int qualifiedPlayCount;
  final int songCount;
  final int artistCount;
  final int albumCount;
  final List<ListeningRank> songRanks;
  final List<ListeningRank> artistRanks;
  final List<ListeningRank> albumRanks;
  final List<ListeningRank> songsByPlays, artistsByPlays, albumsByPlays;
  final List<ListeningBucket> trend;
  final List<PlaybackHistoryEvent> recent;
}

String recentHistoryItemKey(PlaybackHistoryEvent event, int index) =>
    'recent-history-item-${event.path}-${event.startedAt.microsecondsSinceEpoch}-$index';

ListeningReport buildListeningReport(
  Iterable<PlaybackHistoryEvent> events,
  ReportPeriod period,
  Map<String, Audio> metadata,
) {
  return listeningReportSteps(events, period, metadata).last!;
}

/// Each null is a safe point to yield the UI thread. The final item is the
/// immutable report. Small libraries can consume the same steps synchronously.
Iterable<ListeningReport?> listeningReportSteps(
  Iterable<PlaybackHistoryEvent> events,
  ReportPeriod period,
  Map<String, Audio> metadata,
) sync* {
  var processed = 0;
  final songs = <String, _RankTotal>{};
  final artists = <String, _RankTotal>{};
  final albums = <String, _RankTotal>{};
  final albumKeys = <(String, String), String>{};
  final artistLabels = <String, String>{};
  var totalListened = Duration.zero;
  var qualifiedPlayCount = 0;
  final trend = _timeline(period);
  final recent = RecentPlays();

  for (final event
      in events is List<PlaybackHistoryEvent> ? events.reversed : events) {
    if (++processed % 256 == 0) yield null;
    if (!event.qualified || !period.contains(event.startedAt)) continue;
    recent.add(event);
    if (trend.isNotEmpty) {
      final date = period.start.isUtc
          ? event.startedAt.toUtc()
          : event.startedAt.toLocal();
      final index = switch (period.range) {
        ReportRange.week => date.weekday - 1,
        ReportRange.month => date.day - 1,
        _ => (date.year - period.start.year) * 12 +
            date.month -
            period.start.month,
      };
      final bucket = trend[index];
      bucket._plays++;
      bucket._listened += event.listened;
    }

    totalListened += event.listened;
    qualifiedPlayCount += 1;
    final audio = metadata[event.path];
    _add(
      songs,
      event.path,
      audio?.title.trim().isNotEmpty == true ? audio!.title : event.path,
      event.listened,
    );
  }

  // All events for a path share the same artist and album in this snapshot.
  for (final song in songs.values) {
    if (++processed % 256 == 0) yield null;
    final audio = metadata[song.key];
    if (audio == null) continue;
    if (audio.artist.trim().isNotEmpty) {
      final artist =
          artistLabels.putIfAbsent(audio.artist, () => audio.displayArtist);
      _add(artists, artist.toLowerCase(), artist, song.listened,
          count: song.playCount);
    }
    if (audio.album.trim().isNotEmpty) {
      final albumKey = albumKeys.putIfAbsent(
          (audio.album, audio.effectiveAlbumArtist), () => audio.albumKey);
      _add(albums, albumKey, audio.album, song.listened, count: song.playCount);
    }
  }

  final ranks = <List<ListeningRank>>[];
  for (final countFirst in [false, true]) {
    for (final totals in [songs, artists, albums]) {
      final best = <_RankTotal>[];
      for (final total in totals.values) {
        if (++processed % 256 == 0) yield null;
        _insertRank(best, total, countFirst);
      }
      ranks.add(List.unmodifiable(best.map((t) => ListeningRank(
          key: t.key,
          name: t.name,
          playCount: t.playCount,
          listened: t.listened))));
    }
  }
  yield ListeningReport(
    totalListened: totalListened,
    qualifiedPlayCount: qualifiedPlayCount,
    songCount: songs.length,
    artistCount: artists.length,
    albumCount: albums.length,
    songRanks: ranks[0],
    artistRanks: ranks[1],
    albumRanks: ranks[2],
    songsByPlays: ranks[3],
    artistsByPlays: ranks[4],
    albumsByPlays: ranks[5],
    trend: trend,
    recent: recent.items,
  );
}

void _add(
  Map<String, _RankTotal> totals,
  String key,
  String name,
  Duration listened, {
  int count = 1,
}) {
  final total = totals.putIfAbsent(key, () => _RankTotal(key, name));
  total.playCount += count;
  total.listened += listened;
}

void _insertRank(List<_RankTotal> ranks, _RankTotal total, bool byPlays) {
  if (ranks.length == 10 && _compareRanks(total, ranks.last, byPlays) >= 0) {
    return;
  }
  var low = 0;
  var high = ranks.length;
  while (low < high) {
    final mid = (low + high) ~/ 2;
    if (_compareRanks(total, ranks[mid], byPlays) < 0) {
      high = mid;
    } else {
      low = mid + 1;
    }
  }
  ranks.insert(low, total);
  if (ranks.length > 10) ranks.removeLast();
}

/// Let pending input, paint and playback events run between short slices.
/// Check cancellation before resuming an iterator over live history.
Future<T?> runReportBatches<T extends Object>(
    Iterable<T?> steps, bool Function() isCurrent) async {
  final clock = Stopwatch()..start();
  for (final result in steps) {
    if (result != null) return result;
    if (clock.elapsedMicroseconds >= 2500) {
      await Future<void>.delayed(Duration.zero);
      if (!isCurrent()) return null;
      clock.reset();
    }
  }
  throw StateError('Report calculation ended without a result');
}

int _compareRanks(_RankTotal a, _RankTotal b, bool countFirst) {
  final byPlays = b.playCount.compareTo(a.playCount);
  if (countFirst && byPlays != 0) return byPlays;
  final byDuration = b.listened.compareTo(a.listened);
  if (byDuration != 0) return byDuration;
  if (byPlays != 0) return byPlays;
  final byName = a.name.compareTo(b.name);
  return byName != 0 ? byName : a.key.compareTo(b.key);
}

class _RankTotal {
  _RankTotal(this.key, this.name);

  final String key;
  final String name;
  var playCount = 0;
  var listened = Duration.zero;
}

DateTime _calendarDate(DateTime source, int year, int month, int day) =>
    source.isUtc ? DateTime.utc(year, month, day) : DateTime(year, month, day);

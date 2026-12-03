import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playback_history_models.dart';

class ReportPeriod {
  ReportPeriod({required this.start, required this.end})
      : assert(end.isAfter(start));

  final DateTime start;
  final DateTime end;

  factory ReportPeriod.currentWeek(DateTime now) {
    final start = _calendarDate(
      now,
      now.year,
      now.month,
      now.day - now.weekday + DateTime.monday,
    );
    return ReportPeriod(start: start, end: start.add(const Duration(days: 7)));
  }

  factory ReportPeriod.currentMonth(DateTime now) {
    final start = _calendarDate(now, now.year, now.month, 1);
    return ReportPeriod(
        start: start, end: _calendarDate(now, now.year, now.month + 1, 1));
  }

  factory ReportPeriod.recentTwelveMonths(DateTime now) => ReportPeriod(
        start: _calendarDate(now, now.year - 1, now.month, now.day),
        end: now.add(const Duration(microseconds: 1)),
      );

  factory ReportPeriod.range(DateTime start, DateTime end) =>
      ReportPeriod(start: start, end: end);

  bool contains(DateTime timestamp) =>
      !timestamp.isBefore(start) && timestamp.isBefore(end);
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
  });

  final Duration totalListened;
  final int qualifiedPlayCount;
  final int songCount;
  final int artistCount;
  final int albumCount;
  final List<ListeningRank> songRanks;
  final List<ListeningRank> artistRanks;
  final List<ListeningRank> albumRanks;
}

String recentHistoryItemKey(PlaybackHistoryEvent event, int index) =>
    'recent-history-item-${event.path}-${event.startedAt.microsecondsSinceEpoch}-$index';

ListeningReport buildListeningReport(
  Iterable<PlaybackHistoryEvent> events,
  ReportPeriod period,
  Map<String, Audio> metadata,
) {
  final songs = <String, _RankTotal>{};
  final artists = <String, _RankTotal>{};
  final albums = <String, _RankTotal>{};
  final albumKeys = <(String, String), String>{};
  final artistLabels = <String, String>{};
  var totalListened = Duration.zero;
  var qualifiedPlayCount = 0;

  for (final event in events) {
    if (!event.qualified || !period.contains(event.startedAt)) continue;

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

  return ListeningReport(
    totalListened: totalListened,
    qualifiedPlayCount: qualifiedPlayCount,
    songCount: songs.length,
    artistCount: artists.length,
    albumCount: albums.length,
    songRanks: _topTen(songs.values),
    artistRanks: _topTen(artists.values),
    albumRanks: _topTen(albums.values),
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

List<ListeningRank> _topTen(Iterable<_RankTotal> totals) {
  final ranks = <_RankTotal>[];
  for (final total in totals) {
    if (ranks.length == 10 && _compareRanks(total, ranks.last) >= 0) continue;
    var low = 0;
    var high = ranks.length;
    while (low < high) {
      final mid = (low + high) ~/ 2;
      if (_compareRanks(total, ranks[mid]) < 0) {
        high = mid;
      } else {
        low = mid + 1;
      }
    }
    ranks.insert(low, total);
    if (ranks.length > 10) ranks.removeLast();
  }
  return List.unmodifiable(ranks.map((total) => ListeningRank(
        key: total.key,
        name: total.name,
        playCount: total.playCount,
        listened: total.listened,
      )));
}

int _compareRanks(_RankTotal a, _RankTotal b) {
  final byDuration = b.listened.compareTo(a.listened);
  if (byDuration != 0) return byDuration;
  final byPlays = b.playCount.compareTo(a.playCount);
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

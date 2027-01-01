import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/listening_report.dart';
import 'package:coriander_player/library/playback_history_models.dart';

/// Calendar dates use the clock of the report. Serial days avoid 23/25-hour
/// daylight-saving days changing the streak or an interval between two plays.
int _day(DateTime d) =>
    DateTime.utc(d.year, d.month, d.day).millisecondsSinceEpoch ~/
    Duration.millisecondsPerDay;
DateTime _local(DateTime t, DateTime now) =>
    now.isUtc ? t.toUtc() : t.toLocal();

class ListeningDay {
  ListeningDay(this.date);
  final DateTime date;
  int _plays = 0;
  Duration _duration = Duration.zero;
  int get plays => _plays;
  Duration get duration => _duration;
}

enum MemoryKind {
  replay('反复聆听', '本期至少听过两次，按次数排序'),
  reunion('久别重逢', '本期再次听到，距上一次至少 30 天'),
  discovery('初次相遇', '在保留的听歌记录中，本期首次出现');

  const MemoryKind(this.label, this.description);
  final String label, description;
}

class MemorySong {
  const MemorySong(this.audio, this.plays, this.gap, this.first);
  final Audio audio;
  final int plays, gap;
  final DateTime first;
}

class ListeningHabits {
  const ListeningHabits(
      this.hourly, this.previousArtist, this.currentArtist, this.mixes);
  final List<int> hourly;
  final String? previousArtist, currentArtist;
  final Map<MemoryKind, List<MemorySong>> mixes;
  int get plays => hourly.fold(0, (sum, count) => sum + count);
  int get peakHour {
    var peak = 0;
    for (var i = 1; i < 24; i++) {
      if (hourly[i] > hourly[peak]) peak = i;
    }
    return peak;
  }
}

class ListeningFootprints {
  const ListeningFootprints(this.days, this.activeDays, this.streak,
      this.longest, this.peak, this.habits);
  final List<ListeningDay> days;
  final int activeDays, streak, longest;
  final ListeningDay? peak;
  final Map<ReportRange, ListeningHabits> habits;
}

class _Track {
  _Track(this.audio, this.first);
  final Audio audio;
  final DateTime first;
  int plays = 0, gap = 0;
  int? lastDay;
}

class _Artists {
  final totals = <String, int>{};
  String? leader;
  int longest = 0;
  void add(String name, int milliseconds) {
    if (name.isEmpty || milliseconds <= 0) return;
    final key = name.toLowerCase();
    final total = totals[key] = (totals[key] ?? 0) + milliseconds;
    if (total > longest ||
        (total == longest && key.compareTo(leader!.toLowerCase()) < 0)) {
      longest = total;
      leader = name;
    }
  }
}

// Retain at most twenty songs per mix. Never sort the full library.
void _consider(
    List<MemorySong> list, MemorySong song, int Function(MemorySong) score) {
  int compare(MemorySong a, MemorySong b) {
    final order = score(b).compareTo(score(a));
    return order != 0 ? order : a.audio.path.compareTo(b.audio.path);
  }

  if (list.length == 20 && compare(song, list.last) >= 0) return;
  var i = list.length;
  while (i > 0 && compare(song, list[i - 1]) < 0) {
    i--;
  }
  list.insert(i, song);
  if (list.length > 20) list.removeLast();
}

/// Only used on the insights tab. Bucket references live for one calculation,
/// so arbitrary input order does not require sorting or copying the history.
Iterable<ListeningFootprints?> listeningFootprintSteps(
    Iterable<PlaybackHistoryEvent> events,
    DateTime now,
    Map<String, Audio> metadata) sync* {
  DateTime date(int month, int day) => now.isUtc
      ? DateTime.utc(now.year, month, day)
      : DateTime(now.year, month, day);
  final year = ReportPeriod.recentTwelveMonths(now);
  final origin = _day(year.start);
  final days = List.generate(_day(now) - origin + 1,
      (i) => ListeningDay(date(now.month - 12, now.day + i)));
  final buckets = List.generate(days.length, (_) => <PlaybackHistoryEvent>[]);
  final hours = {
    for (final range in ReportRange.values) range: List.filled(24, 0)
  };
  final week = ReportRange.week.period(now).start;
  final month = ReportRange.month.period(now).start;
  var work = 0;
  for (final event in events) {
    if (++work % 256 == 0) yield null;
    if (!event.qualified || !year.contains(event.startedAt)) continue;
    final local = _local(event.startedAt, now);
    final index = _day(local) - origin;
    final day = days[index];
    day._plays++;
    day._duration += event.listened;
    buckets[index].add(event);
    hours[ReportRange.year]![local.hour]++;
    if (!local.isBefore(week)) hours[ReportRange.week]![local.hour]++;
    if (!local.isBefore(month)) hours[ReportRange.month]![local.hour]++;
  }
  var active = 0, streak = 0, longest = 0;
  ListeningDay? peak;
  for (final day in days) {
    if (day.plays == 0) {
      streak = 0;
      continue;
    }
    active++;
    streak++;
    if (streak > longest) longest = streak;
    if (peak == null || day.duration >= peak.duration) peak = day;
  }
  final habits = <ReportRange, ListeningHabits>{};
  // Compare artists over matching weekdays / days of the month. Annual
  // history only retains one year, so compare the two halves within it.
  final halfMonthEnd = date(now.month - 5, 0).day;
  final half = date(now.month - 6, now.day.clamp(1, halfMonthEnd));
  final labels = <String, String>{};
  for (final range in ReportRange.values) {
    final periodStart = range.period(now).start;
    final start = _day(periodStart) - origin;
    final compareStart =
        range == ReportRange.year ? _day(half) - origin : start;
    final before = switch (range) {
      ReportRange.week => start - 7,
      ReportRange.month => _day(date(now.month - 1, 1)) - origin,
      ReportRange.year => 0,
    };
    final beforeEnd = switch (range) {
      ReportRange.week => before + now.weekday,
      ReportRange.month => (before + now.day).clamp(before, start),
      ReportRange.year => compareStart,
    };
    final previous = _Artists(), current = _Artists();
    final tracks = <String, _Track>{};
    for (var i = 0; i < days.length; i++) {
      for (final event in buckets[i]) {
        if (++work % 256 == 0) yield null;
        final audio = metadata[event.path];
        if (audio == null) continue;
        final track =
            tracks.putIfAbsent(event.path, () => _Track(audio, days[i].date));
        if (i >= start) {
          track.plays++;
          if (track.lastDay != null && i - track.lastDay! > track.gap) {
            track.gap = i - track.lastDay!;
          }
        }
        track.lastDay = i;
        if (i >= compareStart || (i >= before && i < beforeEnd)) {
          final name = labels.putIfAbsent(audio.artist,
              () => audio.artist.trim().isEmpty ? '' : audio.displayArtist);
          (i >= compareStart ? current : previous)
              .add(name, event.listened.inMilliseconds);
        }
      }
    }
    final mixes = {for (final kind in MemoryKind.values) kind: <MemorySong>[]};
    for (final track in tracks.values) {
      if (++work % 256 == 0) yield null;
      if (track.plays == 0) continue;
      final song = MemorySong(track.audio, track.plays, track.gap, track.first);
      if (song.plays >= 2) {
        _consider(mixes[MemoryKind.replay]!, song, (s) => s.plays);
      }
      if (song.gap >= 30) {
        _consider(mixes[MemoryKind.reunion]!, song, (s) => s.gap);
      }
      if (!song.first.isBefore(periodStart)) {
        _consider(mixes[MemoryKind.discovery]!, song,
            (s) => s.first.millisecondsSinceEpoch);
      }
    }
    habits[range] = ListeningHabits(
        List.unmodifiable(hours[range]!), previous.leader, current.leader, {
      for (final entry in mixes.entries)
        entry.key: List.unmodifiable(entry.value)
    });
  }
  yield ListeningFootprints(List.unmodifiable(days), active, streak, longest,
      peak, Map.unmodifiable(habits));
}

/// Resolve one day only when requested. The dialog gets a snapshot, without
/// keeping a second copy of a year's event references in the cached summary.
Iterable<List<PlaybackHistoryEvent>?> listeningDaySteps(
    Iterable<PlaybackHistoryEvent> events, DateTime day, DateTime now) sync* {
  final matches = <PlaybackHistoryEvent>[];
  DateTime midnight(int offset) => day.isUtc
      ? DateTime.utc(day.year, day.month, day.day + offset)
      : DateTime(day.year, day.month, day.day + offset);
  final start = midnight(0), end = midnight(1);
  var work = 0;
  for (final event in events) {
    if (++work % 256 == 0) yield null;
    if (event.qualified &&
        !event.startedAt.isAfter(now) &&
        !event.startedAt.isBefore(start) &&
        event.startedAt.isBefore(end)) {
      matches.add(event);
    }
  }
  matches.sort((a, b) => b.startedAt.compareTo(a.startedAt));
  yield matches;
}

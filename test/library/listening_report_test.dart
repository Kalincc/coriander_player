import 'dart:convert';
import 'dart:io';

import 'package:coriander_player/library/annual_report.dart';
import 'package:coriander_player/library/local_json_store.dart';
import 'package:coriander_player/play_service/playback_history_service.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/listening_footprints.dart';
import 'package:coriander_player/library/listening_report.dart';
import 'package:coriander_player/library/playback_history_models.dart';
import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:flutter_test/flutter_test.dart';

Audio makeAudio(String path, int index) => Audio(
      'Song $index',
      index.isEven ? 'Artist B' : 'Artist A',
      index.isEven ? 'Album B' : 'Album A',
      1,
      180,
      320,
      44100,
      path,
      1,
      1,
      'Lofty',
    );

PlaybackHistoryEvent event(
  String path,
  DateTime startedAt, {
  int seconds = 30,
  bool qualified = true,
}) =>
    PlaybackHistoryEvent(
      path: path,
      startedAt: startedAt,
      listened: Duration(seconds: seconds),
      qualified: qualified,
    );

void main() {
  setUpAll(() {
    RustLib.initMock(api: _TestRustLibApi());
  });

  test('footprints use local calendar days and qualified plays in any order',
      () {
    final now = DateTime.utc(2026, 8, 5, 23, 59);
    final events = [
      event('a', DateTime.utc(2026, 8, 5, 22, 15), seconds: 80),
      event('b', DateTime.utc(2026, 8, 3, 14)),
      event('a', DateTime.utc(2026, 8, 5, 22), seconds: 40),
      event('a', DateTime.utc(2026, 8, 4, 15)),
      event('missing', DateTime.utc(2026, 8, 5)),
      event('b', DateTime.utc(2026, 8, 5, 23), qualified: false),
      event('b', now.add(const Duration(seconds: 1))),
      event('c', DateTime.utc(2026, 7, 28)),
      event('a', DateTime.utc(2026, 7, 5)),
      event('a', DateTime.utc(2025, 8, 4, 23, 59)),
    ];
    final data = listeningFootprintSteps(events, now, {
      'a': makeAudio('a', 1),
      'b': makeAudio('b', 2),
      'c': makeAudio('c', 4)
    }).last!;
    expect(data.days, hasLength(366));
    expect(data.activeDays, 5);
    expect(data.streak, 3);
    expect(data.longest, 3);
    expect(data.peak, same(data.days.last));
    expect(data.peak!.duration, const Duration(seconds: 150));
    final week = data.habits[ReportRange.week]!;
    expect(week.plays, 5);
    expect(week.hourly, hasLength(24));
    expect(week.peakHour, 22);
    expect(week.hourly[22], 2);
    expect(week.previousArtist, 'Artist B');
    expect(week.currentArtist, 'Artist A');
    expect(week.mixes[MemoryKind.replay]!.single.plays, 3);
    expect(week.mixes[MemoryKind.reunion]!.single.gap, 30);
    expect(week.mixes[MemoryKind.discovery]!.single.audio.path, 'b');
    expect(data.habits[ReportRange.month]!.previousArtist, 'Artist A');
    expect(data.habits[ReportRange.year]!.plays, 7);
    expect(listeningDaySteps(events, data.days.last.date, now).last,
        [events[0], events[2], events[4]]);
  });

  test('leap day, half-year boundary, empty history and interrupted streak',
      () {
    final now = DateTime.utc(2024, 3, 1);
    final data = listeningFootprintSteps(
        [
          event('a', DateTime.utc(2023, 9, 1)),
          event('b', DateTime.utc(2023, 8, 31)),
          event('a', DateTime.utc(2024, 2, 29)),
        ],
        now,
        {'a': makeAudio('a', 1), 'b': makeAudio('b', 2)}).last!;
    expect(data.days, hasLength(367));
    expect(data.peak!.date, DateTime.utc(2024, 2, 29));
    expect(data.longest, 2);
    expect(data.streak, 0);
    expect(data.habits[ReportRange.year]!.previousArtist, 'Artist B');
    expect(data.habits[ReportRange.year]!.currentArtist, 'Artist A');
    final empty = listeningFootprintSteps([], now, {}).last!;
    expect(empty.peak, isNull);
    expect(empty.habits[ReportRange.year]!.plays, 0);
  });

  test('mixes are bounded, deterministic and use consecutive play dates', () {
    final now = DateTime(2026, 8, 5, 21);
    final songs = {for (var i = 29; i >= 0; i--) 'p$i': makeAudio('p$i', i)};
    final events = [
      for (final path in songs.keys) ...[event(path, now), event(path, now)],
      event('p0', DateTime(2026, 6, 1)),
      event('p0', DateTime(2026, 8, 1)),
    ];
    final mixes = listeningFootprintSteps(events, now, songs)
        .last!
        .habits[ReportRange.week]!
        .mixes;
    expect(mixes[MemoryKind.replay], hasLength(20));
    expect(mixes[MemoryKind.replay]!.first.audio.path, 'p0');
    expect(mixes[MemoryKind.discovery], hasLength(20));
    expect(mixes[MemoryKind.discovery]!.first.audio.path, 'p1');
    expect(mixes[MemoryKind.reunion], isEmpty);
  });

  test('calendar year includes leap day, excludes future and unqualified plays',
      () {
    final now = DateTime.utc(2024, 12, 31, 23);
    final result = annualReportSteps(
        [
          event('prior', DateTime.utc(2023, 12, 31, 23)),
          event('a', DateTime.utc(2024, 1, 1, 22)),
          event('b', DateTime.utc(2024, 2, 29, 22), seconds: 180),
          event('a', now),
          event('a', now, qualified: false),
          event('future', now.add(const Duration(seconds: 1))),
        ],
        2024,
        now,
        {'a': makeAudio('a', 1), 'b': makeAudio('b', 2)}).last!;
    expect(result.activeDays, 3);
    expect(result.duration, const Duration(minutes: 4));
    expect(result.days, hasLength(366));
    expect(result.date(result.peak), DateTime.utc(2024, 2, 29));
    expect(result.keyword, '夜间听众');
    expect(result.artist, 'Artist B');
    expect(result.album, 'Album B');
    expect(result.songs.first.title, 'Song 2');
    expect(result.songs.last.plays, 2);
    expect(result.span, '1 月 1 日 至 12 月 31 日');
    expect(AnnualReport.fromJson(jsonDecode(jsonEncode(result))).toJson(),
        result.toJson());
  });

  test('annual archive retains pre-pruning summaries and recovers a backup',
      () async {
    final dir = await Directory.systemTemp.createTemp('coriander-annual-');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalJsonStore(dir);
    final now = DateTime(2026, 6, 1);
    final songs = [for (var i = 0; i < 18; i++) makeAudio('song$i', i)];
    final archive = AnnualArchive(store, () => songs);
    await store.writeAtomically('play_history.json', {
      'version': 1,
      'events': [
        for (final song in songs) event(song.path, DateTime(2025, 1, 1)),
        event('song1', DateTime(2025, 12, 31)),
        event('song1', DateTime(2026, 2)),
      ]
    });
    final history =
        PlaybackHistoryService(store: store, now: () => now, archive: archive);
    addTearDown(history.dispose);
    await history.load();
    expect(history.events, hasLength(2));
    final saved = (await archive.read())[2025]!;
    expect(saved.songs, hasLength(10));
    expect(saved.plays, 19);
    expect(saved.songCount, 18);
    expect(saved.songs.first.path, 'song1');
    expect(jsonEncode(saved), isNot(contains('startedAt')));
    await history.load();
    expect((await archive.read())[2025]!.plays, 19);
    archive.capture([event('song1', DateTime(2024, 1))], now);
    expect((await archive.read()).keys, containsAll([2024, 2025]));
    final file = File('${dir.path}/${AnnualArchive.file}');
    await file.writeAsString('{"version":1,"years":[{}]}');
    expect((await archive.read())[2025]!.plays, 19);
    expect(
        (await store.read(AnnualArchive.file) as Map)['years'], hasLength(1));
  });

  test('a session spanning midnight belongs to its starting year', () async {
    var now = DateTime(2026, 12, 31, 23, 59);
    final dir = await Directory.systemTemp.createTemp('coriander-midnight-');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalJsonStore(dir);
    final song = makeAudio('song', 1);
    final archive = AnnualArchive(store, () => [song]);
    final history =
        PlaybackHistoryService(store: store, now: () => now, archive: archive);
    addTearDown(history.dispose);
    await history.load();
    history.startSession(song);
    history.recordPosition(const Duration(seconds: 90));
    now = DateTime(2027, 1, 1, 0, 1);
    await history.endSession();
    expect((await archive.read())[2026]!.duration, const Duration(seconds: 90));
    expect(history.events.single.path, song.path);
  });

  test(
      'a corrupt archive leaves playback history usable and is not overwritten',
      () async {
    final dir =
        await Directory.systemTemp.createTemp('coriander-invalid-year-');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalJsonStore(dir);
    final archive = AnnualArchive(store, () => []);
    final now = DateTime(2026, 1, 1);
    await store.writeAtomically(AnnualArchive.file, {'version': 999});
    await store.writeAtomically('play_history.json', {
      'version': 1,
      'events': [event('a', DateTime(2025, 11))]
    });
    final history =
        PlaybackHistoryService(store: store, now: () => now, archive: archive);
    addTearDown(history.dispose);
    await history.load();
    await expectLater(archive.read(), throwsFormatException);
    expect(archive.failed, isTrue);
    history.startSession(makeAudio('a', 1));
    history.recordPosition(const Duration(seconds: 40));
    await history.endSession();
    expect(
        (await store.read('play_history.json') as Map)['events'], hasLength(2));
    expect(await store.read(AnnualArchive.file), {'version': 999});
  });

  test('uses Monday and month boundaries with an exclusive period end', () {
    final monday = DateTime(2026, 8, 3);
    final metadata = {
      'D:/music/inside.flac': makeAudio('D:/music/inside.flac', 1),
      'D:/music/end.flac': makeAudio('D:/music/end.flac', 2),
    };

    final report = buildListeningReport(
      [
        event('D:/music/inside.flac', monday),
        event('D:/music/end.flac', DateTime(2026, 8, 10)),
      ],
      ReportPeriod.currentWeek(DateTime(2026, 8, 5, 14)),
      metadata,
    );

    expect(ReportPeriod.currentWeek(DateTime(2026, 8, 5)).start, monday);
    expect(report.qualifiedPlayCount, 1);
    expect(report.songRanks.single.name, 'Song 1');
    expect(ReportPeriod.currentMonth(DateTime(2027, 1, 12)).start,
        DateTime(2027, 1));
  });

  test('keeps UTC clock basis for the recent twelve month boundary', () {
    final now = DateTime.utc(2026, 8, 5, 14, 30);

    final period = ReportPeriod.recentTwelveMonths(now);

    expect(period.start, DateTime.utc(2025, 8, 5));
    expect(period.end, DateTime.utc(2026, 8, 5, 14, 30, 0, 0, 1));
  });

  test('creates unique recent-history keys for repeated song events', () {
    final repeated = event(
      'D:/music/repeated.flac',
      DateTime.utc(2026, 8, 5, 14, 30),
    );

    expect(recentHistoryItemKey(repeated, 0),
        isNot(recentHistoryItemKey(repeated, 1)));
  });

  test('aggregates the top ten ranks by duration then plays then name', () {
    final metadata = <String, Audio>{};
    final events = <PlaybackHistoryEvent>[];
    final startedAt = DateTime(2026, 8, 11, 9);

    for (var index = 0; index < 11; index++) {
      final path = 'D:/music/$index.flac';
      metadata[path] = makeAudio(path, index);
      events.add(event(path, startedAt, seconds: 30));
    }
    events.add(event('D:/music/0.flac', startedAt, seconds: 40));
    events.add(event('D:/music/1.flac', startedAt, seconds: 30));
    events.add(event('D:/music/missing.flac', startedAt, seconds: 120));
    events.add(event('D:/music/2.flac', startedAt, qualified: false));

    final report = buildListeningReport(
      events,
      ReportPeriod.currentMonth(startedAt),
      metadata,
    );

    expect(report.totalListened, const Duration(seconds: 520));
    expect(report.qualifiedPlayCount, 14);
    expect(report.songRanks, hasLength(10));
    expect(report.songRanks.first, isA<ListeningRank>());
    expect(report.songRanks.first.name, 'D:/music/missing.flac');
    expect(report.songRanks.first.playCount, 1);
    expect(report.songRanks.first.listened, const Duration(seconds: 120));
    expect(report.songRanks[1].name, 'Song 0');
    expect(report.songRanks[2].name, 'Song 1');
    expect(report.songRanks.map((rank) => rank.name),
        contains('D:/music/missing.flac'));
    expect(report.songRanks.last.name, 'Song 7');
    expect(
        report.artistRanks.map((rank) => rank.name), ['Artist B', 'Artist A']);
    expect(report.albumRanks.map((rank) => rank.name), ['Album B', 'Album A']);
    for (final rank in [report.artistRanks.first, report.albumRanks.first]) {
      expect(rank.playCount, 7);
      expect(rank.listened, const Duration(seconds: 220));
    }
  });

  test('uses play count and name only to break duration ties', () {
    final startedAt = DateTime(2026, 8, 11, 9);
    Audio named(String path, String name) => Audio(
          name,
          '$name Artist',
          '$name Album',
          1,
          180,
          320,
          44100,
          path,
          1,
          1,
          'test',
        );
    final metadata = {
      'long': named('long', 'Long'),
      'frequent': named('frequent', 'Frequent'),
      'single': named('single', 'Single'),
      'alpha': named('alpha', 'Alpha'),
      'beta': named('beta', 'Beta'),
    };
    final report = buildListeningReport(
      [
        event('long', startedAt, seconds: 120),
        event('frequent', startedAt, seconds: 30),
        event('frequent', startedAt, seconds: 30),
        event('single', startedAt, seconds: 60),
        event('beta', startedAt, seconds: 30),
        event('alpha', startedAt, seconds: 30),
      ],
      ReportPeriod.currentMonth(startedAt),
      metadata,
    );

    expect(
      report.songRanks.map((rank) => rank.name),
      ['Long', 'Frequent', 'Single', 'Alpha', 'Beta'],
    );
    expect(report.artistRanks.first.name, 'Long Artist');
    expect(report.albumRanks.first.name, 'Long Album');
  });

  test('daily buckets and play-count ranks use all qualified records', () {
    final day = DateTime.utc(2026, 8, 5);
    final metadata = {
      for (var i = 0; i < 11; i++) 'song$i': makeAudio('song$i', i)
    };
    final report = buildListeningReport([
      for (var i = 0; i < 10; i++) event('song$i', day, seconds: 160),
      for (var i = 0; i < 3; i++)
        event('song10', day.add(const Duration(days: 1))),
      event('song10', day, qualified: false),
      event('song10', DateTime.utc(2026, 8, 10)),
    ], ReportPeriod.currentWeek(day), metadata);
    expect(report.trend.map((b) => b.plays), [0, 0, 10, 3, 0, 0, 0]);
    expect(report.trend[3].listened, const Duration(seconds: 90));
    expect(report.songRanks.any((s) => s.key == 'song10'), isFalse);
    expect(report.songsByPlays.first.key, 'song10');
    expect(report.artistsByPlays.first.playCount, 8);
    expect(report.albumsByPlays.first.playCount, 8);
    expect(report.recent.length, 13);
  });

  test('leap days, annual partial months and out-of-order recent plays', () {
    final now = DateTime.utc(2024, 2, 29, 20);
    final events = [
      event('old', DateTime.utc(2023, 2, 28)),
      for (var i = 0; i < 25; i++)
        event('song$i', DateTime.utc(2024, 2, 29, 12, (i * 7) % 25)),
      event('future', DateTime.utc(2024, 2, 29, 21)),
      event('first', DateTime.utc(2023, 3, 1)),
    ];
    final year =
        buildListeningReport(events, ReportPeriod.recentTwelveMonths(now), {});
    expect(year.trend.first.plays, 1);
    expect(year.trend.last.plays, 25);
    expect(year.recent.map((e) => e.startedAt.minute),
        List.generate(20, (i) => 24 - i));
    final month =
        buildListeningReport(events, ReportPeriod.currentMonth(now), {});
    expect(month.trend.length, 29);
    final repeatedMonth = buildListeningReport(
        [
          event('first', DateTime.utc(2025, 12, 8)),
          event('last', DateTime.utc(2026, 12, 1))
        ],
        ReportPeriod.recentTwelveMonths(DateTime.utc(2026, 12, 8)),
        {});
    expect(repeatedMonth.trend, hasLength(13));
    expect(repeatedMonth.trend.first.plays, 1);
    expect(repeatedMonth.trend.last.plays, 1);
  });

  test('top ten remains deterministic across a large equal-name tie', () {
    final now = DateTime(2026, 8, 11);
    final paths = [for (var i = 199; i >= 0; i--) 'path-$i'];
    final metadata = {
      for (final path in paths) path: makeAudio(path, 0)..title = 'Same title'
    };
    final report = buildListeningReport(
        [for (final path in paths) event(path, now)],
        ReportPeriod.currentMonth(now),
        metadata);
    final expected = List.of(paths)..sort();
    expect(report.songCount, 200);
    expect(report.songRanks.map((rank) => rank.key), expected.take(10));
  });
}

class _TestRustLibApi implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName ==
        #crateApiSystemThemeSystemThemeGetSystemTheme) {
      return const SystemTheme(
        fore: (255, 0, 0, 0),
        accent: (255, 0, 0, 0),
      );
    }
    throw UnimplementedError(invocation.memberName.toString());
  }
}

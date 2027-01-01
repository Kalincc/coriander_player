// Opt-in benchmark: flutter test --no-pub tool/library_performance_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:coriander_player/library/annual_report.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/artist_identity_service.dart';
import 'package:coriander_player/library/listening_report.dart';
import 'package:coriander_player/library/listening_footprints.dart';
import 'package:coriander_player/library/local_json_store.dart';
import 'package:coriander_player/library/playback_history_models.dart';
import 'package:coriander_player/play_service/playback_history_service.dart';
import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: _ThemeApi()));
  test('synthetic library and history workload', () async {
    final directory = await Directory.systemTemp.createTemp('coriander-perf-');
    addTearDown(() => directory.delete(recursive: true));
    final index = File('${directory.path}/index.json');
    final audios = List.generate(
        20000,
        (i) => Audio('Song $i', '歌手 ${i ~/ 100}', '專輯 ${i ~/ 10}', i % 10 + 1,
            180, 320, 44100, 'D:/music/song-$i.flac', 0, 0, 'test'));
    await index.writeAsString(jsonEncode({
      'folders': [
        {
          'path': 'D:/music',
          'modified': 0,
          'latest': 0,
          'audios': audios.map((audio) => audio.toMap()).toList(),
        },
      ],
    }));
    final now = DateTime(2026, 11, 9, 12);
    final store = LocalJsonStore(directory);
    await store.writeAtomically('play_history.json', {
      'version': 1,
      'events': List.generate(
          50000,
          (i) => PlaybackHistoryEvent(
                  path: audios[i % audios.length].path,
                  startedAt: now.subtract(Duration(minutes: i * 5)),
                  listened: const Duration(minutes: 3),
                  qualified: true)
              .toMap()),
    });
    final history = PlaybackHistoryService(store: store, now: () => now);
    addTearDown(history.dispose);
    await history.load();
    final period = ReportPeriod.recentTwelveMonths(now);
    final metadata = {for (final audio in audios) audio.path: audio};

    await _measure(
        'index load', () => AudioLibrary.initFromIndex(indexFile: index));
    expect(AudioLibrary.instance.audioCollection.length, audios.length);
    await _measure('history save', () async {
      history.startSession(audios.first);
      history.recordPosition(const Duration(minutes: 3));
      await history.endSession();
    });
    await _measure('annual report', () {
      final report = buildListeningReport(history.events, period, metadata);
      expect(report.qualifiedPlayCount, history.events.length);
    });
    await _measure('annual report sliced', () async {
      final report = await runReportBatches(
          listeningReportSteps(history.events, period, metadata), () => true);
      expect(report?.qualifiedPlayCount, history.events.length);
    });
    await _measure('calendar year review sliced', () async {
      final report = await runReportBatches(
          annualReportSteps(
              history.events.toList(growable: false), now.year, now, metadata),
          () => true);
      expect(report!.plays, history.events.length);
      expect(report.songs, hasLength(10));
    });
    await _measure('listening footprints sliced', () async {
      final summary = await runReportBatches(
          listeningFootprintSteps(history.events, now, metadata), () => true);
      expect(summary!.habits[ReportRange.year]!.plays, history.events.length);
      expect(summary.days.fold<int>(0, (sum, day) => sum + day.plays),
          history.events.length);
    });
    await _measure('recent 20 x100', () {
      for (var i = 0; i < 100; i++) {
        expect(history.recent20.length, 20);
      }
    });
    final searchLibrary = AudioLibrary.forTesting([
      for (var i = 0; i < 1000; i++)
        Audio('Search $i', '艺术家 $i', 'Album $i', 1, 180, 320, 44100,
            'D:/music/search-$i.flac', 0, 0, 'test'),
    ]);
    await _measure('artist search (1000 names)', () {
      expect(
          searchLibrary.artistCollection.values.where((artist) =>
              searchLibrary.artistMatchesQuery(artist, 'no-such-alias')),
          isEmpty);
    });
    await _measure('identity evidence collection', () async {
      final identities = ArtistIdentityService(
          store: store,
          library: () => AudioLibrary.instance,
          artistSeparator: () => RegExp('/'),
          refresh: () async {});
      try {
        await identities.load();
      } finally {
        identities.dispose();
      }
    });
  });
}

class _ThemeApi implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName ==
        #crateApiSystemThemeSystemThemeGetSystemTheme) {
      return const SystemTheme(fore: (255, 0, 0, 0), accent: (255, 0, 0, 0));
    }
    throw UnimplementedError(invocation.memberName.toString());
  }
}

Future<void> _measure(String label, FutureOr<void> Function() work) async {
  final elapsed = <int>[];
  final gaps = <int>[];
  for (var i = 0; i <= 5; i++) {
    final clock = Stopwatch()..start();
    var last = 0;
    var longest = 0;
    final timer = Timer.periodic(const Duration(milliseconds: 4), (_) {
      final current = clock.elapsedMicroseconds;
      final gap = current - last;
      if (gap > longest) longest = gap;
      last = current;
    });
    try {
      final start = clock.elapsedMicroseconds;
      await work();
      if (i > 0) elapsed.add(clock.elapsedMicroseconds - start);
      await Future<void>.delayed(const Duration(milliseconds: 12));
      if (i > 0) gaps.add(longest);
    } finally {
      timer.cancel();
    }
  }
  String medianMs(List<int> samples) =>
      ((samples..sort())[samples.length ~/ 2] / 1000).toStringAsFixed(1);
  debugPrint(
      '$label: ${medianMs(elapsed)} ms wall, ${medianMs(gaps)} ms max timer gap (medians)');
}

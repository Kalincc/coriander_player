import 'dart:io';
import 'dart:math';

import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/fm_learning.dart';
import 'package:coriander_player/library/local_json_store.dart';
import 'package:coriander_player/library/playback_history_models.dart';
import 'package:coriander_player/library/private_fm.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime(2026, 12, 20, 0, 5);
const features = <double>[0, 0, 0, 0, 0, 1, 0];
Audio song(int id, String name) => Audio(
    'Song $id', name, '', 1, 180, null, null, 'D:/Music/$id.flac', 0, 0, null,
    artistSeparator: RegExp('/'));

void main() {
  test('one observation agrees with the closed form LinUCB result', () {
    final example = FmSample('a', now, FmSignal.more, features);
    final model = FmBandit([example], now);
    expect(model.score(features), closeTo(2 / 3 + .12 * sqrt(2 / 3), 1e-9));
    expect(
        FmBandit([example], now.add(const Duration(hours: 12))).score(features),
        closeTo(.12 * sqrt(2), 1e-9));
    expect(
        FmBandit([FmSample('a', now, FmSignal.less, features)], now)
            .score(features),
        isNegative);
    expect(FmBandit(List.filled(256, example), now).score(features).isFinite,
        isTrue);
  });

  test('listening times wrap around midnight and distinguish daytime songs',
      () {
    final songs = [song(0, 'Night'), song(1, 'Day')];
    final history = [
      // Compare time of day outside the separate seven-day repeat cooldown.
      for (var day = 3; day <= 11; day++)
        for (final (id, hour) in [(0, 23), (1, 11)])
          PlaybackHistoryEvent(
              path: songs[id].path,
              startedAt: DateTime(2026, 12, day, hour, 55),
              listened: const Duration(minutes: 3),
              qualified: true),
    ];
    expect(fmTimeMatch(now, DateTime(2026, 12, 19, 23, 55)), greaterThan(.99));
    for (final hour in [0, 12]) {
      final result = rankPrivateFm(songs, history,
          now: DateTime(2026, 12, 20, hour, 5),
          exploration: 0,
          random: Random(1));
      expect(result.first.audio, songs[hour ~/ 12]);
      expect(result.first.reason, contains('时段'));
    }
    final justPlayed = rankPrivateFm(songs, history,
        now: now, exploration: 0, tail: [songs.first.path]);
    expect(justPlayed.first.audio, songs.last);
  });

  test('feedback adapts related artists, excludes missing songs and fades', () {
    final songs = [song(0, 'Artist'), song(1, 'Artist'), song(2, 'Other')];
    List<Audio> order(FmSignal signal) => rankPrivateFm(songs, [],
        now: now,
        exploration: 0,
        random: Random(8),
        feedback: [
          FmSample('d:/music/0.flac', now, signal, features),
          FmSample('d:/missing', now, FmSignal.less, features)
        ],
        previous: [songs[0].path]).map((p) => p.audio).toList();
    expect(order(FmSignal.more).first, songs[1]);
    expect(order(FmSignal.less).first, songs[2]);
    expect(
        fmDecay(
            FmSample('a', now.subtract(const Duration(days: 30)), FmSignal.less,
                features),
            now),
        closeTo(.5, .00001));
  });

  test('skip, seek, interruption, replay and explicit choice remain distinct',
      () {
    final learning = FmLearning();
    FmListen listen() => FmListen(learning, 'a', features, now, 100);
    listen()
      ..progress(2)
      ..finish();
    listen()
      ..progress(2)
      ..progress(99, seek: true)
      ..progress(100)
      ..finish(completed: true);
    listen()
      ..progress(10)
      ..finish(manual: true);
    expect(learning.samples, isEmpty);
    listen()
      ..progress(2)
      ..finish(manual: true);
    listen()
      ..progress(8)
      ..finish(manual: true);
    listen()
      ..progress(70)
      ..finish(manual: true);
    listen().finish(replay: true);
    listen()
      ..choose(FmSignal.favorite)
      ..choose(FmSignal.less)
      ..finish(completed: true);
    expect(learning.samples.map((s) => s.signal), [
      FmSignal.skip,
      FmSignal.repeatedSkip,
      FmSignal.mostly,
      FmSignal.replay,
      FmSignal.less
    ]);
  });

  test('bounded feedback survives restart and restores a valid backup',
      () async {
    final dir = await Directory.systemTemp.createTemp('fm_test_');
    addTearDown(() => dir.delete(recursive: true));
    final store = LocalJsonStore(dir);
    final learning = FmLearning();
    await learning.load(store);
    for (int i = 0; i < 260; i++) {
      learning.replace(null, FmSample('track$i', now, FmSignal.skip, features));
    }
    await learning.flush();
    final restored = FmLearning();
    await restored.load(store);
    expect(restored.samples.length, 256);
    expect(restored.samples.first.key, 'track4');
    expect(restored.samples.last.features, features);
    restored.replace(null, FmSample('tail', now, FmSignal.more, features));
    await restored.flush();
    await File('${dir.path}/fm_feedback.json')
        .writeAsString('{"version":1,"samples":[{}]}');
    final recovered = FmLearning();
    await recovered.load(store);
    expect(recovered.samples.last.key, 'track259');
  });
}

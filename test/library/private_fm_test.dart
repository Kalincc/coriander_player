import 'dart:math';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playback_history_models.dart';
import 'package:coriander_player/library/private_fm.dart';
import 'package:flutter_test/flutter_test.dart';

final now = DateTime(2026, 12, 20, 14);
Audio song(int i, {String? artist, String? path}) => Audio(
    'Song $i',
    artist ?? 'Artist $i',
    'Album $i',
    i,
    240,
    320,
    44100,
    path ?? 'D:/Music/$i.flac',
    0,
    0,
    null,
    artistSeparator: RegExp('/'));

PlaybackHistoryEvent heard(int i, int days,
        {int minutes = 5, bool valid = true}) =>
    PlaybackHistoryEvent(
        path: 'd:\\music\\$i.flac',
        startedAt: now.subtract(Duration(days: days, minutes: minutes)),
        listened: const Duration(minutes: 3),
        qualified: valid);

void main() {
  final songs = List.generate(70, song);
  List<FmPick> mix(List<PlaybackHistoryEvent> events,
          {int explore = 0,
          List<String> liked = const [],
          List<String> previous = const []}) =>
      rankPrivateFm(songs, events,
          now: now,
          random: Random(23),
          exploration: explore,
          liked: liked,
          previous: previous);

  test('cold start, refresh, deduplication and unavailable tracks', () {
    expect(rankPrivateFm([], [], now: now, exploration: 50), isEmpty);
    final first = mix([heard(0, 0, valid: false), heard(98, 0)]);
    expect(first, hasLength(20));
    expect(first.every((p) => p.reason.contains('没有收听记录')), isTrue);
    final previous = first.map((p) => p.audio.path).toList();
    final second = mix([], previous: previous);
    expect(second.any((p) => previous.contains(p.audio.path)), isFalse);
    final one = rankPrivateFm(
        [song(1), song(1, path: r'd:\music\1.flac')], [heard(1, 0)],
        now: now, exploration: 50);
    expect(one, hasLength(1));
  });

  test('similar past sessions surface their other songs, not the query', () {
    final result = mix([
      heard(2, 16),
      heard(1, 16, minutes: 9),
      heard(0, 16, minutes: 13),
      heard(0, 0, minutes: 10),
      heard(1, 0),
    ]);
    expect(result.first.audio, songs[2]);
    expect(result.first.reason, contains('一起播放'));
    expect(
        result.any((p) => p.audio == songs[0] || p.audio == songs[1]), isFalse);
  });

  test('decay favors recent listens and rediscovery rewards old repeats', () {
    final result =
        mix([heard(0, 200), heard(1, 8), heard(2, 150), heard(2, 100)]);
    expect(result.first.audio, songs[2]);
    expect(result.first.reason, contains('100 天'));
    expect(result[1].audio, songs[1]);
  });

  test('exploration moves from a known favorite to unplayed material', () {
    final favorite = [songs[3].path];
    final history = [heard(3, 12)];
    expect(mix(history, liked: favorite).first.audio, songs[3]);
    expect(
        mix(history, liked: favorite, explore: 100)
            .any((p) => p.audio == songs[3]),
        isFalse);
  });

  test('the slider controls the discovery share throughout each batch', () {
    final history = [for (var i = 0; i < 35; i++) heard(i, 15)];
    for (final value in [0, 25, 50, 75, 100]) {
      final picks = mix(history, explore: value);
      for (final count in [4, 12, 20]) {
        expect(picks.take(count).where((p) => p.audio.track >= 35),
            hasLength(count * value ~/ 100));
      }
    }
  });

  test('MMR spaces out artists and recognizes collaborations', () {
    final list = [
      song(0, artist: 'A/B'),
      song(1, artist: 'A'),
      song(2, artist: 'C'),
      song(3, artist: 'D')
    ];
    final result = rankPrivateFm(list, [],
        now: now, exploration: 0, liked: [list.first.path], random: Random(7));
    expect(result.first.audio, list.first);
    expect(result.last.audio, list[1]);
  });

  test('the last song across a batch boundary is deferred in a tiny library',
      () {
    final result = rankPrivateFm(songs.take(2).toList(), [],
        now: now,
        tail: [songs[0].path],
        upcoming: [songs[1].path],
        exploration: 50);
    expect(result.map((p) => p.audio), songs.take(2));
  });

  test('old preferences default to balanced and exploration persists', () {
    final pref = PlaybackPreference.fromMap({'playMode': 'loop'});
    expect(pref.fmExploration, 50);
    pref.fmExploration = 75;
    expect(PlaybackPreference.fromMap(pref.toMap()).fmExploration, 75);
    expect(
        PlaybackPreference.fromMap({...pref.toMap(), 'fmExploration': 200})
            .fmExploration,
        100);
  });
}

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/fm_sound.dart';
import 'package:coriander_player/library/private_fm.dart';
import 'package:coriander_player/play_service/fm_analyzer.dart';
import 'package:flutter_test/flutter_test.dart';

Audio _song(int id) => Audio('Track $id', 'Artist $id', 'Album $id', id, 180,
    null, null, 'D:/测试/$id.flac', 1, 2, null,
    artistSeparator: RegExp('/'));

FmVector _vector(int degrees) {
  final angle = degrees * pi / 180;
  return FmVector(Int8List(fmDimensions)
    ..[0] = (cos(angle) * 127).round()
    ..[1] = (sin(angle) * 127).round());
}

void main() {
  final songs = List.generate(5, _song);
  final vectors = {
    for (final (i, angle) in [0, 24, -32, 52, 165].indexed)
      songs[i].path: _vector(angle)
  };

  test('off by default, sound modes survive preferences round trip', () {
    final pref = PlaybackPreference.fromMap({'playMode': 'loop'});
    expect(pref.fmSound, FmSoundMode.off);
    pref.fmSound = FmSoundMode.roam;
    expect(PlaybackPreference.fromMap(pref.toMap()).fmSound, FmSoundMode.roam);
  });

  test('similar keeps the seed while roaming follows the last song', () {
    List<FmPick> mix(FmSoundMode mode, Map<String, FmVector> index) =>
        rankPrivateFm(songs, [],
            now: DateTime(2026),
            exploration: 0,
            soundMode: mode,
            vectors: index,
            tail: [songs[0].path],
            limit: 3,
            random: Random(2));
    final similar = mix(FmSoundMode.similar, vectors);
    final roam = mix(FmSoundMode.roam, vectors);
    expect(similar.take(2).map((p) => p.audio), [songs[1], songs[2]]);
    expect(roam.take(2).map((p) => p.audio), [songs[1], songs[3]]);
    expect(roam[1].reason, contains(songs[1].title));
    expect(mix(FmSoundMode.off, vectors).map((p) => p.audio),
        mix(FmSoundMode.roam, {}).map((p) => p.audio));
    expect(mix(FmSoundMode.similar, {songs[0].path: _vector(0)}), hasLength(3));
  });

  test('cache tolerates truncated rows, invalidates metadata and compacts',
      () async {
    final dir = await Directory.systemTemp.createTemp('fm-cache-');
    addTearDown(() => dir.delete(recursive: true));
    final row = [
      ...fmIndexKey(songs.first),
      ...Uint8List.sublistView(_vector(140).values)
    ];
    final file = fmIndexFile(dir.path);
    await file.writeAsBytes([for (var i = 0; i < 70; i++) ...row, 1, 2, 3]);
    final index = readFmIndex(dir.path, songs);
    expect(index.values.single.cosine(_vector(140)), closeTo(1, 1e-7));
    expect(pendingFmTracks(dir.path, songs, compact: true), [1, 2, 3, 4]);
    expect(await file.length(), fmRowBytes);
    expect(readFmIndex(dir.path, [_song(0)..modified = 9]), isEmpty);
    expect(() => prepareFmModel(file.path), throwsFormatException);
    expect(await file.length(), fmRowBytes);
  });

  test('active playback blocks analysis and missing worker is harmless',
      () async {
    var idle = false;
    final analyzer = FmAnalyzer(
        directory: 'missing',
        executable: 'missing.exe',
        canAnalyze: () => idle);
    await analyzer.analyze(songs);
    expect(analyzer.status, contains('暂停'));
    idle = true;
    await analyzer.analyze(songs);
    expect(analyzer.status, contains('组件'));
    expect(analyzer.busy, isFalse);
    analyzer.close();
  });
}

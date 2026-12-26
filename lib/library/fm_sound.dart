import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/audio_path_key.dart';
import 'package:crypto/crypto.dart';

enum FmSoundMode { off, similar, roam }

const fmDimensions = 1280;
const fmKeyBytes = 32;
const fmRowBytes = fmKeyBytes + fmDimensions;

File fmIndexFile(String directory) => File('$directory/fm_discogs_v1.bin');

List<int> fmIndexKey(Audio audio) => sha256
    .convert(utf8.encode(jsonEncode([
      audioPathKey(audio.path),
      audio.modified,
      audio.created,
      audio.duration
    ])))
    .bytes;

// The vectors are only resident in the short-lived ranking isolate. A partial
// final record (e.g. power loss) is ignored and trimmed when resuming.
class FmVector {
  FmVector(this.values) : norm = sqrt(values.fold<int>(0, (s, v) => s + v * v));
  final Int8List values;
  final double norm;

  double cosine(FmVector other) {
    if (norm == 0 || other.norm == 0) return 0;
    var dot = 0;
    for (var i = 0; i < values.length; i++) {
      dot += values[i] * other.values[i];
    }
    return (dot / (norm * other.norm)).clamp(-1.0, 1.0);
  }
}

Map<String, FmVector> readFmIndex(String directory, List<Audio> songs) {
  final file = fmIndexFile(directory);
  if (!file.existsSync()) return {};
  final result = <String, FmVector>{};
  final lookup = {
    for (final song in songs) String.fromCharCodes(fmIndexKey(song)): song.path
  };
  final reader = file.openSync();
  try {
    while (true) {
      final block = reader.readSync(fmRowBytes * 64);
      if (block.isEmpty) break;
      for (var pos = 0; pos + fmRowBytes <= block.length; pos += fmRowBytes) {
        final path = lookup[String.fromCharCodes(block, pos, pos + fmKeyBytes)];
        if (path == null) continue;
        final vector = FmVector(
            Int8List.sublistView(block, pos + fmKeyBytes, pos + fmRowBytes));
        if (vector.norm > 0) result[path] = vector;
      }
    }
  } finally {
    reader.closeSync();
  }
  return result;
}

// Scan the fixed-width keys in a worker before starting the native process.
// Return only pending indices; don't send the entire vector map back to UI.
List<int> pendingFmTracks(String directory, List<Audio> songs,
    {bool compact = false}) {
  final indexed = readFmIndex(directory, songs);
  final file = fmIndexFile(directory);
  // Compact only during an explicit analysis, never in a recommendation read.
  if (compact &&
      file.existsSync() &&
      file.lengthSync() > fmRowBytes * (indexed.length * 1.25 + 64)) {
    final temp = File('${file.path}.compact');
    final writer = temp.openSync(mode: FileMode.write);
    try {
      for (final song in songs) {
        final vector = indexed[song.path];
        if (vector == null) continue;
        writer.writeFromSync(fmIndexKey(song));
        writer.writeFromSync(Uint8List.sublistView(vector.values));
      }
      writer.flushSync();
    } finally {
      writer.closeSync();
    }
    temp.renameSync(file.path);
  }
  return [
    for (var i = 0; i < songs.length; i++)
      if (!indexed.containsKey(songs[i].path)) i
  ];
}

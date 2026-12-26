// Opt-in integration test, entirely offline. See README for the two paths.
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/fm_sound.dart';
import 'package:coriander_player/play_service/fm_analyzer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final executable = Platform.environment['CORIANDER_FM_EXE'];
  final model = Platform.environment['CORIANDER_FM_MODEL'];
  test('Windows ML and BASS worker resumes and distinguishes synthetic signals',
      () async {
    final dir = await Directory.systemTemp.createTemp('fm_worker_');
    addTearDown(() => dir.delete(recursive: true));
    final copy = await File(model!).copy('${dir.path}/fm_discogs_v1.onnx');
    prepareFmModel(copy.path);
    final songs = [for (var i = 0; i < 4; i++) await _signal(dir, i)];
    final task = FmAnalyzer(
        directory: dir.path, canAnalyze: () => true, executable: executable);
    addTearDown(task.close);
    var first = true;
    task.addListener(() {
      if (task.indexed == 1 && first) {
        first = false;
        task.interrupt();
      }
    });
    await task.analyze(songs);
    expect(task.indexed, 1, reason: task.status);
    await task.analyze(songs);
    expect(task.indexed, 3, reason: task.status);
    expect(fmIndexFile(dir.path).lengthSync(), fmRowBytes * 3);
    final data = readFmIndex(dir.path, songs);
    expect(data.length, 3);
    final tone = data[songs[0].path]!;
    expect(tone.cosine(data[songs[1].path]!), greaterThan(.95));
    expect(tone.cosine(data[songs[2].path]!), lessThan(.75));
    expect(data.containsKey(songs[3].path), isFalse);
  },
      skip: executable == null || model == null
          ? 'Provide the worker and original model paths'
          : false);
}

// Plain test tones, white noise and silence. No playback device is opened.
Future<Audio> _signal(Directory dir, int id) async {
  const rate = 16000;
  const count = rate * 10;
  final bytes = ByteData(44 + count * 2);
  void tag(int offset, String name) =>
      bytes.buffer.asUint8List().setAll(offset, name.codeUnits);
  void word(int offset, int value) =>
      bytes.setUint32(offset, value, Endian.little);
  void half(int offset, int value) =>
      bytes.setInt16(offset, value, Endian.little);
  tag(0, 'RIFF');
  word(4, 36 + count * 2);
  tag(8, 'WAVEfmt ');
  word(16, 16);
  half(20, 1);
  half(22, 1);
  word(24, rate);
  word(28, rate * 2);
  half(32, 2);
  half(34, 16);
  tag(36, 'data');
  word(40, count * 2);
  final noise = Random(7);
  for (var i = 0; i < count; i++) {
    final value = switch (id) {
      0 || 1 => (19000 * sin(2 * pi * i * (440 + id) / rate)).round(),
      2 => noise.nextInt(12000) - 6000,
      _ => 0,
    };
    half(44 + 2 * i, value);
  }
  final file = File('${dir.path}/测试 $id.wav');
  await file.writeAsBytes(bytes.buffer.asUint8List());
  return Audio('sample', 'test', '', id, 10, null, rate, file.path, 0, 0, null,
      artistSeparator: RegExp('/'));
}

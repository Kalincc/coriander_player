import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/fm_sound.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';

const fmModelUrl = 'https://essentia.upf.edu/models/feature-extractors/'
    'discogs-effnet/discogs-effnet-bsdynamic-1.onnx';
const _original =
    'a280825b334797cf677939db8cd5762c0392aedd0ca6415dbc1cd083f045e43c';
const _compatible =
    '592cf3276bc2d23b507a9c9d2c0f3b51ade0ca5fc2d7924e74a0afc11e0808c9';
const _bytes = 18027718;

File _model(String directory) => File('$directory/fm_discogs_v1.onnx');

// Only this exact graph was checked with both ONNX schemas. Its nine operator
// types have compatible semantics at opset 10. Older inbox WinML accepts IR5.
// No weights or nodes change. Never apply this to an arbitrary ONNX file.
void prepareFmModel(String source) {
  final file = File(source);
  final bytes = file.readAsBytesSync();
  if (bytes.length != _bytes || sha256.convert(bytes).toString() != _original) {
    throw const FormatException('模型校验失败');
  }
  bytes[1] = 5;
  bytes.last = 10;
  if (sha256.convert(bytes).toString() != _compatible) {
    throw const FormatException('模型格式不匹配');
  }
  file.writeAsBytesSync(bytes, flush: true);
}

Future<bool> _valid(String directory) async {
  final model = _model(directory);
  if (!await model.exists() || await model.length() != _bytes) return false;
  return Isolate.run(
      () => sha256.convert(model.readAsBytesSync()).toString() == _compatible);
}

Uint8List? _decodeVector(String encoded) {
  if (encoded.length != fmDimensions * 2) return null;
  final bytes = Uint8List(fmDimensions);
  int digit(int c) => c >= 48 && c <= 57
      ? c - 48
      : c >= 97 && c <= 102
          ? c - 87
          : -1;
  for (var i = 0; i < bytes.length; i++) {
    final hi = digit(encoded.codeUnitAt(i * 2));
    final lo = digit(encoded.codeUnitAt(i * 2 + 1));
    if (hi < 0 || lo < 0) return null;
    bytes[i] = hi * 16 + lo;
  }
  return bytes;
}

class FmAnalyzer extends ChangeNotifier {
  FmAnalyzer(
      {required this.directory, required this.canAnalyze, String? executable})
      : executable = executable ??
            '${File(Platform.resolvedExecutable).parent.path}/coriander_fm.exe';
  final String directory;
  final String executable;
  final bool Function() canAnalyze;
  bool busy = false;
  bool installed = false;
  int indexed = 0;
  int total = 0;
  String status = '';
  Process? _child;
  HttpClient? _client;
  bool _cancel = false;
  bool _closed = false;

  void interrupt() {
    if (!busy) return;
    _cancel = true;
    _client?.close(force: true);
    _child?.kill();
  }

  void close() {
    _closed = true;
    interrupt();
  }

  bool get _stop => _closed || _cancel || !canAnalyze();

  void _show(String message) {
    if (_cancel && busy) return;
    status = message;
    if (!_closed) notifyListeners();
  }

  Future<void> inspect(List<Audio> songs) async {
    if (busy || _closed) return;
    total = songs.length;
    final dir = directory;
    try {
      final modelExists = await _model(dir).exists();
      final missing = await _missing(dir, songs);
      if (busy || _closed) return;
      installed = modelExists;
      indexed = total - missing.length;
      notifyListeners();
    } on FileSystemException {
      if (!busy) _show('无法读取听感缓存');
    }
  }

  static Future<List<int>> _missing(String directory, List<Audio> songs,
          {bool compact = false}) =>
      Isolate.run(() => pendingFmTracks(directory, songs, compact: compact));

  Future<void> _download() async {
    final target = _model(directory);
    final temp = File('${target.path}.part');
    final client =
        _client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(Uri.parse(fmModelUrl));
      request.followRedirects = false;
      final response =
          await request.close().timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw const HttpException('model download');
      }
      var received = 0;
      final sink = await temp.open(mode: FileMode.write);
      try {
        await for (final chunk
            in response.timeout(const Duration(seconds: 20))) {
          if (_stop) return;
          received += chunk.length;
          if (received > _bytes) throw const FormatException('模型大小异常');
          await sink.writeFrom(chunk);
          final message = '下载模型 ${received * 100 ~/ _bytes}%';
          if (status != message) _show(message);
        }
      } finally {
        await sink.close();
      }
      if (_stop) return;
      _show('正在校验模型');
      await _prepare(temp.path);
      if (!_stop) await temp.rename(target.path);
    } finally {
      client.close(force: true);
      _client = null;
      if (await temp.exists()) await temp.delete();
    }
  }

  static Future<void> _prepare(String path) =>
      Isolate.run(() => prepareFmModel(path));

  Future<void> analyze(List<Audio> songs) async {
    if (_closed || busy || songs.isEmpty) return;
    if (!canAnalyze()) {
      _show('请先暂停播放，再开始分析');
      return;
    }
    busy = true;
    _cancel = false;
    total = songs.length;
    StreamIterator<String>? lines;
    _show('检查本地缓存');
    try {
      if (!await File(executable).exists()) {
        _show('当前版本未包含听感分析组件');
        return;
      }
      final missing = await _missing(directory, songs, compact: true);
      indexed = total - missing.length;
      if (missing.isEmpty || _stop) {
        _show('当前曲库已分析完成');
        return;
      }
      final wasInstalled = installed;
      installed = await _valid(directory);
      if (_stop) return;
      if (wasInstalled && !installed) {
        _show('本地模型校验失败，请重新下载');
        return;
      }
      if (!installed) {
        _show('连接模型下载站点');
        await _download();
        if (_stop) return;
        installed = true;
      }
      _show('加载本地模型');
      final process =
          _child = await Process.start(executable, [_model(directory).path]);
      unawaited(process.stderr.drain<void>());
      unawaited(process.stdin.done.catchError((Object _) {}));
      final output = lines = StreamIterator(process.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter()));
      if (_stop) return;
      Future<String> line() async {
        if (!await output.moveNext().timeout(const Duration(seconds: 20))) {
          throw const FormatException('无法运行分析组件，请检查系统是否支持 Windows ML');
        }
        return output.current;
      }

      if (await line() != 'ready') throw const FormatException('无法初始化模型');
      final file = await fmIndexFile(directory).open(mode: FileMode.append);
      try {
        final size = await file.length();
        if (size % fmRowBytes != 0) {
          await file.truncate(size - size % fmRowBytes);
          await file.setPosition(size - size % fmRowBytes);
        }
        var failed = 0;
        for (final i in missing) {
          if (_stop) return;
          final audio = songs[i];
          if (audio.path.contains(RegExp(r'[\r\n]'))) {
            failed++;
            continue;
          }
          _show('正在分析 · ${indexed + failed + 1} / $total');
          if (_stop) return;
          process.stdin.add(utf8.encode('${audio.path}\n'));
          final vector = _decodeVector(await line());
          if (_stop) return;
          if (vector == null) {
            failed++;
            continue;
          }
          await file.writeFrom([...fmIndexKey(audio), ...vector]);
          indexed++;
        }
        _show(failed == 0 ? '分析完成' : '完成，跳过 $failed 首过短、静音或无法读取的歌曲');
      } finally {
        await file.close();
      }
    } on FormatException catch (err) {
      _show(err.message);
    } on TimeoutException {
      _show('分析或下载超时，可稍后继续');
    } catch (error) {
      debugPrint('[FM analysis] $error');
      _show('分析未完成，请检查网络、文件或系统支持');
    } finally {
      _child?.kill();
      unawaited(lines?.cancel());
      _child = null;
      busy = false;
      if (_stop) status = '分析已停止，已完成的进度会保留';
      if (!_closed) notifyListeners();
    }
  }
}

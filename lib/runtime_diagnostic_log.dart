import 'dart:async';
import 'dart:io';

import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/utils.dart';

/// Only anomalies and exit summaries, never normal progress ticks.
class RuntimeDiagnosticLog {
  RuntimeDiagnosticLog({required this.directory, this.maxBytes = 256 * 1024});

  static final instance = RuntimeDiagnosticLog(directory: getAppDataDir);
  final Future<Directory> Function() directory;
  final int maxBytes;
  Future<void> _tail = Future.value();
  int _queued = 0;

  Future<void> record(String message) {
    // Diagnostic I/O must not grow an unbounded queue on an unresponsive disk.
    if (_queued >= 32) return _tail;
    _queued++;
    final line = '${DateTime.now().toIso8601String()} '
        '${message.replaceAll('\n', ' ').replaceAll('\r', ' ')}\n';
    _tail = _tail.then((_) async {
      final dir = await directory();
      await dir.create(recursive: true);
      final file = File('${dir.path}/runtime_diagnostics.log');
      if (await file.exists() && await file.length() >= maxBytes) {
        final previous = File('${dir.path}/runtime_diagnostics.previous.log');
        if (await previous.exists()) await previous.delete();
        await file.rename(previous.path);
      }
      await file.writeAsString(line, mode: FileMode.append);
    }).catchError((Object error, StackTrace trace) {
      // Diagnostic failures must never break playback or prevent application exit.
      LOGGER.w('[runtime diagnostics] $error');
    }).whenComplete(() => _queued--);
    return _tail;
  }
}

/// Records slow operations, including the synchronous work before a timer can run.
class OperationTimings {
  OperationTimings(this.name, {void Function(String)? report})
      : _report = report ?? _record;

  final String name;
  final void Function(String) _report;
  final _clock = Stopwatch()..start();
  final stages = <String, int>{};

  T time<T>(String stage, T Function() action) {
    final watch = Stopwatch()..start();
    try {
      return action();
    } finally {
      stages[stage] = watch.elapsedMilliseconds;
    }
  }

  void finish({bool failed = false, int slowMilliseconds = 100}) {
    _clock.stop();
    if (!failed && _clock.elapsedMilliseconds < slowMilliseconds) return;
    _report('[$name] total=${_clock.elapsedMilliseconds}ms; '
        'failed=$failed; stages=$stages');
  }

  static void _record(String message) {
    LOGGER.w(message);
    unawaited(RuntimeDiagnosticLog.instance.record(message));
  }
}

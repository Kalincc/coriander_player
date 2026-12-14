import 'dart:async';
import 'dart:ffi' as ffi;
import 'dart:isolate';

import 'package:ffi/ffi.dart';
import 'package:coriander_player/src/bass/bass.dart' as bass;

/// At most one open in flight and one latest selection waiting behind it.
/// The worker owns no output device: BASS_SetDevice selects the existing device.
class BassSourcePreparer {
  BassSourcePreparer(this.libraryPath);
  final String libraryPath;
  final _ready = Completer<SendPort>();
  final _responses = ReceivePort();
  final _calls = <int, Completer<(int, int)>>{};
  int _nextId = 0;
  bool _started = false;
  bool _running = false;
  Object? _failure;
  Future<void>? _closing;
  (String, int, int, Completer<(int, int)?>)? _pending;

  Future<SendPort> _start() {
    if (!_started) {
      _started = true;
      _responses.listen((message) {
        if (message is SendPort) {
          _ready.complete(message);
        } else if (message is String) {
          _failure = StateError(message);
          if (!_ready.isCompleted) _ready.completeError(StateError(message));
          for (final call in _calls.values) {
            call.completeError(StateError(message));
          }
          _calls.clear();
        } else {
          final (id, handle, error) = message as (int, int, int);
          _calls.remove(id)?.complete((handle, error));
        }
      });
      unawaited(
          Isolate.spawn(_prepareSources, (_responses.sendPort, libraryPath))
              .then<void>((_) {}, onError: (Object error, StackTrace trace) {
        _failure = error;
        if (!_ready.isCompleted) _ready.completeError(error, trace);
      }));
    }
    return _ready.future;
  }

  Future<(int, int)> _call(String operation, List<Object> values) async {
    if (_failure != null) throw _failure!;
    final port = await _start();
    final id = ++_nextId;
    final result = _calls[id] = Completer<(int, int)>();
    port.send((id, operation, values));
    return result.future;
  }

  Future<(int, int)?> open(String path, int flags, int device) {
    _pending?.$4.complete(null);
    final result = Completer<(int, int)?>();
    _pending = (path, flags, device, result);
    if (!_running) unawaited(_drain());
    return result.future;
  }

  Future<void> _drain() async {
    _running = true;
    try {
      while (_pending != null) {
        final (path, flags, device, result) = _pending!;
        _pending = null;
        try {
          result.complete(await _call('open', [path, flags, device]));
        } catch (error, trace) {
          result.completeError(error, trace);
        }
      }
    } finally {
      _running = false;
    }
  }

  Future<void> release(int handle) async {
    await _call('free', [handle]);
  }

  // BassPlayer waits for every pending preparation and frees its active stream
  // before closing this worker's DLL reference.
  Future<void> close() => _closing ??= _close();

  Future<void> _close() async {
    if (!_started) return;
    try {
      if (_failure == null) await _call('close', []);
    } finally {
      _responses.close();
    }
  }
}

Future<void> _prepareSources((SendPort, String) arguments) async {
  final (parent, path) = arguments;
  final incoming = ReceivePort();
  ffi.DynamicLibrary? library;
  try {
    library = ffi.DynamicLibrary.open(path);
    final api = bass.Bass(library);
    parent.send(incoming.sendPort);
    await for (final message in incoming) {
      final (id, operation, values) = message as (int, String, List<Object>);
      if (operation == 'close') {
        library?.close();
        library = null;
        parent.send((id, 0, 0));
        break;
      } else if (operation == 'free') {
        api.BASS_StreamFree(values[0] as int);
        parent.send((id, 0, 0));
      } else {
        var handle = 0;
        var error = 0;
        if (api.BASS_SetDevice(values[2] as int) == 0) {
          error = api.BASS_ErrorGetCode();
        } else {
          final pointer = (values[0] as String).toNativeUtf16();
          try {
            handle = api.BASS_StreamCreateFile(
                0, pointer.cast(), 0, 0, values[1] as int);
            error = handle == 0 ? api.BASS_ErrorGetCode() : 0;
          } finally {
            calloc.free(pointer);
          }
        }
        parent.send((id, handle, error));
      }
    }
  } catch (error) {
    parent.send(error.toString());
  } finally {
    incoming.close();
    library?.close();
  }
}

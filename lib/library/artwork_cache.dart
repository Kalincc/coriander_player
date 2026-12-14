import 'dart:async';
import 'dart:collection';

import 'package:coriander_player/library/audio_path_key.dart';
import 'package:flutter/painting.dart';

typedef _ArtworkKey = (String, int, int, int, int);

class _ArtworkRequest {
  _ArtworkRequest(this.key, this.path, this.width, this.height);
  final _ArtworkKey key;
  final String path;
  final int width, height;
  final result = Completer<ImageProvider?>();
}

/// Shared across views and Audio snapshots, including pending and missing covers.
class ArtworkCache {
  ArtworkCache(
      {required this.load,
      this.capacity = 256,
      this.maxConcurrentLoads = 2,
      this.maxQueuedLoads = 256})
      : assert(capacity > 0),
        assert(maxConcurrentLoads > 0),
        assert(maxQueuedLoads > 0);

  final Future<ImageProvider?> Function(String path, int width, int height)
      load;
  final int capacity, maxConcurrentLoads, maxQueuedLoads;
  final _entries = <_ArtworkKey, Future<ImageProvider?>>{};
  final _pending = <_ArtworkKey, _ArtworkRequest>{};
  final _waiting = Queue<_ArtworkRequest>();
  int _active = 0;
  String? _priorityPath;

  void prioritize(String path) {
    _priorityPath = audioPathKey(path);
    final matches =
        _waiting.where((item) => item.key.$1 == _priorityPath).toList();
    for (final item in matches.reversed) {
      _waiting.remove(item);
      _waiting.addFirst(item);
    }
  }

  Future<ImageProvider?> get(
      {required String path,
      required int modified,
      required int created,
      required int width,
      required int height}) {
    final key = (audioPathKey(path), modified, created, width, height);
    final cached = _entries.remove(key);
    if (cached != null) {
      _entries[key] = cached;
      return cached;
    }
    final inFlight = _pending[key];
    if (inFlight != null) return inFlight.result.future;
    final request = _ArtworkRequest(key, path, width, height);
    _pending[key] = request;
    _entries[key] = request.result.future;
    if (_entries.length > capacity) _entries.remove(_entries.keys.first);
    if (_active < maxConcurrentLoads) {
      unawaited(_run(request));
    } else {
      if (key.$1 == _priorityPath) {
        _waiting.addFirst(request);
      } else {
        _waiting.addLast(request);
      }
      if (_waiting.length > maxQueuedLoads) {
        final stale = _waiting.firstWhere(
            (item) => item.key.$1 != _priorityPath,
            orElse: () => _waiting.last);
        _waiting.remove(stale);
        _forget(stale);
        stale.result.complete(null);
      }
    }
    return request.result.future;
  }

  Future<void> _run(_ArtworkRequest request) async {
    _active++;
    try {
      request.result
          .complete(await load(request.path, request.width, request.height));
    } catch (error, trace) {
      _forget(request);
      request.result.completeError(error, trace);
    } finally {
      if (identical(_pending[request.key], request)) {
        _pending.remove(request.key);
      }
      _active--;
      if (_waiting.isNotEmpty) unawaited(_run(_waiting.removeFirst()));
    }
  }

  void _forget(_ArtworkRequest request) {
    if (identical(_entries[request.key], request.result.future)) {
      _entries.remove(request.key);
    }
    if (identical(_pending[request.key], request)) _pending.remove(request.key);
  }

  void clear() {
    _entries.clear();
    _pending.clear();
    for (final request in _waiting) {
      request.result.complete(null);
    }
    _waiting.clear();
  }
}

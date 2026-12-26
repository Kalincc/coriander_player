import 'dart:async';
import 'dart:math';

import 'package:coriander_player/library/audio_path_key.dart';
import 'package:coriander_player/library/local_json_store.dart';
import 'package:flutter/foundation.dart';

// Ordered feature schema for version 1. Retain the recommendation-time
// values: a first listen must not turn its own training example into a repeat.
const _width = 7;
List<double> fmFeatures({
  required bool liked,
  required double frequency,
  required double artist,
  required bool forgotten,
  required double session,
  required bool discovery,
  required double timeFit,
}) =>
    [
      liked ? 1 : 0,
      frequency,
      artist,
      forgotten ? 1 : 0,
      session,
      discovery ? 1 : 0,
      timeFit
    ];

enum FmSignal {
  favorite(5),
  more(5),
  replay(4),
  complete(2),
  mostly(1),
  skip(-2),
  repeatedSkip(-4),
  less(-8);

  const FmSignal(this.reward);
  final int reward;
}

class FmSample {
  FmSample(String path, this.time, this.signal, this.features)
      : key = audioPathKey(path);
  final String key;
  final DateTime time;
  final FmSignal signal;
  final List<double> features;

  Map<String, Object> toMap() => {
        'key': key,
        'time': time.millisecondsSinceEpoch,
        'signal': signal.name,
        'features': features,
      };

  factory FmSample.parse(Object? data) {
    if (data
        case {
          'key': String key,
          'time': int time,
          'signal': String name,
          'features': List values
        }) {
      final signal = FmSignal.values.where((v) => v.name == name).firstOrNull;
      if (signal != null &&
          time.abs() <= 8640000000000000 &&
          values.length == _width &&
          values.every((v) => v is num && v >= 0 && v <= 1)) {
        return FmSample(key, DateTime.fromMillisecondsSinceEpoch(time), signal,
            values.map((v) => (v as num).toDouble()).toList());
      }
    }
    throw const FormatException('Invalid FM observation');
  }
}

// Keep the model reconstructible, including corrections to explicit feedback.
// One writer, bounded history, no synchronous disk I/O on the audio path.
class FmLearning {
  static const _file = 'fm_feedback.json';
  static const _limit = 256;
  final _samples = <FmSample>[];
  List<FmSample> get samples => List.unmodifiable(_samples);
  LocalJsonStore? _store;
  Future<void>? _loading;
  Future<void>? _saving;
  Timer? _timer;
  bool _dirty = false;

  Future<void> load(LocalJsonStore store) => _loading ??= _load(store);

  Future<void> _load(LocalJsonStore store) async {
    try {
      final saved = await store.readValidated(_file, (raw) {
        if (raw case {'version': 1, 'samples': List rows}
            when rows.length <= _limit) {
          return rows.map(FmSample.parse).toList();
        }
        throw const FormatException('Invalid FM feedback');
      });
      if (saved != null) _samples.insertAll(0, saved);
      _trim();
      _store = store;
    } catch (error) {
      // Do not replace an unreadable or newer file with an empty model.
      debugPrint('[private fm] learning in memory only: $error');
    }
  }

  void _trim() {
    if (_samples.length > _limit) {
      _samples.removeRange(0, _samples.length - _limit);
    }
  }

  void replace(FmSample? previous, FmSample? sample) {
    if (previous != null) _samples.remove(previous);
    if (sample != null) _samples.add(sample);
    _trim();
    _dirty = true;
    if (_store == null) return;
    _timer?.cancel();
    _timer = Timer(const Duration(milliseconds: 600), flush);
  }

  Future<void> flush() {
    _timer?.cancel();
    return _saving ??= _save().whenComplete(() => _saving = null);
  }

  Future<void> _save() async {
    final store = _store;
    if (store == null) return;
    while (_dirty) {
      _dirty = false;
      try {
        await store.writeAtomically(_file, {
          'version': 1,
          'samples': _samples.map((s) => s.toMap()).toList(),
        });
      } catch (error) {
        _dirty = true;
        debugPrint('[private fm] save failed: $error');
        return;
      }
    }
  }
}

// One successful FM start contributes at most one observation. Pauses do
// not split it, seeks change the baseline but never count as listening.
class FmListen {
  FmListen(
      this.learning, String path, this.features, this.startedAt, this.length)
      : key = audioPathKey(path);
  final FmLearning learning;
  final String key;
  final List<double> features;
  final DateTime startedAt;
  final double length;
  double _position = 0;
  double _heard = 0;
  bool _sought = false;
  FmSample? _choice;
  FmSignal? get choice => _choice?.signal;

  void progress(double seconds, {bool seek = false}) {
    if (!seconds.isFinite || seconds < 0) return;
    if (seek) {
      _sought = true;
    } else if (seconds > _position) {
      _heard += seconds - _position;
    }
    _position = seconds;
  }

  void choose(FmSignal? signal) {
    final sample =
        signal == null ? null : FmSample(key, startedAt, signal, features);
    learning.replace(_choice, sample);
    _choice = sample;
  }

  void finish(
      {bool completed = false, bool replay = false, bool manual = false}) {
    if (_choice != null) return;
    if (replay) {
      choose(FmSignal.replay);
    } else if (completed && !_sought) {
      choose(FmSignal.complete);
    } else if ((completed || manual) && length > 0 && _heard >= length * .7) {
      choose(FmSignal.mostly);
    } else if (manual && !_sought && _heard < 10) {
      final previous =
          learning.samples.reversed.where((s) => s.key == key).firstOrNull;
      final repeated = previous != null &&
          (previous.signal == FmSignal.skip ||
              previous.signal == FmSignal.repeatedSkip) &&
          startedAt.difference(previous.time).inDays < 7;
      choose(repeated ? FmSignal.repeatedSkip : FmSignal.skip);
    }
  }
}

double _phase(DateTime time) {
  final local = time.toLocal();
  return (local.hour + local.minute / 60) * pi / 12;
}

// Circular distance makes 23:55 and 00:05 neighbors.
double fmTimeMatch(DateTime a, DateTime b) =>
    pow((1 + cos(_phase(a) - _phase(b))) / 2, 8).toDouble();

double fmDecay(FmSample sample, DateTime now) =>
    pow(.5, max(0, now.difference(sample.time).inHours) / (24 * 30)).toDouble();

// Shared LinUCB with ridge prior A = I. Fit only in the recommendation worker.
// Interactions with sine/cosine let the same feature earn different weights
// by time of day without splitting a small library into isolated time buckets.
class FmBandit {
  static const _n = _width * 3;
  final _inverse = List.generate(_n, (i) => Float64List(_n)..[i] = 1);
  final _b = Float64List(_n);
  final _product = Float64List(_n);
  final _x = Float64List(_n);
  final double _now;

  FmBandit(Iterable<FmSample> samples, DateTime now) : _now = _phase(now) {
    for (final sample in samples) {
      final variance = _project(sample.features, _phase(sample.time));
      final weight = fmDecay(sample, now);
      final scale = weight / (1 + weight * variance);
      // Sherman-Morrison update for A + weight * x * x^T.
      for (var i = 0; i < _n; i++) {
        _b[i] += weight * sample.signal.reward / 5 * _x[i];
        for (var j = 0; j < _n; j++) {
          _inverse[i][j] -= scale * _product[i] * _product[j];
        }
      }
    }
  }

  double _project(List<double> features, double phase) {
    final c = cos(phase);
    final s = sin(phase);
    for (var i = 0; i < _width; i++) {
      _x[i] = features[i];
      _x[i + _width] = features[i] * c;
      _x[i + 2 * _width] = features[i] * s;
    }
    double variance = 0;
    for (var i = 0; i < _n; i++) {
      final row = _inverse[i];
      double sum = 0;
      for (var j = 0; j < _n; j++) {
        sum += row[j] * _x[j];
      }
      _product[i] = sum;
      variance += sum * _x[i];
    }
    return max(0, variance);
  }

  double score(List<double> features) {
    final variance = _project(features, _now);
    double prediction = 0;
    for (var i = 0; i < _n; i++) {
      prediction += _product[i] * _b[i];
    }
    return (prediction + .12 * sqrt(variance)).clamp(-1.0, 1.0);
  }
}

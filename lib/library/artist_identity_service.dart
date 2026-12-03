import 'dart:async';
import 'dart:convert';

import 'package:coriander_player/library/artist_name_normalizer.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/library_update_coordinator.dart';
import 'package:coriander_player/library/local_json_store.dart';
import 'package:coriander_player/library/musicbrainz_artist_client.dart';
import 'package:flutter/foundation.dart';
import 'package:pinyin/pinyin.dart';

class ArtistIdentityRecord {
  ArtistIdentityRecord(
      {required this.source,
      required this.fingerprint,
      required this.checkedAt,
      required this.candidates,
      this.selectedId,
      this.automatic = false,
      this.ignored = false});

  final String source;
  final String fingerprint;
  final DateTime checkedAt;
  final List<ArtistCandidate> candidates;
  String? selectedId;
  bool automatic;
  bool ignored;

  ArtistCandidate? get selected =>
      candidates.where((candidate) => candidate.id == selectedId).firstOrNull;

  Map<String, Object?> toJson() => {
        'source': source,
        'fingerprint': fingerprint,
        'checkedAt': checkedAt.toIso8601String(),
        'candidates':
            candidates.map((candidate) => candidate.toJson()).toList(),
        'selectedId': selectedId,
        'automatic': automatic,
        'ignored': ignored,
      };

  factory ArtistIdentityRecord.fromJson(Map value) {
    final source = value['source'];
    final candidates = value['candidates'];
    if (source is! String ||
        source.trim().isEmpty ||
        source.length > 240 ||
        value['fingerprint'] is! String ||
        value['checkedAt'] is! String ||
        candidates is! List ||
        candidates.length > 5 ||
        candidates.any((candidate) => candidate is! Map) ||
        value['automatic'] is! bool ||
        value['ignored'] is! bool ||
        (value['selectedId'] != null && value['selectedId'] is! String)) {
      throw const FormatException('艺术家身份缓存格式错误');
    }
    final record = ArtistIdentityRecord(
      source: source,
      fingerprint: value['fingerprint'] as String,
      checkedAt: DateTime.parse(value['checkedAt'] as String),
      candidates: candidates
          .map((candidate) => ArtistCandidate.fromJson(candidate as Map))
          .toList(),
      selectedId: value['selectedId'] as String?,
      automatic: value['automatic'] as bool,
      ignored: value['ignored'] as bool,
    );
    if ((record.selectedId != null && record.selected == null) ||
        (record.automatic &&
            (record.selected == null || record.selected!.evidence.isEmpty))) {
      throw const FormatException('艺术家身份缓存缺少确认依据');
    }
    return record;
  }
}

class _ArtistEvidence {
  _ArtistEvidence(this.name);
  final String name;
  final Map<String, String> albums = {};
  final Map<String, String> titles = {};
  String get fingerprint => jsonEncode([
        albums.keys.toList()..sort(),
        titles.keys.toList()..sort(),
      ]);
}

bool _usefulName(String value) =>
    value.trim().isNotEmpty &&
    value.length <= 240 &&
    !{
      'unknown',
      'unknown artist',
      'unknown album',
      '未知',
      '未知艺术家',
      '未知歌手',
      '未知专辑',
      '群星',
      'various artists',
      'n/a',
      'single',
      '合集',
      '精选'
    }.contains(artistNameKey(value));

/// Online identity decisions are separate from manual aliases. Only observed,
/// verified names are installed; we never import every remote alias blindly.
class ArtistIdentityService extends ChangeNotifier {
  ArtistIdentityService(
      {required this.store,
      required this.library,
      required this.artistSeparator,
      required this.refresh,
      MusicBrainzArtistClient? client})
      : client = client ?? MusicBrainzArtistClient();

  static ArtistIdentityService? instance;
  final LocalJsonStore store;
  final AudioLibrary Function() library;
  final RegExp Function() artistSeparator;
  final Future<void> Function() refresh;
  final MusicBrainzArtistClient client;
  final Map<String, ArtistIdentityRecord> records = {};
  Set<String> _present = {};
  bool enabled = false;
  bool available = true;
  bool running = false;
  bool changing = false;
  int completed = 0;
  int total = 0;
  String status = '尚未启用在线识别';
  bool hasError = false;
  bool _attached = false;
  bool _disposed = false;
  bool _scheduled = false;
  bool _cancelled = false;
  bool _rescan = false;
  bool _publishPending = false;
  bool _publishing = false;
  Future<void>? _active;
  Future<void> _saving = Future.value();

  bool get libraryBusy => libraryScanBusy.value || libraryEditBusy.value;
  bool get busy => running || changing;
  List<ArtistIdentityRecord> get unresolved => records.entries
      .where((entry) =>
          _present.contains(entry.key) &&
          !artistNameOverrides.containsKey(entry.key) &&
          entry.value.selectedId == null &&
          !entry.value.ignored)
      .map((entry) => entry.value)
      .toList();
  int get acceptedCount =>
      records.values.where((record) => record.selectedId != null).length;

  Future<void> load() async {
    try {
      final loaded =
          await store.readValidated('artist_identities.json', (value) {
        if (value is! Map ||
            value['version'] != 1 ||
            value['enabled'] is! bool ||
            value['records'] is! List) {
          throw const FormatException('艺术家身份缓存格式错误');
        }
        final entries = <String, ArtistIdentityRecord>{};
        for (final raw in value['records'] as List) {
          if (raw is! Map) throw const FormatException('艺术家身份条目无效');
          final record = ArtistIdentityRecord.fromJson(raw);
          entries[artistNameKey(record.source)] = record;
        }
        return (value['enabled'] as bool, entries);
      });
      records.clear();
      if (loaded != null) {
        enabled = loaded.$1;
        records.addAll(loaded.$2);
      }
      _present = _collectEvidence().keys.toSet();
      _installAliases();
      status = enabled ? '等待音乐库就绪后后台识别' : '在线识别已关闭；已确认的缓存仍可离线使用';
    } catch (_) {
      available = false;
      enabled = false;
      hasError = true;
      status = '身份缓存读取失败，原文件已保留；在线识别暂不可用';
      rethrow;
    }
  }

  void listenToLibrary() {
    if (_attached) return;
    _attached = true;
    AudioLibrary.revision.addListener(_libraryChanged);
    libraryScanBusy.addListener(_schedule);
    libraryEditBusy.addListener(_schedule);
    _libraryChanged();
  }

  void _libraryChanged() {
    if (_publishing) return;
    if (!enabled && records.isEmpty) return;
    _present = _collectEvidence().keys.toSet();
    _publishPending = true;
    _rescan = true;
    _schedule();
  }

  void _schedule() {
    if (!_attached ||
        _disposed ||
        !available ||
        busy ||
        _publishing ||
        libraryBusy ||
        _scheduled) {
      return;
    }
    _scheduled = true;
    scheduleMicrotask(() async {
      _scheduled = false;
      if (_disposed || busy || libraryBusy) return;
      try {
        if (_publishPending) await _publish();
        if (!_disposed && enabled && !busy && !libraryBusy) {
          unawaited(identify());
        }
      } catch (error) {
        _error(error);
      }
    });
  }

  Future<void> setEnabled(bool value) async {
    if (!available || changing) return;
    changing = true;
    final previous = enabled;
    enabled = value;
    if (!value) cancel();
    notifyListeners();
    try {
      await _save();
      hasError = false;
      status = value ? '已启用，准备后台识别' : '在线识别已关闭；已确认的缓存仍可离线使用';
    } catch (error) {
      enabled = previous;
      _error(error);
    } finally {
      changing = false;
      if (!_disposed) notifyListeners();
      _schedule();
    }
  }

  Future<void> identify({bool retryUnresolved = false}) {
    if (_active != null) return _active!;
    if (!enabled || !available || changing || libraryBusy || _disposed) {
      return Future.value();
    }
    _cancelled = false;
    running = true;
    final task = Future<void>.microtask(() async {
      if (!_disposed && !_cancelled) await _run(retryUnresolved);
    }).catchError((Object error) => _error(error));
    _active = task.whenComplete(() {
      _active = null;
      running = false;
      if (!_disposed) {
        if (_cancelled) status = '已停止识别，已完成结果已保留';
        notifyListeners();
        if (!hasError && !_cancelled && (_rescan || _publishPending)) {
          _schedule();
        }
      }
    });
    return _active!;
  }

  Future<void> _run(bool retry) async {
    running = true;
    _rescan = false;
    hasError = false;
    final evidence = _collectEvidence();
    _present = evidence.keys.toSet();
    final pending = evidence.entries.where((entry) {
      if (artistNameOverrides.containsKey(entry.key) ||
          commonArtistAliases.containsKey(entry.key)) {
        return false;
      }
      final cached = records[entry.key];
      if (cached == null) return true;
      if (cached.selectedId != null || (cached.ignored && !retry)) return false;
      return retry ||
          cached.fingerprint != entry.value.fingerprint ||
          DateTime.now().difference(cached.checkedAt) > const Duration(days: 7);
    }).toList();
    completed = 0;
    total = pending.length;
    status = total == 0 ? '没有需要重新查询的名称，已使用本地缓存' : '正在后台识别 0 / $total';
    notifyListeners();
    var changed = false;
    final previousRecords = Map<String, ArtistIdentityRecord>.of(records);
    Object? failure;
    try {
      for (final entry in pending) {
        if (_cancelled || !enabled || _disposed) break;
        final source = entry.value;
        final result = await client.lookup(source.name,
            albums: source.albums.values, titles: source.titles.values);
        if (_cancelled || !enabled || _disposed) break;
        records[entry.key] = ArtistIdentityRecord(
            source: source.name,
            fingerprint: source.fingerprint,
            checkedAt: DateTime.now(),
            candidates: result.candidates,
            selectedId: result.automaticId,
            automatic: result.automaticId != null);
        changed = true;
        completed++;
        status = '正在后台识别 $completed / $total：${source.name}';
        notifyListeners();
      }
    } catch (error) {
      if (!_cancelled && !_disposed) failure = error;
    } finally {
      client.cancel();
      if (changed && !_disposed) {
        var saved = false;
        try {
          await _save();
          saved = true;
          _publishPending = true;
          await _publish();
        } catch (error) {
          if (!saved) {
            records
              ..clear()
              ..addAll(previousRecords);
          }
          failure = error;
        }
      }
      running = false;
      if (!_disposed) {
        if (failure != null) {
          _error(failure);
        } else {
          status = _cancelled
              ? '已停止识别，已完成结果已保留'
              : '识别完成：$acceptedCount 个名称已确认，${unresolved.length} 个待处理';
          notifyListeners();
        }
      }
    }
  }

  void cancel() {
    _cancelled = true;
    client.cancel();
    if (running && !_disposed) {
      status = '正在停止识别，已完成结果会保留…';
      notifyListeners();
    }
  }

  Future<void> confirm(Map<String, String> choices) async {
    if (busy || libraryBusy || !available) throw StateError('请等待当前音乐库任务完成');
    for (final entry in choices.entries) {
      final record = records[entry.key];
      if (record == null ||
          !_present.contains(entry.key) ||
          artistNameOverrides.containsKey(entry.key) ||
          !record.candidates.any((candidate) => candidate.id == entry.value)) {
        throw const FormatException('候选已变化，请重新选择');
      }
    }
    changing = true;
    notifyListeners();
    final previous = {
      for (final key in choices.keys)
        key: (
          records[key]!.selectedId,
          records[key]!.automatic,
          records[key]!.ignored
        )
    };
    var saved = false;
    try {
      for (final entry in choices.entries) {
        final record = records[entry.key]!;
        record.selectedId = entry.value;
        record.automatic = false;
        record.ignored = false;
      }
      await _save();
      saved = true;
      _publishPending = true;
      await _publish();
      hasError = false;
      status = '已确认 ${choices.length} 个名称；仅更新播放器归类，没有修改音乐文件';
    } catch (_) {
      if (!saved) {
        for (final entry in previous.entries) {
          final record = records[entry.key]!;
          record.selectedId = entry.value.$1;
          record.automatic = entry.value.$2;
          record.ignored = entry.value.$3;
        }
      }
      rethrow;
    } finally {
      changing = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> ignore(String key) async {
    if (busy || !available) return;
    final record = records[key];
    if (record == null || record.selectedId != null) return;
    changing = true;
    notifyListeners();
    record.ignored = true;
    try {
      await _save();
    } catch (_) {
      record.ignored = false;
      rethrow;
    } finally {
      changing = false;
      if (!_disposed) notifyListeners();
    }
  }

  Future<void> _save() {
    final snapshot = {
      'version': 1,
      'enabled': enabled,
      'records': records.values.map((record) => record.toJson()).toList()
    };
    final next = _saving
        .then((_) => store.writeAtomically('artist_identities.json', snapshot));
    _saving = next.catchError((Object _) {});
    return next;
  }

  Map<String, _ArtistEvidence> _collectEvidence() {
    final found = <String, _ArtistEvidence>{};
    final separator = artistSeparator();
    for (final audio in library().audioCollection) {
      for (final name in {
        ...audio.splitedArtists,
        if (audio.albumArtist != null) ...audio.albumArtist!.split(separator)
      }) {
        if (!_usefulName(name)) continue;
        final entry = found.putIfAbsent(
            artistNameKey(name), () => _ArtistEvidence(name.trim()));
        if (entry.albums.length < 2 && _usefulName(audio.album)) {
          entry.albums
              .putIfAbsent(artistNameKey(audio.album), () => audio.album);
        }
        if (entry.titles.length < 2 && _usefulName(audio.title)) {
          entry.titles
              .putIfAbsent(artistNameKey(audio.title), () => audio.title);
        }
      }
    }
    return found;
  }

  bool _installAliases({bool rebuild = true}) {
    final targets = <String, String>{};
    final manualTargets = <String, Set<String>>{};
    final localChinese = <String, String>{};
    for (final record in records.values) {
      final candidate = record.selected;
      if (candidate == null || record.ignored) continue;
      targets.putIfAbsent(candidate.id, () => candidate.name);
      if (RegExp(r'[\u3400-\u9fff]').hasMatch(record.source)) {
        localChinese.putIfAbsent(
            candidate.id,
            () =>
                ChineseHelper.convertToSimplifiedChinese(record.source.trim()));
      }
      for (final alias in [candidate.name, ...candidate.aliases]) {
        final key = artistNameKey(alias);
        if (artistNameOverrides.containsKey(key) &&
            artistNameKey(artistNameOverrides[key]!) != key) {
          manualTargets
              .putIfAbsent(candidate.id, () => {})
              .add(normalizeArtistName(alias));
        }
      }
    }
    // Keep the confirmed Chinese library label rather than replace it with
    // another remote primary alias. Explicit manual names remain first.
    targets.addAll(localChinese);
    for (final entry in manualTargets.entries) {
      if (entry.value.length == 1) targets[entry.key] = entry.value.single;
    }
    final idsByName = <String, Set<String>>{};
    for (final entry in targets.entries) {
      idsByName
          .putIfAbsent(artistNameKey(entry.value), () => {})
          .add(entry.key);
    }
    final next = <String, String>{};
    for (final entry in records.entries) {
      final id = entry.value.selectedId;
      final target = targets[id];
      if (target == null ||
          entry.value.ignored ||
          (manualTargets[id]?.length ?? 0) > 1 ||
          artistNameOverrides.containsKey(entry.key) ||
          idsByName[artistNameKey(target)]!.length > 1 ||
          artistNameKey(target) == entry.key) {
        continue;
      }
      // A local artist with the target spelling may be a different person.
      // Do not merge into that artist until both observed names share an ID.
      final targetKey = artistNameKey(target);
      if (_present.contains(targetKey) &&
          records[targetKey]?.selectedId != id &&
          !manualTargets.containsKey(id)) {
        continue;
      }
      next[entry.key] = target;
    }
    final previous = artistOnlineAliases;
    artistOnlineAliases = next;
    final cyclic = <String>[];
    for (final key in next.keys) {
      try {
        normalizeArtistName(key);
      } on FormatException {
        cyclic.add(key);
      }
    }
    for (final key in cyclic) {
      next.remove(key);
    }
    if (mapEquals(previous, next)) return false;
    if (rebuild) library().rebuildCollections();
    return true;
  }

  Future<void> _publish() async {
    if (libraryBusy || _disposed) return;
    _publishPending = false;
    _publishing = true;
    libraryEditBusy.value = true;
    try {
      if (_installAliases()) await refresh();
    } finally {
      libraryEditBusy.value = false;
      _publishing = false;
    }
  }

  void _error(Object error) {
    if (_disposed) return;
    hasError = true;
    status = error is TimeoutException
        ? 'MusicBrainz 连接超时，未完成项保持原样；可稍后重试'
        : '在线识别未完成，未完成项保持原样；可重试：$error';
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    client.cancel();
    if (_attached) {
      AudioLibrary.revision.removeListener(_libraryChanged);
      libraryScanBusy.removeListener(_schedule);
      libraryEditBusy.removeListener(_schedule);
    }
    super.dispose();
  }
}

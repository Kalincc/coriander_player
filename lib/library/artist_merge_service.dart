import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:isolate';

import 'package:coriander_player/library/artist_alias_store.dart';
import 'package:coriander_player/library/artist_name_normalizer.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/audio_path_key.dart';
import 'package:coriander_player/library/library_update_coordinator.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as path;

typedef ArtistTagOperation = Future<Map<String, dynamic>> Function(
    Map<String, dynamic> request);

Future<Map<String, dynamic>> nativeArtistTagOperation(
        Map<String, dynamic> request,
        {String? libraryPath}) =>
    Isolate.run(() {
      final library = ffi.DynamicLibrary.open(libraryPath ??
          path.join(path.dirname(Platform.resolvedExecutable),
              'rust_lib_coriander_player.dll'));
      final run = library.lookupFunction<
          ffi.Pointer<Utf8> Function(ffi.Pointer<Utf8>),
          ffi.Pointer<Utf8> Function(
              ffi.Pointer<Utf8>)>('coriander_artist_tags');
      final free = library.lookupFunction<ffi.Void Function(ffi.Pointer<Utf8>),
          void Function(ffi.Pointer<Utf8>)>('coriander_artist_tags_free');
      final input = jsonEncode(request).toNativeUtf8();
      ffi.Pointer<Utf8>? output;
      try {
        output = run(input);
        if (output.address == 0) throw StateError('标签处理未返回结果');
        final response = jsonDecode(output.toDartString()) as Map;
        if (response['ok'] != true) {
          throw StateError(response['error'] as String);
        }
        return Map<String, dynamic>.from(response['result'] as Map);
      } finally {
        if (output != null && output.address != 0) free(output);
        calloc.free(input);
      }
    });

class ArtistTagChange {
  ArtistTagChange(this.audio, this.artist, this.albumArtist, this.replacements);
  final Audio audio;
  final String artist;
  final String? albumArtist;
  final Map<String, String> replacements;
}

class ArtistMergePreview {
  ArtistMergePreview(
      this.source, this.target, this.rules, this.changes, this.songs);
  final revision = AudioLibrary.revision.value;
  final aliasSnapshot = {
    ...artistOnlineAliases,
    ...commonArtistAliases,
    ...artistNameOverrides
  };
  final String source;
  final String target;
  final Map<String, String> rules;
  final List<ArtistTagChange> changes;
  final int songs;
}

class ArtistEditResult {
  int succeeded = 0;
  final Map<String, String> failures = {};
  String? backupDirectory;
}

class ArtistMergeService {
  ArtistMergeService(
      {required this.library,
      required this.aliases,
      required this.separator,
      required this.refresh,
      required this.loadedAudioPath,
      this.tagOperation = nativeArtistTagOperation});

  final AudioLibrary library;
  final ArtistAliasStore aliases;
  final RegExp separator;
  final Future<void> Function() refresh;
  final String? Function() loadedAudioPath;
  final ArtistTagOperation tagOperation;

  ArtistMergePreview preview(String source, String target) {
    if (source.trim().isEmpty || target.trim().isEmpty) {
      throw const FormatException('请选择源艺术家和目标艺术家');
    }
    if (separator.hasMatch(target)) {
      throw const FormatException('目标必须是一位艺术家，不能包含分隔符');
    }
    final from = artistNameKey(normalizeArtistName(source));
    final to = normalizeArtistName(target);
    if (['unknown', '群星', 'various artists'].contains(from) ||
        ['unknown', '群星', 'various artists'].contains(artistNameKey(to))) {
      throw const FormatException('不能批量合并未知艺术家或群星');
    }
    final rules = Map<String, String>.of(artistNameOverrides);
    if (from != artistNameKey(to)) {
      for (final name in {...commonArtistAliases.keys, ...rules.keys, source}) {
        if (artistNameKey(normalizeArtistName(name)) == from) {
          rules[artistNameKey(name)] = to;
        }
      }
    }
    final changes = <ArtistTagChange>[];
    final seen = <String>{};
    var songs = 0;
    for (final audio in library.audioCollection) {
      if (!seen.add(audioPathKey(audio.path))) continue;
      final replacements = <String, String>{};
      var matches = false;
      String rewrite(String value) => value.splitMapJoin(separator,
          onMatch: (match) => match.group(0)!,
          onNonMatch: (token) {
            final name = token.trim();
            if (name.isEmpty ||
                artistNameKey(normalizeArtistName(name)) != from) {
              return token;
            }
            matches = true;
            if (name == to) return token;
            replacements[name] = to;
            return token.replaceRange(token.length - token.trimLeft().length,
                token.trimRight().length, to);
          });
      final artist = rewrite(audio.artist);
      final albumArtist =
          audio.albumArtist == null ? null : rewrite(audio.albumArtist!);
      if (matches) songs++;
      if (replacements.isNotEmpty) {
        changes.add(ArtistTagChange(audio, artist, albumArtist, replacements));
      }
    }
    return ArtistMergePreview(source, to, rules, changes, songs);
  }

  Future<ArtistEditResult> apply(ArtistMergePreview preview,
      {required bool writeTags,
      void Function(int done, int total)? onProgress}) async {
    _begin();
    final result = ArtistEditResult();
    try {
      if (preview.revision != AudioLibrary.revision.value ||
          !mapEquals(preview.aliasSnapshot, {
            ...artistOnlineAliases,
            ...commonArtistAliases,
            ...artistNameOverrides
          })) {
        throw StateError('音乐库或别名已变化，请核对新的预览后再确认');
      }
      await aliases.replace(preview.rules);
      library.rebuildCollections();
      if (writeTags && preview.changes.isNotEmpty) {
        final parent = Directory(
            path.join(aliases.store.directory.path, 'artist_tag_backups'));
        await parent.create(recursive: true);
        final batch = await parent.createTemp(
            '${DateTime.now().toIso8601String().replaceAll(':', '-')}-');
        result.backupDirectory = batch.path;
        for (final (index, change) in preview.changes.indexed) {
          final audio = change.audio;
          try {
            _checkNotPlaying(audio.path);
            libraryTagEditingPaths.add(audioPathKey(audio.path));
            final response = await tagOperation({
              'operation': 'write',
              'path': audio.path,
              'receipt': path.join(
                  batch.path, '${index.toString().padLeft(6, '0')}.json'),
              'separator': separator.pattern,
              'artist': audio.artist,
              'albumArtist': audio.albumArtist ?? '',
              'replacements': change.replacements,
            });
            await _updateMetadata(audio, response);
            result.succeeded++;
          } catch (error) {
            result.failures[audio.path] = error.toString();
          } finally {
            libraryTagEditingPaths.remove(audioPathKey(audio.path));
          }
          onProgress?.call(index + 1, preview.changes.length);
        }
        await _saveIndexMetadata();
      }
      library.rebuildCollections();
      await refresh();
      return result;
    } finally {
      libraryEditBusy.value = false;
    }
  }

  Future<void> undoAlias(String alias) async {
    _begin();
    try {
      final rules = Map<String, String>.of(artistNameOverrides);
      // A self mapping disables an unwanted built-in alias as well.
      rules[artistNameKey(alias)] = alias;
      await aliases.replace(rules);
      library.rebuildCollections();
      await refresh();
    } finally {
      libraryEditBusy.value = false;
    }
  }

  Future<void> undoLastMerge() async {
    _begin();
    try {
      await aliases.undoLast();
      library.rebuildCollections();
      await refresh();
    } finally {
      libraryEditBusy.value = false;
    }
  }

  Future<List<Directory>> backupBatches() async {
    final root = Directory(
        path.join(aliases.store.directory.path, 'artist_tag_backups'));
    if (!await root.exists()) return [];
    final batches = await root
        .list()
        .where((entry) => entry is Directory)
        .cast<Directory>()
        .toList();
    batches.sort((a, b) => b.path.compareTo(a.path));
    return batches;
  }

  Future<ArtistEditResult> restore(Directory batch,
      {void Function(int, int)? onProgress}) async {
    _begin();
    final result = ArtistEditResult()..backupDirectory = batch.path;
    try {
      final receipts = await batch
          .list()
          .where((entry) => entry is File && entry.path.endsWith('.json'))
          .cast<File>()
          .toList();
      for (final (index, receipt) in receipts.indexed) {
        var source = receipt.path;
        try {
          final record = jsonDecode(await receipt.readAsString()) as Map;
          source = record['path'] as String;
          _checkNotPlaying(source);
          libraryTagEditingPaths.add(audioPathKey(source));
          final response = await tagOperation(
              {'operation': 'restore', 'receipt': receipt.path});
          final audio = library.audioForPath(source);
          if (audio != null) await _updateMetadata(audio, response);
          result.succeeded++;
        } catch (error) {
          result.failures[source] = error.toString();
        } finally {
          libraryTagEditingPaths.remove(audioPathKey(source));
        }
        onProgress?.call(index + 1, receipts.length);
      }
      await _saveIndexMetadata();
      library.rebuildCollections();
      await refresh();
      return result;
    } finally {
      libraryEditBusy.value = false;
    }
  }

  void _begin() {
    if (libraryScanBusy.value || libraryEditBusy.value) {
      throw StateError('请等待当前音乐库任务完成');
    }
    libraryEditBusy.value = true;
  }

  void _checkNotPlaying(String source) {
    final current = loadedAudioPath();
    if (current != null && audioPathKey(current) == audioPathKey(source)) {
      throw StateError('当前加载的歌曲已跳过；切换歌曲后可重试');
    }
  }

  Future<void> _updateMetadata(
      Audio audio, Map<String, dynamic> response) async {
    audio.artist = response['artist'] as String;
    audio.splitedArtists = audio.artist.split(separator);
    final albumArtist = response['albumArtist'] as String;
    audio.albumArtist = albumArtist.isEmpty ? null : albumArtist;
    audio.modified =
        (await File(audio.path).lastModified()).millisecondsSinceEpoch ~/ 1000;
  }

  Future<void> _saveIndexMetadata() async {
    final value = await aliases.store.read('index.json');
    if (value is! Map) return;
    for (final folder in value['folders'] as List) {
      for (final raw in folder['audios'] as List) {
        final audio = library.audioForPath(raw['path'] as String);
        if (audio != null) {
          raw['artist'] = audio.artist;
          raw['album_artist'] = audio.albumArtist;
          raw['modified'] = audio.modified;
        }
      }
    }
    await aliases.store.writeAtomically('index.json', value);
  }
}

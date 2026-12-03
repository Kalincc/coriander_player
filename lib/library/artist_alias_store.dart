import 'package:coriander_player/library/artist_name_normalizer.dart';
import 'package:coriander_player/library/local_json_store.dart';

class ArtistAliasStore {
  ArtistAliasStore(this.store);
  final LocalJsonStore store;
  Map<String, String> overrides = {};
  List<Map<String, String>> history = [];

  Future<void> load() async {
    final loaded = await store.readValidated('artist_aliases.json', (value) {
      if (value is! Map || value['aliases'] is! Map) {
        throw const FormatException('艺术家别名文件格式错误');
      }
      final aliases = <String, String>{};
      for (final entry in (value['aliases'] as Map).entries) {
        if (entry.key is! String ||
            entry.value is! String ||
            (entry.value as String).trim().isEmpty) {
          throw const FormatException('艺术家别名条目格式错误');
        }
        aliases[artistNameKey(entry.key as String)] = entry.value as String;
      }
      _validate(aliases);
      history = [
        if (value['history'] is List)
          for (final snapshot in (value['history'] as List).take(20))
            if (snapshot is Map) Map<String, String>.from(snapshot),
      ];
      for (final snapshot in history) {
        _validate(snapshot);
      }
      return aliases;
    });
    overrides = loaded ?? {};
    artistNameOverrides = Map.of(overrides);
  }

  Future<void> replace(Map<String, String> aliases) async {
    _validate(aliases);
    if (aliases.length == overrides.length &&
        aliases.entries.every((entry) => overrides[entry.key] == entry.value)) {
      return;
    }
    final nextHistory =
        [Map<String, String>.of(overrides), ...history].take(20).toList();
    await store.writeAtomically(
        'artist_aliases.json', {'aliases': aliases, 'history': nextHistory});
    history = nextHistory;
    overrides = Map.of(aliases);
    artistNameOverrides = Map.of(aliases);
  }

  Future<void> undoLast() async {
    if (history.isEmpty) return;
    final previous = history.first;
    final remaining = history.skip(1).toList();
    await store.writeAtomically(
        'artist_aliases.json', {'aliases': previous, 'history': remaining});
    overrides = Map.of(previous);
    history = remaining;
    artistNameOverrides = Map.of(previous);
  }

  static void _validate(Map<String, String> aliases) {
    final previous = artistNameOverrides;
    try {
      artistNameOverrides = aliases;
      for (final name in {...commonArtistAliases.keys, ...aliases.keys}) {
        normalizeArtistName(name);
      }
    } finally {
      artistNameOverrides = previous;
    }
  }
}

import 'package:pinyin/pinyin.dart';

// Only confirmed aliases belong here; unknown names are never translated.
const commonArtistAliases = {
  'faye wong': '王菲',
  'eason chan': '陈奕迅',
  'stefanie sun': '孙燕姿',
};

// Snapshot this map when loading a library in a worker isolate.
Map<String, String> artistNameOverrides = {};

// Verified online decisions are lower priority than explicit local rules.
Map<String, String> artistOnlineAliases = {};

final _spaces = RegExp(r'\s+');
final _textForms = <String, ({String display, String key})>{};

// Cache only immutable text conversion, not alias decisions: rule changes and
// cycle detection must take effect immediately, including in-place edits.
({String display, String key}) _forms(String raw) {
  final cached = _textForms.remove(raw);
  if (cached != null) {
    _textForms[raw] = cached;
    return cached;
  }
  final display = ChineseHelper.convertToSimplifiedChinese(raw.trim())
      .replaceAll(_spaces, ' ');
  final forms = (display: display, key: display.toLowerCase());
  if (raw.length <= 512) {
    _textForms[raw] = forms;
    if (_textForms.length > 2048) _textForms.remove(_textForms.keys.first);
  }
  return forms;
}

String artistNameKey(String name) => _forms(name).key;

String? _aliasFor(String key) =>
    artistNameOverrides[key] ??
    commonArtistAliases[key] ??
    artistOnlineAliases[key];

String normalizeArtistName(String rawName) {
  final forms = _forms(rawName);
  var name = forms.display;
  var key = forms.key;
  var next = _aliasFor(key);
  if (next == null) return name;
  final seen = {key};
  while (next != null) {
    final nextKey = artistNameKey(next);
    if (nextKey == key) return next;
    if (!seen.add(nextKey)) throw const FormatException('艺术家别名不能循环指向');
    name = next;
    key = nextKey;
    next = _aliasFor(key);
  }
  return name;
}

String normalizedArtistField(String value, RegExp separator) => value
    .split(separator)
    .map(normalizeArtistName)
    .where((name) => name.isNotEmpty)
    .toSet()
    .join('/');

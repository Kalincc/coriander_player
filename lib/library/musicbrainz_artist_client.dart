import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:coriander_player/library/artist_name_normalizer.dart';
import 'package:coriander_player/release_info.dart';
import 'package:pinyin/pinyin.dart';

class ArtistCandidate {
  const ArtistCandidate({
    required this.id,
    required this.name,
    this.aliases = const [],
    this.description = '',
    this.evidence = '',
  });

  final String id;
  final String name;
  final List<String> aliases;
  final String description;
  final String evidence;

  bool matches(String name) => [this.name, ...aliases]
      .any((alias) => artistNameKey(alias) == artistNameKey(name));

  Map<String, Object> toJson() => {
        'id': id,
        'name': name,
        'aliases': aliases,
        'description': description,
        'evidence': evidence,
      };

  factory ArtistCandidate.fromJson(Map value) {
    final id = value['id'];
    final name = value['name'];
    final aliases = value['aliases'];
    if (id is! String ||
        !_mbid.hasMatch(id) ||
        !_validName(name) ||
        aliases is! List ||
        aliases.length > 100 ||
        aliases.any((alias) => !_validName(alias)) ||
        value['description'] is! String ||
        value['evidence'] is! String) {
      throw const FormatException('艺术家候选格式错误');
    }
    return ArtistCandidate(
        id: id,
        name: name as String,
        aliases: aliases.cast<String>(),
        description: value['description'] as String,
        evidence: value['evidence'] as String);
  }
}

class ArtistLookup {
  const ArtistLookup(this.candidates, {this.automaticId});
  final List<ArtistCandidate> candidates;
  final String? automaticId;
}

class MusicBrainzBusy extends HttpException {
  MusicBrainzBusy(int status, this.retryAfter)
      : super('MusicBrainz 限流或服务繁忙（HTTP $status），请稍后重试');
  final Duration retryAfter;
}

final _mbid = RegExp(
    r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$');
bool _validName(Object? name) =>
    name is String && name.trim().isNotEmpty && name.length <= 240;

String _cleanName(String name) =>
    ChineseHelper.convertToSimplifiedChinese(name.trim())
        .replaceAll(RegExp(r'\s+'), ' ');

String _phrase(String value) =>
    '"${value.replaceAllMapped(RegExp(r'[+\-&|!(){}\[\]^"~*?:\\/]'), (match) => '\\${match[0]}')}"';

Set<String> _scripts(String value) => {
      value,
      ChineseHelper.convertToSimplifiedChinese(value),
      ChineseHelper.convertToTraditionalChinese(value)
    };

/// A single background queue uses this client. Names are search terms, never
/// URLs; neither file contents nor local paths leave the player.
class MusicBrainzArtistClient {
  MusicBrainzArtistClient({
    this.requestJson,
    this.interval = const Duration(milliseconds: 1100),
    this.timeout = const Duration(seconds: 10),
  });

  final Future<Map<String, dynamic>> Function(Uri)? requestJson;
  final Duration interval;
  final Duration timeout;
  HttpClient? _http;
  DateTime _nextRequest = DateTime.fromMillisecondsSinceEpoch(0);
  int _generation = 0;
  Completer<void> _cancelSignal = Completer<void>();

  void cancel() {
    _generation++;
    _cancelSignal.complete();
    _cancelSignal = Completer<void>();
    _http?.close(force: true);
    _http = null;
  }

  Future<ArtistLookup> lookup(String name,
      {Iterable<String> albums = const [],
      Iterable<String> titles = const []}) async {
    if (!_validName(name)) throw const FormatException('艺术家名称无效');
    final generation = _generation;
    final terms = _scripts(name)
        .expand((variant) =>
            ['artist:${_phrase(variant)}', 'alias:${_phrase(variant)}'])
        .join(' OR ');
    final result = await _get('artist', '($terms)', generation);
    final artists = result['artists'];
    final count = result['count'];
    if (artists is! List || count is! int || count < artists.length) {
      throw const FormatException('MusicBrainz 艺术家响应无效');
    }
    final candidates = <String, ArtistCandidate>{};
    for (final value in artists.take(5)) {
      if (value is! Map ||
          !_validName(value['name']) ||
          value['id'] is! String ||
          !_mbid.hasMatch(value['id'] as String)) {
        throw const FormatException('MusicBrainz 艺术家条目无效');
      }
      final aliases = <String>{value['name'] as String};
      String? chinese;
      var primaryChinese = false;
      for (final alias
          in (value['aliases'] as List? ?? const []).whereType<Map>()) {
        // Search hints and legal names are not necessarily display identities.
        if (!_validName(alias['name']) ||
            (alias['type'] != null && alias['type'] != 'Artist name')) {
          continue;
        }
        if (aliases.length < 100) aliases.add(alias['name'] as String);
        if ('${alias['locale']}'.toLowerCase().startsWith('zh') &&
            (!primaryChinese || alias['primary'] == true)) {
          chinese = alias['name'] as String;
          primaryChinese = alias['primary'] == true;
        }
      }
      final id = value['id'] as String;
      candidates[id] = ArtistCandidate(
          id: id,
          name: _cleanName(chinese ?? value['name'] as String),
          aliases: aliases.toList(),
          description: [value['disambiguation'], value['country']]
              .whereType<String>()
              .where((part) => part.isNotEmpty)
              .join(' · '));
    }
    final exact = candidates.values
        .where((candidate) => candidate.matches(name))
        .toList();
    // A relevance score of 100 is not identity confidence. Truncated or
    // homonymous results always require review, even when the first looks good.
    if (exact.length != 1 || count > 5) {
      return ArtistLookup(candidates.values.toList());
    }
    final candidate = exact.single;
    String evidence = '';
    for (final album in albums.where(_validName).take(2)) {
      if (await _hasWork(candidate.id, album, 'release-group', 'releasegroup',
          'release-groups', generation)) {
        evidence = '专辑吻合：$album';
        break;
      }
    }
    if (evidence.isEmpty) {
      final matched = <String>{};
      final distinctTitles = {
        for (final title in titles.where(_validName))
          artistNameKey(title): title
      };
      for (final title in distinctTitles.values.take(2)) {
        if (await _hasWork(candidate.id, title, 'recording', 'recording',
            'recordings', generation)) {
          matched.add(title);
        }
      }
      if (matched.length == 2) evidence = '两首歌曲吻合：${matched.join('、')}';
    }
    if (evidence.isEmpty) return ArtistLookup(candidates.values.toList());
    candidates[candidate.id] = ArtistCandidate(
        id: candidate.id,
        name: candidate.name,
        aliases: candidate.aliases,
        description: candidate.description,
        evidence: evidence);
    return ArtistLookup(candidates.values.toList(), automaticId: candidate.id);
  }

  Future<bool> _hasWork(String id, String title, String entity, String field,
      String collection, int generation) async {
    final terms = _scripts(title)
        .map((variant) => '$field:${_phrase(variant)}')
        .join(' OR ');
    final data = await _get(entity, 'arid:$id AND ($terms)', generation);
    final works = data[collection];
    if (works is! List) throw const FormatException('MusicBrainz 作品响应无效');
    return works.whereType<Map>().any((work) =>
        work['title'] is String &&
        artistNameKey(work['title'] as String) == artistNameKey(title) &&
        (work['artist-credit'] as List? ?? const []).whereType<Map>().any(
            (credit) =>
                credit['artist'] is Map && credit['artist']['id'] == id));
  }

  Future<Map<String, dynamic>> _get(String entity, String query, int generation,
      {bool retried = false}) async {
    if (generation != _generation) throw StateError('已取消识别');
    final now = DateTime.now();
    final start = _nextRequest.isAfter(now) ? _nextRequest : now;
    _nextRequest = start.add(interval);
    final cancelled = _cancelSignal.future;
    if (start.isAfter(now)) {
      await Future.any(
          [Future<void>.delayed(start.difference(now)), cancelled]);
    }
    if (generation != _generation) throw StateError('已取消识别');
    final uri = Uri.https('musicbrainz.org', '/ws/2/$entity',
        {'query': query, 'limit': '5', 'fmt': 'json'});
    try {
      final result = await Future.any([
        requestJson?.call(uri) ?? _download(uri),
        cancelled.then<Map<String, dynamic>>((_) => throw StateError('已取消识别')),
      ]).timeout(timeout);
      if (generation != _generation) throw StateError('已取消识别');
      return result;
    } on MusicBrainzBusy catch (error) {
      _http?.close(force: true);
      _http = null;
      // One bounded, cancellable retry. A long Retry-After is left to the user
      // instead of silently parking the background queue for minutes.
      if (retried || error.retryAfter > const Duration(seconds: 10)) rethrow;
      final delay = error.retryAfter < const Duration(seconds: 3)
          ? const Duration(seconds: 3)
          : error.retryAfter;
      await Future.any([Future<void>.delayed(delay), cancelled]);
      return _get(entity, query, generation, retried: true);
    } catch (_) {
      _http?.close(force: true);
      _http = null;
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _download(Uri uri) async {
    final http = _http ??= (HttpClient()
      ..connectionTimeout = timeout
      ..findProxy = HttpClient.findProxyFromEnvironment);
    final request = await http.getUrl(uri);
    request.followRedirects = false;
    request.headers.set(HttpHeaders.userAgentHeader,
        'CorianderPlayer/$currentReleaseVersion (https://github.com/Kalincc/coriander_player)');
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close();
    if (response.statusCode == 429 || response.statusCode == 503) {
      final header = response.headers.value(HttpHeaders.retryAfterHeader);
      final seconds = int.tryParse(header ?? '');
      var delay = const Duration(seconds: 3);
      if (seconds != null) {
        delay = Duration(seconds: seconds.clamp(0, 3600));
      } else if (header != null) {
        try {
          delay = HttpDate.parse(header).difference(DateTime.now());
        } on FormatException {
          /* Use the default backoff for an invalid header. */
        }
      }
      throw MusicBrainzBusy(response.statusCode, delay);
    }
    if (response.statusCode != HttpStatus.ok) {
      throw HttpException('MusicBrainz 请求失败（HTTP ${response.statusCode}）');
    }
    final bytes = <int>[];
    await for (final chunk in response) {
      if (bytes.length + chunk.length > 1024 * 1024) {
        throw const FormatException('MusicBrainz 响应过大');
      }
      bytes.addAll(chunk);
    }
    final data = jsonDecode(utf8.decode(bytes));
    if (data is! Map<String, dynamic>) {
      throw const FormatException('MusicBrainz 响应不是有效 JSON 对象');
    }
    return data;
  }
}

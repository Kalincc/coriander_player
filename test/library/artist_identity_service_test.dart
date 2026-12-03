import 'dart:async';
import 'dart:io';

import 'package:coriander_player/library/artist_alias_store.dart';
import 'package:coriander_player/library/artist_identity_service.dart';
import 'package:coriander_player/library/artist_merge_service.dart';
import 'package:coriander_player/library/artist_name_normalizer.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/library_update_coordinator.dart';
import 'package:coriander_player/library/local_json_store.dart';
import 'package:coriander_player/library/musicbrainz_artist_client.dart';
import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:flutter_test/flutter_test.dart';

const _id = '11111111-1111-1111-1111-111111111111';
Audio _song(String artist, [String suffix = '']) => Audio('Song$suffix', artist,
    '真实', 1, 180, 320, 44100, 'not-a-real-file$suffix.flac', 1, 1, 'test');

Map<String, dynamic> _response(Uri uri, {bool verified = true}) =>
    uri.path.endsWith('/artist')
        ? {
            'count': 1,
            'artists': [
              {
                'id': _id,
                'name': 'A-Mei',
                'aliases': [
                  {
                    'name': '張惠妹',
                    'type': 'Artist name',
                    'locale': 'zh',
                    'primary': true
                  },
                ]
              }
            ],
          }
        : uri.path.endsWith('/release-group')
            ? {
                'release-groups': [
                  if (verified)
                    {
                      'title': '真实',
                      'artist-credit': [
                        {
                          'artist': {'id': _id}
                        }
                      ],
                    }
                ],
              }
            : {'recordings': []};

Future<(ArtistIdentityService, AudioLibrary, Directory)> _fixture(
    {Future<Map<String, dynamic>> Function(Uri)? request,
    List<Audio>? songs,
    Duration timeout = const Duration(seconds: 10),
    MoveFile? moveFile}) async {
  final directory = await Directory.systemTemp.createTemp('artist-identity-');
  final library =
      AudioLibrary.forTesting(songs ?? [_song('A-Mei'), _song('张惠妹', '2')]);
  final service = ArtistIdentityService(
    store: LocalJsonStore(directory, moveFile: moveFile),
    library: () => library,
    artistSeparator: () => RegExp('/|、'),
    refresh: () async {},
    client: MusicBrainzArtistClient(
        interval: Duration.zero,
        timeout: timeout,
        requestJson: request ?? (uri) async => _response(uri)),
  );
  addTearDown(() async {
    service.dispose();
    await directory.delete(recursive: true);
  });
  await service.load();
  return (service, library, directory);
}

void main() {
  setUpAll(() => RustLib.initMock(api: _ThemeApi()));
  setUp(() {
    artistNameOverrides = {};
    artistOnlineAliases = {};
    libraryScanBusy.value = false;
    libraryEditBusy.value = false;
  });
  tearDown(() {
    artistNameOverrides = {};
    artistOnlineAliases = {};
  });

  test(
      'opt-in queries distinct names, batches grouping, and never edits raw tags',
      () async {
    final requests = <Uri>[];
    final (service, library, directory) = await _fixture(
        request: (uri) async {
          requests.add(uri);
          return _response(uri);
        },
        songs: [_song('A-Mei'), _song(' A-Mei ', '1'), _song('张惠妹', '2')]);
    expect(service.enabled, isFalse);
    await service.identify();
    expect(requests, isEmpty);
    await service.setEnabled(true);
    await service.identify();
    expect(requests.where((uri) => uri.path.endsWith('/artist')), hasLength(2));
    expect(library.artistCollection.keys, ['张惠妹']);
    expect(library.albumCollection, hasLength(1));
    expect(library.audioCollection.first.artist, 'A-Mei');
    expect(library.audioCollection.first.path, 'not-a-real-file.flac');
    expect(await File('${directory.path}/artist_identities.json').exists(),
        isTrue);
    expect(await File('${directory.path}/index.json').exists(), isFalse);
    final count = requests.length;
    await service.identify();
    expect(requests.length, count);
    expect(service.acceptedCount, 2);
  });

  test('confirmed cache works offline after restart even with network disabled',
      () async {
    final (service, library, directory) = await _fixture();
    await service.setEnabled(true);
    await service.identify();
    await service.setEnabled(false);
    artistOnlineAliases = {};
    library.rebuildCollections();
    expect(library.artistCollection, hasLength(2));
    final reloaded = ArtistIdentityService(
        store: LocalJsonStore(directory),
        library: () => library,
        artistSeparator: () => RegExp('/'),
        refresh: () async {},
        client: MusicBrainzArtistClient(
            requestJson: (_) async => throw StateError('Must stay offline')));
    addTearDown(reloaded.dispose);
    await reloaded.load();
    await reloaded.identify();
    expect(reloaded.enabled, isFalse);
    expect(library.artistCollection.keys, ['张惠妹']);
  });

  test('missing evidence stays pending until an explicit batch confirmation',
      () async {
    final (service, library, _) = await _fixture(
        songs: [_song('A-Mei')],
        request: (uri) async => _response(uri, verified: false));
    await service.setEnabled(true);
    await service.identify();
    expect(library.artistCollection.keys, ['A-Mei']);
    expect(service.unresolved.single.source, 'A-Mei');
    await service.confirm({'a-mei': _id});
    expect(library.artistCollection.keys, ['张惠妹']);
    expect(service.records['a-mei']!.automatic, isFalse);
    expect(library.audioCollection.single.artist, 'A-Mei');
    await expectLater(
        service.confirm({'a-mei': 'bad-id'}), throwsFormatException);
  });

  test(
      'an ambiguous local target cannot be merged indirectly by a verified alias',
      () async {
    final (service, library, _) = await _fixture(request: (uri) async {
      final data = _response(uri);
      if (uri.path.endsWith('/artist') &&
          uri.queryParameters['query']!.contains('张惠妹')) {
        return {
          'count': 2,
          'artists': [
            ...(data['artists'] as List),
            {'id': '22222222-2222-2222-2222-222222222222', 'name': '张惠妹'},
          ]
        };
      }
      return data;
    });
    await service.setEnabled(true);
    await service.identify();
    expect(service.records['a-mei']!.selectedId, _id);
    expect(service.records['张惠妹']!.selectedId, isNull);
    expect(library.artistCollection, hasLength(2));
    await service.confirm({'张惠妹': _id});
    expect(library.artistCollection.keys, ['张惠妹']);
  });

  test('a confirmed Chinese library name is retained over another remote alias',
      () async {
    final (service, library, _) = await _fixture(request: (uri) async {
      final data = _response(uri);
      if (uri.path.endsWith('/artist')) {
        final artist = (data['artists'] as List).single as Map;
        artist['aliases'] = [
          ...(artist['aliases'] as List),
          {
            'name': '阿妹',
            'locale': 'zh',
            'type': 'Artist name',
            'primary': true
          },
        ];
      }
      return data;
    });
    await service.setEnabled(true);
    await service.identify();
    expect(library.artistCollection.keys, ['张惠妹']);
  });

  test('manual rules and cancelled online aliases win across later scans',
      () async {
    artistNameOverrides = {'a-mei': '手工名称'};
    final (service, library, directory) = await _fixture();
    await service.setEnabled(true);
    await service.identify();
    expect(library.artistCollection.keys, ['手工名称']);
    expect(service.records.containsKey('a-mei'), isFalse);
    final aliases = ArtistAliasStore(LocalJsonStore(directory));
    await aliases.replace({'a-mei': 'A-Mei'});
    library.rebuildCollections();
    await service.identify();
    expect(normalizeArtistName('A-Mei'), 'A-Mei');
    expect(artistNameOverrides['a-mei'], 'A-Mei');
  });

  test(
      'unknown placeholders are not searched; ignored results need explicit retry',
      () async {
    var searches = 0;
    final (service, library, _) = await _fixture(
        songs: [
          _song('未知艺术家'),
          _song('群星', '1'),
          _song('Unknown Artist', '2'),
          _song('No Result', '3'),
        ],
        request: (_) async {
          searches++;
          return {'count': 0, 'artists': []};
        });
    await service.setEnabled(true);
    await service.identify();
    expect(searches, 1);
    expect(service.unresolved.single.candidates, isEmpty);
    await service.ignore('no result');
    await service.identify();
    expect(searches, 1);
    expect(service.unresolved, isEmpty);
    await service.identify(retryUnresolved: true);
    expect(searches, 2);
    expect(service.unresolved, hasLength(1));
    expect(library.audioCollection, hasLength(4));
  });

  test(
      'cancellation rejects in-flight results and immediate cancellation starts no request',
      () async {
    final response = Completer<Map<String, dynamic>>();
    final started = Completer<void>();
    var calls = 0;
    final (service, library, _) = await _fixture(
        songs: [_song('A-Mei')],
        request: (_) {
          calls++;
          started.complete();
          return response.future;
        });
    await service.setEnabled(true);
    final immediate = service.identify();
    service.cancel();
    await immediate;
    expect(calls, 0);
    final task = service.identify();
    await started.future;
    service.cancel();
    response
        .complete(_response(Uri.parse('https://musicbrainz.org/ws/2/artist')));
    await task;
    expect(calls, 1);
    expect(service.records, isEmpty);
    expect(library.artistCollection.keys, ['A-Mei']);
    expect(service.running, isFalse);
  });

  test('timeouts stop the batch, preserve the library, and allow a later retry',
      () async {
    var timeout = true;
    var calls = 0;
    final (service, library, _) = await _fixture(
        songs: [_song('A-Mei')],
        timeout: const Duration(milliseconds: 15),
        request: (uri) {
          calls++;
          return timeout
              ? Completer<Map<String, dynamic>>().future
              : Future.value(_response(uri));
        });
    await service.setEnabled(true);
    await service.identify();
    expect(calls, 1);
    expect(service.hasError, isTrue);
    expect(service.status, contains('超时'));
    expect(service.running, isFalse);
    expect(library.artistCollection.keys, ['A-Mei']);
    timeout = false;
    await service.identify();
    expect(service.hasError, isFalse);
    expect(library.artistCollection.keys, ['张惠妹']);
  });

  test('background work waits for scanning, then runs without a dialog',
      () async {
    var calls = 0;
    final (service, library, _) = await _fixture(
        songs: [_song('A-Mei')],
        request: (uri) async {
          calls++;
          return _response(uri);
        });
    await service.setEnabled(true);
    libraryScanBusy.value = true;
    service.listenToLibrary();
    await service.identify();
    expect(calls, 0);
    libraryScanBusy.value = false;
    await Future<void>.delayed(Duration.zero);
    await service.identify();
    expect(library.artistCollection.keys, ['张惠妹']);
    expect(calls, 2);
  });

  test('a stale manual merge preview is rejected after online grouping changes',
      () async {
    final (_, library, directory) = await _fixture(songs: [_song('A-Mei')]);
    final aliases = ArtistAliasStore(LocalJsonStore(directory));
    await aliases.load();
    final merge = ArtistMergeService(
        library: library,
        aliases: aliases,
        separator: RegExp('/'),
        refresh: () async {},
        loadedAudioPath: () => null);
    final preview = merge.preview('A-Mei', '另一个名称');
    artistOnlineAliases = {'a-mei': '张惠妹'};
    await expectLater(merge.apply(preview, writeTags: false), throwsStateError);
    expect(artistNameOverrides, isEmpty);
    expect(libraryEditBusy.value, isFalse);
  });

  test('failed cache writes roll back automatic decisions and remain retryable',
      () async {
    var fail = false;
    final (service, library, _) = await _fixture(
        songs: [_song('A-Mei')],
        moveFile: (source, target) async {
          if (fail) {
            throw const FileSystemException('simulated cache disk failure');
          }
          await source.rename(target.path);
        });
    await service.setEnabled(true);
    fail = true;
    await service.identify();
    expect(service.hasError, isTrue);
    expect(service.records, isEmpty);
    expect(library.artistCollection.keys, ['A-Mei']);
    fail = false;
    await service.identify();
    expect(service.hasError, isFalse);
    expect(library.artistCollection.keys, ['张惠妹']);
  });

  test(
      'failed confirmation or ignore does not silently drop pending candidates',
      () async {
    var fail = false;
    final (service, library, _) = await _fixture(
        songs: [_song('A-Mei')],
        request: (uri) async => _response(uri, verified: false),
        moveFile: (source, target) async {
          if (fail) {
            throw const FileSystemException('simulated cache disk failure');
          }
          await source.rename(target.path);
        });
    await service.setEnabled(true);
    await service.identify();
    fail = true;
    await expectLater(
        service.confirm({'a-mei': _id}), throwsA(isA<FileSystemException>()));
    expect(service.unresolved, hasLength(1));
    expect(library.artistCollection.keys, ['A-Mei']);
    await expectLater(
        service.ignore('a-mei'), throwsA(isA<FileSystemException>()));
    expect(service.unresolved, hasLength(1));
    fail = false;
    await service.confirm({'a-mei': _id});
    expect(library.artistCollection.keys, ['张惠妹']);
  });

  test('a damaged cache is preserved rather than overwritten on enable',
      () async {
    final (service, _, directory) = await _fixture();
    final file = File('${directory.path}/artist_identities.json');
    await file.writeAsString('{broken');
    await expectLater(service.load(), throwsFormatException);
    await service.setEnabled(true);
    expect(service.available, isFalse);
    expect(await file.readAsString(), '{broken');
  });

  test('online aliases survive isolated index loading and remain searchable',
      () async {
    final (service, library, directory) = await _fixture();
    await service.setEnabled(true);
    await service.identify();
    final index = File('${directory.path}/test-index.json');
    await LocalJsonStore(directory).writeAtomically('test-index.json', {
      'folders': [
        {
          'path': 'test',
          'latest': 1,
          'modified': 1,
          'audios':
              library.audioCollection.map((audio) => audio.toMap()).toList()
        }
      ],
    });
    await AudioLibrary.initFromIndex(indexFile: index);
    expect(AudioLibrary.instance.artistCollection.keys, ['张惠妹']);
    expect(
        AudioLibrary.instance.artistMatchesQuery(
            AudioLibrary.instance.artistCollection.values.single, 'A-Mei'),
        isTrue);
  });
}

class _ThemeApi implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName ==
        #crateApiSystemThemeSystemThemeGetSystemTheme) {
      return const SystemTheme(fore: (255, 0, 0, 0), accent: (255, 0, 0, 0));
    }
    return super.noSuchMethod(invocation);
  }
}

import 'dart:io';

import 'package:coriander_player/library/artist_alias_store.dart';
import 'package:coriander_player/library/artist_merge_service.dart';
import 'package:coriander_player/library/artist_name_normalizer.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/library_update_coordinator.dart';
import 'package:coriander_player/library/local_json_store.dart';
import 'package:coriander_player/library/listening_report.dart';
import 'package:coriander_player/library/playback_history_models.dart';
import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:flutter_test/flutter_test.dart';

Audio song(String path, String artist, {String? albumArtist}) =>
    Audio('Song', artist, 'Album', 1, 180, 320, 44100, path, 1, 1, 'test',
        albumArtist: albumArtist);

void main() {
  setUpAll(() => RustLib.initMock(api: _ThemeApi()));
  setUp(() {
    artistNameOverrides = {};
    libraryEditBusy.value = false;
    libraryScanBusy.value = false;
  });
  tearDown(() {
    artistNameOverrides = {};
  });

  test('listening reports aggregate Chinese and English names together', () {
    final now = DateTime(2026, 12, 2);
    final first = song('one', 'Faye Wong');
    final second = song('two', '王菲');
    final report = buildListeningReport(
        [
          PlaybackHistoryEvent(
              path: 'one',
              startedAt: now,
              listened: const Duration(seconds: 40),
              qualified: true),
          PlaybackHistoryEvent(
              path: 'two',
              startedAt: now,
              listened: const Duration(seconds: 50),
              qualified: true),
        ],
        ReportPeriod.currentMonth(now),
        {'one': first, 'two': second});
    expect(report.artistCount, 1);
    expect(report.artistRanks.single.name, '王菲');
    expect(report.artistRanks.single.listened, const Duration(seconds: 90));
  });

  test(
      'confirmed English aliases share a library, album, and searchable identity',
      () {
    final audios = [
      song('1', ' Faye   Wong ', albumArtist: 'Faye Wong'),
      song('2', '王菲', albumArtist: '王菲'),
      song('3', 'Unknown Other')
    ];
    final library = AudioLibrary.forTesting(audios);
    expect(library.artistCollection.keys, ['王菲', 'Unknown Other']);
    expect(
        library.artistForName('FAYE WONG'), same(library.artistForName('王菲')));
    expect(library.artistMatchesQuery(library.artistForName('王菲')!, 'Faye'),
        isTrue);
    expect(library.albumForAudio(audios[0]),
        same(library.albumForAudio(audios[1])));
    expect(audios[0].artist, ' Faye   Wong ',
        reason: 'Raw tags are not overwritten');
    final cased = AudioLibrary.forTesting([
      song('case-one', 'YOASOBI', albumArtist: 'yoasobi'),
      song('case-two', 'yoasobi', albumArtist: 'YOASOBI'),
    ]);
    expect(cased.artistCollection, hasLength(1));
    expect(cased.artistCollection.values.single.works, hasLength(2));
    expect(cased.albumCollection, hasLength(1));
  });

  test('merge-only survives reload and undo; no file writer is called',
      () async {
    final directory = await Directory.systemTemp.createTemp('artist-merge-');
    addTearDown(() => directory.delete(recursive: true));
    final store = ArtistAliasStore(LocalJsonStore(directory));
    await store.load();
    final library = AudioLibrary.forTesting(
        [song('a', 'Alternate Name'), song('b', '目标歌手')]);
    var writes = 0;
    var refreshed = 0;
    final service = ArtistMergeService(
        library: library,
        aliases: store,
        separator: RegExp('/|、'),
        refresh: () async {
          refreshed++;
        },
        loadedAudioPath: () => null,
        tagOperation: (_) async {
          writes++;
          return {};
        });
    final preview = service.preview('Alternate Name', '目标歌手');
    expect(preview.changes, hasLength(1));
    await service.apply(preview, writeTags: false);
    expect(writes, 0);
    expect(library.artistCollection.keys, ['目标歌手']);
    final reloaded = ArtistAliasStore(LocalJsonStore(directory));
    await reloaded.load();
    expect(normalizeArtistName('alternate name'), '目标歌手');
    expect(reloaded.history, hasLength(1));
    await service.undoLastMerge();
    expect(library.artistCollection.keys, ['Alternate Name', '目标歌手']);
    expect(refreshed, 2);
  });

  test(
      'previews co-performers and album artists; skips the loaded song and records failures',
      () async {
    final directory = await Directory.systemTemp.createTemp('artist-write-');
    addTearDown(() => directory.delete(recursive: true));
    final store = ArtistAliasStore(LocalJsonStore(directory));
    await store.load();
    final first = song('${directory.path}/one.flac', 'Eason Chan / Faye Wong',
        albumArtist: '群星');
    final second = song('${directory.path}/two.wav', 'Faye Wong',
        albumArtist: 'Faye Wong');
    final third = song('${directory.path}/three.flac', 'Faye Wong');
    for (final audio in [first, second, third]) {
      await File(audio.path).writeAsString('fixture');
    }
    final library = AudioLibrary.forTesting([first, second, third]);
    await store.store.writeAtomically('index.json', {
      'version': 110,
      'roots': [],
      'folders': [
        {
          'path': directory.path,
          'modified': 0,
          'latest': 0,
          'audios': [for (final audio in library.audioCollection) audio.toMap()]
        }
      ]
    });
    final requests = <Map<String, dynamic>>[];
    final service = ArtistMergeService(
        library: library,
        aliases: store,
        separator: RegExp('/|、'),
        refresh: () async {},
        loadedAudioPath: () => second.path,
        tagOperation: (request) async {
          requests.add(request);
          if (request['path'] == third.path) {
            throw const FileSystemException('read only');
          }
          return {'artist': 'Eason Chan / 王菲', 'albumArtist': '群星'};
        });
    final preview = service.preview('王菲', '王菲');
    expect(preview.changes.first.artist, 'Eason Chan / 王菲');
    expect(preview.changes.first.albumArtist, '群星');
    expect(preview.changes[1].albumArtist, '王菲');
    final result = await service.apply(preview, writeTags: true);
    expect(result.succeeded, 1);
    expect(result.failures.keys, [second.path, third.path]);
    expect(requests, hasLength(2));
    expect(first.artist, 'Eason Chan / 王菲');
    expect(second.artist, 'Faye Wong');
    final saved = await store.store.read('index.json') as Map;
    expect(saved['folders'][0]['audios'][0]['artist'], first.artist);
    expect(libraryTagEditingPaths, isEmpty);
    expect(libraryEditBusy.value, isFalse);
  });

  test('rejects alias cycles, unknown artists, and overlapping scans',
      () async {
    final directory = await Directory.systemTemp.createTemp('artist-rules-');
    addTearDown(() => directory.delete(recursive: true));
    final store = ArtistAliasStore(LocalJsonStore(directory));
    await store.load();
    await expectLater(
        store.replace({'a': 'b', 'b': 'a'}), throwsFormatException);
    expect(artistNameOverrides, isEmpty);
    final service = ArtistMergeService(
        library: AudioLibrary.forTesting([song('1', 'A')]),
        aliases: store,
        separator: RegExp('/'),
        refresh: () async {},
        loadedAudioPath: () => null);
    expect(() => service.preview('A', '群星'), throwsFormatException);
    libraryScanBusy.value = true;
    await expectLater(
        service.apply(service.preview('A', 'B'), writeTags: false),
        throwsStateError);
    libraryScanBusy.value = false;
    expect(
        await File('${directory.path}/artist_aliases.json').exists(), isFalse);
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

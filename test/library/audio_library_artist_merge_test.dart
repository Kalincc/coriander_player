import 'dart:collection';

import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/artist_name_normalizer.dart';
import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:flutter_test/flutter_test.dart';

Audio testAudio({
  required String artist,
  required String album,
  String title = 'Song',
}) =>
    Audio(
      title,
      artist,
      album,
      1,
      180,
      320,
      44100,
      '$title.flac',
      100,
      90,
      'Lofty',
    );

void main() {
  setUp(() {
    artistNameOverrides = {};
    artistOnlineAliases = {};
  });
  tearDown(() {
    artistNameOverrides = {};
    artistOnlineAliases = {};
  });
  setUpAll(() {
    RustLib.initMock(api: _TestRustLibApi());
  });

  test('merges Traditional and Simplified artist names into one collection',
      () {
    final library = AudioLibrary.forTesting([
      testAudio(artist: '張學友', album: 'Traditional Album'),
      testAudio(artist: '张学友', album: 'Simplified Album'),
    ]);

    expect(library.artistCollection.keys, ['张学友']);
    final artist = library.artistForName('張學友');
    expect(artist, same(library.artistForName('张学友')));
    expect(artist!.name, '张学友');
    expect(artist.works, hasLength(2));
    expect(library.albumCollection.values.first.artistsMap.keys, ['张学友']);
  });

  test('keeps non-Chinese artist names distinct', () {
    final library = AudioLibrary.forTesting([
      testAudio(artist: '張學友', album: 'Chinese Album'),
      testAudio(artist: 'YOASOBI', album: 'English Album'),
    ]);

    expect(library.artistCollection.keys, ['张学友', 'YOASOBI']);
    expect(library.artistForName('YOASOBI')!.works, hasLength(1));
  });

  test('deduplicates canonical artist relationships within one audio', () {
    final audio = testAudio(
      artist: '張學友/张学友',
      album: 'Collision Album',
    );
    final library = AudioLibrary.forTesting([audio]);

    expect(audio.artist, '張學友/张学友');
    expect(audio.splitedArtists, ['張學友', '张学友']);
    expect(library.artistCollection.keys, ['张学友']);
    expect(library.artistCollection['张学友']!.works, [same(audio)]);
    expect(
      library.albumCollection.values.single.artistsMap.keys,
      ['张学友'],
    );
    expect(
      library.artistsForAudio(audio).map((artist) => artist.name),
      ['张学友'],
    );
  });

  test('rebuilding collections does not duplicate relationships', () {
    final library = AudioLibrary.forTesting([
      testAudio(artist: '張學友', album: 'Album'),
      testAudio(artist: '张学友', album: 'Album', title: 'Second Song'),
    ]);

    library.rebuildCollections();

    expect(library.audioCollection, hasLength(2));
    expect(library.artistCollection['张学友']!.works, hasLength(2));
    expect(library.artistCollection['张学友']!.albumsMap, hasLength(1));
    expect(library.albumCollection.values.single.artistsMap, hasLength(1));
  });

  test(
      'artist matching uses its per-artist index, not all raw aliases per result',
      () {
    final library = AudioLibrary.forTesting([
      for (var i = 0; i < 1000; i++)
        testAudio(artist: '艺术家 $i', album: 'Album', title: '$i'),
    ]);
    final aliases = _CountingAliases(library.artistAliases);
    library.artistAliases = aliases;
    expect(
        library.artistCollection.values.where(
            (artist) => library.artistMatchesQuery(artist, 'no-such-alias')),
        isEmpty);
    expect(aliases.enumerations, 0);
  });

  test('artist search index refreshes manual and online partial aliases', () {
    final library = AudioLibrary.forTesting([
      testAudio(artist: '张惠妹', album: 'Album'),
    ]);
    artistNameOverrides = {'amei': '张惠妹'};
    artistOnlineAliases = {'a-mei': '张惠妹'};
    library.rebuildCollections();
    final artist = library.artistCollection.values.single;
    expect(library.artistMatchesQuery(artist, 'ame'), isTrue);
    expect(library.artistMatchesQuery(artist, 'a-m'), isTrue);
    artistNameOverrides = {'amei': 'amei'};
    library.rebuildCollections();
    expect(
        library.artistMatchesQuery(
            library.artistCollection.values.single, 'ame'),
        isFalse);
    expect(
        library.artistMatchesQuery(
            library.artistCollection.values.single, 'a-m'),
        isTrue);
  });
}

class _CountingAliases extends MapView<String, String> {
  _CountingAliases(super.map);
  int enumerations = 0;
  @override
  Iterable<MapEntry<String, String>> get entries {
    enumerations++;
    return super.entries;
  }
}

class _TestRustLibApi implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName ==
        #crateApiSystemThemeSystemThemeGetSystemTheme) {
      return const SystemTheme(
        fore: (255, 0, 0, 0),
        accent: (255, 0, 0, 0),
      );
    }
    throw UnimplementedError(invocation.memberName.toString());
  }
}

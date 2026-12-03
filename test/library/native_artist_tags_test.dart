import 'dart:io';
import 'package:coriander_player/library/artist_merge_service.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';

// Opt-in native integration: prepare disposable sample.flac, sample.wav, and
// sample.mp3 with ARTIST=Eason Chan/Faye Wong and ALBUMARTIST=群星. Never point
// this at originals. Rust also verifies audio and other metadata before commit.
void main() {
  final dll = Platform.environment['CORIANDER_ARTIST_TAG_DLL'];
  final fixtures = Platform.environment['CORIANDER_ARTIST_TAG_FIXTURES'];
  for (final extension in ['flac', 'wav', 'mp3']) {
    test('native $extension tag transaction and exact backup restoration',
        () async {
      final root =
          await Directory.systemTemp.createTemp('artist-tag-integration-');
      addTearDown(() => root.delete(recursive: true));
      final source = await File('$fixtures/sample.$extension')
          .copy('${root.path}/sample.$extension');
      final before = (await sha256.bind(source.openRead()).first).toString();
      final result = await nativeArtistTagOperation({
        'operation': 'write',
        'path': source.path,
        'receipt': '${root.path}/receipt.json',
        'separator': '/|、',
        'artist': 'Eason Chan/Faye Wong',
        'albumArtist': '群星',
        'replacements': {'Faye Wong': '王菲'},
      }, libraryPath: dll);
      expect(result['artist'], 'Eason Chan/王菲');
      expect(result['albumArtist'], '群星');
      expect(result['originalHash'], before);
      final restored = await nativeArtistTagOperation({
        'operation': 'restore',
        'receipt': '${root.path}/receipt.json',
      }, libraryPath: dll);
      expect(restored['artist'], 'Eason Chan/Faye Wong');
      expect((await sha256.bind(source.openRead()).first).toString(), before);
    },
        skip: dll == null || fixtures == null
            ? 'Set native DLL and disposable fixture directory to opt in'
            : false);
  }
}

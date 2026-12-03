import 'package:coriander_player/library/artist_name_normalizer.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    artistNameOverrides = {};
    artistOnlineAliases = {};
  });
  tearDown(() {
    artistNameOverrides = {};
    artistOnlineAliases = {};
  });
  test('converts Traditional Chinese to Simplified Chinese', () {
    expect(normalizeArtistName('張學友'), '张学友');
  });

  test('leaves Simplified, Latin, digits, and punctuation stable', () {
    expect(normalizeArtistName('张学友'), '张学友');
    expect(normalizeArtistName('YOASOBI (Live)'), 'YOASOBI (Live)');
    expect(normalizeArtistName('A1-测试'), 'A1-测试');
  });

  test('passes through unmapped characters unchanged', () {
    expect(normalizeArtistName('🎵'), '🎵');
  });

  test('warm text lookups still follow replaced and edited alias rules', () {
    expect(normalizeArtistName('Alternate Name'), 'Alternate Name');
    artistOnlineAliases = {'alternate name': '在线名称'};
    expect(normalizeArtistName('Alternate Name'), '在线名称');
    artistNameOverrides = {'alternate name': '手动名称'};
    expect(normalizeArtistName('Alternate Name'), '手动名称');
    artistNameOverrides['alternate name'] = '修改后的名称';
    expect(normalizeArtistName('Alternate Name'), '修改后的名称');
    artistNameOverrides.clear();
    artistOnlineAliases['alternate name'] = '新在线名称';
    expect(normalizeArtistName('Alternate Name'), '新在线名称');
    artistOnlineAliases.clear();
    expect(normalizeArtistName('Alternate Name'), 'Alternate Name');
  });

  test('warm lookups never hide a newly introduced alias cycle', () {
    expect(normalizeArtistName('Alpha'), 'Alpha');
    artistNameOverrides = {'alpha': 'Beta', 'beta': 'Alpha'};
    expect(() => normalizeArtistName('Alpha'), throwsFormatException);
    artistNameOverrides.clear();
    expect(normalizeArtistName('Alpha'), 'Alpha');
  });

  test('many distinct names do not change conversion or whitespace semantics',
      () {
    for (var i = 0; i < 5000; i++) {
      expect(artistNameKey('  藝術家  $i  '), '艺术家 $i');
    }
    expect(normalizeArtistName('  張學友  '), '张学友');
    expect(normalizeArtistName('  Mixed   CASE  '), 'Mixed CASE');
  });
}

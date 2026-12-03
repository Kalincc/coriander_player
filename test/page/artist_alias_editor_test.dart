import 'dart:io';
import 'package:coriander_player/library/artist_alias_store.dart';
import 'package:coriander_player/library/artist_merge_service.dart';
import 'package:coriander_player/library/artist_name_normalizer.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/local_json_store.dart';
import 'package:coriander_player/page/settings_page/artist_alias_editor.dart';
import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: _ThemeApi()));
  testWidgets('merge UI defaults to no tag writes and fits a narrow window',
      (tester) async {
    tester.view.physicalSize = const Size(507, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('hotkey_manager'), (_) async => null);
    artistNameOverrides = {};
    addTearDown(() => artistNameOverrides = {});
    late ArtistMergeService service;
    var writes = 0;
    await tester.runAsync(() async {
      final directory = await Directory.systemTemp.createTemp('artist-ui-');
      addTearDown(() => directory.delete(recursive: true));
      final aliases = ArtistAliasStore(LocalJsonStore(directory));
      await aliases.load();
      final library = AudioLibrary.forTesting([
        Audio('Song', 'Faye Wong', 'Album', 1, 100, 320, 44100, 'a.flac', 1, 1,
            'test')
      ]);
      service = ArtistMergeService(
          library: library,
          aliases: aliases,
          separator: RegExp('/'),
          refresh: () async {},
          loadedAudioPath: () => null,
          tagOperation: (_) async {
            writes++;
            return {};
          });
    });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) =>
                            ArtistMergeDialog(service: service, source: '王菲')),
                    child: const Text('打开管理'))))));
    await tester.tap(find.text('打开管理'));
    await tester.pumpAndSettle();
    final checkbox = find.byType(CheckboxListTile);
    await tester.ensureVisible(checkbox);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(checkbox).value, isFalse);
    expect(writes, 0);
    await tester.tap(checkbox);
    await tester.pumpAndSettle();
    expect(tester.widget<CheckboxListTile>(checkbox).value, isTrue);
    expect(find.text('确认合并并写回'), findsOneWidget);
    await tester.ensureVisible(find.textContaining('a.flac'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Faye Wong → 王菲'), findsOneWidget);
    expect(writes, 0, reason: 'Preview must never edit music files');
    expect(tester.takeException(), isNull);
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

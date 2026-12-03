import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:coriander_player/library/artist_identity_service.dart';
import 'package:coriander_player/library/artist_name_normalizer.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/library_update_coordinator.dart';
import 'package:coriander_player/library/local_json_store.dart';
import 'package:coriander_player/library/musicbrainz_artist_client.dart';
import 'package:coriander_player/page/settings_page/artist_identity_editor.dart';
import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _id = '11111111-1111-1111-1111-111111111111';
const _capture = Key('artist-identity-capture');

Future<(ArtistIdentityService, AudioLibrary)> _fixture({
  Future<Map<String, dynamic>> Function(Uri)? request,
  Future<void> Function()? refresh,
}) async {
  final directory =
      await Directory.systemTemp.createTemp('artist-identity-ui-');
  final library = AudioLibrary.forTesting([
    Audio('测试歌曲', 'A-Mei', '测试专辑', 1, 180, 320, 44100, 'not-a-file.flac', 1, 1,
        'test')
  ]);
  final service = ArtistIdentityService(
      store: _UiStore(directory),
      library: () => library,
      artistSeparator: () => RegExp('/'),
      refresh: refresh ?? () async {},
      client: MusicBrainzArtistClient(
          interval: Duration.zero,
          requestJson:
              request ?? (_) async => throw StateError('Unexpected request')));
  await service.load();
  addTearDown(() async {
    service.dispose();
    await directory.delete(recursive: true);
  });
  return (service, library);
}

Widget _app(
        ArtistIdentityService service, Brightness brightness, double scale) =>
    RepaintBoundary(
        key: _capture,
        child: MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: ThemeData(
              fontFamily:
                  Platform.environment['CORIANDER_TEST_UI_CAPTURE'] == '1'
                      ? 'IdentityUiFont'
                      : null,
              colorScheme: ColorScheme.fromSeed(
                  seedColor: Colors.teal, brightness: brightness)),
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context)
                  .copyWith(textScaler: TextScaler.linear(scale)),
              child: child!),
          home: Scaffold(body: ArtistIdentityEditor(service: service)),
        ));

Future<void> _captureIfRequested(WidgetTester tester, String name) async {
  if (Platform.environment['CORIANDER_TEST_UI_CAPTURE'] != '1') return;
  final boundary =
      tester.renderObject<RenderRepaintBoundary>(find.byKey(_capture));
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final directory = Directory('build/diagnostics/artist-identity-ui');
    await directory.create(recursive: true);
    await File('${directory.path}/$name.png')
        .writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}

Future<void> _finishAsync(WidgetTester tester, bool Function() finished) async {
  for (var attempt = 0; attempt < 100 && !finished(); attempt++) {
    await tester.pump();
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 2)));
  }
  await tester.pumpAndSettle();
  expect(finished(), isTrue);
}

void main() {
  setUpAll(() async {
    RustLib.initMock(api: _ThemeApi());
    if (Platform.environment['CORIANDER_TEST_UI_CAPTURE'] == '1') {
      final font = FontLoader('IdentityUiFont')
        ..addFont(File('C:/Windows/Fonts/msyh.ttc')
            .readAsBytes()
            .then((bytes) => bytes.buffer.asByteData()));
      await font.load();
      final icons = FontLoader('MaterialIcons')
        ..addFont(File(
                'D:/Development/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf')
            .readAsBytes()
            .then((bytes) => bytes.buffer.asByteData()));
      await icons.load();
    }
  });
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

  for (final (name, size, brightness, scale) in [
    ('light-narrow', const Size(507, 700), Brightness.light, 1.0),
    ('dark-landscape', const Size(900, 507), Brightness.dark, 1.3),
    ('large-text', const Size(507, 700), Brightness.light, 2.0),
  ]) {
    testWidgets('explicit review fits $name without editing song tags',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      late ArtistIdentityService service;
      late AudioLibrary library;
      final confirmed = Completer<void>();
      await tester.runAsync(() async {
        (service, library) =
            await _fixture(refresh: () async => confirmed.complete());
        service.records['a-mei'] = ArtistIdentityRecord(
            source: 'A-Mei',
            fingerprint: 'test',
            checkedAt: DateTime.now(),
            candidates: const [
              ArtistCandidate(
                  id: _id,
                  name: '张惠妹',
                  aliases: ['A-Mei'],
                  description: '测试候选一'),
              ArtistCandidate(
                  id: '22222222-2222-2222-2222-222222222222',
                  name: '另一个歌手',
                  description: '同名候选'),
            ]);
      });
      await tester.pumpWidget(_app(service, brightness, scale));
      await tester.tap(find.text('管理识别与待确认（1）'));
      await tester.pumpAndSettle();
      expect(tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
          isFalse);
      expect(
          tester.widget<FilledButton>(find.byType(FilledButton).last).onPressed,
          isNull);
      final dropdown = find.byType(DropdownButtonFormField<String>);
      await tester.scrollUntilVisible(dropdown, 180,
          scrollable: find
              .descendant(
                  of: find.byType(CustomScrollView),
                  matching: find.byType(Scrollable))
              .first);
      await tester.pumpAndSettle();
      await tester.tap(dropdown);
      await tester.pumpAndSettle();
      await tester.tap(find.text('张惠妹 · 测试候选一').last);
      await tester.pumpAndSettle();
      expect(find.text('确认所选（1）'), findsOneWidget);
      await _captureIfRequested(tester, name);
      await tester.tap(find.text('确认所选（1）'));
      await _finishAsync(
          tester, () => confirmed.isCompleted && !service.changing);
      expect(confirmed.isCompleted, isTrue);
      expect(library.artistCollection.keys, ['张惠妹']);
      expect(library.audioCollection.single.artist, 'A-Mei');
      expect(find.text('确认所选（0）'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('关闭'));
      await tester.pumpAndSettle();
    });
  }

  testWidgets(
      'closing the review dialog leaves background identification running',
      (tester) async {
    final started = Completer<void>();
    final response = Completer<Map<String, dynamic>>();
    late ArtistIdentityService service;
    await tester.runAsync(() async {
      (service, _) = await _fixture(request: (_) {
        started.complete();
        return response.future;
      });
      await service.setEnabled(true);
    });
    await tester.pumpWidget(_app(service, Brightness.light, 1));
    await tester.tap(find.text('管理识别与待确认（0）'));
    await tester.pumpAndSettle();
    unawaited(service.identify());
    await tester.pump();
    expect(started.isCompleted, isTrue);
    await tester.pump(const Duration(milliseconds: 16));
    expect(find.text('停止识别'), findsOneWidget);
    await tester.tap(find.text('后台继续'));
    await tester.pumpAndSettle();
    expect(find.byType(ArtistIdentityDialog), findsNothing);
    expect(service.running, isTrue);
    response.complete({'count': 0, 'artists': []});
    await _finishAsync(tester, () => !service.running);
    expect(service.running, isFalse);
    expect(service.unresolved, hasLength(1));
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

// Persistence and recovery use real files in the service tests. Widget tests
// keep saves synchronous with the test clock instead of awaiting an isolate.
class _UiStore extends LocalJsonStore {
  _UiStore(super.directory);
  @override
  Future<void> writeAtomically(String fileName, Object value) async {}
}

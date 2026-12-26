import 'dart:async';
import 'dart:typed_data';

import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUpAll(() => RustLib.initMock(api: _Api()));
  test('both palettes and repeated requests share one extraction', () async {
    var reads = 0;
    final ready = Completer<int>();
    final theme = ThemeProvider.forTesting(seedLoader: (_) {
      reads++;
      return ready.future;
    });
    var updates = 0;
    theme.addListener(() => updates++);
    final image = MemoryImage(Uint8List(0));
    final first = theme.applyThemeFromImage(image);
    final second = theme.applyThemeFromImage(image);
    ready.complete(0xffff0000);
    await Future.wait([first, second]);
    await theme.applyThemeFromImage(image);
    expect(await theme.paletteFor(image), [0xffff0000]);
    expect(reads, 1);
    expect(updates, 1);
    expect(theme.lightScheme,
        ColorScheme.fromSeed(seedColor: const Color(0xffff0000)));
    expect(
        theme.darkScheme,
        ColorScheme.fromSeed(
            seedColor: const Color(0xffff0000), brightness: Brightness.dark));
    theme.dispose();
  });

  test('late old covers and cancelled work cannot replace the latest theme',
      () async {
    final ready = <Completer<int>>[];
    final theme = ThemeProvider.forTesting(seedLoader: (_) {
      final pending = Completer<int>();
      ready.add(pending);
      return pending.future;
    });
    final old = theme.applyThemeFromImage(MemoryImage(Uint8List(1)));
    final current = theme.applyThemeFromImage(MemoryImage(Uint8List(2)));
    ready[1].complete(0xff0000ff);
    await current;
    final expected = theme.lightScheme;
    ready[0].complete(0xffff0000);
    await old;
    expect(theme.lightScheme, expected);
    final abandoned = theme.applyThemeFromImage(MemoryImage(Uint8List(3)));
    theme.applyTheme(seedColor: Colors.green);
    ready[2].complete(0xffff0000);
    await abandoned;
    expect(theme.lightScheme, ColorScheme.fromSeed(seedColor: Colors.green));
    theme.dispose();
  });

  test('RGBA conversion retains the intended seed color', () async {
    final red = Uint8List.fromList([
      for (var i = 0; i < 100; i++) ...[255, 0, 0, 255]
    ]);
    final seed = await themeSeedFromRgba(red);
    expect(seed, 0xffff0000);
  });
}

class _Api implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName ==
        #crateApiSystemThemeSystemThemeGetSystemTheme) {
      return const SystemTheme(fore: (255, 0, 0, 0), accent: (255, 0, 0, 0));
    }
    throw UnimplementedError(invocation.memberName.toString());
  }
}

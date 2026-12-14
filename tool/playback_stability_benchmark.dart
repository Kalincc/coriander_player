// Opt-in: flutter test --no-pub tool/playback_stability_benchmark.dart
// CORIANDER_BASS_DIRECTORY enables silent decoding probes; no output device opens.
import 'dart:async';
import 'dart:convert';
import 'dart:ffi' as ffi;
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:coriander_player/src/bass/bass.dart' as bass;
import 'package:coriander_player/src/bass/bass_wasapi.dart' as wasapi;
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/src/bass/source_preparer.dart';
import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:ffi/ffi.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() => RustLib.initMock(api: _Api()));
  test('cover theme wall time and event-loop gap', () async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    final random = Random(12);
    for (var y = 0; y < 64; y++) {
      for (var x = 0; x < 64; x++) {
        canvas.drawRect(Rect.fromLTWH(x.toDouble(), y.toDouble(), 1, 1),
            Paint()..color = Color(0xff000000 | random.nextInt(0x1000000)));
      }
    }
    final picture = recorder.endRecording();
    final image = await picture.toImage(64, 64);
    final png = (await image.toByteData(format: ui.ImageByteFormat.png))!
        .buffer
        .asUint8List();
    image.dispose();
    picture.dispose();
    final theme = ThemeProvider.forTesting();
    final measurements = <String, List<(int, int)>>{
      'previous': [],
      'current': []
    };
    for (var pass = 0; pass < 4; pass++) {
      for (final name in measurements.keys) {
        final provider = MemoryImage(Uint8List.fromList(png));
        final watch = Stopwatch()..start();
        var last = 0, gap = 0;
        final ticker = Timer.periodic(const Duration(milliseconds: 1), (_) {
          final now = watch.elapsedMicroseconds;
          gap = max(gap, now - last);
          last = now;
        });
        try {
          if (name == 'previous') {
            await Future.wait([
              ColorScheme.fromImageProvider(provider: provider),
              ColorScheme.fromImageProvider(
                  provider: provider, brightness: Brightness.dark),
            ]);
          } else {
            await theme.applyThemeFromImage(provider);
          }
          final elapsed = watch.elapsedMicroseconds;
          await Future<void>.delayed(const Duration(milliseconds: 5));
          if (pass > 0) measurements[name]!.add((elapsed, gap));
        } finally {
          ticker.cancel();
        }
      }
    }
    for (final entry in measurements.entries) {
      final wall = entry.value.map((v) => v.$1).toList()..sort();
      final gaps = entry.value.map((v) => v.$2).toList()..sort();
      // ignore: avoid_print
      print(
          'THEME ${entry.key}: medianWallMs=${wall[1] / 1000}; medianMaxLoopGapMs=${gaps[1] / 1000}');
    }
    theme.dispose();
  });

  final bassDirectory = Platform.environment['CORIANDER_BASS_DIRECTORY'];
  test('silent native source creation and release', () async {
    final directory = bassDirectory!;
    final library = ffi.DynamicLibrary.open('$directory/bass.dll');
    final wasapiLibrary = ffi.DynamicLibrary.open('$directory/basswasapi.dll');
    final native = bass.Bass(library);
    expect(native.BASS_Init(0, 48000, 0, ffi.nullptr, ffi.nullptr), 1);
    for (final plugin in BASS_PLUGINS) {
      final pointer = '$directory/${plugin.split('\\').last}'.toNativeUtf16();
      try {
        native.BASS_PluginLoad(pointer.cast(), bass.BASS_UNICODE);
      } finally {
        calloc.free(pointer);
      }
    }
    final player = BassPlayer.forTesting(
        native, wasapi.BassWasapi(wasapiLibrary),
        libraryPath: '$directory/bass.dll');
    player.wasapiExclusive =
        true; // Creates decoding streams only; start() is never called.
    final files =
        (jsonDecode(Platform.environment['CORIANDER_SOURCE_FILES']!) as List)
            .cast<String>();
    final results = <String, List<double>>{};
    try {
      for (var pass = 0; pass < 4; pass++) {
        for (final file in files) {
          final watch = Stopwatch()..start();
          player.setSource(file);
          results
              .putIfAbsent(file, () => [])
              .add(watch.elapsedMicroseconds / 1000);
        }
      }
      for (final entry in results.entries) {
        final values = entry.value..sort();
        // ignore: avoid_print
        print(
            'SOURCE ${entry.key.split(Platform.pathSeparator).last}: medianMs=${(values[1] + values[2]) / 2}; maxMs=${values.last}');
      }
      final watch = Stopwatch()..start();
      var last = 0, gap = 0;
      final ticker = Timer.periodic(const Duration(milliseconds: 1), (_) {
        final now = watch.elapsedMicroseconds;
        gap = max(gap, now - last);
        last = now;
      });
      try {
        for (final file in files) {
          expect(await player.setSourceAsync(file), isTrue);
          expect(player.length, greaterThan(0));
        }
        final changes = [
          for (var i = 0; i < 30; i++)
            player.setSourceAsync(files[i % files.length])
        ];
        final outcomes = await Future.wait(changes);
        expect(outcomes.last, isTrue);
        expect(outcomes.take(outcomes.length - 1), everyElement(isFalse));
        await Future<void>.delayed(const Duration(milliseconds: 10));
        // ignore: avoid_print
        print(
            'SOURCE background: 30 rapid selections; maxLoopGapMs=${gap / 1000}; only latest selection committed');
        final decoder = BassSourcePreparer('$directory/bass.dll');
        final samples = calloc<ffi.Float>(1024);
        try {
          for (final file in files) {
            final (handle, error) = (await decoder.open(
                file,
                bass.BASS_UNICODE |
                    bass.BASS_SAMPLE_FLOAT |
                    bass.BASS_ASYNCFILE |
                    bass.BASS_STREAM_DECODE,
                0))!;
            expect(error, 0);
            try {
              final bytes =
                  native.BASS_ChannelGetData(handle, samples.cast(), 4096);
              expect(bytes, greaterThan(0));
              expect(
                  samples
                      .asTypedList(bytes ~/ 4)
                      .every((value) => value.isFinite),
                  isTrue);
            } finally {
              native.BASS_StreamFree(handle);
            }
          }
          // ignore: avoid_print
          print(
              'SOURCE PCM: all sample files decoded successfully after background creation; no output device opened');
        } finally {
          calloc.free(samples);
          await decoder.close();
        }
        final pendingSelection = player.setSourceAsync(files.first);
        final closing = player.close();
        expect(await pendingSelection, isFalse);
        await closing;
        expect(player.position, 0);
        // ignore: avoid_print
        print(
            'SOURCE shutdown: pending selection cancelled before decoder teardown');
      } finally {
        ticker.cancel();
      }
    } finally {
      await player.close();
      native.BASS_PluginFree(0);
      wasapiLibrary.close();
      library.close();
    }
  },
      skip: bassDirectory == null
          ? 'Set CORIANDER_BASS_DIRECTORY and CORIANDER_SOURCE_FILES to run native probes'
          : false);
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

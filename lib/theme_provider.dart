import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:material_color_utilities/material_color_utilities.dart';
import 'package:coriander_player/runtime_diagnostic_log.dart';
import 'package:coriander_player/utils.dart';

class ThemeProvider extends ChangeNotifier {
  ColorScheme lightScheme = ColorScheme.fromSeed(
    seedColor: Color(AppSettings.instance.defaultTheme),
    brightness: Brightness.light,
  );

  ColorScheme darkScheme = ColorScheme.fromSeed(
    seedColor: Color(AppSettings.instance.defaultTheme),
    brightness: Brightness.dark,
  );

  String? fontFamily = AppSettings.instance.fontFamily;

  ColorScheme get currScheme =>
      themeMode == ThemeMode.dark ? darkScheme : lightScheme;

  ThemeMode themeMode = AppSettings.instance.themeMode;

  static ThemeProvider? _instance;
  int _themeGeneration = 0;
  Color? _appliedSeed;
  static void trimSeedCache() => _instance?._seeds.clear();

  void cancelPendingTheme() => _themeGeneration++;
  static void cancelPending() => _instance?.cancelPendingTheme();

  ThemeProvider._();
  ThemeProvider.forTesting({Future<int> Function(ImageProvider)? seedLoader})
      : _seedLoader = seedLoader == null
            ? _loadThemePalette
            : ((image) async => [await seedLoader(image)]),
        _sendDesktop = false;

  Future<List<int>> Function(ImageProvider) _seedLoader = _loadThemePalette;
  bool _sendDesktop = true;
  final _seeds = <ImageProvider, Future<List<int>>>{};

  static ThemeProvider get instance {
    _instance ??= ThemeProvider._();
    return _instance!;
  }

  void applyTheme({required Color seedColor}) {
    cancelPendingTheme();
    _appliedSeed = seedColor;
    lightScheme = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: Brightness.light,
    );

    darkScheme = ColorScheme.fromSeed(
      seedColor: seedColor,
      brightness: Brightness.dark,
    );
    notifyListeners();

    _notifyDesktop();
  }

  void _notifyDesktop() {
    if (!_sendDesktop) return;
    PlayService.instance.desktopLyricService.canSendMessage.then((canSend) {
      if (!canSend) return;

      PlayService.instance.desktopLyricService.sendThemeMessage(currScheme);
    });
  }

  Future<List<int>> paletteFor(ImageProvider image) {
    var seed = _seeds.remove(image);
    if (seed == null) {
      late final Future<List<int>> loading;
      loading = _seedLoader(image).catchError((Object error, StackTrace trace) {
        if (identical(_seeds[image], loading)) _seeds.remove(image);
        Error.throwWithStackTrace(error, trace);
      });
      seed = loading;
    }
    _seeds[image] = seed;
    if (_seeds.length > 64) _seeds.remove(_seeds.keys.first);
    return seed;
  }

  /// Both palettes share one extraction; an old song cannot repaint a newer one.
  Future<void> applyThemeFromImage(ImageProvider image,
      {int? generation}) async {
    final request = generation ?? ++_themeGeneration;
    final timings =
        OperationTimings('cover theme', report: _sendDesktop ? null : (_) {});
    try {
      final color = Color((await paletteFor(image)).first);
      if (request != _themeGeneration || color == _appliedSeed) return;
      _appliedSeed = color;
      lightScheme =
          ColorScheme.fromSeed(seedColor: color, brightness: Brightness.light);
      darkScheme =
          ColorScheme.fromSeed(seedColor: color, brightness: Brightness.dark);
      notifyListeners();
      _notifyDesktop();
    } catch (error, trace) {
      LOGGER.w('[cover theme] $error', stackTrace: trace);
    } finally {
      timings.finish();
    }
  }

  void applyThemeMode(ThemeMode themeMode) {
    this.themeMode = themeMode;
    notifyListeners();
    PlayService.instance.desktopLyricService.canSendMessage.then((canSend) {
      if (!canSend) return;

      PlayService.instance.desktopLyricService.sendThemeMessage(currScheme);
      PlayService.instance.desktopLyricService.sendThemeModeMessage(
        themeMode == ThemeMode.dark,
      );
    });
  }

  Future<void> applyThemeFromAudio(Audio audio) async {
    final generation = ++_themeGeneration;
    if (!AppSettings.instance.dynamicTheme) return;
    try {
      final image = await audio.cover;
      if (image == null || generation != _themeGeneration) return;
      await applyThemeFromImage(image, generation: generation);
    } catch (error, trace) {
      LOGGER.w('[cover theme] $error', stackTrace: trace);
    }
  }

  void changeFontFamily(String? fontFamily) {
    this.fontFamily = fontFamily;
    notifyListeners();
  }

  // ButtonStyle get primaryButtonStyle => ButtonStyle(
  //       backgroundColor: WidgetStatePropertyAll(scheme.primary),
  //       foregroundColor: WidgetStatePropertyAll(scheme.onPrimary),
  //       fixedSize: const WidgetStatePropertyAll(Size.fromHeight(40.0)),
  //       overlayColor:
  //           WidgetStatePropertyAll(scheme.onPrimary.withOpacity(0.08)),
  //     );

  // ButtonStyle get secondaryButtonStyle => ButtonStyle(
  //       backgroundColor: WidgetStatePropertyAll(scheme.secondaryContainer),
  //       foregroundColor: WidgetStatePropertyAll(scheme.onSecondaryContainer),
  //       fixedSize: const WidgetStatePropertyAll(Size.fromHeight(40.0)),
  //       overlayColor: WidgetStatePropertyAll(
  //           scheme.onSecondaryContainer.withOpacity(0.08)),
  //     );

  // ButtonStyle get primaryIconButtonStyle => ButtonStyle(
  //       backgroundColor: WidgetStatePropertyAll(scheme.primary),
  //       foregroundColor: WidgetStatePropertyAll(scheme.onPrimary),
  //       overlayColor: WidgetStatePropertyAll(
  //         scheme.onPrimary.withOpacity(0.08),
  //       ),
  //     );

  // ButtonStyle get secondaryIconButtonStyle => ButtonStyle(
  //       backgroundColor: WidgetStatePropertyAll(scheme.secondaryContainer),
  //       foregroundColor: WidgetStatePropertyAll(scheme.onSecondaryContainer),
  //       overlayColor: WidgetStatePropertyAll(
  //         scheme.onSecondaryContainer.withOpacity(0.08),
  //       ),
  //     );

  // ButtonStyle get menuItemStyle => ButtonStyle(
  //       backgroundColor: WidgetStatePropertyAll(scheme.secondaryContainer),
  //       foregroundColor: WidgetStatePropertyAll(scheme.onSecondaryContainer),
  //       padding: const WidgetStatePropertyAll(
  //         EdgeInsets.symmetric(horizontal: 16.0),
  //       ),
  //       overlayColor: WidgetStatePropertyAll(
  //         scheme.onSecondaryContainer.withOpacity(0.08),
  //       ),
  //     );

  // MenuStyle get menuStyleWithFixedSize => MenuStyle(
  //       backgroundColor: WidgetStatePropertyAll(scheme.secondaryContainer),
  //       surfaceTintColor: WidgetStatePropertyAll(scheme.secondaryContainer),
  //       shape: WidgetStatePropertyAll(RoundedRectangleBorder(
  //         borderRadius: BorderRadius.circular(20.0),
  //       )),
  //       fixedSize: const WidgetStatePropertyAll(Size.fromWidth(149.0)),
  //     );

  // MenuStyle get menuStyle => MenuStyle(
  //       shape: WidgetStatePropertyAll(
  //         RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
  //       ),
  //       backgroundColor: WidgetStatePropertyAll(scheme.surfaceContainer),
  //       surfaceTintColor: WidgetStatePropertyAll(scheme.surfaceContainer),
  //     );

  // InputDecoration inputDecoration(String labelText) => InputDecoration(
  //       enabledBorder: OutlineInputBorder(
  //         borderSide: BorderSide(color: scheme.outline, width: 2),
  //       ),
  //       focusedBorder: OutlineInputBorder(
  //         borderSide: BorderSide(color: scheme.primary, width: 2),
  //       ),
  //       labelText: labelText,
  //       labelStyle: TextStyle(color: scheme.onSurfaceVariant),
  //       floatingLabelStyle: TextStyle(color: scheme.primary),
  //       focusColor: scheme.primary,
  //     );
}

Future<List<int>> _loadThemePalette(ImageProvider provider) async {
  final stream = ResizeImage.resizeIfNeeded(112, 112, provider)
      .resolve(const ImageConfiguration());
  final ready = Completer<ImageInfo>();
  final listener = ImageStreamListener((info, _) => ready.complete(info),
      onError: (Object error, StackTrace? trace) =>
          ready.completeError(error, trace));
  stream.addListener(listener);
  ImageInfo? info;
  try {
    info = await ready.future.timeout(const Duration(seconds: 5));
    final bytes =
        await info.image.toByteData(format: ui.ImageByteFormat.rawRgba);
    if (bytes == null) throw StateError('Cover has no pixels');
    return await compute(themePaletteFromRgba,
        bytes.buffer.asUint8List(bytes.offsetInBytes, bytes.lengthInBytes));
  } finally {
    stream.removeListener(listener);
    info?.dispose();
  }
}

/// Same quantizer and scoring as ColorScheme.fromImageProvider, off the UI isolate.
Future<int> themeSeedFromRgba(Uint8List bytes) async =>
    (await themePaletteFromRgba(bytes)).first;

Future<List<int>> themePaletteFromRgba(Uint8List bytes) async {
  final pixels = Uint32List(bytes.length ~/ 4);
  for (var i = 0; i < pixels.length; i++) {
    final j = i * 4;
    pixels[i] = (bytes[j + 3] << 24) |
        (bytes[j] << 16) |
        (bytes[j + 1] << 8) |
        bytes[j + 2];
  }
  final result = await QuantizerCelebi().quantize(pixels, 128);
  final seed = Score.score(result.colorToCount, desired: 1).first;
  return {seed, ...Score.score(result.colorToCount, desired: 4)}
      .take(4)
      .toList(growable: false);
}

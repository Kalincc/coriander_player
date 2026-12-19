import 'dart:async';
import 'dart:io';

import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/library/artist_alias_store.dart';
import 'package:coriander_player/library/artist_identity_service.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/lyric_search_index.dart';
import 'package:coriander_player/library/local_json_store.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/application_shutdown.dart';
import 'package:coriander_player/entry.dart';
import 'package:coriander_player/hotkeys_helper.dart';
import 'package:coriander_player/src/rust/api/logger.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:coriander_player/utils.dart';
import 'package:coriander_player/release_info.dart';
import 'package:coriander_player/runtime_diagnostic_log.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:window_manager/window_manager.dart';

Future<void> initWindow() async {
  await windowManager.ensureInitialized();
  await ApplicationShutdown.production().listenForWindowClose();
  WindowOptions windowOptions = WindowOptions(
    minimumSize: const Size(507, 507),
    size: AppSettings.instance.windowSize,
    center: true,
    backgroundColor: Colors.transparent,
    skipTaskbar: false,
    titleBarStyle: TitleBarStyle.hidden,
  );
  windowManager.waitUntilReadyToShow(windowOptions, () async {
    await windowManager.show();
    await windowManager.focus();
  });
}

Future<void> loadPrefFont() async {
  final settings = AppSettings.instance;
  if (settings.fontFamily != null) {
    try {
      final fontLoader = FontLoader(settings.fontFamily!);

      fontLoader.addFont(
        File(settings.fontPath!).readAsBytes().then((value) {
          return ByteData.sublistView(value);
        }),
      );
      await fontLoader.load();
      ThemeProvider.instance.changeFontFamily(settings.fontFamily!);
    } catch (err, trace) {
      LOGGER.e(err, stackTrace: trace);
    }
  }
}

// Installed once for the lifetime of the desktop application. Flutter already
// clears its own image cache on memory pressure.
class _ArtworkMemoryObserver with WidgetsBindingObserver {
  @override
  void didHaveMemoryPressure() {
    AudioLibrary.trimArtworkCache();
    ThemeProvider.trimSeedCache();
  }
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized()
      .addObserver(_ArtworkMemoryObserver());
  PaintingBinding.instance.imageCache.maximumSizeBytes = 48 << 20;

  await RustLib.init();

  initRustLogger().listen((msg) {
    LOGGER.i("[rs]: $msg");
  });

  // For hot reload, `unregisterAll()` needs to be called.
  await HotkeysHelper.unregisterAll();
  HotkeysHelper.registerHotKeys();

  await migrateAppData();

  final supportPath = (await getAppDataDir()).path;
  unawaited(RuntimeDiagnosticLog.instance
      .record('[session] pid=$pid; version=$currentReleaseVersion'));
  try {
    await ArtistAliasStore(LocalJsonStore(Directory(supportPath))).load();
  } catch (error, trace) {
    // A damaged optional alias file must not prevent playback or be overwritten.
    LOGGER.e('[artist aliases] $error', stackTrace: trace);
  }
  if (File("$supportPath\\settings.json").existsSync()) {
    await AppSettings.readFromJson();
    await loadPrefFont();
  }
  if (File("$supportPath\\app_preference.json").existsSync()) {
    await AppPreference.read();
  }
  final identities = ArtistIdentityService(
    store: LocalJsonStore(Directory(supportPath)),
    library: () => AudioLibrary.instance,
    artistSeparator: () => RegExp(AppSettings.instance.artistSplitPattern),
    refresh: () async {
      await PlayService.instance.reconcilePlaybackData(
          AudioLibrary.instance.audioCollection,
          removeMissing: false);
      await LyricSearchIndex.instance.syncCurrentLibrary();
    },
  );
  ArtistIdentityService.instance = identities;
  try {
    await identities.load();
  } catch (error, trace) {
    LOGGER.e('[artist identities] $error', stackTrace: trace);
  }
  final welcome = !File("$supportPath\\index.json").existsSync();

  await initWindow();

  // Capture the slowest frame per batch, without a polling timer or per-frame I/O.
  final clock = Stopwatch()..start();
  var nextReport = 0;
  WidgetsBinding.instance.addTimingsCallback((frames) {
    if (frames.isEmpty || clock.elapsedMilliseconds < nextReport) return;
    final worst = frames.reduce((a, b) => a.totalSpan > b.totalSpan ? a : b);
    if (worst.totalSpan.inMilliseconds < 250) return;
    nextReport = clock.elapsedMilliseconds + 5000;
    final pref = AppPreference.instance.nowPlayingPagePref;
    unawaited(RuntimeDiagnosticLog.instance.record(
        '[slow frame] total=${worst.totalSpan.inMilliseconds}ms; '
        'build=${worst.buildDuration.inMilliseconds}ms; raster=${worst.rasterDuration.inMilliseconds}ms; '
        'vsyncDelay=${worst.vsyncOverhead.inMilliseconds}ms; '
        'style=${pref.spectrum.value.style.name}; fpsLimit=${pref.visual.value.fps}; stars=${pref.visual.value.stars}'));
  });
  runApp(Entry(welcome: welcome));
}

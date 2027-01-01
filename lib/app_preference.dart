import 'dart:convert';
import 'dart:io';

import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/library/audio_path_key.dart';
import 'package:coriander_player/page/now_playing_page/component/lyric_view_controls.dart';
import 'package:coriander_player/page/now_playing_page/page.dart';
import 'package:coriander_player/page/uni_page.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/library/fm_sound.dart';
import 'package:coriander_player/lyric/lyric_timing.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/foundation.dart';

class PagePreference {
  int sortMethod;
  SortOrder sortOrder;
  ContentView contentView;

  PagePreference(this.sortMethod, this.sortOrder, this.contentView);

  Map toMap() => {
        "sortMethod": sortMethod,
        "sortOrder": sortOrder.name,
        "contentView": contentView.name,
      };

  factory PagePreference.fromMap(Map map) => PagePreference(
        map["sortMethod"] ?? 0,
        SortOrder.fromString(map["sortOrder"]) ?? SortOrder.ascending,
        ContentView.fromString(map["contentView"]) ?? ContentView.list,
      );
}

enum CoverMotion {
  still('静止'),
  breathe('轻柔呼吸'),
  record('唱片旋转'),
  zoom('镜头推拉'),
  vinyl('黑胶唱片');

  const CoverMotion(this.label);
  final String label;
}

enum PlaybackBackdrop {
  automatic('自动'),
  solid('纯色'),
  blur('柔焦'),
  flow('专辑流光'),
  aurora('极光'),
  night('暗夜'),
  pulse('律动呼吸');

  const PlaybackBackdrop(this.label);
  final String label;
}

enum SpectrumStyle {
  off('关闭'),
  bars('柱状图'),
  mirror('镜像反射'),
  circle('圆形'),
  wave('流动波浪'),
  ripple('环形波浪'),
  frame('封面环绕'),
  sides('双侧声场');

  bool get surroundsCover =>
      this == circle || this == ripple || this == frame || this == sides;

  const SpectrumStyle(this.label);
  final String label;
}

typedef SpectrumOptions = ({SpectrumStyle style, bool particles});

enum SpectrumPalette {
  theme('主题色'),
  duo('主题双色'),
  custom('自定义单色'),
  rainbow('彩虹渐变'),
  mono('黑白极简');

  const SpectrumPalette(this.label);
  final String label;
}

class SpectrumSettings {
  const SpectrumSettings(
      {this.height = 100,
      this.density = 48,
      this.gain = 100,
      this.smoothing = 50,
      this.opacity = 100,
      this.fps = 30,
      this.stars = false,
      this.peaks = true,
      this.symmetric = true,
      this.palette = SpectrumPalette.theme,
      this.color = 0xff5264ba});
  final int height, density, gain, smoothing, opacity, fps, color;
  final bool stars, peaks, symmetric;
  final SpectrumPalette palette;
  Map<String, Object> toMap() => {
        'height': height,
        'density': density,
        'gain': gain,
        'smoothing': smoothing,
        'opacity': opacity,
        'fps': fps,
        'stars': stars,
        'peaks': peaks,
        'symmetric': symmetric,
        'palette': palette.name,
        'color': color
      };
  factory SpectrumSettings.fromMap(Map m) {
    int read(String key, int min, int max, int fallback) {
      final v = m[key];
      return v is int && v >= min && v <= max ? v : fallback;
    }

    final n = read('density', 24, 72, 48);
    return SpectrumSettings(
        height: read('height', 40, 180, 100),
        density: const [24, 36, 48, 60, 72].contains(n) ? n : 48,
        gain: read('gain', 50, 200, 100),
        smoothing: read('smoothing', 0, 100, 50),
        opacity: read('opacity', 10, 150, 100),
        fps: m['fps'] == 15 ? 15 : 30,
        stars: m['stars'] == true,
        peaks: m['peaks'] != false,
        symmetric: m['symmetric'] != false,
        color: read('color', 0xff000000, 0xffffffff, 0xff5264ba),
        palette: SpectrumPalette.values.firstWhere(
            (v) => v.name == m['palette'],
            orElse: () => SpectrumPalette.theme));
  }
}

class NowPlayingPagePreference extends ChangeNotifier {
  NowPlayingViewMode nowPlayingViewMode;
  LyricTextAlign lyricTextAlign;
  double lyricFontSize;
  double translationFontSize;
  int lyricOffsetMs;
  bool showTranslation;
  final ValueNotifier<PlaybackBackdrop> backdrop;
  final ValueNotifier<bool> showNeedle, showClock, autoHide;
  final ValueNotifier<CoverMotion> coverMotion;
  final ValueNotifier<SpectrumOptions> spectrum;
  final ValueNotifier<SpectrumSettings> visual;
  final Map<String, int> _lyricOffsetsByPath;
  String? _activeAudioPath;

  NowPlayingPagePreference(
    this.nowPlayingViewMode,
    this.lyricTextAlign,
    this.lyricFontSize,
    this.translationFontSize, {
    int lyricOffsetMs = 0,
    this.showTranslation = true,
    Map<String, int> lyricOffsetsByPath = const {},
    PlaybackBackdrop backdrop = PlaybackBackdrop.automatic,
    bool showNeedle = true,
    bool showClock = false,
    bool autoHide = true,
    CoverMotion coverMotion = CoverMotion.breathe,
    SpectrumSettings visual = const SpectrumSettings(),
    SpectrumOptions spectrum = (style: SpectrumStyle.off, particles: true),
  })  : backdrop = ValueNotifier(backdrop),
        showNeedle = ValueNotifier(showNeedle),
        showClock = ValueNotifier(showClock),
        autoHide = ValueNotifier(autoHide),
        visual = ValueNotifier(visual),
        spectrum = ValueNotifier(spectrum),
        coverMotion = ValueNotifier(coverMotion),
        lyricOffsetMs = clampLyricOffsetMs(lyricOffsetMs),
        _lyricOffsetsByPath = {
          for (final entry in lyricOffsetsByPath.entries)
            audioPathKey(entry.key): clampLyricOffsetMs(entry.value),
        };

  Map toMap() => {
        "nowPlayingViewMode": nowPlayingViewMode.name,
        "lyricTextAlign": lyricTextAlign.name,
        "lyricFontSize": lyricFontSize,
        "translationFontSize": translationFontSize,
        "lyricOffsetMs": lyricOffsetMs,
        "showTranslation": showTranslation,
        "coverMotion": coverMotion.value.name,
        "backdrop": backdrop.value.name,
        "showNeedle": showNeedle.value,
        "showClock": showClock.value,
        "autoHide": autoHide.value,
        "spectrumSettings": visual.value.toMap(),
        "spectrumStyle": spectrum.value.style.name,
        "spectrumParticles": spectrum.value.particles,
        "lyricOffsetsByPath": Map<String, int>.from(_lyricOffsetsByPath),
      };

  factory NowPlayingPagePreference.fromMap(Map map) {
    final rawOffset = map["lyricOffsetMs"];
    final rawShowTranslation = map["showTranslation"];
    final rawParticles = map['spectrumParticles'];
    return NowPlayingPagePreference(
      NowPlayingViewMode.fromString(map["nowPlayingViewMode"]) ??
          NowPlayingViewMode.withLyric,
      LyricTextAlign.fromString(map["lyricTextAlign"]) ?? LyricTextAlign.left,
      map["lyricFontSize"] ?? 22.0,
      map["translationFontSize"] ?? 18.0,
      lyricOffsetMs:
          rawOffset is num ? clampLyricOffsetMs(rawOffset.toInt()) : 0,
      showTranslation: rawShowTranslation is bool ? rawShowTranslation : true,
      backdrop: PlaybackBackdrop.values.firstWhere(
          (v) => v.name == map['backdrop'],
          orElse: () => PlaybackBackdrop.automatic),
      showNeedle: map['showNeedle'] != false,
      showClock: map['showClock'] == true,
      autoHide: map['autoHide'] != false,
      coverMotion: CoverMotion.values.firstWhere(
        (mode) => mode.name == map['coverMotion'],
        orElse: () => CoverMotion.breathe,
      ),
      visual: SpectrumSettings.fromMap(
          map["spectrumSettings"] is Map ? map["spectrumSettings"] : const {}),
      spectrum: (
        style: SpectrumStyle.values.firstWhere(
          (style) => style.name == map['spectrumStyle'],
          orElse: () => SpectrumStyle.off,
        ),
        particles: rawParticles is bool ? rawParticles : true,
      ),
      lyricOffsetsByPath: {
        if (map['lyricOffsetsByPath'] is Map)
          for (final entry in (map['lyricOffsetsByPath'] as Map).entries)
            if (entry.key is String &&
                entry.value is num &&
                (entry.value as num).isFinite)
              entry.key as String: (entry.value as num).toInt(),
      },
    );
  }

  void setLyricOffsetMs(int value) {
    final clampedValue = clampLyricOffsetMs(value);
    if (lyricOffsetMs == clampedValue) return;
    lyricOffsetMs = clampedValue;
    final path = _activeAudioPath;
    if (path != null) {
      if (clampedValue == 0) {
        _lyricOffsetsByPath.remove(path);
      } else {
        _lyricOffsetsByPath[path] = clampedValue;
      }
    }
    notifyListeners();
  }

  void bindAudioPath(String? path) {
    final key = path == null ? null : audioPathKey(path);
    if (_activeAudioPath == key) return;
    _activeAudioPath = key;
    lyricOffsetMs = _lyricOffsetsByPath[key] ?? 0;
    notifyListeners();
  }

  void setShowTranslation(bool value) {
    if (showTranslation == value) return;
    showTranslation = value;
    notifyListeners();
  }

  @override
  void dispose() {
    coverMotion.dispose();
    backdrop.dispose();
    showClock.dispose();
    showNeedle.dispose();
    autoHide.dispose();
    spectrum.dispose();
    visual.dispose();
    super.dispose();
  }
}

class PlaybackPreference {
  PlayMode playMode;
  double volumeDsp;

  int fmExploration;
  FmSoundMode fmSound = FmSoundMode.off;

  PlaybackPreference(this.playMode, this.volumeDsp, {this.fmExploration = 50});

  Map toMap() => {
        "playMode": playMode.name,
        "volumeDsp": volumeDsp,
        "fmExploration": fmExploration,
        "fmSound": fmSound.name,
      };

  factory PlaybackPreference.fromMap(Map map) => PlaybackPreference(
        PlayMode.fromString(map["playMode"]) ?? PlayMode.forward,
        map["volumeDsp"] ?? 1.0,
        fmExploration: switch (map['fmExploration']) {
          int value => value.clamp(0, 100),
          _ => 50,
        },
      )..fmSound = FmSoundMode.values
              .where((mode) => mode.name == map['fmSound'])
              .firstOrNull ??
          FmSoundMode.off;
}

class AppPreference {
  var audiosPagePref = PagePreference(0, SortOrder.ascending, ContentView.list);

  var artistsPagePref =
      PagePreference(0, SortOrder.ascending, ContentView.table);

  var artistDetailPagePref =
      PagePreference(0, SortOrder.ascending, ContentView.list);

  var albumsPagePref =
      PagePreference(0, SortOrder.ascending, ContentView.table);
  bool albumCoverWall = false;
  bool fmListView = false;

  var albumDetailPagePref =
      PagePreference(2, SortOrder.ascending, ContentView.list);

  var foldersPagePref =
      PagePreference(0, SortOrder.ascending, ContentView.list);

  var folderDetailPagePref =
      PagePreference(0, SortOrder.ascending, ContentView.list);

  var playlistsPagePref =
      PagePreference(0, SortOrder.ascending, ContentView.list);

  var playlistDetailPagePref =
      PagePreference(0, SortOrder.ascending, ContentView.list);

  final recentSearches = ValueNotifier<List<String>>(const []);
  final navigationPinned = ValueNotifier(false);

  void rememberSearch(String query) {
    final term = query.trim();
    if (term.isEmpty) return;
    recentSearches.value = List.unmodifiable([
      term,
      ...recentSearches.value
          .where((item) => item.toLowerCase() != term.toLowerCase())
          .take(7),
    ]);
  }

  var playbackPref = PlaybackPreference(PlayMode.forward, 1.0);

  var nowPlayingPagePref = NowPlayingPagePreference(
      NowPlayingViewMode.withLyric, LyricTextAlign.left, 22.0, 18.0);

  Future<void> _saveTail = Future.value();

  Future<void> save({bool rethrowOnError = false}) {
    final write = _saveTail.then((_) => _save(rethrowOnError: rethrowOnError));
    _saveTail = write.catchError((_) {});
    return write;
  }

  Future<void> _save({required bool rethrowOnError}) async {
    try {
      final supportPath = (await getAppDataDir()).path;
      final appPreferencePath = "$supportPath\\app_preference.json";

      Map prefMap = {
        "audiosPagePref": audiosPagePref.toMap(),
        "artistsPagePref": artistsPagePref.toMap(),
        "artistDetailPagePref": artistDetailPagePref.toMap(),
        "albumsPagePref": albumsPagePref.toMap(),
        "albumCoverWall": albumCoverWall,
        "fmListView": fmListView,
        "albumDetailPagePref": albumDetailPagePref.toMap(),
        "foldersPagePref": foldersPagePref.toMap(),
        "folderDetailPagePref": folderDetailPagePref.toMap(),
        "playlistsPagePref": playlistsPagePref.toMap(),
        "playlistDetailPagePref": playlistDetailPagePref.toMap(),
        "recentSearches": recentSearches.value,
        "navigationPinned": navigationPinned.value,
        "playbackPref": playbackPref.toMap(),
        "nowPlayingPagePref": nowPlayingPagePref.toMap(),
      };

      final prefJson = json.encode(prefMap);
      final output = await File(appPreferencePath).create(recursive: true);
      await output.writeAsString(prefJson);
    } catch (err, trace) {
      LOGGER.e(err, stackTrace: trace);
      if (rethrowOnError) rethrow;
    }
  }

  static Future<void> read() async {
    try {
      final supportPath = (await getAppDataDir()).path;
      final appPreferencePath = "$supportPath\\app_preference.json";

      final prefJson = await File(appPreferencePath).readAsString();
      final Map prefMap = json.decode(prefJson);

      instance.audiosPagePref =
          PagePreference.fromMap(prefMap["audiosPagePref"]);
      instance.artistsPagePref =
          PagePreference.fromMap(prefMap["artistsPagePref"]);
      instance.artistDetailPagePref = PagePreference.fromMap(
        prefMap["artistDetailPagePref"],
      );
      instance.albumsPagePref =
          PagePreference.fromMap(prefMap["albumsPagePref"]);
      instance.albumCoverWall = prefMap["albumCoverWall"] == true;
      instance.fmListView = prefMap["fmListView"] == true;
      instance.albumDetailPagePref = PagePreference.fromMap(
        prefMap["albumDetailPagePref"],
      );
      instance.foldersPagePref =
          PagePreference.fromMap(prefMap["foldersPagePref"]);
      instance.folderDetailPagePref = PagePreference.fromMap(
        prefMap["folderDetailPagePref"],
      );
      instance.playlistsPagePref = PagePreference.fromMap(
        prefMap["playlistsPagePref"],
      );
      instance.playlistDetailPagePref = PagePreference.fromMap(
        prefMap["playlistDetailPagePref"],
      );
      instance.navigationPinned.value = prefMap['navigationPinned'] == true;
      final recent = prefMap['recentSearches'];
      instance.recentSearches.value = recent is List
          ? List.unmodifiable(recent
              .whereType<String>()
              .map((item) => item.trim())
              .where((item) => item.isNotEmpty)
              .take(8))
          : const [];
      instance.playbackPref =
          PlaybackPreference.fromMap(prefMap["playbackPref"]);
      instance.nowPlayingPagePref =
          NowPlayingPagePreference.fromMap(prefMap["nowPlayingPagePref"]);
    } catch (err, trace) {
      LOGGER.e(err, stackTrace: trace);
    }
  }

  static final AppPreference instance = AppPreference();
}

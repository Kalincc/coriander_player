import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/application_shutdown.dart';
import 'package:coriander_player/library/annual_report.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/local_json_store.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/play_service/desktop_lyric_service.dart';
import 'package:coriander_player/play_service/lyric_service.dart';
import 'package:coriander_player/play_service/playback_history_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/src/rust/api/smtc_flutter.dart';
import 'package:coriander_player/theme_provider.dart';

class PlaybackDataInitializer {
  PlaybackDataInitializer({
    required this.loadHistory,
  });

  final Future<void> Function() loadHistory;

  Future<void> initialize(Iterable<Audio> library) async {
    await loadHistory();
  }
}

class PlaybackDataReconciler {
  PlaybackDataReconciler({
    required this.reconcileHistory,
  });

  final Future<void> Function(Iterable<Audio> library) reconcileHistory;

  Future<void> reconcile(Iterable<Audio> library) async {
    final snapshot = List<Audio>.from(library);
    await reconcileHistory(snapshot);
  }
}

class PlayService {
  PlaybackService? _playbackService;
  LyricService? _lyricService;
  DesktopLyricService? _desktopLyricService;
  bool _closed = false;
  PlaybackService get playbackService {
    if (_closed && _playbackService == null) {
      throw StateError('Player is closed');
    }
    return _playbackService ??= PlaybackService(this);
  }

  LyricService get lyricService {
    if (_closed && _lyricService == null) {
      throw StateError('Player is closed');
    }
    return _lyricService ??= LyricService(this);
  }

  DesktopLyricService get desktopLyricService {
    if (_closed && _desktopLyricService == null) {
      throw StateError('Player is closed');
    }
    return _desktopLyricService ??= DesktopLyricService(this);
  }

  late final Future<PlaybackHistoryService> _playbackHistoryService =
      _createPlaybackHistoryService();

  PlaybackHistoryService? _loadedPlaybackHistoryService;
  PlaybackHistoryService? get playbackHistoryService =>
      _loadedPlaybackHistoryService;

  PlayService._();

  PlayService.forTesting({BassPlayer? player, SmtcFlutter? media}) {
    assert((player == null) == (media == null));
    if (player != null) {
      _playbackService = PlaybackService(this, player: player, media: media);
    }
  }

  static PlayService? _instance;
  static PlayService get instance {
    _instance ??= PlayService._();
    return _instance!;
  }

  Future<void> loadPlaybackHistory() async {
    if (_closed) return;
    final historyService = await _playbackHistoryService;
    if (_closed) return;
    await historyService.load();
    await historyService.reconcileLibrary(
      AudioLibrary.instance.audioCollection,
      removeMissing: false,
    );
    if (_closed) return;
    _loadedPlaybackHistoryService = historyService;
    playbackService.attachHistory(historyService);
  }

  Future<void> initializePlaybackData(Iterable<Audio> library) async {
    await PlaybackDataInitializer(
      loadHistory: loadPlaybackHistory,
    ).initialize(library);
    if (!_closed) {
      ApplicationShutdown.production().markUserStateLoaded();
    }
  }

  Future<void> reconcilePlaybackData(Iterable<Audio> library,
      {bool removeMissing = true}) async {
    if (_closed) return;
    final snapshot = List<Audio>.from(library);
    if (_loadedPlaybackHistoryService == null) {
      await initializePlaybackData(snapshot);
    }
    final history = _loadedPlaybackHistoryService;
    if (history != null) {
      await PlaybackDataReconciler(
        reconcileHistory: (library) =>
            history.reconcileLibrary(library, removeMissing: removeMissing),
      ).reconcile(snapshot);
    }
    await reconcilePlaylistAudios(snapshot, removeMissing: removeMissing);
    if (_closed) return;
    playbackService.reconcileLibrary(AudioLibrary.instance);
  }

  Future<PlaybackHistoryService> _createPlaybackHistoryService() async {
    final directory = await getAppDataDir();
    final store = LocalJsonStore(directory);
    return PlaybackHistoryService(
        store: store,
        archive:
            AnnualArchive(store, () => AudioLibrary.instance.audioCollection));
  }

  Future<void> close() async {
    _closed = true;
    ThemeProvider.cancelPending();
    if (!_lyricDisposed) {
      _lyricService?.dispose();
      _lyricDisposed = true;
    }
    await _desktopLyricService?.close();
    await _playbackService?.close();
  }

  bool _lyricDisposed = false;
}

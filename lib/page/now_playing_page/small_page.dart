part of 'page.dart';

class _NowPlayingPage_Small extends StatefulWidget {
  const _NowPlayingPage_Small({required this.cover});
  final SpectrumCoverGeometry cover;

  @override
  State<_NowPlayingPage_Small> createState() => _NowPlayingPage_SmallState();
}

class _NowPlayingPage_SmallState extends State<_NowPlayingPage_Small> {
  static const viewOnlyMain = [
    NowPlayingViewMode.withPlaylist,
    NowPlayingViewMode.onlyMain,
    NowPlayingViewMode.withLyric,
  ];
  static const viewWithLyric = [
    NowPlayingViewMode.onlyMain,
    NowPlayingViewMode.withLyric,
    NowPlayingViewMode.withPlaylist,
  ];
  static const viewWithPlaylist = [
    NowPlayingViewMode.withLyric,
    NowPlayingViewMode.withPlaylist,
    NowPlayingViewMode.onlyMain,
  ];
  late var views =
      switch (AppPreference.instance.nowPlayingPagePref.nowPlayingViewMode) {
    NowPlayingViewMode.onlyMain => viewOnlyMain,
    NowPlayingViewMode.withLyric => viewWithLyric,
    NowPlayingViewMode.withPlaylist => viewWithPlaylist,
  };

  IconData viewSwitchIcon(NowPlayingViewMode viewMode) {
    return switch (viewMode) {
      NowPlayingViewMode.onlyMain => Symbols.music_note,
      NowPlayingViewMode.withLyric => Symbols.lyrics,
      NowPlayingViewMode.withPlaylist => Symbols.queue_music,
    };
  }

  void changeView(NowPlayingViewMode viewMode) {
    late final List<NowPlayingViewMode> desView;
    switch (viewMode) {
      case NowPlayingViewMode.onlyMain:
        desView = viewOnlyMain;
        break;
      case NowPlayingViewMode.withLyric:
        desView = viewWithLyric;
        break;
      case NowPlayingViewMode.withPlaylist:
        desView = viewWithPlaylist;
        break;
    }
    setState(() {
      views = desView;
    });
    NOW_PLAYING_VIEW_MODE.value = viewMode;
    AppPreference.instance.nowPlayingPagePref.nowPlayingViewMode = viewMode;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        children: [
          Expanded(
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                _NowPlayingSmallViewSwitch(
                  onTap: () => changeView(views[0]),
                  icon: viewSwitchIcon(views[0]),
                ),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 150),
                    child: switch (views[1]) {
                      NowPlayingViewMode.onlyMain =>
                        _NowPlayingInfo(cover: widget.cover),
                      NowPlayingViewMode.withLyric => const VerticalLyricView(),
                      NowPlayingViewMode.withPlaylist =>
                        const CurrentPlaylistView(),
                    },
                  ),
                ),
                _NowPlayingSmallViewSwitch(
                  onTap: () => changeView(views[2]),
                  icon: viewSwitchIcon(views[2]),
                ),
              ],
            ),
          ),
          const SizedBox(height: 8),
          Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: StageControls(
                compact: true,
                timeline: const _NowPlayingSlider(),
                transport: const PlaybackTransport(),
                leading: const [
                  PlaybackShuffleButton(),
                  PlaybackModeButton(),
                  _NowPlayingVolDspSlider(),
                  _ExclusiveModeSwitch()
                ],
                trailing: [
                  const DesktopLyricSwitch(),
                  ListenableBuilder(
                      listenable: PlayService.instance.playbackService,
                      builder: (context, _) => NowPlayingFavoriteButton(
                          audio:
                              PlayService.instance.playbackService.nowPlaying)),
                  const _NowPlayingMoreAction(),
                ],
              )),
        ],
      ),
    );
  }
}

class _NowPlayingSmallViewSwitch extends StatelessWidget {
  const _NowPlayingSmallViewSwitch({required this.onTap, required this.icon});
  final VoidCallback onTap;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PlayerChrome(
        child: SizedBox(
            width: 48,
            child: IconButton(
                tooltip: icon == Symbols.lyrics
                    ? '歌词'
                    : icon == Symbols.queue_music
                        ? '播放列表'
                        : '歌曲封面',
                icon: Icon(icon, size: 21),
                onPressed: onTap,
                color: scheme.onSecondaryContainer.withAlpha(178))));
  }
}

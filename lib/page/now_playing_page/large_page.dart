part of 'page.dart';

class _NowPlayingPage_Large extends StatelessWidget {
  const _NowPlayingPage_Large({required this.cover});
  final SpectrumCoverGeometry cover;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 10, 32, 22),
      child: Column(
        children: [
          Expanded(
            child: Row(
              children: [
                Expanded(child: _NowPlayingInfo(cover: cover)),
                Expanded(
                  child: ValueListenableBuilder(
                    valueListenable: NOW_PLAYING_VIEW_MODE,
                    builder: (context, value, _) => AnimatedSwitcher(
                      duration: const Duration(milliseconds: 150),
                      child: switch (ImmersiveStage.hidden(context)
                          ? NowPlayingViewMode.withLyric
                          : value) {
                        NowPlayingViewMode.onlyMain =>
                          const VerticalLyricView(),
                        NowPlayingViewMode.withLyric =>
                          const VerticalLyricView(),
                        NowPlayingViewMode.withPlaylist =>
                          const CurrentPlaylistView(),
                      },
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          StageControls(
            compact: false,
            timeline: const _NowPlayingSlider(),
            transport: const PlaybackTransport(),
            leading: const [
              PlaybackShuffleButton(),
              PlaybackModeButton(),
              _NowPlayingVolDspSlider(),
              _ExclusiveModeSwitch()
            ],
            trailing: [
              const _NowPlayingLargeViewSwitch(),
              ListenableBuilder(
                  listenable: PlayService.instance.playbackService,
                  builder: (context, _) => NowPlayingFavoriteButton(
                      audio: PlayService.instance.playbackService.nowPlaying)),
              const DesktopLyricSwitch(),
              const _NowPlayingMoreAction(),
            ],
          ),
        ],
      ),
    );
  }
}

/// 切换视图：lyric / playlist
class _NowPlayingLargeViewSwitch extends StatelessWidget {
  const _NowPlayingLargeViewSwitch();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return ValueListenableBuilder(
      valueListenable: NOW_PLAYING_VIEW_MODE,
      builder: (context, value, _) => IconButton(
        tooltip: switch (value) {
          NowPlayingViewMode.withPlaylist => "歌词",
          _ => "播放列表",
        },
        onPressed: () {
          if (value == NowPlayingViewMode.onlyMain ||
              value == NowPlayingViewMode.withLyric) {
            NOW_PLAYING_VIEW_MODE.value = NowPlayingViewMode.withPlaylist;
            AppPreference.instance.nowPlayingPagePref.nowPlayingViewMode =
                NowPlayingViewMode.withPlaylist;
          } else {
            NOW_PLAYING_VIEW_MODE.value = NowPlayingViewMode.withLyric;
            AppPreference.instance.nowPlayingPagePref.nowPlayingViewMode =
                NowPlayingViewMode.withLyric;
          }
        },
        icon: Icon(
          switch (value) {
            NowPlayingViewMode.withPlaylist => Symbols.lyrics,
            _ => Symbols.queue_music,
          },
        ),
        color: scheme.onSecondaryContainer,
      ),
    );
  }
}

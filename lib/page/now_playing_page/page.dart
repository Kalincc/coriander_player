// ignore_for_file: camel_case_types

import 'dart:async';
import 'dart:ui';

import 'package:coriander_player/app_preference.dart';
import 'component/cover_motion.dart';
import 'component/album_light.dart';
import 'component/immersive_stage.dart';
import 'package:coriander_player/hotkeys_helper.dart';
import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyEvent, KeyDownEvent, LogicalKeyboardKey;
import 'package:coriander_player/component/title_bar.dart';
import 'package:coriander_player/component/now_playing_favorite_button.dart';
import 'package:coriander_player/utils.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/component/responsive_builder.dart';
import 'package:coriander_player/page/now_playing_page/component/current_playlist_view.dart';
import 'package:coriander_player/page/now_playing_page/component/filled_icon_button_style.dart';
import 'package:coriander_player/page/now_playing_page/component/now_playing_spectrum.dart';
import 'package:coriander_player/page/now_playing_page/component/vertical_lyric_view.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:provider/provider.dart';
import 'package:window_manager/window_manager.dart';

part 'small_page.dart';
part 'large_page.dart';

enum NowPlayingViewMode {
  onlyMain,
  withLyric,
  withPlaylist;

  static NowPlayingViewMode? fromString(String nowPlayingViewMode) {
    for (var value in NowPlayingViewMode.values) {
      if (value.name == nowPlayingViewMode) return value;
    }
    return null;
  }
}

final NOW_PLAYING_VIEW_MODE = ValueNotifier(
  AppPreference.instance.nowPlayingPagePref.nowPlayingViewMode,
);

class NowPlayingPage extends StatefulWidget {
  const NowPlayingPage({super.key});

  @override
  State<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends State<NowPlayingPage> {
  final playbackService = PlayService.instance.playbackService;
  final _spectrumCover = SpectrumCoverGeometry();
  final _stage = GlobalKey<ImmersiveStageState>();
  final _full = ValueNotifier(false);
  final pref = AppPreference.instance.nowPlayingPagePref;
  @override
  void initState() {
    super.initState();
    HotkeysHelper.exitPlaybackFullscreen = _escape;
    HardwareKeyboard.instance.addHandler(_keyboard);
  }

  Future<void> _fullscreen(bool value) async {
    await windowManager.setFullScreen(value);
    final actual = await windowManager.isFullScreen();
    if (mounted) _full.value = actual;
  }

  bool _escape() {
    if (!_full.value || ModalRoute.of(context)?.isCurrent != true) return false;
    if (_stage.currentState?.hasMenu == true) return true;
    unawaited(_fullscreen(false));
    return true;
  }

  bool _keyboard(KeyEvent event) {
    if (event is KeyDownEvent &&
        event.logicalKey == LogicalKeyboardKey.f11 &&
        ModalRoute.of(context)?.isCurrent == true) {
      unawaited(_fullscreen(!_full.value));
      return true;
    }
    return false;
  }

  void _save() => unawaited(AppPreference.instance.save());
  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_keyboard);
    if (HotkeysHelper.exitPlaybackFullscreen == _escape) {
      HotkeysHelper.exitPlaybackFullscreen = null;
    }
    _full.dispose();
    _spectrumCover.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
        listenable: Listenable.merge(
            [_full, pref.backdrop, pref.autoHide, pref.showClock]),
        builder: (context, _) {
          final mode = pref.backdrop.value;
          final theme = Theme.of(context);
          final night = mode == PlaybackBackdrop.night;
          final local = night
              ? theme.copyWith(
                  colorScheme: ColorScheme.fromSeed(
                      seedColor: theme.colorScheme.primary,
                      brightness: Brightness.dark))
              : theme;
          return Theme(
              data: local,
              child: ImmersiveStage(
                  key: _stage,
                  enabled: _full.value && pref.autoHide.value,
                  clock: pref.showClock.value,
                  child: Stack(fit: StackFit.expand, children: [
                    ColoredBox(color: local.colorScheme.secondaryContainer),
                    if (mode == PlaybackBackdrop.blur)
                      _CoverBackground(playbackService),
                    if (mode == PlaybackBackdrop.flow ||
                        mode == PlaybackBackdrop.aurora ||
                        night ||
                        mode == PlaybackBackdrop.pulse)
                      ListenableBuilder(
                          listenable: playbackService,
                          builder: (_, __) => AlbumLight(
                              mode: mode,
                              art: playbackService.nowPlaying?.cover,
                              states: playbackService.playerStateStream,
                              initialState: playbackService.playerState)),
                    _player(mode),
                  ])));
        });
  }

  Widget _player(PlaybackBackdrop mode) {
    final spectrum = AppPreference.instance.nowPlayingPagePref.spectrum;
    final visual = AppPreference.instance.nowPlayingPagePref.visual;

    return Scaffold(
      appBar: PreferredSize(
          preferredSize: const Size.fromHeight(56.0),
          child: PlayerChrome(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 8.0),
              child: Row(
                children: [
                  const NavBackBtn(),
                  const Expanded(
                      child: DragToMoveArea(child: SizedBox.expand())),
                  SceneMenu(pref: pref, save: _save),
                  CoverMotionMenu(
                    needle: pref.showNeedle,
                    onNeedle: (v) {
                      pref.showNeedle.value = v;
                      _save();
                    },
                    mode: AppPreference.instance.nowPlayingPagePref.coverMotion,
                    onChanged: (mode) {
                      AppPreference
                          .instance.nowPlayingPagePref.coverMotion.value = mode;
                      unawaited(AppPreference.instance.save());
                    },
                  ),
                  SpectrumMenu(
                    visual: visual,
                    onVisual: (v) {
                      visual.value = v;
                      unawaited(AppPreference.instance.save());
                    },
                    options: spectrum,
                    exclusive: playbackService.wasapiExclusive,
                    onChanged: (value) {
                      if (spectrum.value == value) return;
                      spectrum.value = value;
                      unawaited(AppPreference.instance.save());
                    },
                  ),
                  WindowControlls(onFullscreenChanged: (v) => _full.value = v),
                ],
              ),
            ),
          )),
      backgroundColor: Colors.transparent,
      body: LayoutBuilder(builder: (context, _) {
        _spectrumCover.scheduleMeasure();
        return Stack(
          key: _spectrumCover.canvasKey,
          fit: StackFit.expand,
          alignment: AlignmentDirectional.center,
          children: [
            NowPlayingSpectrum(
              visual: visual,
              cover: _spectrumCover,
              options: spectrum,
              exclusive: playbackService.wasapiExclusive,
              positions: playbackService.positionStream,
              playerStates: playbackService.playerStateStream,
              readSpectrum: playbackService.readSharedSpectrum,
              pulse: mode == PlaybackBackdrop.pulse &&
                  !MediaQuery.disableAnimationsOf(context),
              fallback: mode == PlaybackBackdrop.automatic
                  ? _CoverBackground(playbackService)
                  : const SizedBox.shrink(),
            ),
            ChangeNotifierProvider.value(
              value: playbackService,
              builder: (context, _) {
                return ResponsiveBuilder2(builder: (context, screenType) {
                  switch (screenType) {
                    case ScreenType.small:
                      return _NowPlayingPage_Small(cover: _spectrumCover);
                    case ScreenType.medium:
                    case ScreenType.large:
                      return _NowPlayingPage_Large(cover: _spectrumCover);
                  }
                });
              },
            ),
          ],
        );
      }),
    );
  }
}

/// Mounted only while the spectrum is off or exclusive playback is active.
/// Keep the expensive blur independent of the slider, lyrics and cover motion.
class _CoverBackground extends StatelessWidget {
  const _CoverBackground(this.playback);
  final PlaybackService playback;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ListenableBuilder(
      listenable: playback,
      builder: (context, _) => FutureBuilder<ImageProvider?>(
        future: playback.nowPlaying?.cover,
        builder: (context, snapshot) {
          final image = snapshot.data;
          if (image == null || playback.nowPlaying == null) {
            return const SizedBox.shrink();
          }
          return RepaintBoundary(
            child: ClipRect(
              child: ImageFiltered(
                imageFilter: ImageFilter.blur(
                    sigmaX: 250, sigmaY: 250, tileMode: TileMode.clamp),
                child: Stack(fit: StackFit.expand, children: [
                  Image(
                      image: image,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const SizedBox.shrink()),
                  ColoredBox(color: dark ? Colors.black45 : Colors.white54),
                ]),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _ExclusiveModeSwitch extends StatelessWidget {
  const _ExclusiveModeSwitch();

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: PlayService.instance.playbackService.wasapiExclusive,
      builder: (context, exclusive, _) => IconButton(
        tooltip: "独占模式；现在：${exclusive ? "启用" : "禁用"}",
        onPressed: () {
          PlayService.instance.playbackService.useExclusiveMode(!exclusive);
        },
        icon: Center(
          child: Text(
            exclusive ? "Excl" : "Shrd",
            style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold),
          ),
        ),
      ),
    );
  }
}

class _NowPlayingMoreAction extends StatelessWidget {
  const _NowPlayingMoreAction();

  @override
  Widget build(BuildContext context) {
    final playbackService = context.watch<PlaybackService>();
    final nowPlaying = playbackService.nowPlaying;
    final scheme = Theme.of(context).colorScheme;

    if (nowPlaying == null) {
      return IconButton(
        tooltip: "更多",
        onPressed: null,
        icon: const Icon(Symbols.more_vert),
        color: scheme.onSecondaryContainer,
      );
    }

    final library = AudioLibrary.watch(context);
    final artists = library.artistsForAudio(nowPlaying);
    final album = library.albumForAudio(nowPlaying);

    return MenuAnchor(
      onOpen: ImmersiveStage.menuEvent(context, true),
      onClose: ImmersiveStage.menuEvent(context, false),
      menuChildren: [
        SubmenuButton(
          menuChildren: List.generate(
            artists.length,
            (i) {
              final artist = artists[i];
              return MenuItemButton(
                onPressed: () => context.pushReplacement(
                  app_paths.ARTIST_DETAIL_PAGE,
                  extra: artist,
                ),
                leadingIcon: const Icon(Symbols.people),
                child: Text(artist.name),
              );
            },
          ),
          child: const Text("艺术家"),
        ),
        MenuItemButton(
          onPressed: album == null
              ? null
              : () {
                  context.pushReplacement(app_paths.ALBUM_DETAIL_PAGE,
                      extra: album);
                },
          leadingIcon: const Icon(Symbols.album),
          child: Text(nowPlaying.album),
        ),
        MenuItemButton(
          onPressed: () {
            context.pushReplacement(app_paths.AUDIO_DETAIL_PAGE,
                extra: nowPlaying);
          },
          leadingIcon: const Icon(Symbols.info),
          child: const Text("详细信息"),
        ),
      ],
      builder: (context, controller, _) => IconButton(
        tooltip: "更多",
        onPressed: () {
          if (controller.isOpen) {
            controller.close();
          } else {
            controller.open();
          }
        },
        icon: const Icon(Symbols.more_vert),
        color: scheme.onSecondaryContainer,
      ),
    );
  }
}

class _DesktopLyricSwitch extends StatelessWidget {
  const _DesktopLyricSwitch();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: PlayService.instance.desktopLyricService,
      builder: (context, _) {
        final desktopLyricService = PlayService.instance.desktopLyricService;
        return FutureBuilder(
          future: desktopLyricService.desktopLyric,
          builder: (context, snapshot) => IconButton(
            tooltip: "桌面歌词；现在：${snapshot.data == null ? "禁用" : "启用"}",
            onPressed: snapshot.data == null
                ? desktopLyricService.startDesktopLyric
                : desktopLyricService.isLocked
                    ? desktopLyricService.sendUnlockMessage
                    : desktopLyricService.killDesktopLyric,
            icon: snapshot.connectionState == ConnectionState.done
                ? Icon(
                    desktopLyricService.isLocked ? Symbols.lock : Symbols.toast,
                    fill: snapshot.data == null ? 0 : 1,
                  )
                : const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(),
                  ),
            color: scheme.onSecondaryContainer,
          ),
        );
      },
    );
  }
}

class _NowPlayingVolDspSlider extends StatefulWidget {
  const _NowPlayingVolDspSlider();

  @override
  State<_NowPlayingVolDspSlider> createState() =>
      _NowPlayingVolDspSliderState();
}

class _NowPlayingVolDspSliderState extends State<_NowPlayingVolDspSlider> {
  final playbackService = PlayService.instance.playbackService;
  final dragVolDsp = ValueNotifier(
    AppPreference.instance.playbackPref.volumeDsp,
  );
  bool isDragging = false;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return MenuAnchor(
      onOpen: ImmersiveStage.menuEvent(context, true),
      onClose: ImmersiveStage.menuEvent(context, false),
      style: MenuStyle(
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
        ),
      ),
      menuChildren: [
        SliderTheme(
          data: const SliderThemeData(
            showValueIndicator: ShowValueIndicator.always,
          ),
          child: ValueListenableBuilder(
            valueListenable: dragVolDsp,
            builder: (context, dragVolDspValue, _) => Slider(
              thumbColor: scheme.primary,
              activeColor: scheme.primary,
              inactiveColor: scheme.outline,
              min: 0.0,
              max: 1.0,
              value: isDragging ? dragVolDspValue : playbackService.volumeDsp,
              label: "${(dragVolDspValue * 100).toInt()}",
              onChangeStart: (value) {
                isDragging = true;
                dragVolDsp.value = value;
                playbackService.setVolumeDsp(value);
              },
              onChanged: (value) {
                dragVolDsp.value = value;
                playbackService.setVolumeDsp(value);
              },
              onChangeEnd: (value) {
                isDragging = false;
                dragVolDsp.value = value;
                playbackService.setVolumeDsp(value);
              },
            ),
          ),
        ),
      ],
      builder: (context, controller, _) => IconButton(
        tooltip: "音量",
        onPressed: () {
          if (controller.isOpen) {
            controller.close();
          } else {
            controller.open();
          }
        },
        icon: const Icon(Symbols.volume_up),
        color: scheme.onSecondaryContainer,
      ),
    );
  }
}

class _NowPlayingPlayModeSwitch extends StatelessWidget {
  const _NowPlayingPlayModeSwitch();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return ValueListenableBuilder(
      valueListenable: playbackService.playMode,
      builder: (context, playMode, _) {
        late IconData result;
        if (playMode == PlayMode.forward) {
          result = Symbols.repeat;
        } else if (playMode == PlayMode.loop) {
          result = Symbols.repeat_on;
        } else {
          result = Symbols.repeat_one_on;
        }

        return IconButton(
          tooltip: "播放模式；现在：${switch (playMode) {
            PlayMode.forward => "顺序播放",
            PlayMode.loop => "列表循环",
            PlayMode.singleLoop => "单曲循环",
          }}",
          onPressed: () {
            if (playMode == PlayMode.forward) {
              playbackService.setPlayMode(PlayMode.loop);
            } else if (playMode == PlayMode.loop) {
              playbackService.setPlayMode(PlayMode.singleLoop);
            } else {
              playbackService.setPlayMode(PlayMode.forward);
            }
          },
          icon: Icon(result),
          color: scheme.onSecondaryContainer,
        );
      },
    );
  }
}

class _NowPlayingShuffleSwitch extends StatelessWidget {
  const _NowPlayingShuffleSwitch();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return ValueListenableBuilder(
      valueListenable: playbackService.shuffle,
      builder: (context, shuffle, _) => IconButton(
        tooltip: "随机；现在：${shuffle ? "启用" : "禁用"}",
        onPressed: () {
          playbackService.useShuffle(!shuffle);
        },
        icon: Icon(shuffle ? Symbols.shuffle_on : Symbols.shuffle),
        color: scheme.onSecondaryContainer,
      ),
    );
  }
}

/// previous audio, pause/resume, next audio
class _NowPlayingMainControls extends StatelessWidget {
  const _NowPlayingMainControls();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = PlayService.instance.playbackService;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: "上一曲",
          onPressed: playbackService.lastAudio,
          icon: const Icon(Symbols.skip_previous),
          style: LargeFilledIconButtonStyle(primary: false, scheme: scheme),
        ),
        const SizedBox(width: 16),
        StreamBuilder(
          stream: playbackService.playerStateStream,
          initialData: playbackService.playerState,
          builder: (context, snapshot) {
            final playerState = snapshot.data!;
            late void Function() onTap;
            if (playerState == PlayerState.playing) {
              onTap = playbackService.pause;
            } else if (playerState == PlayerState.completed) {
              onTap = playbackService.playAgain;
            } else {
              onTap = playbackService.start;
            }

            return IconButton(
              tooltip: playerState == PlayerState.playing ? "暂停" : "播放",
              onPressed: onTap,
              icon: Icon(
                playerState == PlayerState.playing
                    ? Symbols.pause
                    : Symbols.play_arrow,
              ),
              style: LargeFilledIconButtonStyle(primary: true, scheme: scheme),
            );
          },
        ),
        const SizedBox(width: 16),
        IconButton(
          tooltip: "下一曲",
          onPressed: playbackService.nextAudio,
          icon: const Icon(Symbols.skip_next),
          style: LargeFilledIconButtonStyle(primary: false, scheme: scheme),
        ),
      ],
    );
  }
}

/// suiggly slider, position and length
class _NowPlayingSlider extends StatefulWidget {
  const _NowPlayingSlider();

  @override
  State<_NowPlayingSlider> createState() => _NowPlayingSliderState();
}

class _NowPlayingSliderState extends State<_NowPlayingSlider> {
  final dragPosition = ValueNotifier(0.0);

  @override
  void dispose() {
    dragPosition.dispose();
    super.dispose();
  }

  bool isDragging = false;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = context.watch<PlaybackService>();
    final nowPlayingLength = playbackService.length;

    return Column(
      children: [
        SliderTheme(
          data: const SliderThemeData(
            showValueIndicator: ShowValueIndicator.always,
          ),
          child: StreamBuilder(
            stream: playbackService.playerStateStream,
            initialData: playbackService.playerState,
            builder: (context, playerStateSnapshot) => ListenableBuilder(
              listenable: dragPosition,
              builder: (context, _) => StreamBuilder(
                stream: playbackService.positionStream,
                initialData: playbackService.position,
                builder: (context, positionSnapshot) => Slider(
                  thumbColor: scheme.primary,
                  activeColor: scheme.primary,
                  inactiveColor: scheme.outline,
                  min: 0.0,
                  max: nowPlayingLength,
                  value: isDragging
                      ? dragPosition.value
                      : positionSnapshot.data! > nowPlayingLength
                          ? nowPlayingLength
                          : positionSnapshot.data!,
                  label: Duration(
                    milliseconds: (dragPosition.value * 1000).toInt(),
                  ).toStringHMMSS(),
                  onChangeStart: (value) {
                    isDragging = true;
                    dragPosition.value = value;
                  },
                  onChanged: (value) {
                    dragPosition.value = value;
                  },
                  onChangeEnd: (value) {
                    isDragging = false;
                    playbackService.seek(value);
                  },
                ),
                // builder: (context, positionSnapshot) => SquigglySlider(
                //   thumbColor: scheme.primary,
                //   activeColor: scheme.primary,
                //   inactiveColor: scheme.outline,
                //   useLineThumb: true,
                //   squiggleAmplitude:
                //       playerStateSnapshot.data == PlayerState.playing ? 6.0 : 0,
                //   squiggleWavelength: 10.0,
                //   squiggleSpeed: 0.08,
                //   min: 0.0,
                //   max: nowPlayingLength,
                //   value: isDragging
                //       ? dragPosition.value
                //       : positionSnapshot.data! > nowPlayingLength
                //           ? nowPlayingLength
                //           : positionSnapshot.data!,
                //   label: Duration(
                //     milliseconds: (dragPosition.value * 1000).toInt(),
                //   ).toStringHMMSS(),
                //   onChangeStart: (value) {
                //     isDragging = true;
                //     dragPosition.value = value;
                //   },
                //   onChanged: (value) {
                //     dragPosition.value = value;
                //   },
                //   onChangeEnd: (value) {
                //     isDragging = false;
                //     playbackService.seek(value);
                //   },
                // ),
              ),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              StreamBuilder<int>(
                stream: playbackService.elapsedSeconds,
                initialData: playbackService.position.floor(),
                builder: (context, snapshot) => Text(
                  Duration(seconds: snapshot.requireData).toStringHMMSS(),
                  style: TextStyle(color: scheme.onSecondaryContainer),
                ),
              ),
              Text(
                Duration(
                  milliseconds: (nowPlayingLength * 1000).toInt(),
                ).toStringHMMSS(),
                style: TextStyle(color: scheme.onSecondaryContainer),
              ),
            ],
          ),
        )
      ],
    );
  }
}

/// title, artist, album, cover
class _NowPlayingInfo extends StatefulWidget {
  const _NowPlayingInfo({required this.cover});
  final SpectrumCoverGeometry cover;

  @override
  State<_NowPlayingInfo> createState() => __NowPlayingInfoState();
}

class __NowPlayingInfoState extends State<_NowPlayingInfo> {
  final playbackService = PlayService.instance.playbackService;
  Future<(String, ImageProvider?)>? nowPlayingCover;
  Future<(String, ImageProvider?)>? _coverFor(Audio? audio) {
    if (audio == null) return null;
    return audio.largeCover.then((image) => (audio.path, image));
  }

  void updateCover() {
    setState(() {
      nowPlayingCover = _coverFor(playbackService.nowPlaying);
    });
  }

  @override
  void initState() {
    super.initState();
    playbackService.addListener(updateCover);
    nowPlayingCover = _coverFor(playbackService.nowPlaying);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final nowPlaying = playbackService.nowPlaying;

    final placeholder = FittedBox(
      child: Icon(
        Symbols.broken_image,
        size: 400.0,
        color: scheme.onSecondaryContainer,
      ),
    );

    const loadingWidget = Center(
      child: SizedBox(
        width: 24,
        height: 24,
        child: CircularProgressIndicator(),
      ),
    );

    return Column(
      children: [
        PlayerChrome(
            child: SizedBox(
                width: 400,
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        nowPlaying == null
                            ? "Coriander Music"
                            : nowPlaying.title,
                        maxLines: 1,
                        style: TextStyle(
                          color: scheme.onSecondaryContainer,
                          fontWeight: FontWeight.bold,
                          fontSize: 20,
                        ),
                      ),
                      Text(
                        nowPlaying == null
                            ? "Enjoy Music"
                            : "${nowPlaying.displayArtist} - ${nowPlaying.album}",
                        maxLines: 1,
                        style: TextStyle(color: scheme.onSecondaryContainer),
                      ),
                    ]))),
        const SizedBox(height: 16),
        Expanded(
          child: Center(
            child: RepaintBoundary(
              child: FutureBuilder<(String, ImageProvider?)>(
                  future: nowPlayingCover,
                  builder: (context, snapshot) {
                    if (snapshot.connectionState == ConnectionState.waiting &&
                        !snapshot.hasData) {
                      return loadingWidget;
                    }
                    final image = snapshot.data?.$2;
                    if (nowPlaying == null || image == null) return placeholder;
                    return MovingCover(
                        geometry: widget.cover,
                        preference: AppPreference.instance.nowPlayingPagePref,
                        exclusive: playbackService.wasapiExclusive,
                        states: playbackService.playerStateStream,
                        initialState: playbackService.playerState,
                        track: snapshot.data!.$1,
                        positions: playbackService.positionStream,
                        length: playbackService.length,
                        position: playbackService.position,
                        child: ValueListenableBuilder(
                            valueListenable: AppPreference
                                .instance.nowPlayingPagePref.coverMotion,
                            builder: (context, mode, _) => Image(
                                image: image,
                                fit: mode == CoverMotion.still
                                    ? BoxFit.contain
                                    : BoxFit.cover,
                                errorBuilder: (_, __, ___) => placeholder)));
                  }),
            ),
          ),
        )
      ],
    );
  }

  @override
  void dispose() {
    playbackService.removeListener(updateCover);
    super.dispose();
  }
}

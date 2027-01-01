import 'dart:async';
import 'dart:math' as math;
import 'package:coriander_player/app_paths.dart' as paths;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/artwork_thumbnail.dart';
import 'package:coriander_player/component/interaction_motion.dart';
import 'package:coriander_player/component/now_playing_favorite_button.dart';
import 'package:coriander_player/component/playback_controls.dart';
import 'package:coriander_player/page/now_playing_page/component/current_playlist_view.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/component/playback_interaction.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

class HomePlaybackBar extends StatelessWidget {
  const HomePlaybackBar({super.key, this.playback});
  final PlaybackService? playback;

  @override
  Widget build(BuildContext context) {
    final player = playback ?? PlayService.instance.playbackService;
    final scheme = Theme.of(context).colorScheme;
    void details() => context.push(paths.NOW_PLAYING_PAGE);
    final queue = IconButton(
      tooltip: '播放队列',
      icon: const Icon(Symbols.queue_music),
      onPressed: () => showDialog<void>(
          context: context,
          builder: (_) => Dialog(
              child: SizedBox(
                  width: 620,
                  height: 640,
                  child: CurrentPlaylistView(playbackService: player)))),
    );
    final controls = PlaybackTransport(player: player, compact: true);
    final shuffle = PlaybackShuffleButton(player: player);
    final repeat = PlaybackModeButton(player: player);
    const lyrics = DesktopLyricSwitch(compact: true);
    const corners = BorderRadius.all(Radius.circular(24));
    return Material(
      borderOnForeground: false,
      color: Color.alphaBlend(
          scheme.primary
              .withAlpha(scheme.brightness == Brightness.dark ? 22 : 14),
          scheme.surface),
      shape: RoundedRectangleBorder(
          borderRadius: corners,
          side: BorderSide(color: scheme.primary.withAlpha(32))),
      child: Stack(children: [
        // Only gaps fall through to this target. Sliders and buttons, even
        // disabled ones, keep their own hit testing and gesture handling.
        // Clip only the background target so the seek preview can float above.
        Positioned.fill(
            child: ClipRRect(
                borderRadius: corners,
                child: MouseRegion(
                    cursor: SystemMouseCursors.click,
                    child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        excludeFromSemantics: true,
                        onTap: details)))),
        IconButtonTheme(
          data: IconButtonThemeData(
              style: IconButton.styleFrom(
                  animationDuration: InteractionMotion.button,
                  iconSize: 20,
                  visualDensity: VisualDensity.compact,
                  foregroundColor: scheme.onSurface)),
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 4,
              activeTrackColor: scheme.primary,
              inactiveTrackColor: scheme.outlineVariant,
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 4.5),
              trackShape: const RoundedRectSliderTrackShape(),
            ),
            child: LayoutBuilder(builder: (context, box) {
              final width = box.maxWidth;
              final narrow = width < 780;
              final wide = width >= 980;
              final info = ListenableBuilder(
                  listenable: player,
                  builder: (context, _) {
                    final audio = player.nowPlaying;
                    final size = narrow ? 42.0 : 54.0;
                    return Row(children: [
                      Flexible(
                          child: InkWell(
                        borderRadius: BorderRadius.circular(8),
                        onTap: details,
                        child: TrackReveal.fade(
                            track: audio?.path,
                            child:
                                Row(mainAxisSize: MainAxisSize.min, children: [
                              ArtworkThumbnail(image: audio?.cover, size: size),
                              SizedBox(width: narrow ? 8 : 14),
                              Flexible(
                                  child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                    Text(audio?.title ?? 'Coriander Player',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: narrow ? 14 : 16)),
                                    Text(audio?.displayArtist ?? '尚未播放',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                            color: scheme.onSurfaceVariant,
                                            fontSize: 13)),
                                  ])),
                            ])),
                      )),
                      if (!narrow) const SizedBox(width: 10),
                      NowPlayingFavoriteButton(audio: audio),
                    ]);
                  });
              final seek = _Timeline(player: player);
              return SizedBox(
                  height: narrow ? 88 : 92,
                  child: Padding(
                      padding: EdgeInsets.symmetric(
                          horizontal: width >= 1200
                              ? 24
                              : narrow
                                  ? 10
                                  : 18),
                      child: narrow
                          ? Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                  Row(children: [
                                    Expanded(child: info),
                                    controls,
                                    queue,
                                    MenuAnchor(
                                      menuChildren: [
                                        MenuEntrance(
                                            child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                              SizedBox(
                                                  width: 190,
                                                  child:
                                                      _Volume(player: player)),
                                              Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    shuffle,
                                                    repeat,
                                                    lyrics,
                                                    IconButton(
                                                        tooltip: '播放详情',
                                                        onPressed: details,
                                                        icon: const Icon(Symbols
                                                            .open_in_full))
                                                  ]),
                                            ])),
                                      ],
                                      builder: (_, controller, __) =>
                                          IconButton(
                                              tooltip: '更多播放控制',
                                              onPressed: () => controller.isOpen
                                                  ? controller.close()
                                                  : controller.open(),
                                              icon: const Icon(
                                                  Symbols.more_horiz)),
                                    ),
                                  ]),
                                  seek,
                                ])
                          : Row(children: [
                              Expanded(child: info),
                              SizedBox(
                                  width: math.min(490.0, width * .37),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            shuffle,
                                            controls,
                                            repeat,
                                          ]),
                                      seek,
                                    ],
                                  )),
                              Expanded(
                                  child: Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                    _Volume(player: player, popup: !wide),
                                    SizedBox(
                                        height: 18,
                                        child: VerticalDivider(
                                            width: wide ? 30 : 14)),
                                    lyrics,
                                    queue,
                                    IconButton(
                                        tooltip: '播放详情',
                                        onPressed: details,
                                        icon: const Icon(Symbols.open_in_full)),
                                  ])),
                            ])));
            }),
          ),
        ),
      ]),
    );
  }
}

class _Volume extends StatefulWidget {
  const _Volume({required this.player, this.popup = false});
  final bool popup;
  final PlaybackService player;
  @override
  State<_Volume> createState() => _VolumeState();
}

class _VolumeState extends State<_Volume> {
  double _previous = .5;
  @override
  Widget build(BuildContext context) {
    // Refresh the saved gain when the detail route gives focus back.
    TickerMode.of(context);
    final volume =
        AppPreference.instance.playbackPref.volumeDsp.clamp(0.0, 1.0);
    void update(double value) {
      widget.player.setVolumeDsp(value);
      setState(() {
        if (value > 0) _previous = value;
      });
    }

    Widget wheel(Widget child) => VolumeWheel(onChanged: update, child: child);
    final icon = Icon(volume > 0 ? Symbols.volume_up : Symbols.volume_off);
    final row = wheel(Row(children: [
      IconButton(
          tooltip: volume > 0 ? '静音' : '取消静音',
          onPressed: () {
            if (volume > 0) _previous = volume;
            update(volume > 0 ? 0 : _previous);
          },
          icon: icon),
      Expanded(
          child: Tooltip(
              message: '音量 ${(volume * 100).round()}%',
              child: Slider(
                  value: volume,
                  label: '${(volume * 100).round()}%',
                  onChanged: update))),
    ]));
    if (!widget.popup) return SizedBox(width: 126, child: row);
    return MenuAnchor(
        menuChildren: [MenuEntrance(child: SizedBox(width: 190, child: row))],
        builder: (_, controller, __) => wheel(IconButton(
              tooltip: '音量',
              onPressed: () =>
                  controller.isOpen ? controller.close() : controller.open(),
              icon: icon,
            )));
  }
}

class _Timeline extends StatefulWidget {
  const _Timeline({required this.player});
  final PlaybackService player;
  @override
  State<_Timeline> createState() => _TimelineState();
}

class _TimelineState extends State<_Timeline> with WidgetsBindingObserver {
  StreamSubscription<double>? _events;
  double _position = 0, _length = 0;
  double? _drag;
  String? _track;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.player.addListener(_sync);
  }

  @override
  void didUpdateWidget(_Timeline oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.player != widget.player) {
      oldWidget.player.removeListener(_sync);
      _events?.cancel();
      _events = null;
      widget.player.addListener(_sync);
      _sync();
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.of(context);
    _sync();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) => _sync();

  void _sync() {
    final state = WidgetsBinding.instance.lifecycleState;
    final player = widget.player;
    final path = player.nowPlaying?.path;
    if (path != _track || !_visible) {
      _drag = null;
    }
    _track = path;
    if (!_visible ||
        path == null ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached) {
      _events?.cancel();
      _events = null;
      if (path == null) {
        setState(() {
          _position = 0;
          _length = 0;
        });
      }
      return;
    }
    final length = player.length;
    final position = player.position;
    setState(() {
      _length = length.isFinite && length > 0 ? length : 0;
      _position = position.isFinite ? position : 0;
    });
    // No polling or additional native reads on a playback tick.
    _events ??= player.positionStream.listen((value) {
      if (_drag != null ||
          !value.isFinite ||
          (value * 4).floor() == (_position * 4).floor()) {
        return;
      }
      setState(() => _position = value);
    });
  }

  @override
  void dispose() {
    widget.player.removeListener(_sync);
    _events?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  Widget _slider(BuildContext context) => SeekPreview(
        key: ValueKey(_track),
        length: _length,
        drag: _drag,
        inset: 10,
        bottom: 74,
        child: SliderTheme(
          data: SliderTheme.of(context).copyWith(
              thumbShape: _drag == null
                  ? null
                  : const RoundSliderThumbShape(enabledThumbRadius: 6.5)),
          child: Slider(
            value: (_drag ?? _position).clamp(0.0, _length),
            max: _length,
            onChanged: _length == 0 ? null : (v) => setState(() => _drag = v),
            onChangeEnd: (v) {
              if (_drag == null) return;
              setState(() {
                _drag = null;
                _position = v;
              });
              widget.player.seek(v);
            },
          ),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final current = (_drag ?? _position).clamp(0.0, _length);
    final style = TextStyle(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
        fontSize: 12,
        fontFeatures: const [FontFeature.tabularFigures()]);
    return RepaintBoundary(
        child: SizedBox(
            height: 28,
            child: Row(children: [
              Text(playbackTime(current), style: style),
              Expanded(child: _slider(context)),
              Text(playbackTime(_length), style: style),
            ])));
  }
}

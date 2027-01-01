import 'dart:math' as math;
import 'dart:ui' show PointerDeviceKind;

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/artwork_thumbnail.dart';
import 'package:coriander_player/component/hover_play_cover.dart';
import 'package:coriander_player/component/interaction_motion.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/fm_learning.dart';
import 'package:coriander_player/library/fm_sound.dart';
import 'package:coriander_player/page/fm_sound_dialog.dart';
import 'package:coriander_player/library/private_fm.dart';
import 'package:coriander_player/page/now_playing_page/component/cover_motion.dart';
import 'package:coriander_player/page/now_playing_page/component/vinyl.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

class PrivateFmPage extends StatefulWidget {
  const PrivateFmPage({super.key, this.playback});
  final PlaybackService? playback;

  @override
  State<PrivateFmPage> createState() => _PrivateFmPageState();
}

class _PrivateFmPageState extends State<PrivateFmPage> {
  late final _player = widget.playback ?? PlayService.instance.playbackService;
  final _pref = AppPreference.instance.playbackPref;
  List<FmPick>? _preview;
  bool _busy = false;
  bool _failed = false;
  int _request = 0;
  bool _wasFm = false;
  bool _visible = true;
  String? _seed;

  @override
  void initState() {
    super.initState();
    AudioLibrary.revision.addListener(_libraryChanged);
    _player.addListener(_playerChanged);
    _wasFm = _player.fmQueue.isNotEmpty;
    if (_player.fmQueue.isEmpty) _refresh();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.of(context);
    if (visible &&
        !_visible &&
        _player.fmQueue.isEmpty &&
        _seed != _player.nowPlaying?.path) {
      _refresh();
    }
    _visible = visible;
  }

  @override
  void dispose() {
    AudioLibrary.revision.removeListener(_libraryChanged);
    _player.removeListener(_playerChanged);
    super.dispose();
  }

  void _libraryChanged() => _refresh();

  void _playerChanged() {
    final leftFm = _wasFm && _player.fmQueue.isEmpty;
    _wasFm = _player.fmQueue.isNotEmpty;
    if (_busy) return;
    if (_preview != null) {
      if (leftFm) setState(() {});
      return;
    }
    if (_player.fmQueue.isEmpty) {
      _refresh();
    } else {
      setState(() {});
    }
  }

  Future<void> _refresh({bool replace = false}) async {
    final id = ++_request;
    _seed = _player.nowPlaying?.path;
    final old = _preview ?? _player.fmQueue;
    setState(() {
      _busy = true;
      _failed = false;
    });
    try {
      final picks = await _player.recommendFm(
          previous:
              replace ? [for (final pick in old) pick.audio.path] : const []);
      if (!mounted || id != _request) return;
      setState(() {
        _busy = false;
        _preview = picks;
      });
    } catch (error) {
      debugPrint('[private fm] $error');
      if (!mounted || id != _request) return;
      setState(() {
        _busy = false;
        _failed = true;
        _preview = const [];
      });
    }
  }

  Future<void> _sound() async {
    final analyzer = _player.fmAnalyzer;
    if (analyzer == null) return;
    final changed = await showDialog<bool>(
        context: context, builder: (_) => FmSoundDialog(analyzer: analyzer));
    if (mounted && changed == true) _refresh();
  }

  void _play(int index) {
    if (_busy) return;
    final picks = _preview;
    if (picks == null) {
      _player.playIndexOfPlaylist(index);
    } else {
      _player.playFm(picks, index: index);
      _wasFm = _player.fmQueue.isNotEmpty;
      setState(() => _preview = null);
    }
  }

  Future<void> _exploration() async {
    var draft = _pref.fmExploration.toDouble();
    final value = await showDialog<int>(
      context: context,
      builder: (context) => StatefulBuilder(builder: (context, update) {
        return AlertDialog(
          title: Text('探索度 ${draft.round()}%'),
          scrollable: true,
          content: SizedBox(
              width: 350,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('调高探索度，更多地推荐不常听的歌。'),
                  const SizedBox(height: 14),
                  Row(children: [
                    const Text('熟悉'),
                    Expanded(
                        child: Slider(
                      value: draft,
                      max: 100,
                      divisions: 20,
                      onChanged: (v) => update(() => draft = v),
                    )),
                    const Text('惊喜'),
                  ]),
                ],
              )),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('取消')),
            FilledButton(
                onPressed: () => Navigator.pop(context, draft.round()),
                child: const Text('应用')),
          ],
        );
      }),
    );
    if (!mounted || value == null || value == _pref.fmExploration) return;
    _pref.fmExploration = value;
    _refresh();
  }

  @override
  Widget build(BuildContext context) {
    final picks = _preview ?? _player.fmQueue;
    final active = _preview == null && picks.isNotEmpty;
    final start = active ? _player.playlistIndex.clamp(0, picks.length - 1) : 0;
    final scheme = Theme.of(context).colorScheme;
    final list = AppPreference.instance.fmListView;
    // Keep playback state reads out of the sliding sidebar's layout passes.
    final motion = active ? _playingCover(picks[start].audio) : null;
    final refresh = TextButton.icon(
      onPressed: _busy ? null : () => _refresh(replace: true),
      icon: const Icon(Symbols.refresh, size: 18),
      label: const Text('换一批'),
    );
    final queueButton = _player.fmQueue.isEmpty
        ? null
        : TextButton(
            onPressed: _busy
                ? null
                : active
                    ? _player.stopFm
                    : () => setState(() => _preview = null),
            child: Text(active ? '停止自动推荐' : '返回 FM 队列'),
          );
    return Material(
      color: scheme.surface,
      child: picks.isEmpty
          ? Center(
              child: _busy
                  ? const CircularProgressIndicator()
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Symbols.radio, size: 48, color: scheme.primary),
                        const SizedBox(height: 12),
                        Text(_failed
                            ? '推荐生成失败，请点击「换一批」重试'
                            : '曲库还是空的，请先在设置中添加音乐文件夹'),
                        Wrap(children: [
                          refresh,
                          if (queueButton != null) queueButton
                        ]),
                      ],
                    ),
            )
          : LayoutBuilder(builder: (context, box) {
              final compact = box.maxWidth < 720 || box.maxHeight < 610;
              final width = math.min(box.maxWidth - (compact ? 36 : 88),
                  compact ? 1020.0 : 1280.0);
              final count = picks.length - start - 1;
              // The hovering sidebar changes our constraints, not the window.
              // Keep track positions and the current shelf page during its slide.
              final short = box.maxHeight < 470;
              final windowWidth = MediaQuery.sizeOf(context).width;
              final columns = short
                  ? (windowWidth / 235).floor().clamp(2, 4)
                  : (windowWidth / 180).floor().clamp(3, 6);
              final gap = compact ? 12.0 : 20.0;
              final tile = (width - gap * (columns - 1)) / columns;
              final inset = compact
                  ? 12.0
                  : ((box.maxHeight - 560) * .22).clamp(16.0, 48.0);
              final room =
                  box.maxHeight - (short ? 64 : tile) - inset * 2 - 126;
              // Reserve one row each for playback and sound controls.
              final artWidth = compact ? (width - 290) / 1.46 : width * .33;
              final side = math
                  .min(artWidth, room)
                  .clamp(compact ? 124.0 : 195.0, compact ? 198.0 : 308.0);
              final controls = Row(mainAxisSize: MainAxisSize.min, children: [
                if (queueButton != null) queueButton,
                refresh,
                if (count > 0)
                  IconButton(
                    tooltip: list ? '封面视图' : '列表视图',
                    icon: Icon(
                        list ? Symbols.grid_view : Symbols.format_list_bulleted,
                        size: 21),
                    onPressed: () => setState(
                        () => AppPreference.instance.fmListView = !list),
                  ),
              ]);
              return Center(
                  child: SizedBox(
                width: width,
                child: TrackReveal(
                    track: picks[start].audio.path,
                    batch: _preview,
                    builder: (opacity, batch) => CustomScrollView(
                          key: ValueKey((picks, start)),
                          primary: false,
                          cacheExtent: 80,
                          slivers: [
                            SliverToBoxAdapter(
                                child: Padding(
                              padding: EdgeInsets.symmetric(vertical: inset),
                              child: _hero(picks[start], start, motion, side,
                                  compact, opacity),
                            )),
                            SliverToBoxAdapter(
                                child: _busy
                                    ? const LinearProgressIndicator(
                                        minHeight: 1)
                                    : const Divider(height: 1)),
                            if (list || count == 0) ...[
                              SliverToBoxAdapter(
                                  child: _ShelfBar(
                                      count: count, controls: controls)),
                              SliverList.builder(
                                  itemCount: count,
                                  itemBuilder: (_, i) {
                                    final index = start + 1 + i;
                                    return _revealPick(
                                        batch,
                                        i,
                                        _TrackRow(
                                            pick: picks[index],
                                            number: i + 1,
                                            wide: !compact,
                                            onTap: _busy
                                                ? null
                                                : () => _play(index)));
                                  }),
                            ] else
                              SliverToBoxAdapter(
                                  child: _CoverShelf(
                                key: ValueKey(columns),
                                batch: batch,
                                columns: columns,
                                short: short,
                                gap: gap,
                                size: tile,
                                controls: controls,
                                picks: picks,
                                first: start + 1,
                                onPlay: _busy ? null : _play,
                              )),
                            const SliverToBoxAdapter(
                                child: SizedBox(height: 12)),
                          ],
                        )),
              ));
            }),
    );
  }

  Widget _playingCover(Audio audio) {
    final pref = AppPreference.instance.nowPlayingPagePref;
    return ListenableBuilder(
      listenable: Listenable.merge([pref.coverMotion, pref.showNeedle]),
      builder: (context, _) {
        final mode = pref.coverMotion.value;
        if (mode == CoverMotion.still) {
          return LayoutBuilder(
              builder: (_, box) =>
                  _RecordSleeve(audio: audio, side: box.maxHeight));
        }
        final needle = mode == CoverMotion.vinyl && pref.showNeedle.value;
        return Center(
          child: AspectRatio(
            aspectRatio: 1,
            child: RepaintBoundary(
              child: PlaybackCoverMotion(
                mode: mode,
                needle: needle,
                states: _player.playerStateStream,
                initialState: _player.playerState,
                track: audio.path,
                positions: needle ? _player.positionStream : null,
                length: needle ? _player.length : 0,
                position: needle ? _player.position : 0,
                child: LayoutBuilder(
                    builder: (_, box) => _FmArtwork(audio, box.maxWidth)),
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _hero(FmPick pick, int start, Widget? motion, double side,
      bool compact, Animation<double> opacity) {
    final active = motion != null;
    final scheme = Theme.of(context).colorScheme;
    final audio = pick.audio;
    final choice = active ? _player.fmChoice : null;
    final caption = switch (choice) {
      FmSignal.more => '已反馈 · 多推荐类似',
      FmSignal.less => '已反馈 · 减少推荐',
      FmSignal.favorite => '已收藏 · 用于下次推荐',
      _ => pick.reason,
    };
    void details() => context.push(app_paths.NOW_PLAYING_PAGE);
    Widget rate(FmSignal signal) {
      final selected = choice == signal;
      final more = signal == FmSignal.more;
      return IconButton.outlined(
        style: IconButton.styleFrom(
          backgroundColor:
              selected ? scheme.primaryContainer : Colors.transparent,
          foregroundColor:
              selected ? scheme.onPrimaryContainer : scheme.onSurfaceVariant,
          side: BorderSide(
              color: selected
                  ? scheme.primary.withAlpha(100)
                  : scheme.outlineVariant),
        ),
        tooltip: more ? '多推荐类似' : '减少推荐',
        isSelected: selected,
        onPressed: _busy ? null : () => _player.rateFm(more),
        icon: FeedbackIcon(
            track: audio.path,
            selected: selected,
            icon: more ? Symbols.thumb_up : Symbols.thumb_down,
            size: 20),
      );
    }

    final primary = FilledButton.icon(
      onPressed: _busy
          ? null
          : active
              ? details
              : () => _play(0),
      icon: Icon(active ? Symbols.fullscreen : Symbols.play_arrow,
          size: 21, fill: 1),
      label: Text(active ? '沉浸播放' : '播放 FM'),
      style: FilledButton.styleFrom(
        foregroundBuilder: InteractionMotion.press,
        padding: EdgeInsets.symmetric(horizontal: compact ? 14 : 23),
        minimumSize: Size(0, compact ? 40 : 52),
      ),
    );
    return Row(children: [
      Expanded(
          child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Icon(Symbols.graphic_eq, color: scheme.primary, size: 21),
            const SizedBox(width: 8),
            Text('私人 FM',
                style: TextStyle(
                    color: scheme.primary,
                    fontSize: 17,
                    fontWeight: FontWeight.bold)),
            if (!compact) ...[
              const SizedBox(width: 14),
              Container(
                  height: 1, width: 30, color: scheme.primary.withAlpha(120)),
            ],
            const SizedBox(width: 12),
            Flexible(
                child: Text(active ? '自动续播' : '推荐预览',
                    maxLines: 1,
                    style: TextStyle(
                        color: scheme.onSurfaceVariant, fontSize: 13))),
          ]),
          SizedBox(height: compact ? 6 : 19),
          FadeTransition(
              opacity: opacity,
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Tooltip(
                        message: audio.title,
                        child: Text(audio.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontFamily: 'STZhongsong',
                              fontFamilyFallback: const [
                                'SimSun',
                                'Microsoft YaHei'
                              ],
                              fontSize:
                                  compact ? 29 : (side * .205).clamp(38, 60),
                              height: 1.25,
                              color: scheme.onSurface,
                              letterSpacing: 1,
                            ))),
                    const SizedBox(height: 4),
                    Text(
                        [audio.displayArtist, audio.album]
                            .where((s) => s.trim().isNotEmpty)
                            .join('   ·   '),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: compact ? 14 : 18,
                            color: scheme.onSurfaceVariant)),
                    SizedBox(height: compact ? 3 : 8),
                    Text(caption,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 13,
                            color: choice == null
                                ? scheme.onSurfaceVariant
                                : scheme.primary)),
                  ])),
          SizedBox(height: compact ? 6 : 21),
          Wrap(
              spacing: compact ? 6 : 12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                primary,
                if (active) ...[
                  IconButton.outlined(
                      style: IconButton.styleFrom(
                          side: BorderSide(color: scheme.outlineVariant)),
                      tooltip: '下一首',
                      onPressed: _busy ? null : _player.nextAudio,
                      icon: const Icon(Symbols.skip_next)),
                  rate(FmSignal.more),
                  rate(FmSignal.less),
                ],
              ]),
          if (!compact) const SizedBox(height: 7),
          Wrap(
              spacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton.icon(
                  style: compact
                      ? TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6))
                      : null,
                  onPressed: _busy ? null : _sound,
                  icon: const Icon(Symbols.graphic_eq, size: 18),
                  label: Text(switch (_pref.fmSound) {
                    FmSoundMode.off => '听感',
                    FmSoundMode.similar => '相似推荐',
                    FmSoundMode.roam => '音乐漫游',
                  }),
                ),
                TextButton.icon(
                  style: compact
                      ? TextButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 6))
                      : null,
                  onPressed: _busy ? null : _exploration,
                  icon: const Icon(Symbols.tune, size: 18),
                  label: Text('探索度 ${_pref.fmExploration}%'),
                ),
                if (active) CoverMotionMenu.preferences(),
              ]),
        ],
      )),
      const SizedBox(width: 10),
      Tooltip(
        message: active ? '重播当前歌曲' : '播放 FM · ${audio.title}',
        child: InkWell(
          onTap: _busy ? null : () => _play(start),
          child: Padding(
            padding: EdgeInsets.only(right: compact ? 0 : side * .06),
            child: HoverPlayCover(
                framed: false,
                tooltip: active ? '重播当前歌曲' : '播放 FM',
                onPlay: _busy ? null : () => _play(start),
                child: SizedBox(
                  width: side * 1.46,
                  height: side,
                  child: FadeTransition(
                      opacity: opacity,
                      child: motion ?? _RecordSleeve(audio: audio, side: side)),
                )),
          ),
        ),
      ),
    ]);
  }
}

class _FmArtwork extends StatelessWidget {
  const _FmArtwork(this.audio, this.size);
  final Audio audio;
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final image = size <= 48
        ? audio.cover
        : size <= 200
            ? audio.mediumCover
            : audio.largeCover;
    return ArtworkThumbnail(
        size: size,
        image: image,
        placeholder: ColoredBox(
          color: scheme.secondaryContainer,
          child: Center(
              child: Icon(Symbols.album,
                  size: size * .42, color: scheme.onSecondaryContainer)),
        ));
  }
}

class _RecordSleeve extends StatelessWidget {
  const _RecordSleeve({required this.audio, required this.side});
  final Audio audio;
  final double side;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
        width: side * 1.46,
        height: side,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            Positioned(
                right: 0,
                top: side * .02,
                width: side * .96,
                height: side * .96,
                child: const RecordInsert()),
            DecoratedBox(
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(8),
                  boxShadow: const [
                    BoxShadow(
                        color: Color(0x33000000),
                        blurRadius: 18,
                        offset: Offset(2, 9))
                  ]),
              child: _FmArtwork(audio, side),
            ),
          ],
        ));
  }
}

class _ShelfBar extends StatelessWidget {
  const _ShelfBar({required this.count, required this.controls, this.arrows});
  final int count;
  final Widget controls;
  final Widget? arrows;

  @override
  Widget build(BuildContext context) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(mainAxisSize: MainAxisSize.min, children: [
              Text(count == 0 ? '本批最后一首' : '接下来',
                  style: Theme.of(context)
                      .textTheme
                      .titleLarge
                      ?.copyWith(fontSize: 20, fontWeight: FontWeight.bold)),
              if (count > 0) ...[
                const SizedBox(width: 10),
                Text('$count 首',
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ],
            ]),
            Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [controls, if (arrows != null) arrows!]),
          ],
        ),
      ));
}

class _TrackRow extends StatelessWidget {
  const _TrackRow(
      {required this.pick,
      required this.number,
      required this.wide,
      required this.onTap});
  final FmPick pick;
  final int number;
  final bool wide;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final audio = pick.audio;
    final time = Duration(seconds: audio.duration).toStringHMMSS();
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    return ListTile(
      enabled: onTap != null,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10),
      leading: Row(mainAxisSize: MainAxisSize.min, children: [
        if (wide)
          SizedBox(
              width: 38,
              child: Text(number.toString().padLeft(2, '0'),
                  style: TextStyle(color: muted))),
        _FmArtwork(audio, 44),
      ]),
      title: Text('${audio.title}  ·  ${audio.displayArtist}',
          maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(pick.reason, maxLines: 1, overflow: TextOverflow.ellipsis),
      trailing: Row(mainAxisSize: MainAxisSize.min, children: [
        Text(time.startsWith('0:') ? time.substring(2) : time,
            style: TextStyle(color: muted)),
        const SizedBox(width: 12),
        const Icon(Symbols.play_arrow),
      ]),
      onTap: onTap,
    );
  }
}

// Only the first row or first few list entries share the refresh animation.
Widget _revealPick(Animation<double>? batch, int index, Widget child) {
  if (batch == null || index >= 6) return child;
  final delay = index * .07;
  return FadeTransition(
    opacity: batch
        .drive(CurveTween(
            curve: Interval(delay, delay + .65, curve: Curves.easeOutCubic)))
        .drive(Tween<double>(begin: .16, end: 1)),
    child: child,
  );
}

class _CoverShelf extends StatefulWidget {
  const _CoverShelf(
      {super.key,
      required this.batch,
      required this.picks,
      required this.first,
      required this.columns,
      required this.short,
      required this.gap,
      required this.size,
      required this.controls,
      required this.onPlay});
  final List<FmPick> picks;
  final Animation<double>? batch;
  final int first, columns;
  final bool short;
  final double gap, size;
  final Widget controls;
  final ValueChanged<int>? onPlay;

  @override
  State<_CoverShelf> createState() => _CoverShelfState();
}

class _CoverShelfState extends State<_CoverShelf> {
  final _controller = PageController(keepPage: false);
  int _page = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _move(int page) {
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.jumpToPage(page);
    } else {
      _controller.animateToPage(page,
          duration: const Duration(milliseconds: 230),
          curve: Curves.easeOutCubic);
    }
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.picks.length - widget.first;
    final pages = (count / widget.columns).ceil();
    final textHeight = MediaQuery.textScalerOf(context).scale(44);
    return Column(children: [
      _ShelfBar(
          count: count,
          controls: widget.controls,
          arrows: pages <= 1
              ? null
              : Row(mainAxisSize: MainAxisSize.min, children: [
                  IconButton(
                      tooltip: '上一页',
                      onPressed: _page > 0 ? () => _move(_page - 1) : null,
                      icon: const Icon(Symbols.chevron_left)),
                  IconButton(
                      tooltip: '下一页',
                      onPressed:
                          _page + 1 < pages ? () => _move(_page + 1) : null,
                      icon: const Icon(Symbols.chevron_right)),
                ])),
      SizedBox(
        height: widget.short
            ? math.max(64, textHeight)
            : widget.size + 14 + textHeight,
        child: PageView.builder(
          controller: _controller,
          itemCount: pages,
          scrollBehavior: ScrollConfiguration.of(context).copyWith(
              dragDevices: {
                ...ScrollConfiguration.of(context).dragDevices,
                PointerDeviceKind.mouse
              }),
          onPageChanged: (p) => setState(() => _page = p),
          itemBuilder: (_, p) {
            final first = widget.first + p * widget.columns;
            final end = math.min(first + widget.columns, widget.picks.length);
            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              for (var i = first; i < end; i++) ...[
                if (i > first) SizedBox(width: widget.gap),
                SizedBox(
                    width: widget.size,
                    child: _revealPick(
                        p == 0 ? widget.batch : null, i - first, _tile(i))),
              ]
            ]);
          },
        ),
      ),
    ]);
  }

  Widget _tile(int index) {
    final pick = widget.picks[index];
    final play = widget.onPlay == null ? null : () => widget.onPlay!(index);
    final cover = HoverPlayCover(
      tooltip: '播放 · ${pick.audio.title}',
      compact: widget.short,
      onPlay: play,
      child: _FmArtwork(pick.audio, widget.short ? 64 : widget.size),
    );
    final labels = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(pick.audio.title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(
                fontSize: 16, height: 1.35, fontWeight: FontWeight.w600)),
        Text(pick.audio.displayArtist,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 14,
                height: 1.45,
                color: Theme.of(context).colorScheme.onSurfaceVariant)),
      ],
    );
    return Tooltip(
      message: pick.reason,
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: play,
        child: widget.short
            ? Row(children: [
                cover,
                const SizedBox(width: 10),
                Expanded(child: labels),
              ])
            : Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                cover,
                const SizedBox(height: 9),
                labels,
              ]),
      ),
    );
  }
}

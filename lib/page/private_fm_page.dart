import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/artwork_thumbnail.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/fm_learning.dart';
import 'package:coriander_player/library/fm_sound.dart';
import 'package:coriander_player/page/fm_sound_dialog.dart';
import 'package:coriander_player/library/private_fm.dart';
import 'package:coriander_player/page/page_scaffold.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:flutter/material.dart';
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

  @override
  Widget build(BuildContext context) {
    final picks = _preview ?? _player.fmQueue;
    final active = _preview == null && _player.fmQueue.isNotEmpty;
    final start = active ? _player.playlistIndex : 0;
    final scheme = Theme.of(context).colorScheme;
    return PageScaffold(
      title: '私人 FM',
      actions: [
        Row(mainAxisSize: MainAxisSize.min, children: [
          TextButton.icon(
            onPressed: _busy ? null : _sound,
            icon: const Icon(Symbols.graphic_eq),
            label: Text(switch (_pref.fmSound) {
              FmSoundMode.off => '听感',
              FmSoundMode.similar => '相似推荐',
              FmSoundMode.roam => '音乐漫游',
            }),
          ),
          TextButton.icon(
            onPressed: _busy ? null : () => _refresh(replace: true),
            icon: const Icon(Symbols.refresh),
            label: const Text('换一批'),
          ),
        ]),
      ],
      body: picks.isEmpty
          ? Center(
              child: _busy
                  ? const CircularProgressIndicator()
                  : Text(
                      _failed ? '推荐生成失败，请点击「换一批」重试' : '曲库还是空的，请先在设置中添加音乐文件夹'))
          : ListView.builder(
              key: ValueKey(picks),
              padding: const EdgeInsets.fromLTRB(8, 0, 8, 116),
              itemCount: picks.length - start + 1,
              itemBuilder: (context, i) {
                if (i == 0) {
                  return _header(context, picks, start, active);
                }
                final index = start + i - 1;
                final pick = picks[index];
                final current = active && index == start;
                return ListTile(
                  key: ValueKey((index, pick.audio.path)),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                  selected: current,
                  selectedTileColor: scheme.secondaryContainer,
                  enabled: !_busy,
                  leading: ArtworkThumbnail(image: pick.audio.cover, size: 46),
                  title: Text(
                      '${pick.audio.title}  ·  ${pick.audio.displayArtist}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis),
                  subtitle: Text(pick.reason,
                      maxLines: 1, overflow: TextOverflow.ellipsis),
                  trailing:
                      Icon(current ? Symbols.equalizer : Symbols.play_arrow),
                  onTap: () => _play(index),
                );
              },
            ),
    );
  }

  Widget _header(
      BuildContext context, List<FmPick> picks, int start, bool active) {
    final scheme = Theme.of(context).colorScheme;
    final head = picks[start].audio;
    final choice = active ? _player.fmChoice : null;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Container(
        padding: const EdgeInsets.all(18),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          gradient: LinearGradient(
              colors: [scheme.primaryContainer, scheme.surfaceContainerHigh],
              end: Alignment.bottomRight),
        ),
        child: LayoutBuilder(builder: (context, constraints) {
          final compact = constraints.maxWidth < 680;
          final hero = Row(children: [
            ArtworkThumbnail(image: head.mediumCover, size: compact ? 82 : 104),
            const SizedBox(width: 16),
            Expanded(
                child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(head.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.titleLarge),
                Text(head.displayArtist,
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                const SizedBox(height: 8),
                Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 4,
                    children: [
                      FilledButton.icon(
                        onPressed: _busy
                            ? null
                            : active
                                ? _player.nextAudio
                                : () => _play(0),
                        icon: Icon(
                            active ? Symbols.skip_next : Symbols.play_arrow),
                        label: Text(active ? '下一首' : '播放 FM'),
                      ),
                      if (active)
                        for (final more in [true, false])
                          IconButton(
                            tooltip: more ? '多推荐类似' : '减少推荐',
                            isSelected: choice ==
                                (more ? FmSignal.more : FmSignal.less),
                            onPressed:
                                _busy ? null : () => _player.rateFm(more),
                            icon: Icon(
                                more ? Symbols.thumb_up : Symbols.thumb_down),
                            selectedIcon: Icon(
                                more ? Symbols.thumb_up : Symbols.thumb_down,
                                fill: 1,
                                color: scheme.primary),
                          ),
                    ]),
              ],
            )),
          ]);
          final slider = _Exploration(
              initial: _pref.fmExploration,
              enabled: !_busy,
              onChanged: (value) {
                _pref.fmExploration = value;
                _refresh();
              });
          return compact
              ? Column(children: [hero, const SizedBox(height: 12), slider])
              : Row(children: [
                  Expanded(child: hero),
                  const SizedBox(width: 24),
                  Expanded(child: slider)
                ]);
        }),
      ),
      if (_busy) const LinearProgressIndicator(),
      Padding(
          padding: const EdgeInsets.fromLTRB(8, 12, 4, 4),
          child: Row(children: [
            Expanded(
                child: Text(
                    switch (choice) {
                      FmSignal.more => '已反馈 · 多推荐类似',
                      FmSignal.less => '已反馈 · 减少推荐',
                      FmSignal.favorite => '已收藏 · 用于下次推荐',
                      _ => active ? 'FM 队列 · 自动续播' : '本次推荐 · ${picks.length} 首',
                    },
                    style: Theme.of(context).textTheme.titleMedium)),
            if (_player.fmQueue.isNotEmpty)
              TextButton(
                  onPressed: _busy
                      ? null
                      : active
                          ? _player.stopFm
                          : () => setState(() => _preview = null),
                  child: Text(active ? '停止自动推荐' : '返回 FM 队列')),
          ])),
    ]);
  }
}

class _Exploration extends StatefulWidget {
  const _Exploration(
      {required this.initial, required this.enabled, required this.onChanged});
  final int initial;
  final bool enabled;
  final ValueChanged<int> onChanged;

  @override
  State<_Exploration> createState() => _ExplorationState();
}

class _ExplorationState extends State<_Exploration> {
  late double _value = widget.initial.toDouble();

  @override
  Widget build(BuildContext context) => Column(children: [
        Text('探索度 ${_value.round()}%',
            style: Theme.of(context).textTheme.titleMedium),
        Row(children: [
          const Text('熟悉'),
          Expanded(
              child: Slider(
            value: _value,
            max: 100,
            divisions: 20,
            onChanged:
                widget.enabled ? (v) => setState(() => _value = v) : null,
            onChangeEnd: (v) {
              if (v.round() != widget.initial) widget.onChanged(v.round());
            },
          )),
          const Text('惊喜'),
        ]),
      ]);
}

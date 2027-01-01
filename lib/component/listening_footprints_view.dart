import 'package:coriander_player/component/artwork_thumbnail.dart';
import 'package:coriander_player/component/listening_calendar.dart';
import 'package:coriander_player/component/listening_duration_chart.dart';
import 'package:coriander_player/component/save_playlist_dialog.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/listening_footprints.dart';
import 'package:coriander_player/library/listening_report.dart';
import 'package:coriander_player/play_service/playback_history_service.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

class ListeningFootprintsView extends StatelessWidget {
  const ListeningFootprintsView(
      {super.key,
      required this.data,
      required this.range,
      required this.now,
      required this.history,
      required this.audios,
      required this.play});
  final ListeningFootprints data;
  final ReportRange range;
  final DateTime now;
  final PlaybackHistoryService history;
  final Map<String, Audio> audios;
  final ValueChanged<List<Audio>> play;

  @override
  Widget build(BuildContext context) {
    final habits = data.habits[range]!;
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final period = range.label;
    final (prior, latest) = switch (range) {
      ReportRange.week => ('上周同期', '本周'),
      ReportRange.month => ('上月同期', '本月'),
      ReportRange.year => ('前半年', '近半年'),
    };
    final old = habits.previousArtist;
    final current = habits.currentArtist;
    final preference = current == null
        ? '暂无可统计的歌手'
        : old == null
            ? '$latest听得最久的是 $current。$prior暂无歌手记录。'
            : old.toLowerCase() == current.toLowerCase()
                ? '$prior和$latest，听得最久的都是 $current。'
                : '$prior听得最久的是 $old，$latest是 $current。';
    return ListView(
        key: const PageStorageKey('listening-footprints'),
        padding: const EdgeInsets.only(top: 8, bottom: 20),
        children: [
          ListeningCalendar(data: data, open: (day) => _openDay(context, day)),
          const SizedBox(height: 18),
          if (habits.plays == 0) ...[
            Center(child: Text('$period还没有有效播放记录')),
            const SizedBox(height: 6),
            const Center(child: Text('可以切换周期，或点击日历中有颜色的日期。')),
          ] else ...[
            LayoutBuilder(builder: (_, box) {
              final chart = _Hours(habits: habits, period: period);
              final changes = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('偏好变化', style: theme.textTheme.titleLarge),
                    const SizedBox(height: 8),
                    Text(preference,
                        style: theme.textTheme.titleMedium
                            ?.copyWith(height: 1.6, color: colors.primary)),
                    const SizedBox(height: 6),
                    Text(
                        range == ReportRange.year
                            ? '按近 12 个月前后两个半年的累计时长比较'
                            : '按同期累计时长比较，统计到对应日期',
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: colors.onSurfaceVariant)),
                  ]);
              if (box.maxWidth < 795) {
                return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [chart, const SizedBox(height: 18), changes]);
              }
              return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: chart),
                    const SizedBox(width: 42),
                    Expanded(flex: 2, child: changes),
                  ]);
            }),
            const SizedBox(height: 18),
            const Divider(height: 1),
            const SizedBox(height: 14),
            Wrap(
                spacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text('音乐回忆', style: theme.textTheme.titleLarge),
                  Text('$period自动歌单 · 每份最多 20 首',
                      style: theme.textTheme.bodySmall),
                ]),
            const SizedBox(height: 12),
            LayoutBuilder(builder: (_, box) {
              final wide = box.maxWidth >= 875;
              final cards = [
                for (final kind in MemoryKind.values)
                  _MemoryCard(
                      kind: kind,
                      items: habits.mixes[kind]!,
                      period: period,
                      play: play)
              ];
              if (!wide) {
                return Column(children: [
                  for (final card in cards)
                    Padding(
                        padding: const EdgeInsets.only(bottom: 10), child: card)
                ]);
              }
              return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final (i, card) in cards.indexed) ...[
                      if (i > 0) const SizedBox(width: 14),
                      Expanded(child: card)
                    ]
                  ]);
            }),
          ]
        ]);
  }

  Future<void> _openDay(BuildContext context, ListeningDay day) async {
    var changed = false;
    void invalidate() {
      changed = true;
    }

    history.addListener(invalidate);
    try {
      final matches = await runReportBatches(
          listeningDaySteps(history.events, day.date, now),
          () => context.mounted && !changed);
      if (!context.mounted || changed || matches == null) return;
      final date = day.date;
      await showDialog<void>(
          context: context,
          builder: (dialog) => _TrackDialog(
                title: '${date.year} 年 ${date.month} 月 ${date.day} 日',
                caption:
                    '${matches.length} 次播放 · ${formatListeningDuration(day.duration)}',
                count: matches.length,
                item: (i) {
                  final event = matches[i];
                  final audio = audios[event.path];
                  final stamp = date.isUtc
                      ? event.startedAt.toUtc()
                      : event.startedAt.toLocal();
                  final time = '${_two(stamp.hour)}:${_two(stamp.minute)}';
                  return (
                    audio,
                    audio?.title ?? event.path,
                    '$time  ·  ${formatListeningDuration(event.listened)}'
                  );
                },
                play: play,
              ));
    } finally {
      history.removeListener(invalidate);
    }
  }
}

String _two(int n) => n.toString().padLeft(2, '0');

class _Hours extends StatelessWidget {
  const _Hours({required this.habits, required this.period});
  final ListeningHabits habits;
  final String period;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final peak = habits.peakHour;
    final max = habits.hourly[peak];
    final label = switch (peak) {
      < 6 => '凌晨',
      < 9 => '清晨',
      < 12 => '上午',
      < 14 => '午间',
      < 18 => '下午',
      _ => '夜间'
    };
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Wrap(
          spacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('听歌时段', style: theme.textTheme.titleLarge),
            Text(
                '$period · $label ${_two(peak)}:00–${_two(peak + 1)}:00 最多，$max 次',
                style: theme.textTheme.bodyMedium
                    ?.copyWith(color: colors.primary)),
          ]),
      const SizedBox(height: 12),
      Row(children: [
        for (final (h, count) in habits.hourly.indexed)
          Expanded(
              child: Tooltip(
                  message: '${_two(h)}:00–${_two(h + 1)}:00 开始播放 $count 次',
                  child: SizedBox(
                      height: 60,
                      child: Align(
                          alignment: Alignment.bottomCenter,
                          child: FractionallySizedBox(
                            widthFactor: .65,
                            child: Container(
                                key: ValueKey('footprints-hour-$h'),
                                height: count == 0
                                    ? 2
                                    : (count * 60 / max).clamp(3.0, 60.0),
                                decoration: BoxDecoration(
                                    color: colors.primary.withAlpha(count == 0
                                        ? 35
                                        : count == max
                                            ? 255
                                            : 136),
                                    borderRadius: BorderRadius.circular(5))),
                          ))))),
      ]),
      const SizedBox(height: 4),
      Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        for (final h in [0, 6, 12, 18, 24])
          Text('${_two(h)}:00', style: theme.textTheme.bodySmall)
      ]),
    ]);
  }
}

class _MemoryCard extends StatelessWidget {
  const _MemoryCard(
      {required this.kind,
      required this.items,
      required this.period,
      required this.play});
  final MemoryKind kind;
  final List<MemorySong> items;
  final String period;
  final ValueChanged<List<Audio>> play;

  String _note(MemorySong song) => switch (kind) {
        MemoryKind.replay => '听过 ${song.plays} 次',
        MemoryKind.reunion => '相隔 ${song.gap} 天再听',
        MemoryKind.discovery => '${song.first.month} 月 ${song.first.day} 日初见',
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final first = items.firstOrNull;
    final tracks = items.map((item) => item.audio).toList();
    final name = '$period · ${kind.label}';
    return Material(
        color: colors.surfaceContainerLow,
        borderRadius: BorderRadius.circular(16),
        child: InkWell(
            key: ValueKey('memory-${kind.name}'),
            borderRadius: BorderRadius.circular(16),
            onTap: first == null
                ? null
                : () => showDialog<void>(
                    context: context,
                    builder: (_) => _TrackDialog(
                        title: name,
                        caption: kind.description,
                        count: items.length,
                        tracks: tracks,
                        item: (index) {
                          final song = items[index];
                          return (
                            song.audio,
                            song.audio.title,
                            '${song.audio.displayArtist}  ·  ${_note(song)}'
                          );
                        },
                        play: play)),
            child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                            child: Text(kind.label,
                                style: theme.textTheme.titleMedium)),
                        if (first != null) ...[
                          Text('${items.length} 首',
                              style: theme.textTheme.bodySmall),
                          const Icon(Symbols.chevron_right, size: 18)
                        ],
                      ]),
                      const SizedBox(height: 10),
                      SizedBox(
                          height: 54,
                          child: first == null
                              ? Center(
                                  child: Text('暂无符合条件的歌曲',
                                      style: TextStyle(
                                          color: colors.onSurfaceVariant)))
                              : Row(children: [
                                  ArtworkThumbnail(
                                      image: first.audio.cover, size: 50),
                                  const SizedBox(width: 10),
                                  Expanded(
                                      child: Column(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                        Text(first.audio.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w600)),
                                        Text(_note(first),
                                            style: TextStyle(
                                                color: colors.primary,
                                                fontSize: 13)),
                                      ])),
                                  IconButton(
                                      tooltip: '播放${kind.label}',
                                      onPressed: () => play(tracks),
                                      icon: const Icon(Symbols.play_circle,
                                          fill: 1)),
                                ])),
                      const SizedBox(height: 10),
                      Text(kind.description,
                          style: theme.textTheme.bodySmall
                              ?.copyWith(color: colors.onSurfaceVariant)),
                    ]))));
  }
}

class _TrackDialog extends StatelessWidget {
  const _TrackDialog(
      {required this.title,
      required this.caption,
      required this.count,
      required this.item,
      required this.play,
      this.tracks});
  final String title, caption;
  final int count;
  final (Audio?, String, String) Function(int) item;
  final ValueChanged<List<Audio>> play;
  final List<Audio>? tracks;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final songs = tracks;
    return Dialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 24, vertical: 18),
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540, maxHeight: 590),
            child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Expanded(
                            child:
                                Text(title, style: theme.textTheme.titleLarge)),
                        IconButton(
                            tooltip: '关闭',
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Symbols.close))
                      ]),
                      Text(caption, style: theme.textTheme.bodySmall),
                      const SizedBox(height: 12),
                      Flexible(
                          child: ListView.builder(
                              shrinkWrap: true,
                              itemCount: count,
                              itemExtent: 66,
                              itemBuilder: (_, i) {
                                final (audio, name, note) = item(i);
                                return ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    enabled: audio != null,
                                    leading: ArtworkThumbnail(
                                        image: audio?.cover, size: 42),
                                    title: Text(name,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis),
                                    subtitle: Text(note,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis),
                                    trailing: audio == null
                                        ? null
                                        : const Icon(Symbols.play_arrow),
                                    onTap: audio == null
                                        ? null
                                        : () {
                                            Navigator.pop(context);
                                            play([audio]);
                                          });
                              })),
                      if (songs != null) ...[
                        const Divider(),
                        Row(
                            mainAxisAlignment: MainAxisAlignment.end,
                            children: [
                              OutlinedButton(
                                  onPressed: () async {
                                    final saved = await showSavePlaylistDialog(
                                        context, songs,
                                        suggestion: title);
                                    if (context.mounted && saved != null) {
                                      final messenger =
                                          ScaffoldMessenger.of(context);
                                      Navigator.pop(context);
                                      messenger.showSnackBar(SnackBar(
                                          content: Text('已保存歌单「$saved」')));
                                    }
                                  },
                                  child: const Text('保存为歌单')),
                              const SizedBox(width: 10),
                              FilledButton.icon(
                                  icon: const Icon(Symbols.play_arrow),
                                  label: const Text('播放全部'),
                                  onPressed: () {
                                    Navigator.pop(context);
                                    play(songs);
                                  }),
                            ]),
                      ]
                    ]))));
  }
}

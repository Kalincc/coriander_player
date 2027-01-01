import 'dart:io';

import 'package:coriander_player/component/annual_poster.dart';
import 'package:coriander_player/component/artwork_thumbnail.dart';
import 'package:coriander_player/component/listening_duration_chart.dart';
import 'package:coriander_player/component/save_playlist_dialog.dart';
import 'package:coriander_player/library/annual_report.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/listening_report.dart';
import 'package:coriander_player/play_service/playback_history_service.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

class AnnualReportPage extends StatefulWidget {
  const AnnualReportPage(
      {super.key,
      required this.history,
      required this.audios,
      required this.now,
      required this.play});
  final PlaybackHistoryService history;
  final Map<String, Audio> audios;
  final DateTime now;
  final ValueChanged<List<Audio>> play;
  @override
  State<AnnualReportPage> createState() => _AnnualReportPageState();
}

class _AnnualReportPageState extends State<AnnualReportPage> {
  final reports = <int, AnnualReport>{};
  int? selected;
  int chapter = 0;
  bool loading = true, failed = false, exporting = false;
  String? message;
  File? posterFile;
  static const chapters = ['序章', '日历', '歌单', '海报'];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final now = widget.now;
    final history = widget.history;
    final archive = history.archive;
    await Future<void>.delayed(Duration.zero);
    try {
      if (archive != null) {
        try {
          reports.addAll(await archive.read());
          failed = archive.failed;
        } catch (_) {
          failed = true;
        }
      }
      if (!mounted) return;
      // Freeze one snapshot for all chapters, including export. A song ending
      // during the review must not change the numbers between pages.
      final events = history.events.toList(growable: false);
      for (final year in [now.year, now.year - 1]) {
        if (reports.containsKey(year)) continue;
        final result = await runReportBatches(
            annualReportSteps(events, year, now, widget.audios), () => mounted);
        if (!mounted) return;
        if (result != null && result.activeDays > 0) reports[year] = result;
      }
      reports.removeWhere((year, _) => year > now.year);
      selected = reports.keys.isEmpty
          ? null
          : reports.keys.reduce((a, b) => a > b ? a : b);
    } catch (error) {
      failed = true;
      debugPrint('[annual report] $error');
      selected = reports.keys.firstOrNull;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _change(int i, {int? year}) {
    setState(() {
      chapter = i;
      if (year != null) selected = year;
      message = null;
      posterFile = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final report = reports[selected];
    final years = reports.keys.toList()..sort((a, b) => b.compareTo(a));
    return Dialog.fullscreen(
        child: Material(
            child: DecoratedBox(
                decoration: BoxDecoration(
                    gradient: RadialGradient(
                        center: const Alignment(.65, -.35),
                        radius: 1.05,
                        colors: [
                      Color.alphaBlend(
                          colors.primary.withAlpha(40), colors.surface),
                      colors.surface
                    ])),
                child: SafeArea(child: LayoutBuilder(builder: (_, box) {
                  final small = box.maxWidth < 740;
                  return Padding(
                      padding: EdgeInsets.symmetric(
                          horizontal: small ? 18 : 44,
                          vertical: box.maxHeight < 560 ? 6 : 18),
                      child: Column(children: [
                        Row(children: [
                          IconButton(
                              tooltip: '关闭年度报告',
                              icon: const Icon(Symbols.close),
                              onPressed: () => Navigator.pop(context)),
                          const SizedBox(width: 10),
                          Text('年度听歌报告', style: theme.textTheme.titleMedium),
                          const Spacer(),
                          if (years.isNotEmpty)
                            PopupMenuButton<int>(
                                tooltip: '切换年度',
                                enabled: !exporting,
                                onSelected: (y) => _change(0, year: y),
                                itemBuilder: (_) => [
                                      for (final y in years)
                                        PopupMenuItem(
                                            value: y, child: Text('$y 年'))
                                    ],
                                child: Padding(
                                    padding: const EdgeInsets.all(10),
                                    child: Row(children: [
                                      Text('${selected!} 年',
                                          style: theme.textTheme.titleMedium),
                                      const Icon(Symbols.arrow_drop_down)
                                    ]))),
                        ]),
                        if (failed)
                          Text('部分年度数据加载失败，仅展示可用记录。',
                              style: TextStyle(color: colors.error)),
                        Expanded(
                            child: Center(
                                child: ConstrainedBox(
                                    constraints:
                                        const BoxConstraints(maxWidth: 1060),
                                    child: loading
                                        ? const Text('正在整理年度记录…')
                                        : report == null
                                            ? const Text('还没有有效的年度听歌记录')
                                            : AnimatedSwitcher(
                                                duration: MediaQuery
                                                        .disableAnimationsOf(
                                                            context)
                                                    ? Duration.zero
                                                    : const Duration(
                                                        milliseconds: 220),
                                                child: KeyedSubtree(
                                                    key: ValueKey(
                                                        (selected, chapter)),
                                                    child: switch (chapter) {
                                                      0 =>
                                                        _intro(report, small),
                                                      1 => _calendar(
                                                          report, small),
                                                      2 => _songs(report),
                                                      _ =>
                                                        _poster(report, small)
                                                    }))))),
                        if (message != null)
                          Padding(
                              padding: const EdgeInsets.only(top: 4),
                              child: SelectableText(message!,
                                  maxLines: 2,
                                  textAlign: TextAlign.center,
                                  style: theme.textTheme.bodySmall)),
                        if (report != null)
                          Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                IconButton(
                                    tooltip: '上一页',
                                    onPressed: chapter == 0 || exporting
                                        ? null
                                        : () => _change(chapter - 1),
                                    icon: const Icon(Symbols.chevron_left)),
                                for (final (i, label) in chapters.indexed)
                                  TextButton(
                                      onPressed:
                                          exporting ? null : () => _change(i),
                                      style: TextButton.styleFrom(
                                          minimumSize:
                                              Size(small ? 52 : 86, 42),
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8),
                                          backgroundColor: i == chapter
                                              ? colors.primary
                                              : Colors.transparent,
                                          foregroundColor: i == chapter
                                              ? colors.onPrimary
                                              : colors.onSurfaceVariant),
                                      child: Text(small
                                          ? label
                                          : '0${i + 1}   $label')),
                                IconButton(
                                    tooltip: '下一页',
                                    onPressed: chapter == 3 || exporting
                                        ? null
                                        : () => _change(chapter + 1),
                                    icon: const Icon(Symbols.chevron_right))
                              ])
                      ]));
                })))));
  }

  TextStyle _headline(double size) => TextStyle(
      fontFamily: 'STZhongsong',
      fontFamilyFallback: const ['SimSun', 'Microsoft YaHei'],
      fontSize: size,
      height: 1.27,
      color: Theme.of(context).colorScheme.onSurface);

  Widget _intro(AnnualReport r, bool small) {
    final theme = Theme.of(context);
    final colors = theme.colorScheme;
    final first = r.songs.first;
    final cover = widget.audios[first.path];
    final words =
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('${r.year}   /   我的音乐年鉴',
          style: theme.textTheme.titleMedium
              ?.copyWith(color: colors.primary, letterSpacing: 2)),
      SizedBox(height: small ? 12 : 22),
      Text('这一年，音乐陪伴了你', style: _headline(small ? 23 : 30)),
      const SizedBox(height: 8),
      FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(formatListeningDuration(r.duration),
              style:
                  _headline(small ? 48 : 68).copyWith(color: colors.primary))),
      SizedBox(height: small ? 10 : 18),
      Text(
          '${r.activeDays} 个听歌日    ·    ${r.songCount} 首歌    ·    ${r.artistCount} 位歌手',
          style: theme.textTheme.titleMedium),
      SizedBox(height: small ? 14 : 30),
      Text('有效播放 ${r.plays} 次，按本机保留的记录统计。', style: theme.textTheme.bodyMedium),
      const SizedBox(height: 6),
      Text('记录范围  ${r.span}', style: theme.textTheme.bodySmall),
    ]);
    final disc = LayoutBuilder(builder: (_, box) {
      final size = box.maxWidth.clamp(0.0, small ? 184.0 : 396.0);
      return Column(children: [
        SizedBox.square(
            dimension: size,
            child: CustomPaint(
                painter: _Disc(colors),
                child: Center(
                    child: ClipOval(
                        child: ArtworkThumbnail(
                            image: cover?.mediumCover,
                            size: size * .58,
                            placeholder: ColoredBox(
                                color: colors.primaryContainer,
                                child: Center(
                                    child: Text('${r.year}',
                                        style: _headline(32))))))))),
        SizedBox(height: small ? 12 : 20),
        Text('年度歌曲   /   ${first.plays} 次播放', style: theme.textTheme.bodySmall),
        const SizedBox(height: 5),
        Text(first.title,
            style: _headline(24), maxLines: 1, overflow: TextOverflow.ellipsis)
      ]);
    });
    return _split(words, disc, small);
  }

  Widget _split(Widget left, Widget right, bool small) {
    return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 16),
        child: small
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [left, const SizedBox(height: 26), right])
            : Row(children: [
                Expanded(flex: 11, child: left),
                const SizedBox(width: 44),
                Expanded(flex: 10, child: right)
              ]));
  }

  Widget _calendar(AnnualReport r, bool small) {
    final theme = Theme.of(context);
    final peak = r.date(r.peak);
    final hour = r.peakHour.toString().padLeft(2, '0');
    final columns = small ? 4 : 6;
    return SingleChildScrollView(
        padding: const EdgeInsets.symmetric(vertical: 20),
        child: Column(children: [
          Text(r.keyword, style: _headline(36)),
          const SizedBox(height: 10),
          Text('从 $hour:00 开始的一小时里，播放次数最多。', textAlign: TextAlign.center),
          const SizedBox(height: 28),
          ConstrainedBox(
              constraints: BoxConstraints(maxWidth: small ? 420 : 880),
              child: AspectRatio(
                  aspectRatio: small ? 1.25 : 2.8,
                  child: CustomPaint(
                      painter: YearCalendarPainter(r, theme.colorScheme,
                          theme.textTheme.bodyMedium?.fontFamily,
                          columns: columns)))),
          const SizedBox(height: 10),
          Text(
              '${peak.month} 月 ${peak.day} 日听得最久，累计 ${formatListeningDuration(Duration(milliseconds: r.days[r.peak]))}。',
              style: theme.textTheme.titleMedium
                  ?.copyWith(color: theme.colorScheme.primary),
              textAlign: TextAlign.center),
          const SizedBox(height: 8),
          Text('每月从左到右为周一至周日，颜色越深，收听时间越长。',
              textAlign: TextAlign.center, style: theme.textTheme.bodySmall)
        ]));
  }

  Widget _songs(AnnualReport r) {
    final theme = Theme.of(context);
    final tracks = [
      for (final s in r.songs)
        if (widget.audios[s.path] != null) widget.audios[s.path]!
    ];
    void play(List<Audio> songs) {
      Navigator.pop(context);
      widget.play(songs);
    }

    return ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 780),
        child: ListView(
            key: ValueKey(r.year),
            shrinkWrap: true,
            padding: const EdgeInsets.symmetric(vertical: 14),
            children: [
              Text('${r.year} 年度歌单', style: _headline(32)),
              const SizedBox(height: 10),
              Text(
                  '年度歌手   ${r.artist.isEmpty ? '暂无记录' : r.artist}     ·     年度专辑   ${r.album.isEmpty ? '暂无记录' : r.album}',
                  style: theme.textTheme.titleMedium),
              const SizedBox(height: 16),
              Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                        onPressed: tracks.isEmpty ? null : () => play(tracks),
                        icon: const Icon(Symbols.play_arrow),
                        label: const Text('播放年度歌单')),
                    OutlinedButton(
                        onPressed: tracks.isEmpty
                            ? null
                            : () async {
                                final name = await showSavePlaylistDialog(
                                    context, tracks,
                                    suggestion: '${r.year} 年度歌单');
                                if (mounted && name != null) {
                                  setState(() => message = '已保存歌单「$name」');
                                }
                              },
                        child: const Text('保存为歌单')),
                    Text(
                        '按听歌时长排序   ·   可播放 ${tracks.length} / ${r.songs.length} 首',
                        style: theme.textTheme.bodySmall)
                  ]),
              const SizedBox(height: 12),
              const Divider(),
              for (final (index, song) in r.songs.indexed)
                Builder(builder: (_) {
                  final audio = widget.audios[song.path];
                  return ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Row(mainAxisSize: MainAxisSize.min, children: [
                        Text((index + 1).toString().padLeft(2, '0'),
                            style: theme.textTheme.titleMedium
                                ?.copyWith(color: theme.colorScheme.primary)),
                        const SizedBox(width: 14),
                        ArtworkThumbnail(image: audio?.cover, size: 42)
                      ]),
                      title: Text(song.title,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      subtitle: Text(audio == null ? '曲库中已找不到这首歌' : song.artist,
                          maxLines: 1, overflow: TextOverflow.ellipsis),
                      trailing: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            Text(
                                formatListeningDuration(
                                    Duration(milliseconds: song.listenedMs)),
                                style: theme.textTheme.bodyMedium),
                            Text('${song.plays} 次',
                                style: theme.textTheme.bodySmall),
                          ]),
                      enabled: audio != null,
                      onTap: audio == null ? null : () => play([audio]));
                })
            ]));
  }

  Widget _poster(AnnualReport r, bool small) {
    final theme = Theme.of(context);
    final poster = AnnualPoster(
        r, theme.colorScheme, theme.textTheme.bodyMedium?.fontFamily);
    final preview = Center(
        child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 360),
            child: AspectRatio(
                aspectRatio: .75, child: CustomPaint(painter: poster))));
    final copy =
        Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text('留住这一年', style: _headline(36)),
      const SizedBox(height: 14),
      Text('用一张海报收藏 ${r.year} 年的听歌日历和年度最爱。'),
      const SizedBox(height: 6),
      const Text('1080 × 1440  ·  PNG  ·  仅保存在本机'),
      const SizedBox(height: 26),
      FilledButton(
          onPressed: exporting
              ? null
              : () async {
                  setState(() {
                    exporting = true;
                    message = null;
                  });
                  try {
                    final file =
                        await poster.export(widget.history.store.directory);
                    if (mounted) {
                      setState(() {
                        posterFile = file;
                        message = '已保存到 ${file.path}';
                      });
                    }
                  } catch (_) {
                    if (mounted) {
                      setState(() => message = '海报保存失败，请检查可用空间和文件夹权限后重试。');
                    }
                  } finally {
                    if (mounted) setState(() => exporting = false);
                  }
                },
          child: Text(exporting ? '正在导出…' : '导出 PNG 海报')),
      if (posterFile != null)
        TextButton(
            onPressed: () async {
              try {
                await Process.start('explorer.exe', [posterFile!.parent.path],
                    mode: ProcessStartMode.detached);
              } catch (_) {
                if (mounted) {
                  setState(() => message = '请手动打开 ${posterFile!.parent.path}');
                }
              }
            },
            child: const Text('打开所在文件夹'))
    ]);
    return _split(copy, preview, small);
  }
}

class _Disc extends CustomPainter {
  const _Disc(this.colors);
  final ColorScheme colors;
  @override
  void paint(Canvas canvas, Size size) =>
      paintRecord(canvas, size.center(Offset.zero), size.width / 2, colors);
  @override
  bool shouldRepaint(_Disc old) => old.colors != colors;
}

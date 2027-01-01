import 'dart:async';
import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/component/artwork_thumbnail.dart';
import 'package:coriander_player/component/listening_duration_chart.dart';
import 'package:coriander_player/component/listening_footprints_view.dart';
import 'package:coriander_player/library/listening_footprints.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/listening_report.dart';
import 'package:coriander_player/library/playback_history_models.dart';
import 'package:coriander_player/page/annual_report_page.dart';
import 'package:coriander_player/page/page_scaffold.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_history_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

class ListeningReportPage extends StatefulWidget {
  const ListeningReportPage({
    super.key,
    this.historyService,
    this.audios,
    this.now,
    this.playback,
  });

  final PlaybackHistoryService? historyService;
  final Iterable<Audio>? audios;
  final DateTime Function()? now;
  final PlaybackService? playback;

  @override
  State<ListeningReportPage> createState() => _ListeningReportPageState();
}

class _ListeningReportPageState extends State<ListeningReportPage> {
  ReportRange _range = ReportRange.week;
  bool _byPlays = false, _onlyPeriod = false;
  int _tab = 0;
  _ReportMetadata? _metadata;
  int? _metadataRevision;
  PlaybackHistoryService? _history;
  final _reports = <ReportRange, ListeningReport>{};
  DateTime? _day;
  Timer? _midnight;
  bool _visible = false;

  Future<ListeningReport?>? _pending;
  Object? _job;
  bool _showFootprints = false;
  ListeningFootprints? _footprints;
  Future<ListeningFootprints?>? _footprintJob;

  void _clearReports() {
    _reports.clear();
    _footprints = null;
  }

  Future<ListeningFootprints?> _loadFootprints(Iterable<Audio> audios,
      PlaybackHistoryService history, DateTime now) async {
    final job = _job = Object();
    final revision = _metadataRevision;
    bool active() =>
        mounted &&
        _visible &&
        job == _job &&
        revision == AudioLibrary.revision.value;
    await Future<void>.delayed(Duration.zero);
    if (!active()) return null;
    final data = _metadata ??
        await runReportBatches(_ReportMetadata.steps(audios), active);
    if (data == null || !active()) return null;
    if (_metadata == null) setState(() => _metadata = data);
    final result = await runReportBatches(
        listeningFootprintSteps(history.events, now, data.audiosByPath),
        active);
    if (result == null || !active()) return null;
    _footprints = result;
    return result;
  }

  void _cancelWork() {
    _job = null;
    _pending = null;
    _footprintJob = null;
  }

  Future<ListeningReport?> _calculate(Iterable<Audio> audios,
      List<PlaybackHistoryEvent> events, ReportPeriod period) async {
    final job = _job = Object();
    final revision = _metadataRevision;
    bool active() =>
        mounted &&
        _visible &&
        job == _job &&
        revision == AudioLibrary.revision.value;
    await Future<void>.delayed(Duration.zero);
    if (!active()) return null;
    final data = _metadata ??
        await runReportBatches(_ReportMetadata.steps(audios), active);
    if (data == null || !active()) return null;
    if (_metadata == null) setState(() => _metadata = data);
    final report = await runReportBatches(
        listeningReportSteps(events, period, data.audiosByPath), active);
    if (report == null || !active()) return null;
    _reports[_range] = report;
    return report;
  }

  void _invalidate() {
    _cancelWork();
    _clearReports();
    if (_visible) setState(() {});
  }

  @override
  void didUpdateWidget(ListeningReportPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.audios != oldWidget.audios) {
      _metadata = null;
      _cancelWork();
      _clearReports();
    }
    if (widget.now != oldWidget.now) _day = null;
  }

  @override
  void dispose() {
    _midnight?.cancel();
    _history?.removeListener(_invalidate);
    super.dispose();
  }

  void _play(List<Audio> tracks) {
    if (tracks.isNotEmpty) {
      (widget.playback ?? PlayService.instance.playbackService).play(0, tracks);
    }
  }

  @override
  Widget build(BuildContext context) {
    _visible = TickerMode.of(context);
    if (!_visible) {
      _cancelWork();
      _midnight?.cancel();
      _midnight = null;
      return const SizedBox.shrink();
    }
    final library = AudioLibrary.watch(context);
    final history =
        widget.historyService ?? PlayService.instance.playbackHistoryService;
    if (_history != history) {
      _history?.removeListener(_invalidate);
      _history = history;
      history?.addListener(_invalidate);
      _cancelWork();
      _clearReports();
    }
    if (history == null) {
      return const PageScaffold(
          title: '听歌报告', actions: [], body: Center(child: Text('听歌报告暂不可用')));
    }
    final now = (widget.now ?? DateTime.now)();
    final day = DateUtils.dateOnly(now);
    if (_day != day) {
      _day = day;
      _cancelWork();
      _clearReports();
      _midnight?.cancel();
      _midnight = null;
    }
    if (widget.now == null) {
      _midnight ??= Timer(
          DateTime(now.year, now.month, now.day + 1).difference(now),
          _invalidate);
    }
    if (_metadataRevision != AudioLibrary.revision.value) {
      _metadataRevision = AudioLibrary.revision.value;
      _metadata = null;
      _cancelWork();
      _clearReports();
    }
    final period = _range.period(now);
    final audios = widget.audios ?? library.audioCollection;
    if (_showFootprints) {
      if (_footprints == null) {
        _footprintJob ??= _loadFootprints(audios, history, now);
      }
    } else if (!_reports.containsKey(_range) && _pending == null) {
      final events = history.events;
      if (events.length > 4096 ||
          (_metadata == null &&
              audios is List<Audio> &&
              audios.length > 2048)) {
        _pending = _calculate(audios, events, period);
      } else {
        _metadata ??= _ReportMetadata.steps(audios).last!;
        _reports[_range] =
            buildListeningReport(events, period, _metadata!.audiosByPath);
      }
    }
    String date(DateTime d) => '${d.month} 月 ${d.day} 日';
    final dates = _range == ReportRange.year
        ? '${period.start.year} 年 ${date(period.start)} — ${now.year} 年 ${date(now)}'
        : '${date(period.start)} — ${date(now)}';
    final metadata = _metadata;
    void openAnnual() {
      showDialog<void>(
          context: context,
          builder: (_) => AnnualReportPage(
              history: history,
              audios: metadata!.audiosByPath,
              now: (widget.now ?? DateTime.now)(),
              play: _play));
    }

    final switchLabel = _showFootprints ? '返回概览' : '足迹与回忆';
    final switchIcon = Icon(
        _showFootprints ? Symbols.arrow_back : Symbols.calendar_month,
        size: 19);
    void switchPage() => setState(() {
          _cancelWork();
          _showFootprints = !_showFootprints;
        });
    return LayoutBuilder(builder: (_, box) {
      final narrow = box.maxWidth < 760;
      String shortDate(DateTime d) => _range == ReportRange.year
          ? '${d.year % 100}.${d.month}.${d.day}'
          : '${d.month}.${d.day}';
      return PageScaffold(
        title: '听歌报告',
        subtitle:
            narrow ? '${shortDate(period.start)} – ${shortDate(now)}' : dates,
        actions: [
          Row(mainAxisSize: MainAxisSize.min, children: [
            if (narrow)
              IconButton(
                  tooltip: '年度报告',
                  onPressed: metadata == null ? null : openAnnual,
                  icon: const Icon(Symbols.library_music, size: 19))
            else
              TextButton(
                  onPressed: metadata == null ? null : openAnnual,
                  child: const Text('年度报告')),
            if (narrow)
              IconButton(
                  tooltip: switchLabel, onPressed: switchPage, icon: switchIcon)
            else
              TextButton.icon(
                  onPressed: switchPage,
                  icon: switchIcon,
                  label: Text(switchLabel)),
            const SizedBox(width: 8),
            for (final range in ReportRange.values)
              Padding(
                  padding: const EdgeInsets.only(left: 5),
                  child: ChoiceChip(
                    label: Text(range.label),
                    showCheckmark: false,
                    selected: _range == range,
                    onSelected: (_) {
                      if (range != _range) {
                        setState(() {
                          if (!_showFootprints) _cancelWork();
                          _range = range;
                        });
                      }
                    },
                  )),
          ]),
        ],
        body: _showFootprints
            ? _footprintBody(history, now)
            : _pending == null
                ? _content(_reports[_range]!, history)
                : FutureBuilder<ListeningReport?>(
                    key: ValueKey((_range, _metadataRevision)),
                    future: _pending,
                    builder: (_, snapshot) {
                      if (snapshot.hasError) {
                        return Center(
                            child: TextButton(
                                onPressed: _invalidate,
                                child: const Text('报告加载失败，点击重试')));
                      }
                      if (snapshot.data == null || _metadata == null) {
                        return const Center(child: Text('正在整理听歌记录…'));
                      }
                      return _content(snapshot.data!, history);
                    }),
      );
    });
  }

  Widget _footprintBody(PlaybackHistoryService history, DateTime now) {
    Widget view(ListeningFootprints data) => ListeningFootprintsView(
        data: data,
        range: _range,
        now: now,
        history: history,
        audios: _metadata!.audiosByPath,
        play: _play);
    if (_footprintJob == null) return view(_footprints!);
    return FutureBuilder<ListeningFootprints?>(
        future: _footprintJob,
        builder: (_, snapshot) {
          if (snapshot.hasError) {
            return Center(
                child: TextButton(
                    onPressed: _invalidate, child: const Text('足迹加载失败，点击重试')));
          }
          if (snapshot.connectionState != ConnectionState.done ||
              snapshot.data == null) {
            return const Center(child: Text('正在整理听歌足迹…'));
          }
          return view(snapshot.data!);
        });
  }

  Widget _content(ListeningReport report, PlaybackHistoryService history) {
    final data = _metadata!;
    final songs = _byPlays ? report.songsByPlays : report.songRanks;
    final queue =
        songs.map((r) => data.audiosByPath[r.key]).whereType<Audio>().toList();
    return ListView(
      key: const PageStorageKey('listening-report'),
      padding: const EdgeInsets.only(top: 8, bottom: 22),
      children: [
        if (report.qualifiedPlayCount == 0)
          const Padding(
              padding: EdgeInsets.symmetric(vertical: 48),
              child: Column(children: [
                Text('这个周期还没有有效播放记录'),
                SizedBox(height: 8),
                Text('听满 30 秒或半首歌后，切歌或播完即可计入。')
              ]))
        else ...[
          _Summary(report: report, metadata: data),
          const SizedBox(height: 16),
          ListeningTrendChart(
              range: _range,
              buckets: report.trend,
              byPlays: _byPlays,
              onChanged: (value) => setState(() => _byPlays = value)),
          const SizedBox(height: 16),
          const Divider(height: 1),
          const SizedBox(height: 10),
          _Rankings(
              report: report,
              metadata: data,
              byPlays: _byPlays,
              tab: _tab,
              onTab: (v) => setState(() => _tab = v),
              play: _play,
              onPlayAll: queue.isEmpty ? null : () => _play(queue)),
        ],
        const SizedBox(height: 22),
        const Divider(height: 1),
        Row(children: [
          Text('最近播放', style: Theme.of(context).textTheme.titleLarge),
          const Spacer(),
          FilterChip(
              label: const Text('仅本期'),
              selected: _onlyPeriod,
              onSelected: (v) => setState(() => _onlyPeriod = v)),
        ]),
        ..._recentRows(context, _onlyPeriod ? report.recent : history.recent20,
            data.audiosByPath),
      ],
    );
  }
}

Iterable<Widget> _recentRows(BuildContext context,
    List<PlaybackHistoryEvent> events, Map<String, Audio> audios) sync* {
  if (events.isEmpty) yield const Text('暂无最近播放记录');
  for (final (index, event) in events.indexed) {
    final audio = audios[event.path];
    final title = audio?.title.trim();
    yield Builder(
        builder: (context) => ListTile(
              key: ValueKey(recentHistoryItemKey(event, index)),
              contentPadding: EdgeInsets.zero,
              leading: ArtworkThumbnail(image: audio?.cover, size: 42),
              title: Text(title?.isNotEmpty == true ? title! : event.path,
                  maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text(
                  '${_formatHistoryTime(event.startedAt)}   ·   ${formatListeningDuration(event.listened)}',
                  maxLines: 1),
              onTap: audio == null
                  ? null
                  : () =>
                      context.push(app_paths.AUDIO_DETAIL_PAGE, extra: audio),
            ));
  }
}

class _Summary extends StatelessWidget {
  const _Summary({required this.report, required this.metadata});
  final ListeningReport report;
  final _ReportMetadata metadata;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final favorite = report.artistRanks.firstOrNull;
    final album = report.albumRanks.firstOrNull;
    final art = metadata.albumsByName[album?.key]?.works.firstOrNull;
    final share = report.totalListened.inMilliseconds == 0 || favorite == null
        ? 0
        : (100 *
                favorite.listened.inMilliseconds /
                report.totalListened.inMilliseconds)
            .round();
    final summary = favorite != null && share > 0
        ? '你听得最久的是 ${favorite.name}，占总时长的 $share%。'
        : '这一期，你听了 ${report.songCount} 首歌。';
    Widget stat(String id, String title, String value) => Flexible(
        child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
                key: ValueKey(id),
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(value,
                      style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                          color: colors.onSurface)),
                  Text(title,
                      style: TextStyle(
                          fontSize: 12, color: colors.onSurfaceVariant))
                ])));
    return LayoutBuilder(builder: (_, box) {
      final wide = box.maxWidth >= MediaQuery.textScalerOf(context).scale(1030);
      final short = box.maxWidth < 620;
      final stats =
          Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        stat('qualified', '有效播放', '${report.qualifiedPlayCount} 次'),
        stat('song-count', '歌曲', '${report.songCount} 首'),
        stat('artist-count', '歌手', '${report.artistCount} 位'),
        stat('album-count', '专辑', '${report.albumCount} 张'),
      ]);
      final side = short ? 74.0 : 112.0;
      return DecoratedBox(
          decoration: BoxDecoration(
              gradient: LinearGradient(colors: [
                Color.alphaBlend(colors.primary.withAlpha(21), colors.surface),
                colors.surfaceContainerLow,
                Color.alphaBlend(colors.primary.withAlpha(32), colors.surface),
              ]),
              borderRadius: BorderRadius.circular(22)),
          child: Padding(
              padding: EdgeInsets.symmetric(
                  horizontal: short ? 16 : 28, vertical: short ? 14 : 20),
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      Expanded(
                          flex: 5,
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text('总听歌时长',
                                    style: TextStyle(
                                        color: colors.onSurfaceVariant)),
                                const SizedBox(height: 3),
                                FittedBox(
                                    key: const ValueKey('total-duration'),
                                    fit: BoxFit.scaleDown,
                                    child: Text(
                                        formatListeningDuration(
                                            report.totalListened),
                                        style: TextStyle(
                                            fontFamily: 'STZhongsong',
                                            fontSize: short ? 34 : 46,
                                            height: 1.25,
                                            color: colors.primary))),
                                const SizedBox(height: 4),
                                Text(summary,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                        color: colors.onSurfaceVariant)),
                              ])),
                      if (wide)
                        Expanded(
                            flex: 5,
                            child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 14),
                                child: stats)),
                      if (art != null && album != null) ...[
                        const SizedBox(width: 14),
                        if (!short)
                          SizedBox(
                              width: wide ? 142 : 114,
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text('最常听的专辑',
                                        style: TextStyle(
                                            fontSize: 12,
                                            color: colors.onSurfaceVariant)),
                                    const SizedBox(height: 5),
                                    Text('《${album.name}》',
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        textAlign: TextAlign.end,
                                        style: const TextStyle(
                                            fontSize: 16,
                                            fontWeight: FontWeight.w600)),
                                    Text(
                                        formatListeningDuration(album.listened),
                                        style:
                                            TextStyle(color: colors.primary)),
                                  ])),
                        const SizedBox(width: 12),
                        InkWell(
                            onTap: () => context.push(
                                app_paths.ALBUM_DETAIL_PAGE,
                                extra: metadata.albumsByName[album.key]),
                            borderRadius: BorderRadius.circular(8),
                            child: SizedBox(
                                width: side * 1.28,
                                height: side,
                                child: Stack(
                                    alignment: Alignment.centerLeft,
                                    children: [
                                      Align(
                                          alignment: Alignment.centerRight,
                                          child: Container(
                                              width: side * .94,
                                              height: side * .94,
                                              decoration: const BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  gradient:
                                                      SweepGradient(colors: [
                                                    Color(0xff19191b),
                                                    Color(0xff48484b),
                                                    Color(0xff161618),
                                                    Color(0xff353538),
                                                    Color(0xff19191b)
                                                  ])))),
                                      ArtworkThumbnail(
                                          image: art.mediumCover, size: side)
                                    ]))),
                      ],
                    ]),
                    if (!wide) ...[const SizedBox(height: 12), stats],
                  ])));
    });
  }
}

class _Rankings extends StatelessWidget {
  const _Rankings(
      {required this.report,
      required this.metadata,
      required this.byPlays,
      required this.tab,
      required this.onTab,
      required this.play,
      required this.onPlayAll});
  final ListeningReport report;
  final _ReportMetadata metadata;
  final bool byPlays;
  final int tab;
  final ValueChanged<int> onTab;
  final ValueChanged<List<Audio>> play;
  final VoidCallback? onPlayAll;
  static const titles = ['歌曲 Top 10', '歌手 Top 10', '专辑 Top 10'];

  @override
  Widget build(BuildContext context) {
    final lists = byPlays
        ? [report.songsByPlays, report.artistsByPlays, report.albumsByPlays]
        : [report.songRanks, report.artistRanks, report.albumRanks];
    final theme = Theme.of(context);
    Widget section(int i, bool heading) {
      final ranks = lists[i];
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        if (heading)
          Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(titles[i], style: theme.textTheme.titleMedium)),
        if (ranks.isEmpty) const Text('暂无数据'),
        for (final (index, rank) in ranks.indexed)
          _rank(context, i, index, rank, ranks),
      ]);
    }

    return LayoutBuilder(builder: (_, box) {
      final wide = box.maxWidth >= MediaQuery.textScalerOf(context).scale(720);
      return Column(children: [
        Row(children: [
          Text('听歌排行', style: theme.textTheme.titleLarge),
          const SizedBox(width: 12),
          Expanded(
              child: Text(byPlays ? '按播放次数' : '按累计时长',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      color: theme.colorScheme.onSurfaceVariant,
                      fontSize: 13))),
          FilledButton.tonalIcon(
              onPressed: onPlayAll,
              icon: const Icon(Symbols.play_arrow, fill: 1),
              label: const Text('播放歌曲榜')),
        ]),
        const SizedBox(height: 10),
        if (wide)
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            for (var i = 0; i < 3; i++) ...[
              if (i > 0) SizedBox(width: box.maxWidth > 960 ? 32 : 16),
              Expanded(child: section(i, true))
            ]
          ])
        else ...[
          Wrap(spacing: 6, children: [
            for (var i = 0; i < 3; i++)
              ChoiceChip(
                  showCheckmark: false,
                  label: Text(titles[i]),
                  selected: tab == i,
                  onSelected: (_) => onTab(i))
          ]),
          const SizedBox(height: 6),
          section(tab, false),
        ],
      ]);
    });
  }

  Widget _rank(BuildContext context, int kind, int index, ListeningRank rank,
      List<ListeningRank> ranks) {
    final colors = Theme.of(context).colorScheme;
    final song = kind == 0 ? metadata.audiosByPath[rank.key] : null;
    final artist = kind == 1 ? metadata.artistsByName[rank.key] : null;
    final album = kind == 2 ? metadata.albumsByName[rank.key] : null;
    final target = song ?? artist ?? album;
    final path = [
      app_paths.AUDIO_DETAIL_PAGE,
      app_paths.ARTIST_DETAIL_PAGE,
      app_paths.ALBUM_DETAIL_PAGE
    ][kind];
    final name =
        album != null && ranks.where((r) => r.name == rank.name).length > 1
            ? '${rank.name} · ${album.albumArtist}'
            : rank.name;
    final prefix = ['song', 'artist', 'album'][kind];
    final prominent = index < 3;
    int metric(ListeningRank item) =>
        byPlays ? item.playCount : item.listened.inMilliseconds;
    final max = metric(ranks.first);
    final ratio = max > 0 ? (metric(rank) / max).clamp(0.0, 1.0) : 0.0;
    final duration = formatListeningDuration(rank.listened);
    final times = '${rank.playCount} 次';
    final subtitle = [
      song?.displayArtist ?? album?.albumArtist,
      byPlays ? duration : times
    ].whereType<String>().where((s) => s.isNotEmpty).join(' · ');
    void start() {
      if (song != null) {
        play([song]);
      } else if (album != null) {
        play(album.works.toList()..sort(compareAlbumTracks));
      } else if (artist != null) {
        play(artist.works);
      }
    }

    return InkWell(
        key: ValueKey('listening-chart-item-$prefix-$name'),
        onTap: target == null ? null : () => context.push(path, extra: target),
        borderRadius: BorderRadius.circular(10),
        child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 3),
            child: Row(children: [
              SizedBox(
                  width: 26,
                  child: Text((index + 1).toString().padLeft(2, '0'),
                      style: TextStyle(
                          color: prominent ? colors.primary : colors.outline,
                          fontWeight:
                              prominent ? FontWeight.bold : FontWeight.normal,
                          fontSize: 15))),
              Semantics(
                  label: '播放$name',
                  button: target != null,
                  child: InkWell(
                      key: ValueKey('report-play-$prefix-${rank.key}'),
                      onTap: target == null ? null : start,
                      borderRadius: BorderRadius.circular(kind == 1 ? 24 : 8),
                      child: ArtworkThumbnail(
                          size: 40,
                          circle: kind == 1,
                          image: artist != null
                              ? _firstAvailableArtwork(artist.works)
                              : (song ?? album?.works.firstOrNull)?.cover))),
              const SizedBox(width: 10),
              Expanded(
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                    Text(name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    DefaultTextStyle.merge(
                        style: TextStyle(
                            fontSize: 12, color: colors.onSurfaceVariant),
                        child: Row(children: [
                          Expanded(
                              child: Text(subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis)),
                          const SizedBox(width: 4),
                          Text(byPlays ? times : duration),
                        ])),
                    const SizedBox(height: 5),
                    LinearProgressIndicator(
                        key: ValueKey('listening-chart-bar-$prefix-$name'),
                        value: ratio,
                        minHeight: 3,
                        borderRadius: BorderRadius.circular(3),
                        color: colors.primary.withAlpha(prominent ? 200 : 116),
                        backgroundColor: colors.primary.withAlpha(19)),
                  ])),
            ])));
  }
}

Future<ImageProvider?> _firstAvailableArtwork(Iterable<Audio> works) async {
  for (final work in works) {
    try {
      final artwork = await work.cover;
      if (artwork != null) return artwork;
    } catch (_) {
      // Continue to the next work before falling back to the app icon.
    }
  }
  return null;
}

class _ReportMetadata {
  _ReportMetadata._(
    this.audiosByPath,
    this.artistsByName,
    this.albumsByName,
  );

  final Map<String, Audio> audiosByPath;
  final Map<String, Artist> artistsByName;
  final Map<String, Album> albumsByName;

  static Iterable<_ReportMetadata?> steps(Iterable<Audio> audios) sync* {
    final audiosByPath = <String, Audio>{};
    final artistsByName = <String, Artist>{};
    final albumsByName = <String, Album>{};
    final albumKeys = <(String, String), String>{};
    final artistLabels = <String, String>{};

    var count = 0;
    for (final audio in audios) {
      if (++count % 128 == 0) yield null;
      audiosByPath[audio.path] = audio;
      final displayArtist =
          artistLabels.putIfAbsent(audio.artist, () => audio.displayArtist);
      final artist = audio.artist.trim().isEmpty
          ? null
          : artistsByName.putIfAbsent(
              displayArtist.toLowerCase(),
              () => Artist(name: displayArtist),
            );
      final albumKey = audio.album.trim().isEmpty
          ? null
          : albumKeys.putIfAbsent(
              (audio.album, audio.effectiveAlbumArtist), () => audio.albumKey);
      final album = albumKey == null
          ? null
          : albumsByName.putIfAbsent(
              albumKey,
              () => Album(
                  name: audio.album,
                  id: albumKey,
                  albumArtist: audio.albumArtistNames.join('/')),
            );
      artist?.works.add(audio);
      album?.works.add(audio);
      if (artist != null && album != null) {
        artist.albumsMap[album.id] = album;
        album.artistsMap[artist.name] = artist;
      }
    }

    yield _ReportMetadata._(audiosByPath, artistsByName, albumsByName);
  }
}

String _formatHistoryTime(DateTime value) {
  final local = value.toLocal();
  String twoDigits(int number) => number.toString().padLeft(2, '0');
  return '${local.year}-${twoDigits(local.month)}-${twoDigits(local.day)} '
      '${twoDigits(local.hour)}:${twoDigits(local.minute)}';
}

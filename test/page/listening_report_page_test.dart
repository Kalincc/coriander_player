import 'dart:io';

import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/component/artwork_thumbnail.dart';
import 'package:coriander_player/component/side_nav.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/listening_report.dart';
import 'package:coriander_player/library/local_json_store.dart';
import 'package:coriander_player/library/playback_history_models.dart';
import 'package:coriander_player/page/listening_report_page.dart';
import 'package:coriander_player/play_service/playback_history_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/src/rust/api/system_theme.dart';
import 'package:coriander_player/src/rust/frb_generated.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  setUpAll(() {
    RustLib.initMock(api: _TestRustLibApi());
  });

  testWidgets(
    'shows the current week summary, Top 10 sections, and a selected period',
    (tester) async {
      final now = DateTime(2026, 8, 5, 14);
      final audio = _audio(path: 'D:/music/weekly.flac', title: 'Weekly song');
      final history = await _historyWithQualifiedPlay(audio, now);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListeningReportPage(
              historyService: history,
              audios: [audio],
              now: () => now,
            ),
          ),
        ),
      );

      expect(find.text('听歌报告'), findsOneWidget);
      expect(find.text('本周'), findsOneWidget);
      expect(find.text('本月'), findsOneWidget);
      expect(find.text('近12个月'), findsOneWidget);
      expect(find.text('总听歌时长'), findsOneWidget);
      expect(find.text('有效播放'), findsOneWidget);
      expect(find.text('歌曲 Top 10'), findsOneWidget);
      expect(find.text('Weekly song'), findsOneWidget);
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('total-duration')),
          matching: find.text('30秒'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('qualified')),
          matching: find.text('1 次'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('song-count')),
          matching: find.text('1 首'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('artist-count')),
          matching: find.text('1 位'),
        ),
        findsOneWidget,
      );
      expect(
        find.descendant(
          of: find.byKey(const ValueKey('album-count')),
          matching: find.text('1 张'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('本月'));
      await tester.pump();

      expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '本月'))
            .selected,
        isTrue,
      );
      await tester.scrollUntilVisible(
        find.text('歌手 Top 10'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('歌手 Top 10'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('专辑 Top 10'),
        400,
        scrollable: find.byType(Scrollable).first,
      );
      expect(find.text('专辑 Top 10'), findsOneWidget);
    },
  );

  testWidgets('uses a path fallback when report metadata is unavailable',
      (tester) async {
    final now = DateTime(2026, 8, 5, 14);
    final audio = _audio(path: 'D:/music/missing.flac', title: 'Missing song');
    final history = await _historyWithQualifiedPlay(audio, now);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListeningReportPage(
            historyService: history,
            audios: const [],
            now: () => now,
          ),
        ),
      ),
    );

    expect(find.text('D:/music/missing.flac'), findsOneWidget);
    expect(
      tester
          .widget<InkWell>(
            find.byKey(const ValueKey(
                'listening-chart-item-song-D:/music/missing.flac')),
          )
          .onTap,
      isNull,
    );
  });

  testWidgets('shows no data for this week then rebuilds for this month',
      (tester) async {
    final now = DateTime(2026, 8, 5, 14);
    final audio = _audio(path: 'D:/music/month.flac', title: 'Month-only song');
    final history = await _historyWithQualifiedPlay(
      audio,
      DateTime(2026, 8, 1, 14),
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListeningReportPage(
            historyService: history,
            audios: [audio],
            now: () => now,
          ),
        ),
      ),
    );

    expect(find.text('这个周期还没有有效播放记录'), findsOneWidget);
    expect(find.text('歌曲 Top 10'), findsNothing);

    await tester.tap(find.text('本月'));
    await tester.pump();

    expect(find.text('这个周期还没有有效播放记录'), findsNothing);
    expect(find.text('歌曲 Top 10'), findsOneWidget);
    expect(find.text('Month-only song'), findsOneWidget);
    expect(find.text('1 次'), findsWidgets);
  });

  testWidgets('shows the twenty most recent plays with detail navigation only',
      (tester) async {
    final now = DateTime(2026, 8, 5, 14);
    final history = PlaybackHistoryService(
      store: _MemoryStore(),
      now: () => now,
    );
    final audios = List.generate(
      21,
      (index) => _audio(
        path: 'D:/music/recent-$index.flac',
        title: 'Recent $index',
      ),
    );
    for (var index = 0; index < audios.length; index++) {
      history.startSession(
        audios[index],
        startedAt: DateTime(2026, 8, 5, 10, index),
      );
      history.recordPosition(const Duration(seconds: 30));
      await history.endSession();
    }

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListeningReportPage(
            historyService: history,
            audios: audios,
            now: () => now,
          ),
        ),
      ),
    );

    await tester.scrollUntilVisible(
      find.text('最近播放'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('最近播放'), findsOneWidget);
    expect(
      find.byKey(
        ValueKey(
          recentHistoryItemKey(
            PlaybackHistoryEvent(
              path: 'D:/music/recent-20.flac',
              startedAt: DateTime(2026, 8, 5, 10, 20),
              listened: const Duration(seconds: 30),
              qualified: true,
            ),
            0,
          ),
        ),
      ),
      findsOneWidget,
    );
    expect(
      find.byKey(
        ValueKey(
          recentHistoryItemKey(
            PlaybackHistoryEvent(
              path: 'D:/music/recent-0.flac',
              startedAt: DateTime(2026, 8, 5, 10),
              listened: const Duration(seconds: 30),
              qualified: true,
            ),
            20,
          ),
        ),
      ),
      findsNothing,
    );
    expect(
      tester
          .widget<ListTile>(
            find.byKey(
              ValueKey(
                recentHistoryItemKey(
                  PlaybackHistoryEvent(
                    path: 'D:/music/recent-20.flac',
                    startedAt: DateTime(2026, 8, 5, 10, 20),
                    listened: const Duration(seconds: 30),
                    qualified: true,
                  ),
                  0,
                ),
              ),
            ),
          )
          .onTap,
      isNotNull,
    );
  });

  testWidgets('uses artwork thumbnails for every report rank and recent play',
      (tester) async {
    final now = DateTime(2026, 8, 5, 14);
    final audio = _CoverAudio(
      path: 'D:/music/artwork.flac',
      title: 'Artwork song',
      coverImage: const AssetImage('app_icon.ico'),
    );
    final history = await _historyWithQualifiedPlay(audio, now);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListeningReportPage(
            historyService: history,
            audios: [audio],
            now: () => now,
          ),
        ),
      ),
    );

    expect(
      find.descendant(
        of: find
            .byKey(const ValueKey('listening-chart-item-song-Artwork song')),
        matching: find.byType(ArtworkThumbnail),
      ),
      findsOneWidget,
    );
    expect(
      tester
          .widget<ArtworkThumbnail>(
            find.descendant(
              of: find.byKey(
                  const ValueKey('listening-chart-item-song-Artwork song')),
              matching: find.byType(ArtworkThumbnail),
            ),
          )
          .image,
      isNotNull,
    );

    await tester.scrollUntilVisible(
      find.text('Test artist'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.descendant(
        of: find
            .byKey(const ValueKey('listening-chart-item-artist-Test artist')),
        matching: find.byType(ArtworkThumbnail),
      ),
      findsOneWidget,
    );

    await tester.scrollUntilVisible(
      find.text('Test album'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.descendant(
        of: find.byKey(const ValueKey('listening-chart-item-album-Test album')),
        matching: find.byType(ArtworkThumbnail),
      ),
      findsOneWidget,
    );

    final event = PlaybackHistoryEvent(
      path: audio.path,
      startedAt: now,
      listened: const Duration(seconds: 30),
      qualified: true,
    );
    final recentItem = find.byKey(ValueKey(recentHistoryItemKey(event, 0)));
    await tester.scrollUntilVisible(
      recentItem,
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      find.descendant(of: recentItem, matching: find.byType(ArtworkThumbnail)),
      findsOneWidget,
    );
  });

  testWidgets('scales horizontal rank bars to cumulative listening duration',
      (tester) async {
    final now = DateTime(2026, 8, 5, 14);
    final leader = _audio(
      path: 'D:/music/leader.flac',
      title: 'Chart leader',
    );
    final follower = _audio(
      path: 'D:/music/follower.flac',
      title: 'Chart follower',
    );
    final history = await _historyWithQualifiedPlays(
      [leader, leader, follower],
      now,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListeningReportPage(
            historyService: history,
            audios: [leader, follower],
            now: () => now,
          ),
        ),
      ),
    );

    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(const ValueKey('listening-chart-bar-song-Chart leader')),
          )
          .value,
      closeTo(1, 0.01),
    );
    expect(
      tester
          .widget<LinearProgressIndicator>(
            find.byKey(
                const ValueKey('listening-chart-bar-song-Chart follower')),
          )
          .value,
      closeTo(.5, 0.01),
    );
  });

  testWidgets('renders only ten song ranks when more songs are available',
      (tester) async {
    final now = DateTime(2026, 8, 5, 14);
    final audios = List.generate(
      11,
      (index) => _audio(
        path: 'D:/music/$index.flac',
        title: 'Song $index',
      ),
    );
    final history = await _historyWithQualifiedPlays(
      [
        for (final audio in audios.take(10)) ...[audio, audio],
        audios.last,
      ],
      now,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListeningReportPage(
            historyService: history,
            audios: audios,
            now: () => now,
          ),
        ),
      ),
    );

    for (var index = 0; index < 10; index++) {
      expect(
        find.byKey(ValueKey('listening-chart-item-song-Song $index')),
        findsOneWidget,
      );
    }
    expect(
      find.byKey(const ValueKey('listening-chart-item-song-Song 10')),
      findsNothing,
    );
  });

  testWidgets('uses injected metadata for artist and album detail targets',
      (tester) async {
    final now = DateTime(2026, 8, 5, 14);
    final audio = _audio(path: 'D:/music/detail.flac', title: 'Detail song');
    final history = await _historyWithQualifiedPlay(audio, now);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ListeningReportPage(
            historyService: history,
            audios: [audio],
            now: () => now,
          ),
        ),
      ),
    );

    await tester.scrollUntilVisible(
      find.text('Test artist'),
      400,
      scrollable: find.byType(Scrollable).first,
    );

    expect(
      tester
          .widget<InkWell>(find
              .byKey(const ValueKey('listening-chart-item-artist-Test artist')))
          .onTap,
      isNotNull,
    );

    await tester.scrollUntilVisible(
      find.text('Test album'),
      400,
      scrollable: find.byType(Scrollable).first,
    );
    expect(
      tester
          .widget<InkWell>(find
              .byKey(const ValueKey('listening-chart-item-album-Test album')))
          .onTap,
      isNotNull,
    );
  });

  testWidgets('same-name album bars have distinct artists and detail targets',
      (tester) async {
    final now = DateTime(2026, 8, 5, 14);
    final first = _audio(path: 'D:/music/a.flac', title: 'First')
      ..artist = 'Artist A';
    final second = _audio(path: 'D:/music/b.flac', title: 'Second')
      ..artist = 'Artist B';
    final history = await _historyWithQualifiedPlays([first, second], now);
    Album? selected;
    final router = GoRouter(
      initialLocation: app_paths.LISTENING_REPORT_PAGE,
      routes: [
        GoRoute(
          path: app_paths.LISTENING_REPORT_PAGE,
          builder: (_, __) => Scaffold(
              body: ListeningReportPage(
                  historyService: history,
                  audios: [first, second],
                  now: () => now)),
        ),
        GoRoute(
            path: app_paths.ALBUM_DETAIL_PAGE,
            builder: (_, state) {
              selected = state.extra as Album;
              return const Text('Album destination');
            }),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('Test album · Artist B'), 400,
        scrollable: find.byType(Scrollable).first);
    await tester.pumpAndSettle();
    expect(find.text('Test album · Artist A'), findsOneWidget);
    await tester.tap(find.text('Test album · Artist B'));
    await tester.pumpAndSettle();
    expect(selected!.works, [same(second)]);
    expect(selected!.id, second.albumKey);
    expect(tester.takeException(), isNull);
  });

  testWidgets('tapping a song rank navigates only to its detail route',
      (tester) async {
    final now = DateTime(2026, 8, 5, 14);
    final audio = _audio(path: 'D:/music/navigation.flac', title: 'Navigate');
    final history = await _historyWithQualifiedPlay(audio, now);
    final router = GoRouter(
      initialLocation: app_paths.LISTENING_REPORT_PAGE,
      routes: [
        GoRoute(
          path: app_paths.LISTENING_REPORT_PAGE,
          builder: (context, state) => Scaffold(
            body: ListeningReportPage(
              historyService: history,
              audios: [audio],
              now: () => now,
            ),
          ),
        ),
        GoRoute(
          path: app_paths.AUDIO_DETAIL_PAGE,
          builder: (context, state) => const Scaffold(
            body: Text('audio detail route'),
          ),
        ),
      ],
    );

    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.ensureVisible(
        find.byKey(const ValueKey('listening-chart-item-song-Navigate')));
    await tester.pumpAndSettle();
    await tester
        .tap(find.byKey(const ValueKey('listening-chart-item-song-Navigate')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));

    expect(find.text('audio detail route'), findsOneWidget);
  });

  testWidgets(
      'rank covers and song chart play only on demand in the chosen order',
      (tester) async {
    final now = DateTime(2026, 8, 5, 14);
    final a = _audio(path: 'a', title: 'Long');
    final b = _audio(path: 'b', title: 'Frequent');
    final history = await _historyWithQualifiedPlays([b, b], now);
    history.startSession(a);
    history.recordPosition(const Duration(seconds: 120));
    await history.endSession();
    final player = _ReportPlayer();
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ListeningReportPage(
                historyService: history,
                audios: [a, b],
                now: () => now,
                playback: player))));
    await tester.tap(find.text('次数'));
    await tester.pumpAndSettle();
    expect(player.calls, isEmpty);
    final play = find.text('播放歌曲榜');
    await tester.ensureVisible(play);
    await tester.pumpAndSettle();
    await tester.tap(play);
    expect(player.calls.single, [b, a]);
    final cover = find.byKey(const ValueKey('report-play-song-a'));
    await tester.ensureVisible(cover);
    await tester.pumpAndSettle();
    await tester.tap(cover);
    expect(player.calls.last, [a]);
    expect(player.calls, hasLength(2));
    expect(find.byTooltip('Long'), findsNothing);
  });

  testWidgets(
      'narrow view switches ranks and recent scope without rescanning on each tap',
      (tester) async {
    tester.view.physicalSize = const Size(507, 830);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime(2026, 8, 5);
    final song = _audio(path: 'a', title: 'One');
    final history = _CountingHistory(now);
    Future<void> record(DateTime date) async {
      history.startSession(song, startedAt: date);
      history.recordPosition(const Duration(seconds: 30));
      await history.endSession();
    }

    await record(DateTime(2026, 8, 1));
    await record(now);
    Widget page(bool visible) => MaterialApp(
        home: Scaffold(
            body: TickerMode(
                enabled: visible,
                child: ListeningReportPage(
                    historyService: history, audios: [song], now: () => now))));
    await tester.pumpWidget(page(true));
    expect(history.reads, 1);
    for (final label in ['本月', '本周', '次数', '歌手 Top 10']) {
      await tester.tap(find.text(label));
      await tester.pumpAndSettle();
    }
    expect(history.reads, 2);
    expect(
        find.byKey(const ValueKey('listening-chart-item-artist-Test artist')),
        findsOneWidget);
    await tester.ensureVisible(find.text('仅本期'));
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsNWidgets(2));
    await tester.tap(find.text('仅本期'));
    await tester.pumpAndSettle();
    expect(find.byType(ListTile), findsOneWidget);
    await record(now);
    await tester.pumpAndSettle();
    expect(history.reads, 3);
    expect(find.byType(ListTile), findsNWidgets(2));
    await tester.pumpWidget(page(false));
    await record(now);
    await tester.pump();
    expect(history.reads, 3);
    await tester.pumpWidget(page(true));
    expect(history.reads, 4);
  });

  testWidgets(
      'large reports discard work superseded by a period change or history update',
      (tester) async {
    final now = DateTime(2026, 8, 5);
    final song = _audio(path: 'a', title: 'One');
    final history = _LargeHistory(now);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ListeningReportPage(
                historyService: history, audios: [song], now: () => now))));
    expect(find.text('正在整理听歌记录…'), findsOneWidget);
    await tester.tap(find.text('本月'));
    await tester.pumpAndSettle();
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('qualified')),
            matching: find.text('5000 次')),
        findsOneWidget);
    await tester.tap(find.text('本周'));
    await tester.pumpAndSettle();
    expect(find.text('这个周期还没有有效播放记录'), findsOneWidget);
    history.addToday(now);
    // Rebuild first to schedule the new report's zero-delay work, then
    // advance the fake event queue so the future can deliver its result.
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('总听歌时长'), findsOneWidget);
    expect(
        find.descendant(
            of: find.byKey(const ValueKey('qualified')),
            matching: find.text('1 次')),
        findsOneWidget);
  });

  testWidgets('footprints reuse summaries and only play a mix on request',
      (tester) async {
    tester.view.physicalSize = const Size(1320, 970);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime(2026, 12, 27, 23);
    final history = _CountingHistory(now);
    final player = _ReportPlayer();
    final a = _audio(path: 'a', title: 'One');
    final b = _audio(path: 'b', title: 'Two');
    Future<void> record(Audio song, int minute) async {
      history.startSession(song, startedAt: DateTime(2026, 12, 27, 22, minute));
      history.recordPosition(const Duration(seconds: 45));
      await history.endSession();
    }

    for (final (index, song) in [b, a, b, a, b].indexed) {
      await record(song, index);
    }
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ListeningReportPage(
                historyService: history,
                audios: [a, b],
                now: () => now,
                playback: player))));
    Future<void> tap(Finder target) async {
      await tester.ensureVisible(target);
      await tester.tap(target);
      await tester.pump();
      await tester.pumpAndSettle();
    }

    await tap(find.text('足迹与回忆'));
    expect(find.text('听歌日历'), findsOneWidget);
    expect(find.text('偏好变化'), findsOneWidget);
    expect(find.byKey(const ValueKey('footprints-hour-22')), findsOneWidget);
    final reads = history.reads;
    await tap(find.text('本月'));
    await tap(find.text('本周'));
    await tap(find.text('返回概览'));
    await tap(find.text('足迹与回忆'));
    expect(history.reads, reads);
    // Sunday, the last square in the final column.
    final grid = find.byKey(const ValueKey('listening-calendar'));
    await tester.tapAt(tester.getBottomRight(grid) - const Offset(9, 13));
    await tester.pumpAndSettle();
    expect(find.text('2026 年 12 月 27 日'), findsOneWidget);
    expect(find.byType(ListTile), findsNWidgets(5));
    await tap(find.byTooltip('关闭'));
    await tap(find.text('反复聆听'));
    expect(find.byType(ListTile), findsNWidgets(2));
    await tap(find.text('保存为歌单'));
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '本周 · 反复聆听');
    await tap(find.text('取消'));
    expect(player.calls, isEmpty);
    await tap(find.text('播放全部'));
    expect(player.calls.single, [b, a]);
    await record(a, 7);
    await tester.pump();
    await tester.pumpAndSettle();
    await tap(find.byTooltip('播放反复聆听'));
    expect(player.calls.last, [a, b]);
    expect(player.calls, hasLength(2));
  });

  testWidgets('compact footprints keep the calendar in an empty week',
      (tester) async {
    tester.view.physicalSize = const Size(507, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime(2026, 8, 5, 22);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ListeningReportPage(
                historyService: _CountingHistory(now),
                audios: const [],
                now: () => now))));
    await tester.tap(find.byTooltip('足迹与回忆'));
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('本周还没有有效播放记录'), findsOneWidget);
    expect(find.byKey(const ValueKey('listening-calendar')), findsOneWidget);
    expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '查看峰值日'))
            .onPressed,
        isNull);
    await tester.tap(find.byTooltip('返回概览'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('足迹与回忆'), findsOneWidget);
  });

  testWidgets('annual chapters and switching years never start playback',
      (tester) async {
    tester.view.physicalSize = const Size(1100, 760);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime(2026, 2, 1);
    final a = _audio(path: 'a', title: 'One');
    final b = _audio(path: 'b', title: 'Two');
    final history = _CountingHistory(now);
    final player = _ReportPlayer();
    Future<void> record(Audio song, DateTime start, int seconds) async {
      history.startSession(song, startedAt: start);
      history.recordPosition(Duration(seconds: seconds));
      await history.endSession();
    }

    await record(a, DateTime(2025, 10), 60);
    await record(a, DateTime(2026, 1, 1, 10), 30);
    await record(b, DateTime(2026, 1, 2, 10), 80);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ListeningReportPage(
                historyService: history,
                audios: [a, b],
                now: () => now,
                playback: player))));
    Future<void> tap(Finder f) async {
      await tester.tap(f);
      await tester.pump();
      await tester.pumpAndSettle();
    }

    await tap(find.text('年度报告'));
    expect(find.text('1分50秒'), findsOneWidget);
    final reads = history.reads;
    await tap(find.byTooltip('下一页'));
    expect(find.text('上午听众'), findsOneWidget);
    await tap(find.textContaining('海报'));
    expect(find.text('导出 PNG 海报'), findsOneWidget);
    await tap(find.byTooltip('切换年度'));
    await tap(find.text('2025 年'));
    expect(find.text('1分0秒'), findsOneWidget);
    expect(history.reads, reads);
    await tap(find.byTooltip('切换年度'));
    await tap(find.text('2026 年'));
    await tap(find.text('03   歌单'));
    await tap(find.text('保存为歌单'));
    expect(tester.widget<TextField>(find.byType(TextField)).controller!.text,
        '2026 年度歌单');
    await tap(find.text('取消'));
    expect(player.calls, isEmpty);
    await tap(find.text('播放年度歌单'));
    expect(player.calls.single, [b, a]);
    expect(find.text('年度听歌报告'), findsNothing);
  });

  testWidgets(
      'small empty annual report closes without changing the selected period',
      (tester) async {
    tester.view.physicalSize = const Size(507, 600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final now = DateTime(2026, 12, 30);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: ListeningReportPage(
                historyService: _CountingHistory(now),
                audios: const [],
                now: () => now))));
    await tester.tap(find.text('本月'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('年度报告'));
    await tester.pumpAndSettle();
    expect(find.text('还没有有效的年度听歌记录'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭年度报告'));
    await tester.pumpAndSettle();
    expect(
        tester
            .widget<ChoiceChip>(find.widgetWithText(ChoiceChip, '本月'))
            .selected,
        isTrue);
  });

  testWidgets('shows an unavailable state before playback history is loaded',
      (tester) async {
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: ListeningReportPage()),
      ),
    );

    expect(find.text('听歌报告暂不可用'), findsOneWidget);
  });

  test('keeps the report in navigation but out of startup choices', () {
    final destination = destinations.singleWhere(
      (item) => item.desPath == app_paths.LISTENING_REPORT_PAGE,
    );

    expect(destination.label, '听歌报告');
    expect(destination.desPath, '/reports');
    expect(app_paths.HOME_PAGE, isNot(destination.desPath));
  });
}

class _LargeHistory extends PlaybackHistoryService {
  _LargeHistory(DateTime now) : super(store: _MemoryStore(), now: () => now);
  @override
  final events = List.filled(
      5000,
      PlaybackHistoryEvent(
          path: 'a',
          startedAt: DateTime(2026, 8, 1),
          listened: const Duration(minutes: 1),
          qualified: true),
      growable: true);
  void addToday(DateTime now) {
    events.add(PlaybackHistoryEvent(
        path: 'a',
        startedAt: now,
        listened: const Duration(minutes: 1),
        qualified: true));
    notifyListeners();
  }
}

class _CountingHistory extends PlaybackHistoryService {
  _CountingHistory(DateTime now) : super(store: _MemoryStore(), now: () => now);
  int reads = 0;
  @override
  List<PlaybackHistoryEvent> get events {
    reads++;
    return super.events;
  }
}

class _ReportPlayer implements PlaybackService {
  final calls = <List<Audio>>[];
  @override
  void play(int audioIndex, List<Audio> playlist) {
    expect(audioIndex, 0);
    calls.add(playlist);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => throw UnimplementedError();
}

Future<PlaybackHistoryService> _historyWithQualifiedPlay(
  Audio audio,
  DateTime now,
) async {
  return _historyWithQualifiedPlays([audio], now);
}

Future<PlaybackHistoryService> _historyWithQualifiedPlays(
  Iterable<Audio> audios,
  DateTime now,
) async {
  final history = PlaybackHistoryService(
    store: _MemoryStore(),
    now: () => now,
  );
  for (final audio in audios) {
    history.startSession(audio, startedAt: now);
    history.recordPosition(const Duration(seconds: 30));
    await history.endSession();
  }
  return history;
}

Audio _audio({required String path, required String title}) => Audio(
      title,
      'Test artist',
      'Test album',
      1,
      180,
      320,
      44100,
      path,
      1,
      1,
      'Lofty',
    );

class _CoverAudio extends Audio {
  _CoverAudio({
    required String path,
    required String title,
    required this.coverImage,
  }) : super(
          title,
          'Test artist',
          'Test album',
          1,
          180,
          320,
          44100,
          path,
          1,
          1,
          'Lofty',
        );

  final ImageProvider? coverImage;

  @override
  Future<ImageProvider?> get cover => Future.value(coverImage);
}

class _MemoryStore extends LocalJsonStore {
  _MemoryStore() : super(Directory('listening-report-memory'));

  Object? _value;

  @override
  Future<Object?> read(String fileName) async => _value;

  @override
  Future<void> writeAtomically(String fileName, Object value) async {
    _value = value;
  }
}

class _TestRustLibApi implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName ==
        #crateApiSystemThemeSystemThemeGetSystemTheme) {
      return const SystemTheme(
        fore: (255, 0, 0, 0),
        accent: (255, 0, 0, 0),
      );
    }
    throw UnimplementedError(invocation.memberName.toString());
  }
}

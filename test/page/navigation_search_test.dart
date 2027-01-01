import 'dart:io' show Directory;
import 'dart:ui' show PointerDeviceKind;

import 'package:coriander_player/app_paths.dart' as paths;
import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/app_shell.dart';
import 'package:coriander_player/component/side_nav.dart';
import 'package:coriander_player/entry.dart';
import 'package:coriander_player/page/search_page/search_page.dart';
import 'package:coriander_player/page/updating_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';

void main() {
  test('private FM is the home page and first navigation item', () {
    expect(paths.HOME_PAGE, paths.PRIVATE_FM_PAGE);
    expect(destinations.first.desPath, paths.HOME_PAGE);
    expect(destinations[1].desPath, paths.AUDIOS_PAGE);
    expect(destinations.map((item) => item.label), isNot(contains('文件夹')));
  });

  testWidgets('production branch order matches the sidebar', (tester) async {
    final router = Entry(welcome: true).config;
    addTearDown(router.dispose);
    final shell =
        router.configuration.routes.whereType<StatefulShellRoute>().single;
    expect(
        shell.branches.map((branch) => (branch.routes.single as GoRoute).path),
        destinations.map((destination) => destination.desPath));
  });

  test('recent searches are trimmed, deduplicated and capped', () {
    final preferences = AppPreference();
    for (var i = 0; i < 9; i++) {
      preferences.rememberSearch('Song $i');
    }
    preferences.rememberSearch('  song 7 ');
    preferences.rememberSearch(' ');
    expect(preferences.recentSearches.value, hasLength(8));
    expect(preferences.recentSearches.value.take(2), ['song 7', 'Song 8']);
    expect(
        preferences.recentSearches.value
            .where((s) => s.toLowerCase() == 'song 7'),
        hasLength(1));
  });

  testWidgets(
      'only the logo and icons expand the rail, and pinning keeps labels visible',
      (tester) async {
    tester.view.physicalSize = const Size(1200, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
            const MethodChannel('window_manager'), (_) async => false);
    final pinned = AppPreference.instance.navigationPinned;
    final previous = pinned.value;
    addTearDown(() => pinned.value = previous);
    pinned.value = false;
    final router = GoRouter(
      initialLocation: paths.AUDIOS_PAGE,
      routes: [
        StatefulShellRoute.indexedStack(
          builder: (_, __, navigation) => AppShell(
            navigation: navigation,
            nowPlaying: const SizedBox(
                key: ValueKey('bar'),
                height: 100,
                child: Center(child: Text('player'))),
          ),
          branches: [
            for (final item in destinations)
              StatefulShellBranch(routes: [
                GoRoute(
                    path: item.desPath,
                    builder: (_, __) => Center(child: Text(item.desPath))),
              ]),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(400, 300));
    addTearDown(mouse.removePointer);
    double x(String text) => tester.getCenter(find.text(text)).dx;
    final menu = find.byType(SideNav);
    double rail() => tester.getSize(menu).width;
    void checkBar(double availableWidth, double left) {
      final rect = tester.getRect(find.byKey(const ValueKey('bar')));
      expect(rect.width, closeTo(availableWidth * .9, .01));
      expect(rect.left, closeTo(left + availableWidth * .05, .01));
      expect(rect.right, closeTo(left + availableWidth * .95, .01));
    }

    Finder icon(int index) => find.descendant(
        of: menu, matching: find.byIcon(destinations[index].icon));
    const wait = Duration(milliseconds: 400);
    expect(rail(), SideNav.railWidth);
    expect(x(paths.AUDIOS_PAGE), 642);
    expect(x('player'), 642);
    checkBar(1200 - SideNav.railWidth, SideNav.railWidth);
    expect(tester.getBottomLeft(menu).dy, 680);
    final field = tester.getRect(find.byType(TextField));
    final bar = tester.element(find.text('player'));
    expect(find.text('音乐'), findsNothing);
    await mouse.moveTo(const Offset(6, 300));
    await tester.pump(wait);
    await tester.pumpAndSettle();
    expect(rail(), SideNav.railWidth);
    final logo = tester.getCenter(find.byType(CorianderMark));
    await mouse.moveTo(logo);
    await tester.pump(const Duration(milliseconds: 60));
    await mouse.moveTo(const Offset(6, 300));
    await tester.pump(wait);
    await tester.pumpAndSettle();
    expect(rail(), SideNav.railWidth);
    await mouse.moveTo(logo);
    await tester.pump(wait);
    await tester.pumpAndSettle();
    expect(rail(), SideNav.fullWidth);
    expect(x(paths.AUDIOS_PAGE), 642);
    expect(tester.getRect(find.byType(TextField)), field);
    expect(x('player'), 642);
    expect(find.text('音乐'), findsOneWidget);
    expect(find.text('搜索'), findsNothing);
    final gear = icon(settingsBranch);
    final position = tester.getCenter(gear);
    expect(position.dx, lessThan(60));
    expect(position.dy, inInclusiveRange(620, 680));
    await mouse.moveTo(tester.getCenter(find.text('设置')));
    await tester.pump(wait);
    await tester.tap(gear);
    await tester.pumpAndSettle();
    expect(find.text(paths.SETTINGS_PAGE), findsOneWidget);
    expect(tester.element(find.text('player')), same(bar));
    expect(tester.widget<SideNav>(menu).selected, settingsBranch);
    await mouse.moveTo(const Offset(800, 300));
    await tester.pump(const Duration(milliseconds: 160));
    expect(rail(), SideNav.fullWidth);
    await mouse.moveTo(position);
    await tester.pump(wait);
    await tester.pumpAndSettle();
    expect(rail(), SideNav.fullWidth);
    await mouse.moveTo(const Offset(800, 300));
    await tester.pump(wait);
    await tester.pumpAndSettle();
    expect(rail(), SideNav.railWidth);
    await mouse.moveTo(tester.getCenter(icon(1)));
    await tester.pump(wait);
    await tester.pumpAndSettle();
    expect(rail(), SideNav.fullWidth);
    await tester.tap(icon(1));
    await tester.pumpAndSettle();
    expect(find.text(paths.AUDIOS_PAGE), findsOneWidget);
    pinned.value = true;
    await tester.pumpAndSettle();
    await mouse.moveTo(const Offset(800, 300));
    await tester.pump(wait);
    await tester.pumpAndSettle();
    expect(rail(), SideNav.fullWidth);
    expect(x(paths.AUDIOS_PAGE), 709);
    checkBar(1200 - SideNav.fullWidth, SideNav.fullWidth);
    tester.view.physicalSize = const Size(800, 600);
    await tester.pumpAndSettle();
    expect(x(paths.AUDIOS_PAGE), 509);
    expect(x('player'), 509);
    pinned.value = false;
    await tester.pumpAndSettle();
    expect(rail(), SideNav.railWidth);
    tester.view.physicalSize = const Size(507, 600);
    await tester.pumpAndSettle();
    expect(x('player'), 253.5);
    checkBar(507, 0);
    expect(find.byTooltip('打开导航栏'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Ctrl+F and the title field preserve search and album state',
      (tester) async {
    tester.view.physicalSize = const Size(507, 680);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
        const MethodChannel('window_manager'), (_) async => false);
    messenger.setMockMethodCallHandler(
        const MethodChannel('hotkey_manager'), (_) async => null);
    final prefs = AppPreference.instance;
    final oldQueries = prefs.recentSearches.value;
    prefs.recentSearches.value = const [];
    addTearDown(() {
      prefs.recentSearches.value = oldQueries;
    });
    final scroll = ScrollController();
    addTearDown(scroll.dispose);
    final router = GoRouter(
      initialLocation: paths.UPDATING_DIALOG,
      routes: [
        GoRoute(
          path: paths.UPDATING_DIALOG,
          builder: (_, __) => Material(
            child: UpdatingStateView(
              indexPath: Directory.current,
              loadLibrary: () async {},
            ),
          ),
        ),
        StatefulShellRoute.indexedStack(
          builder: (_, __, navigation) => AppShell(
            navigation: navigation,
            nowPlaying: const SizedBox.shrink(),
          ),
          branches: [
            for (final destination in destinations)
              StatefulShellBranch(routes: [
                GoRoute(
                  path: destination.desPath,
                  builder: (_, __) => switch (destination.desPath) {
                    paths.PRIVATE_FM_PAGE =>
                      const Center(child: Text('FM 推荐预览')),
                    paths.ALBUMS_PAGE => _BrowsePage(scroll),
                    paths.SEARCH_PAGE => const SearchPage(),
                    _ => const SizedBox.shrink(),
                  },
                  routes: [
                    if (destination.desPath == paths.AUDIOS_PAGE)
                      GoRoute(
                        path: 'detail',
                        builder: (_, __) => const Material(child: Text('歌曲详情')),
                      ),
                    if (destination.desPath == paths.SEARCH_PAGE)
                      GoRoute(
                        path: 'result',
                        builder: (context, state) => Material(
                          child: Column(children: [
                            Text('Result: ${state.extra}'),
                            TextButton(
                              onPressed: () =>
                                  context.push(paths.AUDIO_DETAIL_PAGE),
                              child: const Text('打开歌曲详情'),
                            ),
                          ]),
                        ),
                      ),
                  ],
                ),
              ]),
          ],
        ),
      ],
    );
    addTearDown(router.dispose);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    expect(find.text('FM 推荐预览'), findsOneWidget);
    expect(find.text('搜索本地音乐'), findsNothing);
    expect(find.textContaining('在顶部输入'), findsNothing);
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(find.text('搜索本地音乐'), findsOneWidget);
    expect(find.textContaining('在顶部输入'), findsOneWidget);
    await tester.tap(find.byTooltip('打开导航栏'));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('私人 FM')).dy,
        lessThan(tester.getTopLeft(find.text('音乐')).dy));
    await tester.tap(find.text('私人 FM'));
    await tester.pumpAndSettle();
    expect(find.text('FM 推荐预览'), findsOneWidget);
    expect(find.text('搜索本地音乐'), findsNothing);
    await tester.tap(find.byTooltip('打开导航栏'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('专辑'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('切换筛选'));
    scroll.jumpTo(400);
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyF);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();
    final input = find.byType(TextField);
    expect(input, findsOneWidget);
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
    await tester.enterText(input, '红豆');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('Result: 红豆'), findsOneWidget);
    expect(prefs.recentSearches.value, ['红豆']);
    await tester.tap(find.text('打开歌曲详情'));
    await tester.pumpAndSettle();
    expect(find.text('歌曲详情'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.text('Result: 红豆'), findsOneWidget);

    await tester.tap(find.byTooltip('打开导航栏'));
    await tester.pumpAndSettle();
    expect(find.text('文件夹'), findsNothing);
    await tester.tap(find.text('专辑'));
    await tester.pumpAndSettle();
    expect(find.text('筛选已应用'), findsOneWidget);
    expect(scroll.offset, 400);
    await tester.tap(find.byTooltip('搜索 (Ctrl+F)'));
    await tester.pumpAndSettle();
    expect(find.text('Result: 红豆'), findsOneWidget);
    router.pop();
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ActionChip, '红豆'), findsOneWidget);
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, isEmpty);
    await tester.tap(find.widgetWithText(ActionChip, '红豆'));
    await tester.pumpAndSettle();
    expect(tester.widget<TextField>(input).controller!.text, '红豆');
    expect(find.text('Result: 红豆'), findsOneWidget);
    await tester.enterText(input, '  传奇  ');
    await tester.testTextInput.receiveAction(TextInputAction.search);
    await tester.pumpAndSettle();
    expect(find.text('Result: 传奇'), findsOneWidget);
    expect(prefs.recentSearches.value, ['传奇', '红豆']);
    await tester.tap(find.byTooltip('清除搜索'));
    await tester.pumpAndSettle();
    expect(find.widgetWithText(ActionChip, '传奇'), findsOneWidget);
    expect(tester.widget<TextField>(input).focusNode!.hasFocus, isTrue);
    expect(tester.takeException(), isNull);
  });
}

class _BrowsePage extends StatefulWidget {
  const _BrowsePage(this.scroll);
  final ScrollController scroll;

  @override
  State<_BrowsePage> createState() => _BrowsePageState();
}

class _BrowsePageState extends State<_BrowsePage> {
  var filtered = false;

  @override
  Widget build(BuildContext context) => Column(children: [
        TextButton(
          onPressed: () => setState(() => filtered = true),
          child: Text(filtered ? '筛选已应用' : '切换筛选'),
        ),
        Expanded(
          child: ListView.builder(
            controller: widget.scroll,
            itemCount: 40,
            itemExtent: 60,
            itemBuilder: (_, i) => Text('Album $i'),
          ),
        ),
      ]);
}

import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/component/app_shell.dart';
import 'package:coriander_player/component/interaction_motion.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/page/album_detail_page.dart';
import 'package:coriander_player/page/albums_page.dart';
import 'package:coriander_player/page/artist_detail_page.dart';
import 'package:coriander_player/page/artists_page.dart';
import 'package:coriander_player/page/audio_detail_page.dart';
import 'package:coriander_player/page/audios_page.dart';
import 'package:coriander_player/page/listening_report_page.dart';
import 'package:coriander_player/page/private_fm_page.dart';
import 'package:coriander_player/page/now_playing_page/page.dart';
import 'package:coriander_player/page/playlist_detail_page.dart';
import 'package:coriander_player/page/playlists_page.dart';
import 'package:coriander_player/page/search_page/search_page.dart';
import 'package:coriander_player/page/search_page/search_result_page.dart';
import 'package:coriander_player/page/settings_page/create_issue.dart';
import 'package:coriander_player/page/settings_page/page.dart';
import 'package:coriander_player/page/updating_page.dart';
import 'package:coriander_player/page/welcoming_page.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/theme_provider.dart';
import 'package:coriander_player/utils.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:go_router/go_router.dart';
import 'package:provider/provider.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;

class SlideTransitionPage<T> extends CustomTransitionPage<T> {
  const SlideTransitionPage({
    required super.child,
    super.name,
    super.arguments,
    super.restorationId,
    super.key,
  }) : super(
          transitionsBuilder: _transitionsBuilder,
          transitionDuration: const Duration(milliseconds: 150),
          reverseTransitionDuration: const Duration(milliseconds: 150),
        );

  static Widget _transitionsBuilder(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final tween = Tween(
      begin: const Offset(0, 0.10),
      end: const Offset(0, 0),
    );

    return SlideTransition(
      position: tween.animate(
        CurvedAnimation(parent: animation, curve: Curves.fastOutSlowIn),
      ),
      child: child,
    );
  }
}

class Entry extends StatelessWidget {
  Entry({super.key, required this.welcome});
  final bool welcome;

  ThemeData fromSchemeAndFontFamily({
    required ColorScheme colorScheme,
    String? fontFamily,
    bool reduceMotion = false,
  }) {
    final bool isDark = colorScheme.brightness == Brightness.dark;

    // For surfaces that use primary color in light themes and surface color in dark
    final Color primarySurfaceColor =
        isDark ? colorScheme.surface : colorScheme.primary;
    final Color onPrimarySurfaceColor =
        isDark ? colorScheme.onSurface : colorScheme.onPrimary;

    final buttons = ButtonStyle(
        animationDuration:
            reduceMotion ? Duration.zero : InteractionMotion.button);
    return ThemeData(
      fontFamily: fontFamily,
      colorScheme: colorScheme,
      brightness: colorScheme.brightness,
      primaryColor: primarySurfaceColor,
      canvasColor: colorScheme.surface,
      scaffoldBackgroundColor: colorScheme.surface,
      cardColor: colorScheme.surface,
      dividerColor: colorScheme.onSurface.withOpacity(0.12),
      indicatorColor: onPrimarySurfaceColor,
      applyElevationOverlayColor: isDark,
      useMaterial3: true,
      iconButtonTheme: IconButtonThemeData(style: buttons),
      textButtonTheme: TextButtonThemeData(style: buttons),
      outlinedButtonTheme: OutlinedButtonThemeData(style: buttons),
      filledButtonTheme: FilledButtonThemeData(style: buttons),
      menuButtonTheme: MenuButtonThemeData(
          style: buttons.copyWith(
        foregroundBuilder: InteractionMotion.menuItem,
        overlayColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.disabled)) return null;
          if (states.contains(WidgetState.pressed) ||
              states.contains(WidgetState.focused)) {
            return colorScheme.primary.withAlpha(38);
          }
          return states.contains(WidgetState.hovered)
              ? colorScheme.primary.withAlpha(22)
              : null;
        }),
      )),
      dialogTheme: DialogThemeData(backgroundColor: colorScheme.surface),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AudioLibraryScope(
        child: ChangeNotifierProvider.value(
      value: ThemeProvider.instance,
      builder: (context, _) {
        final theme = Provider.of<ThemeProvider>(context);
        final reduceMotion = MediaQuery.disableAnimationsOf(context);
        return MaterialApp.router(
          scaffoldMessengerKey: SCAFFOLD_MESSAGER,
          debugShowCheckedModeBanner: false,
          theme: fromSchemeAndFontFamily(
            reduceMotion: reduceMotion,
            fontFamily: theme.fontFamily,
            colorScheme: theme.lightScheme,
          ),
          darkTheme: fromSchemeAndFontFamily(
            reduceMotion: reduceMotion,
            fontFamily: theme.fontFamily,
            colorScheme: theme.darkScheme,
          ),
          themeMode: theme.themeMode,
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          supportedLocales: supportedLocales,
          routerConfig: config,
        );
      },
    ));
  }

  late final GoRouter config = GoRouter(
    navigatorKey: ROUTER_KEY,
    initialLocation:
        welcome ? app_paths.WELCOMING_PAGE : app_paths.UPDATING_DIALOG,
    routes: [
      StatefulShellRoute.indexedStack(
        builder: (context, state, navigation) =>
            AppShell(navigation: navigation),
        branches: [
          StatefulShellBranch(routes: [
            GoRoute(
              path: app_paths.PRIVATE_FM_PAGE,
              pageBuilder: (context, state) => const SlideTransitionPage(
                child: PrivateFmPage(),
              ),
            )
          ]),

          /// audios page
          StatefulShellBranch(routes: [
            GoRoute(
              path: app_paths.AUDIOS_PAGE,
              pageBuilder: (context, state) {
                return SlideTransitionPage(
                  child: ChangeNotifierProvider.value(
                    value: PlayService.instance.playbackService,
                    child: AudiosPage(locateTo: state.extra as Audio?),
                  ),
                );
              },
              routes: [
                GoRoute(
                  path: "detail",
                  pageBuilder: (context, state) => SlideTransitionPage(
                    child: AudioDetailPage(audio: state.extra as Audio),
                  ),
                ),
              ],
            )
          ]),

          /// artists page
          StatefulShellBranch(routes: [
            GoRoute(
              path: app_paths.ARTISTS_PAGE,
              pageBuilder: (context, state) => const SlideTransitionPage(
                child: ArtistsPage(),
              ),
              routes: [
                GoRoute(
                  path: "detail",
                  pageBuilder: (context, state) => SlideTransitionPage(
                    child: ArtistDetailPage(artist: state.extra as Artist),
                  ),
                ),
              ],
            )
          ]),

          /// albums page
          StatefulShellBranch(routes: [
            GoRoute(
              path: app_paths.ALBUMS_PAGE,
              pageBuilder: (context, state) => const SlideTransitionPage(
                child: AlbumsPage(),
              ),
              routes: [
                GoRoute(
                  path: "detail",
                  pageBuilder: (context, state) => SlideTransitionPage(
                    child: AlbumDetailPage(album: state.extra as Album),
                  ),
                ),
              ],
            )
          ]),

          /// playlists page
          StatefulShellBranch(routes: [
            GoRoute(
              path: app_paths.PLAYLISTS_PAGE,
              pageBuilder: (context, state) => const SlideTransitionPage(
                child: PlaylistsPage(),
              ),
              routes: [
                GoRoute(
                  path: "detail",
                  pageBuilder: (context, state) {
                    final playlist = state.extra as Playlist;
                    return SlideTransitionPage(
                      child: PlaylistDetailPage(playlist: playlist),
                    );
                  },
                ),
              ],
            )
          ]),

          StatefulShellBranch(routes: [
            GoRoute(
              path: app_paths.LISTENING_REPORT_PAGE,
              pageBuilder: (context, state) => const SlideTransitionPage(
                child: ListeningReportPage(),
              ),
            )
          ]),

          /// search page
          StatefulShellBranch(routes: [
            GoRoute(
              path: app_paths.SEARCH_PAGE,
              pageBuilder: (context, state) => const SlideTransitionPage(
                child: SearchPage(),
              ),
              routes: [
                GoRoute(
                  path: "result",
                  pageBuilder: (context, state) {
                    final query = state.extra as String;
                    return SlideTransitionPage(
                      child: SearchResultPage(initialQuery: query),
                    );
                  },
                ),
              ],
            )
          ]),

          /// settings page
          StatefulShellBranch(routes: [
            GoRoute(
                path: app_paths.SETTINGS_PAGE,
                pageBuilder: (context, state) => const SlideTransitionPage(
                      child: SettingsPage(),
                    ),
                routes: [
                  GoRoute(
                    path: "issue",
                    pageBuilder: (context, state) => const SlideTransitionPage(
                      child: SettingsIssuePage(),
                    ),
                  )
                ])
          ]),
        ],
      ),

      for (final path in [app_paths.FOLDERS_PAGE, app_paths.FOLDER_DETAIL_PAGE])
        GoRoute(path: path, redirect: (_, __) => app_paths.AUDIOS_PAGE),

      /// now playing page
      GoRoute(
        path: app_paths.NOW_PLAYING_PAGE,
        pageBuilder: (context, state) => CustomTransitionPage(
          maintainState: false,
          transitionsBuilder: (context, animation, _, child) {
            final tween = Tween(
              begin: const Offset(0, 1),
              end: const Offset(0, 0),
            );

            return SlideTransition(
              position: tween.animate(
                CurvedAnimation(parent: animation, curve: Curves.fastOutSlowIn),
              ),
              child: child,
            );
          },
          child: const NowPlayingPage(),
        ),
      ),

      /// welcoming page
      GoRoute(
        path: app_paths.WELCOMING_PAGE,
        pageBuilder: (context, state) => const SlideTransitionPage(
          child: WelcomingPage(),
        ),
      ),

      /// updating dialog
      GoRoute(
        path: app_paths.UPDATING_DIALOG,
        pageBuilder: (context, state) => const SlideTransitionPage(
          child: UpdatingPage(),
        ),
      ),
    ],
  );

  final supportedLocales = const [
    Locale.fromSubtags(languageCode: 'zh'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
    Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hant'),
    Locale.fromSubtags(
        languageCode: 'zh', scriptCode: 'Hans', countryCode: 'CN'),
    Locale.fromSubtags(
        languageCode: 'zh', scriptCode: 'Hant', countryCode: 'TW'),
    Locale.fromSubtags(
        languageCode: 'zh', scriptCode: 'Hant', countryCode: 'HK'),
    Locale("en", "US"),
  ];
}

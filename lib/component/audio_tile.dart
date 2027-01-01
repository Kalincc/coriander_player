import 'package:coriander_player/component/artwork_thumbnail.dart';
import 'package:coriander_player/utils.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/page/uni_page.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:provider/provider.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

Widget _playlistLabel(
        BuildContext context, Set<WidgetState> states, Widget? child) =>
    child ?? const SizedBox.shrink();

/// 由[playlist]和[audioIndex]确定audio，而不是直接传入audio，
/// 这是为了实现点击列表项播放乐曲时指定该列表为播放列表。
/// 同时，播放乐曲时也是需要index和playlist来定位audio和设置播放列表。
class AudioTile extends StatelessWidget {
  const AudioTile({
    super.key,
    required this.audioIndex,
    required this.playlist,
    this.focus = false,
    this.libraryRow = false,
    this.leading,
    this.action,
    this.multiSelectController,
  });

  final int audioIndex;
  final List<Audio> playlist;
  final bool focus;
  final bool libraryRow;
  final Widget? leading;
  final Widget? action;
  final MultiSelectController? multiSelectController;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final library = AudioLibrary.watch(context);
    final audio =
        library.audioForPath(playlist[audioIndex].path) ?? playlist[audioIndex];
    final artists = library.artistsForAudio(audio);
    final album = library.albumForAudio(audio);
    // The page shares a single player listener. A track change only marks
    // the previous and current rows dirty, never the sorted library.
    final current = libraryRow &&
        TickerMode.of(context) &&
        context.select<PlaybackService?, bool>(
            (service) => service?.nowPlaying?.path == audio.path);

    return MenuAnchor(
      consumeOutsideTap: true,
      menuChildren: [
        /// artists
        SubmenuButton(
          menuChildren: List.generate(
            artists.length,
            (i) {
              final artist = artists[i];
              return MenuItemButton(
                onPressed: () {
                  context.push(
                    app_paths.ARTIST_DETAIL_PAGE,
                    extra: artist,
                  );
                },
                leadingIcon: const Icon(Symbols.artist),
                child: Text(artist.name),
              );
            },
          ),
          child: const Text("艺术家"),
        ),

        /// album
        MenuItemButton(
          onPressed: album == null
              ? null
              : () {
                  context.push(app_paths.ALBUM_DETAIL_PAGE, extra: album);
                },
          leadingIcon: const Icon(Symbols.album),
          child: Text(audio.album),
        ),

        /// 下一首播放
        MenuItemButton(
          onPressed: () {
            PlayService.instance.playbackService.addToNext(audio);
          },
          leadingIcon: const Icon(Symbols.plus_one),
          child: const Text("下一首播放"),
        ),

        /// 多选
        if (multiSelectController != null)
          MenuItemButton(
            onPressed: () {
              multiSelectController!.useMultiSelectView(true);
              multiSelectController!.select(audio);
            },
            leadingIcon: const Icon(Symbols.select),
            child: const Text("多选"),
          ),

        /// add to playlist
        SubmenuButton(
          menuChildren: List.generate(
            PLAYLISTS.length,
            (i) => MenuItemButton(
              // Playlist count is unbounded. Avoid a ticker per destination.
              style: const ButtonStyle(foregroundBuilder: _playlistLabel),
              onPressed: () async {
                final added = addAudioToPlaylist(PLAYLISTS[i], audio);
                if (!added) {
                  showTextOnSnackBar("歌曲“${audio.title}”已存在");
                  return;
                }

                await savePlaylists();
                showTextOnSnackBar(
                  "成功将“${audio.title}”添加到歌单“${PLAYLISTS[i].name}”",
                );
              },
              leadingIcon: const Icon(Symbols.queue_music),
              child: Text(PLAYLISTS[i].name),
            ),
          ),
          child: const Text("添加到歌单"),
        ),

        /// to detail page
        MenuItemButton(
          onPressed: () {
            context.push(app_paths.AUDIO_DETAIL_PAGE, extra: audio);
          },
          leadingIcon: const Icon(Symbols.info),
          child: const Text("详细信息"),
        ),
      ],
      builder: (context, controller, _) {
        final selected =
            multiSelectController?.selected.contains(audio) == true;
        final textColor = focus || selected ? scheme.primary : scheme.onSurface;

        return Ink(
          height: 64.0,
          decoration: BoxDecoration(
            color: selected
                ? scheme.primaryContainer
                : focus || current
                    ? scheme.primary.withAlpha(17)
                    : Colors.transparent,
            borderRadius: BorderRadius.circular(8.0),
          ),
          child: InkWell(
            hoverColor: scheme.primary.withAlpha(16),
            borderRadius: BorderRadius.circular(8.0),
            onTap: () {
              if (controller.isOpen) {
                controller.close();
                return;
              }

              if (multiSelectController == null ||
                  !multiSelectController!.enableMultiSelectView) {
                PlayService.instance.playbackService.play(audioIndex, playlist);
              } else {
                if (multiSelectController!.selected.contains(audio)) {
                  multiSelectController!.unselect(audio);
                } else {
                  multiSelectController!.select(audio);
                }
              }
            },
            onSecondaryTapDown: (details) {
              if (multiSelectController?.enableMultiSelectView == true) return;

              controller.open(
                  position: details.localPosition.translate(0, -240));
            },
            child: libraryRow
                ? TrackColumns(
                    audio: audio,
                    index: audioIndex,
                    selected: selected,
                    focus: focus || current,
                    current: current,
                    menu: multiSelectController?.enableMultiSelectView == true
                        ? Icon(selected ? Symbols.check_circle : Symbols.circle,
                            size: 20,
                            color: selected ? scheme.primary : scheme.outline)
                        : IconButton(
                            tooltip: '歌曲操作',
                            icon: const Icon(Symbols.more_horiz, size: 20),
                            onPressed: () => controller.isOpen
                                ? controller.close()
                                : controller.open(
                                    position:
                                        Offset(context.size!.width - 44, 50))),
                  )
                : Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8.0),
                    child: Row(children: [
                      if (leading != null)
                        Padding(
                          padding: const EdgeInsets.only(right: 16.0),
                          child: leading!,
                        ),

                      ArtworkThumbnail(image: audio.cover, size: 48.0),
                      const SizedBox(width: 16.0),

                      /// title, artist and album
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              audio.title,
                              style: TextStyle(color: textColor, fontSize: 16),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(width: 4.0),
                            Text(
                              "${audio.displayArtist} - ${audio.album}",
                              style: TextStyle(color: textColor),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8.0),
                      Text(
                        Duration(seconds: audio.duration).toStringHMMSS(),
                        style: TextStyle(
                          color: focus ? scheme.primary : scheme.onSurface,
                        ),
                      ),
                      if (action != null)
                        Padding(
                          padding: const EdgeInsets.only(left: 8.0),
                          child: action!,
                        ),
                    ]),
                  ),
          ),
        );
      },
    );
  }
}

/// The heading and the lazy rows use exactly the same column constraints.
class TrackColumns extends StatelessWidget {
  const TrackColumns(
      {super.key,
      this.audio,
      this.index = 0,
      this.selected = false,
      this.focus = false,
      this.current = false,
      this.menu});
  final Audio? audio;
  final int index;
  final bool selected, focus, current;
  final Widget? menu;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final song = audio;
    final muted = TextStyle(fontSize: 13, color: colors.onSurfaceVariant);
    final emphasis = TextStyle(
        fontWeight: FontWeight.w600,
        fontSize: 15,
        color: selected || focus ? colors.primary : colors.onSurface);
    Widget label(String text, [TextStyle? style]) => Tooltip(
        message: text,
        child: Text(text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style ?? muted));
    return LayoutBuilder(builder: (context, box) {
      final wide = box.maxWidth >= 680;
      if (song == null && !wide) return const SizedBox.shrink();
      final narrow = box.maxWidth < 340;
      final time = song == null
          ? '时长'
          : Duration(seconds: song.duration).toStringHMMSS();
      return SizedBox(
          height: song == null ? 32 : 64,
          child: Padding(
              padding: EdgeInsets.symmetric(horizontal: narrow ? 4 : 10),
              child: Row(children: [
                if (wide)
                  SizedBox(
                      width: 46,
                      child: current
                          ? Align(
                              alignment: Alignment.centerLeft,
                              child: Icon(Symbols.graphic_eq,
                                  color: colors.primary,
                                  size: 19,
                                  semanticLabel: '当前歌曲'))
                          : Text(
                              song == null
                                  ? '#'
                                  : (index + 1).toString().padLeft(2, '0'),
                              maxLines: 1,
                              style: muted.copyWith(
                                  color: colors.outline,
                                  fontFeatures: const [
                                    FontFeature.tabularFigures()
                                  ]))),
                if (song != null)
                  ArtworkThumbnail(image: song.cover, size: narrow ? 38 : 44),
                SizedBox(
                    width: song == null
                        ? 58
                        : narrow
                            ? 8
                            : 14),
                Expanded(
                    flex: 5,
                    child: song == null
                        ? label('歌曲')
                        : Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                                label(song.title, emphasis),
                                if (!wide)
                                  label([song.displayArtist, song.album]
                                      .where((s) => s.isNotEmpty)
                                      .join(' · ')),
                              ])),
                if (wide) ...[
                  const SizedBox(width: 18),
                  Expanded(flex: 3, child: label(song?.displayArtist ?? '艺术家')),
                  const SizedBox(width: 18),
                  Expanded(flex: 4, child: label(song?.album ?? '专辑')),
                ],
                SizedBox(
                    width: narrow ? (time.startsWith('0:') ? 42 : 58) : 72,
                    child: Text(
                        time.startsWith('0:') ? time.substring(2) : time,
                        textAlign: TextAlign.right,
                        maxLines: 1,
                        style: muted.copyWith(
                            fontSize: narrow ? 11 : 13,
                            fontFeatures: const [
                              FontFeature.tabularFigures()
                            ]))),
                if (wide) const SizedBox(width: 18),
                SizedBox(width: 40, child: menu),
              ])));
    });
  }
}

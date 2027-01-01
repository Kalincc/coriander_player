import 'package:coriander_player/component/artwork_thumbnail.dart';
import 'package:coriander_player/component/hover_play_cover.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;

class AlbumTile extends StatelessWidget {
  const AlbumTile({
    super.key,
    required this.album,
    this.coverWall = false,
    this.playback,
  });

  final Album album;
  final bool coverWall;
  final PlaybackService? playback;

  void _play() {
    if (album.works.isEmpty) return;
    final tracks = album.works.toList()..sort(compareAlbumTracks);
    (playback ?? PlayService.instance.playbackService).play(0, tracks);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    Widget cover(Widget child) => HoverPlayCover(
          onPlay: album.works.isEmpty ? null : _play,
          tooltip: '播放专辑 · ${album.name}',
          compact: !coverWall,
          child: child,
        );
    final labels = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(album.name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                color: scheme.onSurface,
                fontWeight: FontWeight.w600,
                fontSize: 15)),
        const SizedBox(height: 2),
        Text(
            [
              if (album.albumArtist.isNotEmpty) album.albumArtist,
              '${album.works.length} 首'
            ].join('  ·  '),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
      ],
    );
    final placeholder = Icon(
      Symbols.album,
      size: 48,
      color: scheme.outlineVariant,
    );
    return Tooltip(
      message: '${album.name} · ${album.albumArtist}',
      child: InkWell(
        onTap: () => context.push(app_paths.ALBUM_DETAIL_PAGE, extra: album),
        hoverColor: scheme.primary.withAlpha(16),
        borderRadius: BorderRadius.circular(8.0),
        child: coverWall
            ? LayoutBuilder(builder: (context, constraints) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    cover(ArtworkThumbnail(
                      image: album.works.firstOrNull?.mediumCover,
                      size: constraints.maxWidth,
                    )),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(6, 6, 6, 0),
                      child: labels,
                    ),
                  ],
                );
              })
            : Padding(
                padding: const EdgeInsets.all(8.0),
                child: Row(
                  children: [
                    cover(FutureBuilder(
                      future: album.works.firstOrNull?.cover,
                      builder: (context, snapshot) {
                        if (snapshot.data == null) {
                          return placeholder;
                        }
                        return ClipRRect(
                          borderRadius: BorderRadius.circular(8.0),
                          child: Image(
                            image: snapshot.data!,
                            fit: BoxFit.cover,
                            width: 48.0,
                            height: 48.0,
                            errorBuilder: (_, __, ___) => placeholder,
                          ),
                        );
                      },
                    )),
                    Flexible(
                      child: Padding(
                        padding: const EdgeInsets.only(left: 14.0),
                        child: labels,
                      ),
                    ),
                  ],
                ),
              ),
      ),
    );
  }
}

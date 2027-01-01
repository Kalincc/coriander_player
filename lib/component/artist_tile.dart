import 'package:coriander_player/component/artwork_thumbnail.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;

class ArtistTile extends StatelessWidget {
  const ArtistTile({super.key, required this.artist, this.portrait = false});

  final Artist artist;
  final bool portrait;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final first = artist.works.firstOrNull;
    final art = ArtworkThumbnail(
        image: portrait ? first?.mediumCover : first?.cover,
        size: portrait ? 108 : 46,
        circle: true,
        placeholder: ColoredBox(
            color: scheme.secondaryContainer,
            child: Icon(Symbols.artist,
                size: portrait ? 44 : 24, color: scheme.onSecondaryContainer)));
    final labels = Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment:
            portrait ? CrossAxisAlignment.center : CrossAxisAlignment.start,
        children: [
          Text(artist.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: scheme.onSurface,
                  fontSize: 16,
                  fontWeight: FontWeight.w600)),
          const SizedBox(height: 3),
          Text('${artist.works.length} 首歌曲  ·  ${artist.albumsMap.length} 张专辑',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: scheme.onSurfaceVariant, fontSize: 12)),
        ]);
    return Tooltip(
      message: artist.name,
      child: InkWell(
        onTap: () => context.push(app_paths.ARTIST_DETAIL_PAGE, extra: artist),
        hoverColor: scheme.primary.withAlpha(16),
        borderRadius: BorderRadius.circular(12),
        child: Padding(
            padding: const EdgeInsets.all(8),
            child: portrait
                ? Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [art, const SizedBox(height: 12), labels])
                : Row(children: [
                    art,
                    const SizedBox(width: 14),
                    Expanded(child: labels),
                    Icon(Symbols.chevron_right, color: scheme.outline, size: 18)
                  ])),
      ),
    );
  }
}

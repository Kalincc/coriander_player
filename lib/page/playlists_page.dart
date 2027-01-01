import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/component/artwork_thumbnail.dart';
import 'package:coriander_player/utils.dart';
import 'package:coriander_player/hotkeys_helper.dart';
import 'package:coriander_player/page/uni_page.dart';
import 'package:coriander_player/library/playlist.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/app_paths.dart' as app_paths;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:material_symbols_icons/symbols.dart';

class PlaylistsPage extends StatefulWidget {
  const PlaylistsPage({super.key});

  @override
  State<PlaylistsPage> createState() => _PlaylistsPageState();
}

class _PlaylistsPageState extends State<PlaylistsPage> {
  void newPlaylist(BuildContext context) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => const _NewPlaylistDialog(),
    );
    if (name == null) return;
    var created = false;
    setState(() {
      created = createPlaylist(name);
    });
    if (!created) {
      showTextOnSnackBar('“我喜欢”是系统歌单，不能重复创建');
    }
  }

  void editPlaylist(
    BuildContext context,
    Playlist playlist,
  ) async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => const _EditPlaylistDialog(),
    );
    if (name == null) return;
    if (!playlist.rename(name)) {
      showTextOnSnackBar('“我喜欢”是系统歌单，不能使用这个名称');
      return;
    }
    setState(() {
      // The repository accepted the rename; this rebuild updates the title.
    });
  }

  @override
  Widget build(BuildContext context) {
    AudioLibrary.watch(context);
    return ListenableBuilder(
      listenable: playlistRevision,
      builder: (context, _) {
        Widget tile(Playlist item, {bool card = false}) {
          final colors = Theme.of(context).colorScheme;
          final artwork = ArtworkThumbnail(
              image: item.latestAudio?.cover,
              size: card ? 48 : 46,
              placeholder: ColoredBox(
                  color: item.isSystem
                      ? colors.primaryContainer
                      : colors.surfaceContainerHighest,
                  child: Icon(
                      item.isSystem ? Symbols.favorite : Symbols.queue_music,
                      size: 23,
                      fill: item.isSystem ? 1 : 0,
                      color: colors.primary)));
          void edit() => editPlaylist(context, item);
          void remove() => setState(() => removePlaylist(item));
          final name = Tooltip(
              message: item.name,
              child: Text(item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontWeight: FontWeight.w600,
                      fontSize: 16,
                      color:
                          item.isSystem ? colors.primary : colors.onSurface)));
          final count = Text('${item.audios.length} 首歌曲',
              maxLines: 1,
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13));
          return ListTile(
            tileColor: card ? colors.surfaceContainerLow : Colors.transparent,
            hoverColor: colors.primary.withAlpha(16),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            contentPadding: EdgeInsets.symmetric(horizontal: card ? 12 : 8),
            minTileHeight: card ? 88 : 64,
            leading: artwork,
            title: card
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [name, const SizedBox(height: 3), count])
                : name,
            subtitle: card ? null : count,
            trailing: item.isSystem
                ? Icon(Symbols.favorite,
                    fill: 1, color: colors.primary, size: 19)
                : card
                    ? PopupMenuButton<bool>(
                        tooltip: '歌单操作',
                        icon: const Icon(Symbols.more_horiz),
                        onSelected: (rename) => rename ? edit() : remove(),
                        itemBuilder: (_) => [
                              const PopupMenuItem(
                                  value: true, child: Text('编辑')),
                              PopupMenuItem(
                                  value: false,
                                  child: Text('删除',
                                      style: TextStyle(color: colors.error))),
                            ])
                    : Row(mainAxisSize: MainAxisSize.min, children: [
                        IconButton(
                            tooltip: '编辑',
                            onPressed: edit,
                            icon: const Icon(Symbols.edit, size: 19)),
                        IconButton(
                            tooltip: '删除',
                            onPressed: remove,
                            color: colors.error,
                            icon: const Icon(Symbols.delete, size: 19)),
                      ]),
            onTap: () =>
                context.push(app_paths.PLAYLIST_DETAIL_PAGE, extra: item),
          );
        }

        return UniPage<Playlist>(
          pref: AppPreference.instance.playlistsPagePref,
          title: "歌单",
          subtitle: "${PLAYLISTS.length} 个歌单",
          contentList: PLAYLISTS,
          contentBuilder: (_, item, __, ___) => tile(item),
          tableGrid: const SliverGridDelegateWithMaxCrossAxisExtent(
              maxCrossAxisExtent: 380,
              mainAxisExtent: 88,
              crossAxisSpacing: 14,
              mainAxisSpacing: 14),
          tableBuilder: (_, item, __, ___) => tile(item, card: true),
          emptyState: const Center(child: Text('点击「新建歌单」开始整理喜欢的歌曲')),
          primaryAction: FilledButton.icon(
            onPressed: () => newPlaylist(context),
            icon: const Icon(Symbols.add),
            label: const Text("新建歌单"),
            style: const ButtonStyle(
              fixedSize: WidgetStatePropertyAll(Size.fromHeight(40)),
            ),
          ),
          enableShufflePlay: false,
          enableSortMethod: true,
          enableSortOrder: true,
          enableContentViewSwitch: true,
          sortMethods: [
            SortMethodDesc(
              icon: Symbols.title,
              name: "名称",
              method: (list, order) {
                switch (order) {
                  case SortOrder.ascending:
                    list.sort((a, b) => a.name.localeCompareTo(b.name));
                    break;
                  case SortOrder.decending:
                    list.sort((a, b) => b.name.localeCompareTo(a.name));
                    break;
                }
              },
            ),
            SortMethodDesc(
              icon: Symbols.music_note,
              name: "歌曲数量",
              method: (list, order) {
                switch (order) {
                  case SortOrder.ascending:
                    list.sort(
                        (a, b) => a.audios.length.compareTo(b.audios.length));
                    break;
                  case SortOrder.decending:
                    list.sort(
                        (a, b) => b.audios.length.compareTo(a.audios.length));
                    break;
                }
              },
            ),
          ],
        );
      },
    );
  }
}

class _NewPlaylistDialog extends StatelessWidget {
  const _NewPlaylistDialog();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final editingController = TextEditingController();

    return Dialog(
      insetPadding: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12.0),
      ),
      child: SizedBox(
        width: 350.0,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 16.0),
                child: Text(
                  "新建歌单",
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 18.0,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Focus(
                onFocusChange: HotkeysHelper.onFocusChanges,
                child: TextField(
                  autofocus: true,
                  controller: editingController,
                  onSubmitted: (value) {
                    Navigator.pop(context, value);
                  },
                  decoration: const InputDecoration(
                    labelText: "歌单名称",
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(height: 16.0),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text("取消"),
                  ),
                  const SizedBox(width: 8.0),
                  TextButton(
                    onPressed: () {
                      Navigator.pop(context, editingController.text);
                    },
                    child: const Text("创建"),
                  ),
                ],
              )
            ],
          ),
        ),
      ),
    );
  }
}

class _EditPlaylistDialog extends StatelessWidget {
  const _EditPlaylistDialog();

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final editingController = TextEditingController();

    return Dialog(
      insetPadding: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12.0),
      ),
      child: SizedBox(
        width: 350.0,
        child: Padding(
          padding: const EdgeInsets.all(16.0),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 16.0),
                child: Text(
                  "修改歌单",
                  style: TextStyle(
                    color: scheme.onSurface,
                    fontSize: 18.0,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Focus(
                onFocusChange: HotkeysHelper.onFocusChanges,
                child: TextField(
                  autofocus: true,
                  controller: editingController,
                  onSubmitted: (value) {
                    Navigator.pop(context, value);
                  },
                  decoration: const InputDecoration(
                    labelText: "新歌单名称",
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(height: 16.0),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: const Text("取消"),
                  ),
                  const SizedBox(width: 8.0),
                  TextButton(
                    onPressed: () {
                      Navigator.pop(context, editingController.text);
                    },
                    child: const Text("创建"),
                  ),
                ],
              )
            ],
          ),
        ),
      ),
    );
  }
}

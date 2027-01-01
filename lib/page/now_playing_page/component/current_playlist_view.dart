import 'package:coriander_player/component/save_playlist_dialog.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

class CurrentPlaylistView extends StatefulWidget {
  const CurrentPlaylistView(
      {super.key, this.playbackService, this.saveAsPlaylist});
  final PlaybackPlaylistController? playbackService;
  final Future<void> Function(String name, List<Audio> items)? saveAsPlaylist;
  @override
  State<CurrentPlaylistView> createState() => _CurrentPlaylistViewState();
}

class _CurrentPlaylistViewState extends State<CurrentPlaylistView> {
  static const _rowHeight = 72.0;
  late PlaybackPlaylistController _playback;
  late final ScrollController _scroll;
  Object? _currentKey;
  bool _followCurrent = true;

  @override
  void initState() {
    super.initState();
    _playback = widget.playbackService ?? PlayService.instance.playbackService;
    _scroll = ScrollController();
    _attach();
  }

  Object? _activeKey() => _playback.playlist.value.isEmpty
      ? null
      : _playback.queueItemKey(_playback.playlistIndex);

  void _attach() {
    _currentKey = _activeKey();
    _playback.addListener(_queueChanged);
    _playback.playlist.addListener(_queueChanged);
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _locate(animate: false));
  }

  void _detach() {
    _playback.removeListener(_queueChanged);
    _playback.playlist.removeListener(_queueChanged);
  }

  @override
  void didUpdateWidget(covariant CurrentPlaylistView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playbackService != widget.playbackService) {
      _detach();
      _playback =
          widget.playbackService ?? PlayService.instance.playbackService;
      _attach();
    }
  }

  void _queueChanged() {
    final next = _activeKey();
    if (next == _currentKey) return;
    _currentKey = next;
    if (_followCurrent) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _locate());
    }
  }

  void _locate({bool animate = true}) {
    if (!mounted || !_scroll.hasClients) return;
    final offset = (_playback.playlistIndex * _rowHeight)
        .clamp(0.0, _scroll.position.maxScrollExtent)
        .toDouble();
    if (animate) {
      _scroll.animateTo(offset,
          duration: const Duration(milliseconds: 250), curve: Curves.easeOut);
    } else {
      _scroll.jumpTo(offset);
    }
  }

  void _edit(bool changed, String message) {
    if (!changed) return;
    final messenger = ScaffoldMessenger.of(context);
    messenger.hideCurrentSnackBar();
    messenger.showSnackBar(SnackBar(
        content: Text(message),
        action: SnackBarAction(
            label: '撤销', onPressed: () => _playback.undoQueueEdit())));
  }

  Future<void> _save() async {
    final snapshot = List<Audio>.of(_playback.playlist.value);
    final name = await showSavePlaylistDialog(context, snapshot,
        onSave: widget.saveAsPlaylist);
    if (!mounted || name == null) return;
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text('队列已保存为歌单“$name”')));
  }

  @override
  Widget build(BuildContext context) => Material(
        type: MaterialType.transparency,
        child: ListenableBuilder(
          listenable: Listenable.merge([_playback, _playback.playlist]),
          builder: (context, _) {
            final items = _playback.playlist.value;
            final current = _playback.playlistIndex;
            return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                      padding: const EdgeInsets.all(8),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('播放队列 · ${items.length} 首',
                                style: Theme.of(context).textTheme.titleLarge),
                            Wrap(children: [
                              IconButton(
                                  tooltip: '定位当前歌曲',
                                  icon: const Icon(Icons.my_location),
                                  onPressed: items.isEmpty
                                      ? null
                                      : () {
                                          _followCurrent = true;
                                          _locate();
                                        }),
                              IconButton(
                                  tooltip: '撤销队列操作',
                                  icon: const Icon(Icons.undo),
                                  onPressed: _playback.canUndoQueueEdit
                                      ? () => _playback.undoQueueEdit()
                                      : null),
                              IconButton(
                                  tooltip: '保存队列为歌单',
                                  icon: const Icon(Icons.playlist_add),
                                  onPressed: items.isEmpty ? null : _save),
                              IconButton(
                                  tooltip: '清空待播，保留当前歌曲',
                                  icon: const Icon(Icons.playlist_remove),
                                  onPressed: items.length <= 1
                                      ? null
                                      : () => _edit(
                                          _playback.clearUpcomingQueue(),
                                          '已清空待播，当前歌曲继续播放')),
                            ]),
                          ])),
                  Expanded(
                      child: items.isEmpty
                          ? const Center(child: Text('播放队列为空'))
                          : NotificationListener<UserScrollNotification>(
                              onNotification: (notification) {
                                if (notification.direction !=
                                    ScrollDirection.idle) {
                                  _followCurrent = false;
                                }
                                return false;
                              },
                              child: ReorderableListView.builder(
                                scrollController: _scroll,
                                itemExtent: _rowHeight,
                                itemCount: items.length,
                                buildDefaultDragHandles: false,
                                onReorder: _playback.moveQueueItem,
                                itemBuilder: (context, index) => SizedBox(
                                    key:
                                        ValueKey(_playback.queueItemKey(index)),
                                    height: _rowHeight,
                                    child: ListTile(
                                      selected: index == current,
                                      leading: index == current
                                          ? const Icon(Icons.play_arrow)
                                          : Text('${index + 1}'),
                                      title: Text(items[index].title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis),
                                      subtitle: Text(
                                          '${items[index].displayArtist} - ${items[index].album}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis),
                                      onTap: () =>
                                          _playback.playIndexOfPlaylist(index),
                                      trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            IconButton(
                                                key: ValueKey(
                                                    'remove-queue-$index'),
                                                tooltip: index == current
                                                    ? '正在播放，保留当前歌曲'
                                                    : '移除待播歌曲',
                                                icon: const Icon(Icons
                                                    .remove_circle_outline),
                                                onPressed: index == current
                                                    ? null
                                                    : () => _edit(
                                                        _playback
                                                            .removeQueueItem(
                                                                index),
                                                        '已移除待播歌曲')),
                                            ReorderableDragStartListener(
                                                index: index,
                                                child: const Tooltip(
                                                    message: '拖动调整顺序',
                                                    child: Padding(
                                                        padding:
                                                            EdgeInsets.all(8),
                                                        child: Icon(Icons
                                                            .drag_handle)))),
                                          ]),
                                    )),
                              ),
                            )),
                ]);
          },
        ),
      );

  @override
  void dispose() {
    _detach();
    _scroll.dispose();
    super.dispose();
  }
}

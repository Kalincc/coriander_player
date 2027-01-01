import 'package:coriander_player/hotkeys_helper.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/playlist.dart' as playlists;
import 'package:flutter/material.dart';

Future<String?> showSavePlaylistDialog(
  BuildContext context,
  List<Audio> items, {
  String? suggestion,
  Future<void> Function(String, List<Audio>)? onSave,
}) {
  playlists.Playlist? created;
  return showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _SavePlaylistDialog(
          items: items,
          suggestion: suggestion,
          onSave: onSave ??
              (name, tracks) async {
                // Reuse the same in-memory snapshot if the disk write needs a retry.
                created ??= playlists.createPlaylistFromAudios(name, tracks);
                await playlists.savePlaylists(rethrowOnError: true);
              }));
}

class _SavePlaylistDialog extends StatefulWidget {
  const _SavePlaylistDialog(
      {required this.items, required this.onSave, this.suggestion});
  final List<Audio> items;
  final String? suggestion;
  final Future<void> Function(String, List<Audio>) onSave;
  @override
  State<_SavePlaylistDialog> createState() => _SavePlaylistDialogState();
}

class _SavePlaylistDialogState extends State<_SavePlaylistDialog> {
  late final _name = TextEditingController(text: widget.suggestion);
  bool _saving = false;
  String? _attemptedName;
  String? _error;

  Future<void> _save() async {
    if (_saving) return;
    final name = _attemptedName ?? _name.text.trim();
    if (_attemptedName == null &&
        (name.isEmpty ||
            playlists.isReservedPlaylistName(name) ||
            playlists.PLAYLISTS.any((item) => item.name == name))) {
      setState(() => _error = '请填写未使用的歌单名称，不能使用“我喜欢”');
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _error = null;
      _attemptedName = name;
    });
    try {
      await widget.onSave(name, widget.items);
      if (mounted) Navigator.pop(context, name);
    } catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = '保存未完成，请重试。队列不受影响。\n$error';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
        canPop: !_saving,
        child: AlertDialog(
          title: Text(widget.suggestion == null ? '保存队列为歌单' : '保存为歌单'),
          content: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(widget.suggestion == null
                ? '保存当前队列的独立副本，重复文件只保留一首。'
                : '共 ${widget.items.length} 首歌曲，保存后可在「歌单」中查看。'),
            Focus(
                onFocusChange: HotkeysHelper.onFocusChanges,
                child: TextField(
                    controller: _name,
                    readOnly: _attemptedName != null,
                    decoration:
                        InputDecoration(labelText: '歌单名称', errorText: _error),
                    onSubmitted: (_) => _save())),
          ]),
          actions: [
            TextButton(
                onPressed: _saving ? null : () => Navigator.pop(context),
                child: const Text('取消')),
            FilledButton(
                onPressed: _saving ? null : _save,
                child: Text(_saving
                    ? '保存中…'
                    : _attemptedName == null
                        ? '保存'
                        : '重试保存')),
          ],
        ),
      );

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }
}

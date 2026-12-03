import 'dart:io';

import 'package:coriander_player/app_settings.dart';
import 'package:coriander_player/component/settings_tile.dart';
import 'package:coriander_player/hotkeys_helper.dart';
import 'package:coriander_player/library/artist_alias_store.dart';
import 'package:coriander_player/library/artist_merge_service.dart';
import 'package:coriander_player/library/artist_name_normalizer.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/local_json_store.dart';
import 'package:coriander_player/library/lyric_search_index.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as path;

Future<void> openArtistMerge(BuildContext context, {String? source}) async {
  try {
    final directory = await getAppDataDir();
    final aliases = ArtistAliasStore(LocalJsonStore(directory));
    await aliases.load();
    final service = ArtistMergeService(
      library: AudioLibrary.instance,
      aliases: aliases,
      separator: RegExp(AppSettings.instance.artistSplitPattern),
      loadedAudioPath: () =>
          PlayService.instance.playbackService.nowPlaying?.path,
      refresh: () async {
        await PlayService.instance.reconcilePlaybackData(
            AudioLibrary.instance.audioCollection,
            removeMissing: false);
        await LyricSearchIndex.instance.syncCurrentLibrary();
      },
    );
    if (context.mounted) {
      await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => ArtistMergeDialog(service: service, source: source));
    }
  } catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('艺术家管理未完成：$error')));
    }
  }
}

class ArtistAliasEditor extends StatelessWidget {
  const ArtistAliasEditor({super.key, required this.enabled});
  final bool enabled;

  @override
  Widget build(BuildContext context) => SettingsTile(
        description: '艺术家别名、合并与标签备份',
        action: FilledButton.icon(
            onPressed: enabled ? () => openArtistMerge(context) : null,
            icon: const Icon(Icons.merge),
            label: const Text('管理艺术家别名')),
      );
}

class ArtistMergeDialog extends StatefulWidget {
  const ArtistMergeDialog({super.key, required this.service, this.source});
  final ArtistMergeService service;
  final String? source;
  @override
  State<ArtistMergeDialog> createState() => _ArtistMergeDialogState();
}

class _ArtistMergeDialogState extends State<ArtistMergeDialog> {
  late final _names = widget.service.library.artistCollection.keys.toList()
    ..sort();
  late String? _source = widget.source ?? _names.firstOrNull;
  late final _target = TextEditingController(text: _source ?? '');
  bool _writeTags = false;
  bool _busy = false;
  String? _status;
  ArtistEditResult? _result;
  (String?, String)? _previewFor;
  ArtistMergePreview? _cachedPreview;

  ArtistMergePreview? get _preview {
    final key = (_source, _target.text);
    if (_previewFor == key) return _cachedPreview;
    _previewFor = key;
    _cachedPreview = null;
    if (_source == null) return null;
    try {
      return _cachedPreview = widget.service.preview(_source!, _target.text);
    } on FormatException {
      return null;
    }
  }

  Future<void> _run(Future<ArtistEditResult?> Function() action) async {
    setState(() {
      _busy = true;
      _status = '正在处理…';
      _result = null;
    });
    try {
      final result = await action();
      if (mounted) {
        setState(() {
          _previewFor = null;
          _result = result;
          _status = result == null
              ? '库内归类已更新；没有修改音乐文件'
              : '文件处理完成：${result.succeeded} 个成功，${result.failures.length} 个跳过或失败';
        });
      }
    } catch (error) {
      if (mounted) {
        setState(() {
          _previewFor = null;
          _status = '操作未全部完成：$error\n已完成的文件操作可在备份中恢复。';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _progress(int done, int total) {
    if (mounted) setState(() => _status = '正在处理文件 $done / $total');
  }

  Future<void> _restore() async {
    final batches = await widget.service.backupBatches();
    if (!mounted) return;
    if (batches.isEmpty) {
      setState(() => _status = '还没有标签备份');
      return;
    }
    final batch = await showDialog<Directory>(
        context: context,
        builder: (context) => SimpleDialog(
              title: const Text('选择要恢复的批次（最新在前）'),
              children: [
                for (final batch in batches.take(30))
                  SimpleDialogOption(
                      onPressed: () => Navigator.pop(context, batch),
                      child: Text(path.basename(batch.path)))
              ],
            ));
    if (!mounted || batch == null) return;
    final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
              title: const Text('恢复音乐文件标签？'),
              content: const Text(
                  '恢复该批次的原文件备份，不撤销库内别名规则。文件若在写回后又被修改，会跳过以免覆盖你的后续编辑。'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: const Text('取消')),
                FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: const Text('恢复这个批次'))
              ],
            ));
    if (confirmed == true && mounted) {
      await _run(() => widget.service.restore(batch, onProgress: _progress));
    }
  }

  Future<void> _rules() async {
    await showDialog<void>(
        context: context,
        builder: (context) => StatefulBuilder(
              builder: (context, update) {
                final rules = {
                  ...artistOnlineAliases,
                  ...commonArtistAliases,
                  ...artistNameOverrides
                }.entries.toList();
                return AlertDialog(
                  title: const Text('别名规则（仅影响播放器）'),
                  content: SizedBox(
                      width: 430,
                      height: 300,
                      child: ListView(
                        children: [
                          for (final entry in rules)
                            ListTile(
                              title: Text('${entry.key} → ${entry.value}'),
                              subtitle: Text(artistNameKey(entry.key) ==
                                      artistNameKey(entry.value)
                                  ? '已停用自动别名'
                                  : artistOnlineAliases
                                              .containsKey(entry.key) &&
                                          !artistNameOverrides
                                              .containsKey(entry.key)
                                      ? '在线识别归类（MusicBrainz）'
                                      : '自动归类'),
                              trailing: TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () async {
                                          await _run(() async {
                                            await widget.service
                                                .undoAlias(entry.key);
                                            return null;
                                          });
                                          if (context.mounted) update(() {});
                                        },
                                  child: const Text('取消别名')),
                            )
                        ],
                      )),
                  actions: [
                    TextButton(
                        onPressed: () => Navigator.pop(context),
                        child: const Text('返回'))
                  ],
                );
              },
            ));
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    return PopScope(
        canPop: !_busy,
        child: AlertDialog(
          title: const Text('合并艺术家与写回标签'),
          content: SizedBox(
              width: 550,
              height: MediaQuery.sizeOf(context).height * .62,
              child: ListView(children: [
                const Text('默认只合并播放器内的归类；不会修改音乐文件。常见别名自动识别，未知名字由你确认。'),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                    initialValue: _source,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: '源艺术家'),
                    items: [
                      for (final name in _names)
                        DropdownMenuItem(
                            value: name,
                            child: Text(name, overflow: TextOverflow.ellipsis))
                    ],
                    onChanged: _busy
                        ? null
                        : (name) => setState(() {
                              _source = name;
                              _target.text = name ?? '';
                              _result = null;
                            })),
                const SizedBox(height: 12),
                Focus(
                    onFocusChange: HotkeysHelper.onFocusChanges,
                    child: TextField(
                        controller: _target,
                        enabled: !_busy,
                        decoration:
                            const InputDecoration(labelText: '合并到（可以输入新名字）'),
                        onChanged: (_) => setState(() => _result = null))),
                DropdownButton<String>(
                    isExpanded: true,
                    hint: const Text('或选择已有艺术家'),
                    items: [
                      for (final name
                          in widget.service.library.artistCollection.keys)
                        DropdownMenuItem(
                            value: name,
                            child: Text(name, overflow: TextOverflow.ellipsis))
                    ],
                    onChanged: _busy
                        ? null
                        : (name) => setState(() {
                              _target.text = name ?? '';
                              _result = null;
                            })),
                CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    value: _writeTags,
                    onChanged: _busy
                        ? null
                        : (value) => setState(() => _writeTags = value!),
                    title: const Text('同时将修改写回音乐文件标签'),
                    subtitle: const Text(
                        '仅手动确认的本批次生效。支持 FLAC、MP3、WAV；先保留完整原文件备份，会占用额外磁盘空间。')),
                if (preview != null) ...[
                  Text(
                      '归入「${preview.target}」：${preview.songs} 个文件；标签有变化：${preview.changes.length} 个'),
                  if (_writeTags) ...[
                    const Text(
                        '下列为写回预览；保留其他合唱成员，专辑艺术家仅替换匹配别名。当前加载、只读或无法安全处理的文件将跳过。'),
                    SizedBox(
                        height: 180,
                        child: ListView.builder(
                          itemCount: preview.changes.length,
                          itemBuilder: (_, index) {
                            final change = preview.changes[index];
                            return Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 5),
                                child: Text(
                                    '${change.audio.path}\n歌手：${change.audio.artist} → ${change.artist}'
                                    '${change.albumArtist != change.audio.albumArtist ? '\n专辑艺术家：${change.audio.albumArtist} → ${change.albumArtist}' : ''}'));
                          },
                        )),
                  ],
                ] else
                  const Text('请填写有效的目标名字；不能合并“群星”或未知艺术家。'),
                if (_busy) const LinearProgressIndicator(),
                if (_status != null)
                  Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: Text(_status!)),
                if (_result?.backupDirectory != null)
                  SelectableText('备份目录：${_result!.backupDirectory}'),
                for (final failure in _result?.failures.entries ??
                    const <MapEntry<String, String>>[])
                  SelectableText('${failure.key}\n${failure.value}\n'),
                const Divider(),
                Wrap(children: [
                  TextButton(
                      onPressed: _busy ? null : _rules,
                      child: const Text('管理别名规则')),
                  TextButton(
                      onPressed: _busy || widget.service.aliases.history.isEmpty
                          ? null
                          : () => _run(() async {
                                await widget.service.undoLastMerge();
                                return null;
                              }),
                      child: const Text('撤销最近一次库内合并')),
                  TextButton(
                      onPressed: _busy ? null : _restore,
                      child: const Text('从备份恢复文件标签')),
                ]),
                const Text('撤销合并不会恢复已经写回的文件；恢复文件标签也不会删除别名规则。'),
              ])),
          actions: [
            TextButton(
                onPressed: _busy ? null : () => Navigator.pop(context),
                child: const Text('关闭')),
            FilledButton(
                onPressed: _busy || preview == null
                    ? null
                    : () => _run(() async {
                          final result = await widget.service.apply(preview,
                              writeTags: _writeTags, onProgress: _progress);
                          return _writeTags ? result : null;
                        }),
                child: Text(_writeTags ? '确认合并并写回' : '仅合并播放器内归类'))
          ],
        ));
  }

  @override
  void dispose() {
    _target.dispose();
    super.dispose();
  }
}

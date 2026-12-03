import 'dart:async';

import 'package:coriander_player/component/settings_tile.dart';
import 'package:coriander_player/library/artist_identity_service.dart';
import 'package:coriander_player/library/artist_name_normalizer.dart';
import 'package:coriander_player/library/library_update_coordinator.dart';
import 'package:flutter/material.dart';

class ArtistIdentityEditor extends StatelessWidget {
  const ArtistIdentityEditor({super.key, this.service});
  final ArtistIdentityService? service;

  @override
  Widget build(BuildContext context) {
    final identities = service ?? ArtistIdentityService.instance;
    if (identities == null) {
      return const SettingsTile(description: '在线艺术家识别', action: Text('暂不可用'));
    }
    return ListenableBuilder(
      listenable: identities,
      builder: (context, _) => SettingsTile(
        description: '在线艺术家识别',
        action: FilledButton.icon(
          icon: const Icon(Icons.manage_search),
          label: Text(identities.running
              ? '识别中 ${identities.completed}/${identities.total}'
              : '管理识别与待确认（${identities.unresolved.length}）'),
          onPressed: () => showDialog<void>(
              context: context,
              builder: (_) => ArtistIdentityDialog(service: identities)),
        ),
      ),
    );
  }
}

class ArtistIdentityDialog extends StatefulWidget {
  const ArtistIdentityDialog({super.key, required this.service});
  final ArtistIdentityService service;

  @override
  State<ArtistIdentityDialog> createState() => _ArtistIdentityDialogState();
}

class _ArtistIdentityDialogState extends State<ArtistIdentityDialog> {
  final Map<String, String> _choices = {};
  String? _error;

  Future<void> _act(Future<void> Function() action) async {
    setState(() => _error = null);
    try {
      await action();
    } catch (error) {
      if (mounted) setState(() => _error = '操作未完成：$error');
    }
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: Listenable.merge(
            [widget.service, libraryScanBusy, libraryEditBusy]),
        builder: (context, _) {
          final service = widget.service;
          final records = service.unresolved;
          final byKey = {
            for (final record in records) artistNameKey(record.source): record
          };
          _choices.removeWhere((key, id) =>
              !(byKey[key]?.candidates.any((candidate) => candidate.id == id) ??
                  false));
          final disabled =
              service.busy || service.libraryBusy || !service.available;
          final theme = Theme.of(context);
          return AlertDialog(
            title: const Text('在线艺术家识别'),
            content: SizedBox(
              width: 620,
              height: MediaQuery.sizeOf(context).height * .62,
              child: CustomScrollView(slivers: [
                SliverToBoxAdapter(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text('允许在线自动识别'),
                        value: service.enabled,
                        onChanged: service.available && !service.changing
                            ? (value) =>
                                unawaited(_act(() => service.setEnabled(value)))
                            : null,
                      ),
                      const Text(
                          '通过 MusicBrainz 查询艺术家、少量专辑和歌名文本；不上传音乐文件或本地路径。可靠结果自动归类，其余由你确认。'),
                      const SizedBox(height: 8),
                      Text(
                          '已确认 ${service.acceptedCount} 个名称 · 待处理 ${records.length} 个'),
                      const SizedBox(height: 8),
                      if (service.running)
                        LinearProgressIndicator(
                            value: service.total > 0
                                ? service.completed / service.total
                                : null),
                      Semantics(
                          liveRegion: true,
                          child: Text(_error ?? service.status,
                              key: const Key('artist-identity-status'),
                              style: _error != null || service.hasError
                                  ? TextStyle(color: theme.colorScheme.error)
                                  : null)),
                      if (service.libraryBusy)
                        const Text('音乐库任务进行中，识别结果会等待任务结束后再应用。'),
                      const Divider(),
                    ])),
                if (records.isEmpty)
                  const SliverToBoxAdapter(
                      child: Padding(
                          padding: EdgeInsets.symmetric(vertical: 16),
                          child: Text('暂无待确认项。启用后会在音乐库加载或扫描完成后后台识别。')))
                else
                  SliverList.builder(
                    itemCount: records.length,
                    itemBuilder: (context, index) {
                      final record = records[index];
                      final key = artistNameKey(record.source);
                      final selected = record.candidates
                          .where((candidate) => candidate.id == _choices[key])
                          .firstOrNull;
                      return Card(
                          child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text('来源：${record.source}',
                                  style: theme.textTheme.titleMedium),
                              const SizedBox(height: 8),
                              if (record.candidates.isEmpty)
                                const Text('未找到候选，保留原名。仍可通过“管理艺术家别名”手动合并。')
                              else
                                DropdownButtonFormField<String>(
                                  key: ValueKey('artist-identity-choice-$key'),
                                  initialValue: _choices[key],
                                  isExpanded: true,
                                  menuMaxHeight: 300,
                                  decoration: const InputDecoration(
                                      labelText: '选择匹配的艺术家'),
                                  items: [
                                    for (final candidate in record.candidates)
                                      DropdownMenuItem(
                                          value: candidate.id,
                                          child: Text(
                                              '${candidate.name}${candidate.description.isEmpty ? '' : ' · ${candidate.description}'}',
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis))
                                  ],
                                  onChanged: disabled
                                      ? null
                                      : (value) => setState(() {
                                            if (value != null) {
                                              _choices[key] = value;
                                            }
                                          }),
                                ),
                              if (selected != null) ...[
                                const SizedBox(height: 8),
                                Text(
                                    '别名：${selected.aliases.take(5).join('、')}'),
                                if (selected.evidence.isNotEmpty)
                                  Text(selected.evidence),
                                SelectableText(
                                    '资料来源：https://musicbrainz.org/artist/${selected.id}',
                                    style: theme.textTheme.bodySmall),
                              ],
                              Align(
                                  alignment: Alignment.centerRight,
                                  child: TextButton(
                                      onPressed: disabled
                                          ? null
                                          : () => unawaited(
                                              _act(() => service.ignore(key))),
                                      child: const Text('忽略这个名称'))),
                            ]),
                      ));
                    },
                  ),
                const SliverToBoxAdapter(
                    child: Padding(
                        padding: EdgeInsets.only(top: 8),
                        child: Text(
                            '只更新播放器归类，不改歌曲标签。关闭窗口可继续后台识别；关闭在线开关仍保留已确认缓存。重新识别会重查未确认和已忽略的名称。',
                            style: TextStyle(fontSize: 12)))),
              ]),
            ),
            actions: [
              if (service.running)
                TextButton(onPressed: service.cancel, child: const Text('停止识别'))
              else
                TextButton(
                    onPressed: disabled || !service.enabled
                        ? null
                        : () => unawaited(_act(
                            () => service.identify(retryUnresolved: true))),
                    child: const Text('重新识别未确认项')),
              TextButton(
                  onPressed: () => Navigator.pop(context),
                  child: Text(service.running ? '后台继续' : '关闭')),
              FilledButton(
                  onPressed: disabled || _choices.isEmpty
                      ? null
                      : () => unawaited(
                          _act(() => service.confirm(Map.of(_choices)))),
                  child: Text('确认所选（${_choices.length}）')),
            ],
          );
        },
      );
}

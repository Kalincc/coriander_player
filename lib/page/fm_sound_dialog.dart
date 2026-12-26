import 'package:coriander_player/app_preference.dart';
import 'package:coriander_player/library/audio_library.dart';
import 'package:coriander_player/library/fm_sound.dart';
import 'package:coriander_player/play_service/fm_analyzer.dart';
import 'package:flutter/material.dart';

class FmSoundDialog extends StatefulWidget {
  const FmSoundDialog({super.key, required this.analyzer});
  final FmAnalyzer analyzer;

  @override
  State<FmSoundDialog> createState() => _FmSoundDialogState();
}

class _FmSoundDialogState extends State<FmSoundDialog> {
  final _pref = AppPreference.instance.playbackPref;
  late FmSoundMode _mode = _pref.fmSound;
  bool _checking = true;
  List<Audio> get _songs => AudioLibrary.instance.audioCollection;

  @override
  void initState() {
    super.initState();
    widget.analyzer.inspect(_songs).whenComplete(() {
      if (mounted) setState(() => _checking = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final task = widget.analyzer;
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('听感推荐'),
      scrollable: true,
      content: SizedBox(
          width: 430,
          child: ListenableBuilder(
            listenable: task,
            builder: (context, _) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<FmSoundMode>(
                  showSelectedIcon: false,
                  segments: const [
                    ButtonSegment(value: FmSoundMode.off, label: Text('关闭')),
                    ButtonSegment(
                        value: FmSoundMode.similar, label: Text('相似推荐')),
                    ButtonSegment(value: FmSoundMode.roam, label: Text('音乐漫游')),
                  ],
                  selected: {_mode},
                  onSelectionChanged: (modes) =>
                      setState(() => _mode = modes.single),
                ),
                const SizedBox(height: 14),
                Text(switch (_mode) {
                  FmSoundMode.off => '沿用听歌习惯推荐，保留已分析的缓存。',
                  FmSoundMode.similar => '围绕最近听过的歌曲，寻找音色和编曲相近的作品。',
                  FmSoundMode.roam => '每首歌接续上一首的听感，逐渐探索其他风格。',
                }),
                const Divider(height: 32),
                Text('已分析 ${task.indexed} / ${task.total} 首',
                    style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                LinearProgressIndicator(
                    value: _checking
                        ? null
                        : task.total == 0
                            ? 0
                            : (task.indexed / task.total).clamp(0.0, 1.0)),
                const SizedBox(height: 10),
                Text(task.status.isEmpty
                    ? '仅在暂停或未播放时分析。恢复播放会停止分析，下次可继续。'
                    : task.status),
                const SizedBox(height: 12),
                OutlinedButton(
                  onPressed: task.busy
                      ? task.interrupt
                      : _checking ||
                              _songs.isEmpty ||
                              task.indexed == task.total
                          ? null
                          : () {
                              if (_mode == FmSoundMode.off) {
                                setState(() => _mode = FmSoundMode.similar);
                              }
                              task.analyze(_songs);
                            },
                  child: Text(task.busy
                      ? '停止分析'
                      : task.installed
                          ? '继续分析'
                          : '下载模型并分析'),
                ),
                const SizedBox(height: 8),
                Text(
                    '首次从 essentia.upf.edu 下载 Discogs-EffNet（17.2 MiB，CC BY-NC-SA 4.0）。音频只在本机处理，未分析的歌曲仍可推荐。',
                    style: theme.textTheme.bodySmall),
              ],
            ),
          )),
      actions: [
        TextButton(
            onPressed: () => Navigator.pop(context), child: const Text('关闭窗口')),
        FilledButton(
            onPressed: () {
              _pref.fmSound = _mode;
              Navigator.pop(context, true);
            },
            child: const Text('应用到 FM')),
      ],
    );
  }
}

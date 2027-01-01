import 'package:coriander_player/component/interaction_motion.dart';
import 'package:coriander_player/play_service/play_service.dart';
import 'package:coriander_player/play_service/playback_service.dart';
import 'package:coriander_player/src/bass/bass_player.dart';
import 'package:coriander_player/page/now_playing_page/component/filled_icon_button_style.dart';
import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

class DesktopLyricSwitch extends StatelessWidget {
  const DesktopLyricSwitch({super.key, this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: PlayService.instance.desktopLyricService,
      builder: (context, _) {
        final desktopLyricService = PlayService.instance.desktopLyricService;
        return FutureBuilder(
          future: desktopLyricService.desktopLyric,
          builder: (context, snapshot) => IconButton(
            tooltip: "桌面歌词；现在：${snapshot.data == null ? "禁用" : "启用"}",
            onPressed: snapshot.data == null
                ? desktopLyricService.startDesktopLyric
                : desktopLyricService.isLocked
                    ? desktopLyricService.sendUnlockMessage
                    : desktopLyricService.killDesktopLyric,
            icon: snapshot.connectionState == ConnectionState.done
                ? compact && !desktopLyricService.isLocked
                    ? DecoratedBox(
                        decoration: BoxDecoration(
                            color:
                                snapshot.data == null ? null : scheme.primary,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                                color: snapshot.data == null
                                    ? scheme.onSurfaceVariant
                                    : scheme.primary)),
                        child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 2),
                            child: Text('词',
                                style: TextStyle(
                                    height: 1.3,
                                    fontSize: 12,
                                    color: snapshot.data == null
                                        ? scheme.onSurface
                                        : scheme.onPrimary))))
                    : Icon(
                        desktopLyricService.isLocked
                            ? Symbols.lock
                            : Symbols.toast,
                        fill: snapshot.data == null ? 0 : 1,
                      )
                : const SizedBox(
                    width: 20,
                    height: 20,
                    child: CircularProgressIndicator(),
                  ),
            color: scheme.onSecondaryContainer,
          ),
        );
      },
    );
  }
}

class PlaybackModeButton extends StatelessWidget {
  const PlaybackModeButton({super.key, this.player});
  final PlaybackService? player;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = player ?? PlayService.instance.playbackService;

    return ValueListenableBuilder(
      valueListenable: playbackService.playMode,
      builder: (context, playMode, _) {
        late IconData result;
        if (playMode == PlayMode.forward) {
          result = Symbols.repeat;
        } else if (playMode == PlayMode.loop) {
          result = Symbols.repeat_on;
        } else {
          result = Symbols.repeat_one_on;
        }

        return IconButton(
          tooltip: "播放模式；现在：${switch (playMode) {
            PlayMode.forward => "顺序播放",
            PlayMode.loop => "列表循环",
            PlayMode.singleLoop => "单曲循环",
          }}",
          onPressed: () {
            if (playMode == PlayMode.forward) {
              playbackService.setPlayMode(PlayMode.loop);
            } else if (playMode == PlayMode.loop) {
              playbackService.setPlayMode(PlayMode.singleLoop);
            } else {
              playbackService.setPlayMode(PlayMode.forward);
            }
          },
          icon: Icon(result),
          color: scheme.onSecondaryContainer,
        );
      },
    );
  }
}

class PlaybackShuffleButton extends StatelessWidget {
  const PlaybackShuffleButton({super.key, this.player});
  final PlaybackService? player;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = player ?? PlayService.instance.playbackService;

    return ValueListenableBuilder(
      valueListenable: playbackService.shuffle,
      builder: (context, shuffle, _) => IconButton(
        tooltip: "随机；现在：${shuffle ? "启用" : "禁用"}",
        onPressed: () {
          playbackService.useShuffle(!shuffle);
        },
        icon: Icon(shuffle ? Symbols.shuffle_on : Symbols.shuffle),
        color: scheme.onSecondaryContainer,
      ),
    );
  }
}

/// previous audio, pause/resume, next audio
class PlaybackTransport extends StatelessWidget {
  const PlaybackTransport({super.key, this.player, this.compact = false});
  final bool compact;
  final PlaybackService? player;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final playbackService = player ?? PlayService.instance.playbackService;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        IconButton(
          tooltip: "上一曲",
          onPressed: playbackService.lastAudio,
          icon: const Icon(Symbols.skip_previous),
          style: compact
              ? IconButton.styleFrom(iconSize: 23)
                  .copyWith(foregroundBuilder: InteractionMotion.press)
              : LargeFilledIconButtonStyle(primary: false, scheme: scheme),
        ),
        SizedBox(width: compact ? 6 : 16),
        StreamBuilder(
          stream: playbackService.playerStateStream,
          initialData: playbackService.playerState,
          builder: (context, snapshot) {
            final playerState = snapshot.data!;
            late void Function() onTap;
            if (playerState == PlayerState.playing) {
              onTap = playbackService.pause;
            } else if (playerState == PlayerState.completed) {
              onTap = playbackService.playAgain;
            } else {
              onTap = playbackService.start;
            }

            return IconButton(
              tooltip: playerState == PlayerState.playing ? "暂停" : "播放",
              onPressed: onTap,
              icon: Icon(
                playerState == PlayerState.playing
                    ? Symbols.pause
                    : Symbols.play_arrow,
              ),
              style: compact
                  ? IconButton.styleFrom(
                          backgroundColor: scheme.primary,
                          foregroundColor: scheme.onPrimary,
                          iconSize: 23,
                          minimumSize: const Size.square(50))
                      .copyWith(foregroundBuilder: InteractionMotion.press)
                  : LargeFilledIconButtonStyle(primary: true, scheme: scheme),
            );
          },
        ),
        SizedBox(width: compact ? 6 : 16),
        IconButton(
          tooltip: "下一曲",
          onPressed: playbackService.nextAudio,
          icon: const Icon(Symbols.skip_next),
          style: compact
              ? IconButton.styleFrom(iconSize: 23)
                  .copyWith(foregroundBuilder: InteractionMotion.press)
              : LargeFilledIconButtonStyle(primary: false, scheme: scheme),
        ),
      ],
    );
  }
}

import 'dart:math' as math;
import 'package:coriander_player/app_preference.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

class VolumeWheel extends StatelessWidget {
  const VolumeWheel({super.key, required this.onChanged, required this.child});
  final Widget child;
  final ValueChanged<double> onChanged;
  @override
  Widget build(BuildContext context) => Listener(
        behavior: HitTestBehavior.opaque,
        onPointerSignal: (event) {
          if (event is! PointerScrollEvent || event.scrollDelta.dy == 0) {
            return;
          }
          GestureBinding.instance.pointerSignalResolver.register(event, (_) {
            final current = AppPreference.instance.playbackPref.volumeDsp;
            final next =
                (current - event.scrollDelta.dy.sign * .02).clamp(0.0, 1.0);
            if (next != current) onChanged(next);
          });
        },
        child: child,
      );
}

String playbackTime(double seconds) {
  final n = seconds.floor();
  String two(int v) => v.toString().padLeft(2, '0');
  return '${two(n ~/ 60)}:${two(n % 60)}';
}

/// Hover feedback only. Never reads the audio device or seeks the track.
class SeekPreview extends StatefulWidget {
  const SeekPreview(
      {super.key,
      required this.child,
      required this.length,
      required this.inset,
      required this.bottom,
      this.drag});
  final Widget child;
  final double length, inset, bottom;
  final double? drag;
  @override
  State<SeekPreview> createState() => _SeekPreviewState();
}

class _SeekPreviewState extends State<SeekPreview> {
  final _hoverX = ValueNotifier<double?>(null);
  @override
  void dispose() {
    _hoverX.dispose();
    super.dispose();
  }

  void _hoverAt(PointerEvent event) {
    if (widget.length > 0 && event.buttons == 0) {
      _hoverX.value = event.localPosition.dx;
    }
  }

  @override
  Widget build(BuildContext context) => MouseRegion(
        onEnter: _hoverAt,
        onHover: _hoverAt,
        onExit: (_) => _hoverX.value = null,
        child: Listener(
          onPointerDown: (_) => _hoverX.value = null,
          child: LayoutBuilder(
              builder: (context, box) => Stack(
                    fit: StackFit.passthrough,
                    clipBehavior: Clip.none,
                    children: [
                      widget.child,
                      ValueListenableBuilder<double?>(
                        valueListenable: _hoverX,
                        builder: (context, x, _) => _preview(context, box, x),
                      ),
                    ],
                  )),
        ),
      );
  Widget _preview(BuildContext context, BoxConstraints box, double? hoverX) {
    if (!widget.length.isFinite ||
        widget.length <= 0 ||
        (widget.drag == null && hoverX == null)) {
      return const IgnorePointer(child: SizedBox.shrink());
    }
    final inset = widget.inset;
    final width = math.max(1.0, box.maxWidth - 2 * inset);
    final rtl = Directionality.of(context) == TextDirection.rtl;
    final hover = (((hoverX ?? inset) - inset) / width).clamp(0.0, 1.0);
    final seconds = widget.drag ?? (rtl ? 1 - hover : hover) * widget.length;
    final ratio = seconds / widget.length;
    final x = inset + width * (rtl ? 1 - ratio : ratio);
    final scheme = Theme.of(context).colorScheme;
    return Positioned(
      bottom: widget.bottom,
      left: x - 32,
      width: 64,
      child: IgnorePointer(
          child: DecoratedBox(
        decoration: BoxDecoration(
            color: scheme.inverseSurface,
            borderRadius: BorderRadius.circular(7)),
        child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Text(playbackTime(seconds),
                key: const ValueKey('seek-preview'),
                textAlign: TextAlign.center,
                style: TextStyle(
                    color: scheme.onInverseSurface,
                    fontSize: 12,
                    fontFeatures: const [FontFeature.tabularFigures()]))),
      )),
    );
  }
}

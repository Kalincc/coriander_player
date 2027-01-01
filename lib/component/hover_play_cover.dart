import 'package:flutter/material.dart';
import 'package:material_symbols_icons/symbols.dart';

/// Keep the cover's own tap and drag gestures. Only the corner button plays.
class HoverPlayCover extends StatefulWidget {
  const HoverPlayCover({
    super.key,
    required this.child,
    required this.onPlay,
    required this.tooltip,
    this.compact = false,
    this.framed = true,
  });

  final Widget child;
  final VoidCallback? onPlay;
  final String tooltip;
  final bool compact;
  final bool framed;

  @override
  State<HoverPlayCover> createState() => _HoverPlayCoverState();
}

class _HoverPlayCoverState extends State<HoverPlayCover> {
  bool _inside = false;

  @override
  Widget build(BuildContext context) {
    if (widget.onPlay == null) return widget.child;
    final visible = _inside;
    final reduce = MediaQuery.disableAnimationsOf(context);
    // Leave the centre of a 48 px thumbnail available for opening details.
    final size = widget.compact ? 22.0 : 40.0;
    return MouseRegion(
      onEnter: (_) => setState(() => _inside = true),
      onExit: (_) => setState(() => _inside = false),
      child: TweenAnimationBuilder<double>(
        duration: reduce ? Duration.zero : const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        tween: Tween(end: visible ? 1.0 : 0.0),
        child: widget.child,
        builder: (context, t, art) => Stack(
          children: [
            if (widget.framed)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Transform.scale(
                    scale: 1 + (reduce ? 0 : .03 * t), child: art),
              )
            else
              art!,
            if (t > 0 && widget.framed)
              Positioned.fill(
                  child: IgnorePointer(
                      child: DecoratedBox(
                decoration: BoxDecoration(
                    color: Colors.black.withAlpha((44 * t).round()),
                    borderRadius: BorderRadius.circular(8)),
              ))),
            if (t > 0)
              Positioned(
                right: widget.compact ? 1 : 10,
                bottom: widget.compact ? 1 : 10,
                child: IgnorePointer(
                  ignoring: !visible,
                  child: Opacity(
                      opacity: t,
                      child: SizedBox.square(
                        dimension: size,
                        child: IconButton.filled(
                          tooltip: widget.tooltip,
                          padding: EdgeInsets.zero,
                          onPressed: widget.onPlay,
                          icon: Icon(Symbols.play_arrow,
                              fill: 1, size: widget.compact ? 19 : 26),
                        ),
                      )),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

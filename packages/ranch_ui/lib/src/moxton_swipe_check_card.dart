import 'package:flutter/material.dart';

import 'moxton_haptics.dart';
import 'moxton_theme.dart';

/// 右滑快速打卡/完工阈值判定（借鉴 OpenUI Shots 0381 Clear Swipe Right to Check）。
abstract final class MoxtonSwipeCheckMath {
  static bool shouldCommit({
    required double dragDx,
    required double width,
    required double velocityX,
    double thresholdFraction = 0.34,
    double minThresholdPx = 88.0,
    double flickVelocity = 520.0,
  }) {
    if (dragDx <= 0) return false;
    final threshold = (width * thresholdFraction).clamp(minThresholdPx, 160.0);
    if (dragDx >= threshold) return true;
    return velocityX >= flickVelocity && dragDx >= 32.0;
  }
}

/// 右滑快速打卡/完工包装卡（Shots 0381 骨架 + Moxton 深炭黑/语义色皮肤）：
/// - 仅响应向右拖动；短拖松手平滑取消回位，快滑或过阈值触发提交；
/// - 严格去掉音效与弹性过冲（单调 `Curves.easeOutCubic`），减弱动画下零位移动画；
/// - 业务侧始终同时保留常规 >= 48dp 按钮入口，避免户外戴手套误触。
class MoxtonSwipeCheckCard extends StatefulWidget {
  const MoxtonSwipeCheckCard({
    required this.child,
    required this.enabled,
    required this.idleLabel,
    required this.releaseLabel,
    required this.onCommit,
    this.actionColor = MoxtonColors.success,
    this.actionIcon = Icons.check_rounded,
    this.completedVisual = false,
    super.key,
  });

  final Widget child;
  final bool enabled;
  final String idleLabel;
  final String releaseLabel;
  final VoidCallback onCommit;
  final Color actionColor;
  final IconData actionIcon;
  final bool completedVisual;

  @override
  State<MoxtonSwipeCheckCard> createState() => _MoxtonSwipeCheckCardState();
}

class _MoxtonSwipeCheckCardState extends State<MoxtonSwipeCheckCard>
    with SingleTickerProviderStateMixin {
  double _dragDx = 0;
  double _cardWidth = 320;
  bool _dragging = false;
  bool _crossedThreshold = false;

  double get _threshold => (_cardWidth * 0.34).clamp(88.0, 160.0);

  void _onDragStart(DragStartDetails details) {
    if (!widget.enabled) return;
    _dragging = true;
    _crossedThreshold = false;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    if (!widget.enabled || !_dragging) return;
    final next = (_dragDx + details.delta.dx).clamp(0.0, _cardWidth * 0.55);
    final crossed = next >= _threshold;
    if (crossed && !_crossedThreshold) {
      MoxtonHaptics.selection();
    }
    _crossedThreshold = crossed;
    setState(() => _dragDx = next);
  }

  void _onDragEnd(DragEndDetails details) {
    if (!widget.enabled || !_dragging) return;
    final velocity = details.primaryVelocity ?? 0.0;
    final commit = MoxtonSwipeCheckMath.shouldCommit(
      dragDx: _dragDx,
      width: _cardWidth,
      velocityX: velocity,
    );
    setState(() {
      _dragging = false;
      _dragDx = 0;
      _crossedThreshold = false;
    });
    if (commit) {
      MoxtonHaptics.medium();
      widget.onCommit();
    }
  }

  void _onDragCancel() {
    if (!_dragging && _dragDx == 0) return;
    setState(() {
      _dragging = false;
      _dragDx = 0;
      _crossedThreshold = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final settleDuration = _dragging || reduced
        ? Duration.zero
        : const Duration(milliseconds: 180);
    final progress = (_dragDx / _threshold).clamp(0.0, 1.0);
    final ready = progress >= 1.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth.isFinite && constraints.maxWidth > 0) {
          _cardWidth = constraints.maxWidth;
        }
        return ClipRRect(
          borderRadius: BorderRadius.circular(MoxtonRadius.card),
          child: Stack(
            children: [
              if (widget.enabled && _dragDx > 0)
                Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Color.alphaBlend(
                        widget.actionColor.withValues(
                          alpha: ready ? 0.22 : 0.10,
                        ),
                        MoxtonColors.surfaceRaised,
                      ),
                      borderRadius: BorderRadius.circular(MoxtonRadius.card),
                      border: Border.all(
                        color: ready
                            ? widget.actionColor
                            : widget.actionColor.withValues(alpha: 0.36),
                      ),
                    ),
                    child: Align(
                      alignment: AlignmentDirectional.centerStart,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: MoxtonSpacing.regular,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Transform.scale(
                              scale: reduced ? 1.0 : (0.85 + 0.15 * progress),
                              child: Icon(
                                widget.actionIcon,
                                size: MoxtonIconSize.prominent,
                                color: widget.actionColor,
                              ),
                            ),
                            const SizedBox(width: MoxtonSpacing.iconGap),
                            Flexible(
                              child: Text(
                                ready ? widget.releaseLabel : widget.idleLabel,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.labelLarge
                                    ?.copyWith(color: widget.actionColor),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              GestureDetector(
                behavior: HitTestBehavior.translucent,
                onHorizontalDragStart: widget.enabled ? _onDragStart : null,
                onHorizontalDragUpdate: widget.enabled ? _onDragUpdate : null,
                onHorizontalDragEnd: widget.enabled ? _onDragEnd : null,
                onHorizontalDragCancel: widget.enabled ? _onDragCancel : null,
                child: AnimatedContainer(
                  duration: settleDuration,
                  curve: Curves.easeOutCubic,
                  transform: Matrix4.translationValues(_dragDx, 0, 0),
                  child: AnimatedOpacity(
                    duration: reduced
                        ? Duration.zero
                        : const Duration(milliseconds: 160),
                    opacity: widget.completedVisual ? 0.68 : 1.0,
                    child: widget.child,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

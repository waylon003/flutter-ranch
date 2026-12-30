import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';

import 'moxton_haptics.dart';
import 'moxton_theme.dart';
import 'moxton_transitions.dart';

/// 卫星地图 ↔ 围场/设备底部面板联动纯数学计算（借鉴 OpenUI Shots 1465 Wolt Timer Sheet to Map Zoom，
/// 严格忽略 3D 元素）：计算无遮挡安全边距、联动视口高度、手势中途折返落点与离线轮廓缩放比。
abstract final class MoxtonMapCameraMath {
  /// 首页地图在底部设备面板展开进度 [panelExpansion] ∈ [0.0, 1.0] 下的平滑高度：
  /// - 0.0: 面板收起，上方地图展开至最大舒适高度（看清全牧场围场）
  /// - 0.5: 默认平衡态（含 48dp 联动拖柄后与既有顶部 240dp 节奏保持一致，不挤压下方大卡）
  /// - 1.0: 设备面板展开，地图平滑收缩至紧凑概览带并同步居中缩放
  static double homeMapHeight({
    required double availableHeight,
    required double panelExpansion,
  }) {
    final t = panelExpansion.clamp(0.0, 1.0);
    final compact = (availableHeight * 0.19).clamp(152.0, 156.0);
    final resting = (availableHeight * 0.22).clamp(176.0, 184.0);
    final expanded = (availableHeight * 0.36).clamp(
      resting + 48.0,
      (availableHeight * 0.44).clamp(232.0, 296.0),
    );
    if (t <= 0.5) {
      return lerpDouble(expanded, resting, t / 0.5)!;
    }
    return lerpDouble(resting, compact, (t - 0.5) / 0.5)!;
  }

  /// 上滑超过紧凑态阈值或从紧凑态快速上抛时，触发首页地图完全折叠。
  static bool shouldCollapseMap({
    required double currentProgress,
    required double startProgress,
    required double velocityY,
  }) {
    if (currentProgress >= 1.24) return true;
    if (startProgress >= 0.75 &&
        (velocityY <= -320 || currentProgress >= 1.12)) {
      return true;
    }
    if (velocityY <= -760 && currentProgress >= 0.85) return true;
    return false;
  }

  /// 计算确保地图视野不被顶部悬浮控件或底部面板遮挡的相机边距。
  static EdgeInsets unoccludedMapPadding({
    required double topChrome,
    required double bottomPanelHeight,
    double horizontal = 16.0,
    double extraBottom = 16.0,
  }) => EdgeInsets.fromLTRB(
    horizontal,
    topChrome.clamp(0.0, 260.0),
    horizontal,
    (bottomPanelHeight + extraBottom).clamp(0.0, 480.0),
  );

  /// 手势松手后的稳定落点判定：
  /// - 快滑速度超过阈值时顺势吸附到相邻档位
  /// - 中途反向折返靠近起点时回退到 [startProgress]
  static double settleDetent({
    required double currentProgress,
    required double startProgress,
    required double velocityY,
    List<double> detents = const [0.0, 0.5, 1.0],
  }) {
    final clamped = currentProgress.clamp(0.0, 1.0);
    if (velocityY.abs() >= 320) {
      // 向上拖（velocityY < 0）增大 panelExpansion；向下拖（velocityY > 0）减小 panelExpansion。
      final increasing = velocityY < 0;
      if (increasing) {
        for (final d in detents) {
          if (d > startProgress + 0.05) return d;
        }
        return detents.last;
      } else {
        for (final d in detents.reversed) {
          if (d < startProgress - 0.05) return d;
        }
        return detents.first;
      }
    }
    // 中途反向拖回起点附近（距离 <= 0.14）保持原档位，避免误触跳档。
    if ((clamped - startProgress).abs() <= 0.14) {
      return startProgress;
    }
    var best = detents.first;
    var bestDist = (clamped - best).abs();
    for (final d in detents.skip(1)) {
      final dist = (clamped - d).abs();
      if (dist < bestDist) {
        best = d;
        bestDist = dist;
      }
    }
    return best;
  }

  /// 底部详情抽屉下拉收起判定：支持中途反拉回弹到展开态。
  static bool shouldDismissSheet({
    required double dragOffsetY,
    required double sheetHeight,
    required double velocityY,
  }) {
    if (velocityY >= 360) return true;
    if (velocityY <= -280) return false;
    final threshold = (sheetHeight * 0.34).clamp(56.0, 140.0);
    return dragOffsetY >= threshold;
  }

  /// 离线围场轮廓随面板联动与选中态的目标放大倍率（无 3D 倾角，纯 2D 相机缩放）。
  static double outlineZoomFactor({
    required double panelExpansion,
    required bool hasSelection,
  }) {
    final t = panelExpansion.clamp(0.0, 1.0);
    final base = hasSelection ? 1.12 : 1.0;
    return base + (t - 0.5) * 0.08;
  }
}

/// 地图顶部轻量状态胶囊（Shots 1465 底部面板收起后顶部滑入的状态摘要条）：
/// 锁定炭黑半透明悬浮表面 + 999 胶囊圆角 + 等宽数字，reduced motion 下直接切换无滑移。
class MoxtonMapStatusToast extends StatelessWidget {
  const MoxtonMapStatusToast({
    required this.visible,
    required this.label,
    this.accentColor = MoxtonColors.accentBright,
    this.onTap,
    super.key,
  });

  final bool visible;
  final String label;
  final Color accentColor;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reducedMotion
        ? Duration.zero
        : const Duration(milliseconds: 200);
    return IgnorePointer(
      ignoring: !visible || onTap == null,
      child: AnimatedOpacity(
        opacity: visible ? 1.0 : 0.0,
        duration: duration,
        curve: Curves.easeOutCubic,
        child: AnimatedSlide(
          offset: visible || reducedMotion
              ? Offset.zero
              : const Offset(0, -0.35),
          duration: duration,
          curve: Curves.easeOutCubic,
          child: Material(
            color: MoxtonColors.overlay,
            shape: const StadiumBorder(
              side: BorderSide(color: MoxtonColors.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: visible ? onTap : null,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: kMinInteractiveDimension,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: MoxtonSpacing.regular,
                    vertical: MoxtonSpacing.iconGap,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 8,
                        height: 8,
                        decoration: BoxDecoration(
                          color: accentColor,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: MoxtonSpacing.iconGap),
                      Flexible(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.labelMedium
                              ?.copyWith(
                                color: MoxtonColors.textPrimary,
                                fontWeight: FontWeight.w600,
                                fontFeatures: MoxtonType.figures,
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 地图与下方围场/设备面板之间的联动拖动手柄（>= 48dp 触控热区）：
/// 支持上下拖拽实时缩放地图视野，也支持单击快速切换档位，适配戴手套单手与无障碍操作。
class MoxtonLinkedPanelHandle extends StatelessWidget {
  const MoxtonLinkedPanelHandle({
    required this.panelExpansion,
    required this.tooltip,
    required this.onTap,
    this.icon,
    this.onVerticalDragStart,
    this.onVerticalDragUpdate,
    this.onVerticalDragEnd,
    super.key,
  });

  final double panelExpansion;
  final String tooltip;
  final VoidCallback onTap;
  final IconData? icon;
  final GestureDragStartCallback? onVerticalDragStart;
  final GestureDragUpdateCallback? onVerticalDragUpdate;
  final GestureDragEndCallback? onVerticalDragEnd;

  @override
  Widget build(BuildContext context) {
    final isExpandedPanel = panelExpansion >= 0.75;
    final isExpandedMap = panelExpansion <= 0.25;
    final isOverPulling = panelExpansion > 1.08;
    final active = isExpandedPanel || isExpandedMap || isOverPulling;
    final resolvedIcon =
        icon ??
        (isExpandedPanel
            ? Icons.keyboard_arrow_down_rounded
            : Icons.keyboard_arrow_up_rounded);
    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragStart: onVerticalDragStart,
          onVerticalDragUpdate: onVerticalDragUpdate,
          onVerticalDragEnd: onVerticalDragEnd,
          child: InkWell(
            onTap: () {
              MoxtonHaptics.selection();
              onTap();
            },
            borderRadius: BorderRadius.circular(MoxtonRadius.pill),
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minHeight: kMinInteractiveDimension,
              ),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: MoxtonSpacing.tight,
                    vertical: 6,
                  ),
                  decoration: BoxDecoration(
                    color: isOverPulling
                        ? MoxtonColors.surfaceSelected
                        : MoxtonColors.surfaceRaised,
                    borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                    border: Border.all(
                      color: active
                          ? MoxtonColors.accent.withValues(alpha: 0.45)
                          : MoxtonColors.border,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        resolvedIcon,
                        size: MoxtonIconSize.small,
                        color: active
                            ? MoxtonColors.accentBright
                            : MoxtonColors.textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Container(
                        width: 28,
                        height: 4,
                        decoration: BoxDecoration(
                          color: active
                              ? MoxtonColors.accentBright
                              : MoxtonColors.textMuted,
                          borderRadius: BorderRadius.circular(
                            MoxtonRadius.pill,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 全屏地图底部的围场详情联动抽屉（Shots 1465）：
/// - 展开/收起平滑滑入淡出，无过冲
/// - 支持下拉手势跟手拖拽收起（中途反向拖动可恢复原位）
/// - 实时通过 [onHeightChanged] 回报占用高度，驱动上方地图相机同步缩放平移、不遮挡目标围场
class MoxtonLinkedMapSheet extends StatefulWidget {
  const MoxtonLinkedMapSheet({
    required this.visible,
    required this.child,
    required this.onDismiss,
    this.onHeightChanged,
    super.key,
  });

  final bool visible;
  final Widget child;
  final VoidCallback onDismiss;
  final ValueChanged<double>? onHeightChanged;

  @override
  State<MoxtonLinkedMapSheet> createState() => _MoxtonLinkedMapSheetState();
}

class _MoxtonLinkedMapSheetState extends State<MoxtonLinkedMapSheet>
    with SingleTickerProviderStateMixin {
  final _sheetKey = GlobalKey();
  late final AnimationController _snapController;
  double _dragOffset = 0.0;
  double _measuredHeight = 0.0;
  double _lastReportedHeight = -1.0;

  @override
  void initState() {
    super.initState();
    _snapController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 180),
    );
    _scheduleHeightMeasure();
  }

  @override
  void didUpdateWidget(covariant MoxtonLinkedMapSheet oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.visible && _dragOffset != 0) {
      _dragOffset = 0;
    }
    _scheduleHeightMeasure();
  }

  @override
  void dispose() {
    _snapController.dispose();
    super.dispose();
  }

  void _scheduleHeightMeasure() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box = _sheetKey.currentContext?.findRenderObject() as RenderBox?;
      final height = widget.visible && box != null && box.hasSize
          ? (box.size.height - _dragOffset).clamp(0.0, box.size.height)
          : 0.0;
      if (box != null && box.hasSize) {
        _measuredHeight = box.size.height;
      }
      if ((height - _lastReportedHeight).abs() >= 1.0) {
        _lastReportedHeight = height;
        widget.onHeightChanged?.call(height);
      }
    });
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    if (!widget.visible) return;
    setState(() {
      _dragOffset = (_dragOffset + details.delta.dy).clamp(
        0.0,
        (_measuredHeight > 0 ? _measuredHeight : 280.0),
      );
    });
    _scheduleHeightMeasure();
  }

  void _handleDragEnd(DragEndDetails details) {
    if (!widget.visible) return;
    final velocityY = details.primaryVelocity ?? 0.0;
    final sheetHeight = _measuredHeight > 0 ? _measuredHeight : 220.0;
    if (MoxtonMapCameraMath.shouldDismissSheet(
      dragOffsetY: _dragOffset,
      sheetHeight: sheetHeight,
      velocityY: velocityY,
    )) {
      MoxtonHaptics.light();
      setState(() => _dragOffset = 0.0);
      widget.onDismiss();
      return;
    }
    if (MediaQuery.disableAnimationsOf(context)) {
      setState(() => _dragOffset = 0.0);
      _scheduleHeightMeasure();
      return;
    }
    final start = _dragOffset;
    void tick() {
      if (!mounted) return;
      setState(
        () => _dragOffset = lerpDouble(
          start,
          0.0,
          Curves.easeOutCubic.transform(_snapController.value),
        )!,
      );
    }

    _snapController
      ..reset()
      ..addListener(tick);
    _snapController.forward().whenComplete(() {
      _snapController.removeListener(tick);
      if (mounted) _scheduleHeightMeasure();
    });
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final duration = reducedMotion ? Duration.zero : moxtonDuration(context);
    final fadeFactor = _measuredHeight > 0
        ? (1.0 - (_dragOffset / _measuredHeight).clamp(0.0, 0.7))
        : 1.0;
    final content = widget.visible
        ? AnimatedOpacity(
            opacity: fadeFactor.clamp(0.25, 1.0),
            duration: Duration.zero,
            child: Transform.translate(
              offset: Offset(0, _dragOffset),
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onVerticalDragUpdate: _handleDragUpdate,
                onVerticalDragEnd: _handleDragEnd,
                child: KeyedSubtree(
                  key: _sheetKey,
                  child: Material(
                    color: MoxtonColors.surfaceRaised,
                    elevation: 0,
                    clipBehavior: Clip.antiAlias,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(MoxtonRadius.card),
                      side: const BorderSide(color: MoxtonColors.border),
                    ),
                    child: Padding(
                      padding: MoxtonSpacing.cardPadding,
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Center(
                            child: Padding(
                              padding: EdgeInsets.only(
                                bottom: MoxtonSpacing.iconGap,
                              ),
                              child: SizedBox(
                                width: 32,
                                height: 4,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    color: MoxtonColors.textMuted,
                                    borderRadius: BorderRadius.all(
                                      Radius.circular(MoxtonRadius.pill),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          widget.child,
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          )
        : const SizedBox.shrink();
    if (reducedMotion) return content;
    return AnimatedSize(
      duration: duration,
      curve: Curves.easeOutCubic,
      alignment: Alignment.bottomCenter,
      child: content,
    );
  }
}

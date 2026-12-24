import 'package:flutter/material.dart';

import 'moxton_haptics.dart';
import 'moxton_theme.dart';
import 'moxton_transitions.dart';

/// 嵌套底部弹窗栈控制器（借鉴 OpenUI Shots 1288 Honk Set Status Sheet Stack）：
/// 当底层弹窗内再拉起二级选择器时，通过 depth 计数让底层弹窗平滑轻微缩退形成景深层次，
/// 关闭二级弹窗后顺滑恢复，不卸载底层表单树，完整保留键盘、输入焦点与校验提示。
class MoxtonSheetStackController extends ChangeNotifier {
  MoxtonSheetStackController({this.parent});

  final MoxtonSheetStackController? parent;
  int _nestedDepth = 0;

  int get nestedDepth => _nestedDepth;
  bool get isReceded => _nestedDepth > 0;

  void pushNested() {
    _nestedDepth++;
    notifyListeners();
    parent?.pushNested();
  }

  void popNested() {
    if (_nestedDepth <= 0) return;
    _nestedDepth--;
    notifyListeners();
    parent?.popNested();
  }
}

/// 向下暴露当前弹窗栈控制器，供二级 `showMoxtonSheet` / `showMoxtonPickerSheet` 自动挂接缩退联动。
class MoxtonSheetStackScope
    extends InheritedNotifier<MoxtonSheetStackController> {
  const MoxtonSheetStackScope({
    required MoxtonSheetStackController controller,
    required super.child,
    super.key,
  }) : super(notifier: controller);

  static MoxtonSheetStackController? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<MoxtonSheetStackScope>()
      ?.notifier;

  static MoxtonSheetStackController? readOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MoxtonSheetStackScope>()?.notifier;
}

/// 嵌套弹窗容器壳：
/// - 深炭黑二级表面 (`MoxtonColors.surfaceRaised`) + 1dp 极细描边 + 顶部拖条
/// - 当上方存在二级弹窗时平滑缩退（scale 0.945 / 轻微上移 -10dp / 轻暗化遮罩）
/// - 减弱动画 (`MediaQuery.disableAnimationsOf(context)`) 下取消缩放位移与过冲，仅做即时静默暗化分层
class MoxtonSheetStackSurface extends StatefulWidget {
  const MoxtonSheetStackSurface({
    required this.child,
    this.controller,
    this.parentController,
    this.showDragHandle = true,
    super.key,
  });

  final MoxtonSheetStackController? controller;
  final MoxtonSheetStackController? parentController;
  final Widget child;
  final bool showDragHandle;

  @override
  State<MoxtonSheetStackSurface> createState() =>
      _MoxtonSheetStackSurfaceState();
}

class _MoxtonSheetStackSurfaceState extends State<MoxtonSheetStackSurface> {
  MoxtonSheetStackController? _ownedController;

  MoxtonSheetStackController get _controller =>
      widget.controller ?? _ownedController!;

  @override
  void initState() {
    super.initState();
    if (widget.controller == null) {
      _ownedController = MoxtonSheetStackController(
        parent: widget.parentController,
      );
    }
  }

  @override
  void didUpdateWidget(covariant MoxtonSheetStackSurface oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      if (widget.controller == null && _ownedController == null) {
        _ownedController = MoxtonSheetStackController(
          parent: widget.parentController,
        );
      } else if (widget.controller != null && _ownedController != null) {
        _ownedController!.dispose();
        _ownedController = null;
      }
    }
  }

  @override
  void dispose() {
    _ownedController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final controller = _controller;
    return ListenableBuilder(
      listenable: controller,
      builder: (context, inner) {
        final depth = controller.nestedDepth.clamp(0, 2);
        final targetProgress = depth.toDouble();
        final duration = reducedMotion
            ? Duration.zero
            : moxtonDuration(context);
        return TweenAnimationBuilder<double>(
          tween: Tween<double>(end: targetProgress),
          duration: duration,
          curve: Curves.easeOutCubic,
          builder: (context, progress, content) {
            final scale = reducedMotion
                ? 1.0
                : (1.0 - 0.055 * progress).clamp(0.89, 1.0);
            final translateY = reducedMotion ? 0.0 : -10.0 * progress;
            final dimAlpha = (0.28 * progress).clamp(0.0, 0.44);
            final borderColor = Color.lerp(
              MoxtonColors.border,
              MoxtonColors.textMuted.withValues(alpha: 0.55),
              progress.clamp(0.0, 1.0),
            )!;
            return Transform.translate(
              offset: Offset(0, translateY),
              child: Transform.scale(
                scale: scale,
                alignment: Alignment.topCenter,
                child: Material(
                  color: MoxtonColors.surfaceRaised,
                  elevation: 0,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(
                    side: BorderSide(color: borderColor),
                    borderRadius: const BorderRadius.vertical(
                      top: Radius.circular(MoxtonRadius.large),
                    ),
                  ),
                  child: Stack(
                    children: [
                      ExcludeSemantics(
                        excluding: depth > 0,
                        child: IgnorePointer(
                          ignoring: depth > 0,
                          child: content!,
                        ),
                      ),
                      if (dimAlpha > 0.001)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: ColoredBox(
                              color: MoxtonColors.canvas.withValues(
                                alpha: dimAlpha,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            );
          },
          child: inner,
        );
      },
      child: MoxtonSheetStackScope(
        controller: controller,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.showDragHandle)
              const Padding(
                padding: EdgeInsets.only(
                  top: MoxtonSpacing.tight,
                  bottom: MoxtonSpacing.iconGap,
                ),
                child: Center(
                  child: SizedBox(
                    width: 36,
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
            Flexible(child: widget.child),
          ],
        ),
      ),
    );
  }
}

/// 表单弹窗内的二级选择器触发行，满足 >= 48dp 触控热区、1.3x 字体缩放与语义高亮，
/// 点击后拉起二级 `showMoxtonPickerSheet` 自动触发底层弹窗缩退效果。
class MoxtonSheetPickerField extends StatelessWidget {
  const MoxtonSheetPickerField({
    required this.label,
    required this.valueText,
    required this.onTap,
    this.hasValue = true,
    this.helperText,
    this.errorText,
    this.leading,
    this.icon,
    this.enabled = true,
    super.key,
  });

  final String label;
  final String valueText;
  final VoidCallback? onTap;
  final bool hasValue;
  final String? helperText;
  final String? errorText;
  final Widget? leading;
  final IconData? icon;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final hasError = errorText != null && errorText!.isNotEmpty;
    final active = enabled && onTap != null;
    final borderColor = hasError
        ? MoxtonColors.error
        : hasValue
        ? MoxtonColors.accent.withValues(alpha: 0.45)
        : MoxtonColors.border;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label.isNotEmpty) ...[
          Text(
            label,
            style: text.labelMedium?.copyWith(
              color: MoxtonColors.textSecondary,
            ),
          ),
          const SizedBox(height: MoxtonSpacing.inline),
        ],
        Semantics(
          button: true,
          enabled: active,
          label: label.isEmpty ? valueText : '$label: $valueText',
          child: Material(
            color: MoxtonColors.surface,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(MoxtonRadius.control),
              side: BorderSide(color: borderColor),
            ),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              onTap: active
                  ? () {
                      MoxtonHaptics.selection();
                      onTap!();
                    }
                  : null,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: kMinInteractiveDimension,
                ),
                child: Padding(
                  padding: MoxtonSpacing.controlPadding,
                  child: Row(
                    children: [
                      if (leading != null) ...[
                        leading!,
                        const SizedBox(width: MoxtonSpacing.tight),
                      ] else if (icon != null) ...[
                        Icon(
                          icon,
                          size: MoxtonIconSize.regular,
                          color: hasValue
                              ? MoxtonColors.accentBright
                              : MoxtonColors.textSecondary,
                        ),
                        const SizedBox(width: MoxtonSpacing.tight),
                      ],
                      Expanded(
                        child: Text(
                          valueText,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodyMedium?.copyWith(
                            color: !active
                                ? MoxtonColors.textMuted
                                : hasValue
                                ? MoxtonColors.textPrimary
                                : MoxtonColors.textMuted,
                            fontWeight: hasValue
                                ? FontWeight.w600
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                      const SizedBox(width: MoxtonSpacing.iconGap),
                      Icon(
                        Icons.unfold_more_rounded,
                        size: MoxtonIconSize.regular,
                        color: active
                            ? MoxtonColors.textSecondary
                            : MoxtonColors.textMuted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
        if (hasError) ...[
          const SizedBox(height: MoxtonSpacing.inline),
          Text(
            errorText!,
            style: text.bodySmall?.copyWith(color: MoxtonColors.error),
          ),
        ] else if (helperText != null && helperText!.isNotEmpty) ...[
          const SizedBox(height: MoxtonSpacing.inline),
          Text(helperText!, style: text.bodySmall),
        ],
      ],
    );
  }
}

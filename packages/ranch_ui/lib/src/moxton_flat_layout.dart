import 'package:flutter/material.dart';

import 'moxton_theme.dart';

/// 轻量水平滚动渐隐遮罩：替代硬裁切文字（如分区胶囊、财务科目滑条、报告筛选项）。
class MoxtonEdgeFadeScroll extends StatelessWidget {
  const MoxtonEdgeFadeScroll({
    required this.child,
    this.fadeFraction = 0.08,
    super.key,
  });

  final Widget child;
  final double fadeFraction;

  @override
  Widget build(BuildContext context) {
    final endStop = (1.0 - fadeFraction).clamp(0.75, 0.98);
    final textDirection = Directionality.maybeOf(context) ?? TextDirection.ltr;
    return ShaderMask(
      blendMode: BlendMode.dstIn,
      shaderCallback: (bounds) => LinearGradient(
        begin: AlignmentDirectional.centerStart,
        end: AlignmentDirectional.centerEnd,
        colors: const [Colors.white, Colors.white, Colors.transparent],
        stops: [0.0, endStop, 1.0],
      ).createShader(bounds, textDirection: textDirection),
      child: child,
    );
  }
}

/// 无套娃边框的轻量平铺分组：外层仅保留单层深灰面 + 1px 发丝边界（或纯画布发丝线），
/// 内部条目之间以 1px Divider 分隔，消除“满屏独立圆角大卡”。
class MoxtonFlatSection extends StatelessWidget {
  const MoxtonFlatSection({
    required this.children,
    this.title,
    this.trailing,
    this.surface = true,
    this.dividerIndent = MoxtonSpacing.card,
    super.key,
  });

  final List<Widget> children;
  final String? title;
  final Widget? trailing;
  final bool surface;
  final double dividerIndent;

  @override
  Widget build(BuildContext context) {
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < children.length; i++) ...[
          if (i > 0)
            Divider(
              indent: dividerIndent,
              endIndent: surface ? MoxtonSpacing.card : 0,
            ),
          children[i],
        ],
      ],
    );

    final body = surface
        ? Material(
            color: MoxtonColors.surface,
            clipBehavior: Clip.antiAlias,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(MoxtonRadius.card),
              side: const BorderSide(color: MoxtonColors.border),
            ),
            child: content,
          )
        : DecoratedBox(
            decoration: const BoxDecoration(
              border: Border(
                top: BorderSide(color: MoxtonColors.border),
                bottom: BorderSide(color: MoxtonColors.border),
              ),
            ),
            child: content,
          );

    if (title == null && trailing == null) return body;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: MoxtonSpacing.iconGap),
          child: Row(
            children: [
              if (title != null)
                Expanded(
                  child: Text(
                    title!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: MoxtonColors.textMuted,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ?trailing,
            ],
          ),
        ),
        body,
      ],
    );
  }
}

/// 轻量发丝线列表行（>= 48dp 有效触控热区）：
/// - 左侧主标题与紧凑副信息，右侧突出单一核心数值或状态文本；
/// - 避免每行重复包裹独立圆角边框卡；
/// - 徽章仅在异常/突出状态时传入。
class MoxtonFlatListRow extends StatelessWidget {
  const MoxtonFlatListRow({
    required this.title,
    this.subtitle,
    this.meta,
    this.leading,
    this.trailingValue,
    this.trailingUnit,
    this.trailingColor,
    this.trailing,
    this.showChevron = false,
    this.onTap,
    this.onLongPress,
    this.padding = const EdgeInsets.symmetric(
      horizontal: MoxtonSpacing.card,
      vertical: MoxtonSpacing.tight,
    ),
    super.key,
  });

  final String title;
  final String? subtitle;
  final Widget? meta;
  final Widget? leading;
  final String? trailingValue;
  final String? trailingUnit;
  final Color? trailingColor;
  final Widget? trailing;
  final bool showChevron;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final row = ConstrainedBox(
      constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
      child: Padding(
        padding: padding,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            if (leading != null) ...[
              leading!,
              const SizedBox(width: MoxtonSpacing.tight),
            ],
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: text.titleSmall?.copyWith(
                      color: MoxtonColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  if (subtitle != null && subtitle!.isNotEmpty) ...[
                    const SizedBox(height: MoxtonSpacing.inline),
                    Text(
                      subtitle!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: text.bodySmall?.copyWith(
                        fontFeatures: MoxtonType.figures,
                      ),
                    ),
                  ],
                  if (meta != null) ...[
                    const SizedBox(height: MoxtonSpacing.inline),
                    meta!,
                  ],
                ],
              ),
            ),
            if (trailingValue != null && trailingValue!.isNotEmpty) ...[
              const SizedBox(width: MoxtonSpacing.tight),
              Text.rich(
                TextSpan(
                  text: trailingValue,
                  children: [
                    if (trailingUnit != null && trailingUnit!.isNotEmpty)
                      TextSpan(
                        text: ' $trailingUnit',
                        style: MoxtonType.unit.copyWith(fontSize: 12),
                      ),
                  ],
                ),
                textAlign: TextAlign.end,
                maxLines: 1,
                style: MoxtonType.count.copyWith(
                  color: trailingColor ?? MoxtonColors.textPrimary,
                ),
              ),
            ] else if (trailing != null) ...[
              const SizedBox(width: MoxtonSpacing.tight),
              trailing!,
            ],
            if (showChevron) ...[
              const SizedBox(width: MoxtonSpacing.inline),
              const Icon(
                Icons.chevron_right,
                size: MoxtonIconSize.regular,
                color: MoxtonColors.textMuted,
              ),
            ],
          ],
        ),
      ),
    );
    if (onTap == null && onLongPress == null) return row;
    return InkWell(onTap: onTap, onLongPress: onLongPress, child: row);
  }
}

import 'package:flutter/material.dart';

import 'moxton_components.dart';
import 'moxton_flat_layout.dart';
import 'moxton_haptics.dart';
import 'moxton_theme.dart';
import 'ranch_strings.dart';

/// 横向可展开筛选胶囊数据模型（借鉴 OpenUI Shots 1911 JioHotstar Bottom Filter Tab）。
class MoxtonFilterChipItem {
  const MoxtonFilterChipItem({
    required this.id,
    required this.label,
    this.indicatorColor,
    this.count,
  });

  final String id;
  final String label;
  final Color? indicatorColor;
  final int? count;
}

/// 横向可展开筛选胶囊条（Shots 1911 骨架 + Moxton 深炭黑/999 胶囊皮肤）：
/// - 选中单枚或多枚筛选胶囊时平滑水平展开并显示内嵌清除图标 (`×`)；
/// - 清除单枚或一键清空时平滑收缩回静息态；
/// - 选中项变化时自动平稳滚动居中（reduced motion 下直接切换无过冲）；
/// - 保持 999 胶囊圆角、炭黑描边、>= 48dp 触控热区与 1.3x 字体缩放无溢出。
class MoxtonExpandableFilterBar extends StatefulWidget {
  const MoxtonExpandableFilterBar({
    required this.allLabel,
    required this.items,
    required this.selectedIds,
    required this.onToggle,
    required this.onClearAll,
    this.trailing,
    this.showClearAllWhenMultiple = true,
    this.showClearOnSelected = true,
    super.key,
  });

  final String allLabel;
  final List<MoxtonFilterChipItem> items;
  final Set<String> selectedIds;
  final ValueChanged<String> onToggle;
  final VoidCallback onClearAll;
  final Widget? trailing;
  final bool showClearAllWhenMultiple;
  final bool showClearOnSelected;

  @override
  State<MoxtonExpandableFilterBar> createState() =>
      _MoxtonExpandableFilterBarState();
}

class _MoxtonExpandableFilterBarState extends State<MoxtonExpandableFilterBar> {
  final _itemKeys = <String, GlobalKey>{};
  String? _lastFocusedId;

  GlobalKey _keyFor(String id) =>
      _itemKeys.putIfAbsent(id, () => GlobalKey(debugLabel: 'filter-chip-$id'));

  @override
  void didUpdateWidget(covariant MoxtonExpandableFilterBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    final added = widget.selectedIds.difference(oldWidget.selectedIds);
    if (added.isNotEmpty) {
      _lastFocusedId = added.last;
      _centerItem(_lastFocusedId!);
    } else if (widget.selectedIds.isEmpty && oldWidget.selectedIds.isNotEmpty) {
      _lastFocusedId = '__all__';
      _centerItem('__all__');
    }
  }

  void _centerItem(String id) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _itemKeys[id]?.currentContext;
      if (ctx == null) return;
      final reduced = MediaQuery.disableAnimationsOf(context);
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.5,
        duration: reduced ? Duration.zero : const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    final reduced = MediaQuery.disableAnimationsOf(context);
    final activeCount = widget.selectedIds.length;
    final showClearAll = widget.showClearAllWhenMultiple && activeCount >= 2;
    return Row(
      children: [
        Expanded(
          child: MoxtonEdgeFadeScroll(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsetsDirectional.only(
                end: MoxtonSpacing.regular,
              ),
              child: Row(
                children: [
                  KeyedSubtree(
                    key: _keyFor('__all__'),
                    child: MoxtonZoneTab(
                      label: widget.allLabel,
                      selected: activeCount == 0,
                      onTap: widget.onClearAll,
                    ),
                  ),
                  if (reduced)
                    if (showClearAll)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          start: MoxtonSpacing.iconGap,
                        ),
                        child: _ClearAllFilterPill(
                          count: activeCount,
                          label: strings.text('filterClearAll'),
                          onTap: widget.onClearAll,
                        ),
                      )
                    else
                      const SizedBox.shrink()
                  else
                    AnimatedSize(
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOutCubic,
                      alignment: AlignmentDirectional.centerStart,
                      child: showClearAll
                          ? Padding(
                              padding: const EdgeInsetsDirectional.only(
                                start: MoxtonSpacing.iconGap,
                              ),
                              child: _ClearAllFilterPill(
                                count: activeCount,
                                label: strings.text('filterClearAll'),
                                onTap: widget.onClearAll,
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                  for (final item in widget.items)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        start: MoxtonSpacing.iconGap,
                      ),
                      child: KeyedSubtree(
                        key: _keyFor(item.id),
                        child: MoxtonZoneTab(
                          label: item.label,
                          selected: widget.selectedIds.contains(item.id),
                          indicatorColor: item.indicatorColor,
                          count: item.count,
                          showClearWhenSelected: widget.showClearOnSelected,
                          onClear: widget.showClearOnSelected
                              ? () => widget.onToggle(item.id)
                              : null,
                          onTap: () => widget.onToggle(item.id),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        if (widget.trailing != null) ...[
          const SizedBox(width: MoxtonSpacing.inline),
          const SizedBox(height: 22, child: VerticalDivider(width: 1)),
          widget.trailing!,
        ],
      ],
    );
  }
}

class _ClearAllFilterPill extends StatelessWidget {
  const _ClearAllFilterPill({
    required this.count,
    required this.label,
    required this.onTap,
  });

  final int count;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: '$label ($count)',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(MoxtonRadius.pill),
          onTap: () {
            MoxtonHaptics.selection();
            onTap();
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: Center(
              widthFactor: 1,
              child: Ink(
                decoration: BoxDecoration(
                  color: MoxtonColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                  border: Border.all(
                    color: MoxtonColors.accent.withValues(alpha: 0.6),
                  ),
                ),
                padding: const EdgeInsets.symmetric(
                  horizontal: MoxtonSpacing.tight,
                  vertical: MoxtonSpacing.iconGap,
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(
                      Icons.close_rounded,
                      size: MoxtonIconSize.small,
                      color: MoxtonColors.accentBright,
                    ),
                    const SizedBox(width: MoxtonSpacing.inline),
                    Text(
                      '$label · $count',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: MoxtonColors.accentBright,
                        fontWeight: FontWeight.w600,
                        fontFeatures: MoxtonType.figures,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 筛选条件切换时联动上方卡片网格的轻量过渡容器（Shots 1911）：
/// - 保持单实例挂载（兼容携带 GlobalKey 的卡片网格状态，避免双实例冲突与重复读缓存）；
/// - 正常动画下执行 180ms 轻量淡入 + 极轻纵向滑入（无过冲）；
/// - 减弱动画 (`MediaQuery.disableAnimationsOf(context)`) 下零延迟直接切换。
class MoxtonFilterGridTransition extends StatefulWidget {
  const MoxtonFilterGridTransition({
    required this.filterKey,
    required this.child,
    super.key,
  });

  final Object? filterKey;
  final Widget child;

  @override
  State<MoxtonFilterGridTransition> createState() =>
      _MoxtonFilterGridTransitionState();
}

class _MoxtonFilterGridTransitionState extends State<MoxtonFilterGridTransition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      value: 1.0,
      duration: const Duration(milliseconds: 180),
    );
  }

  @override
  void didUpdateWidget(covariant MoxtonFilterGridTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filterKey != widget.filterKey) {
      if (MediaQuery.disableAnimationsOf(context)) {
        _controller.value = 1.0;
      } else {
        _controller.forward(from: 0.0);
      }
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) {
      return widget.child;
    }
    final curved = CurvedAnimation(
      parent: _controller,
      curve: Curves.easeOutCubic,
    );
    return FadeTransition(
      opacity: Tween<double>(begin: 0.25, end: 1.0).animate(curved),
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.025),
          end: Offset.zero,
        ).animate(curved),
        child: widget.child,
      ),
    );
  }
}

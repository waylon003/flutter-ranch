import 'package:flutter/material.dart';

import 'moxton_components.dart';
import 'moxton_feedback.dart';
import 'moxton_haptics.dart';
import 'moxton_theme.dart';
import 'ranch_strings.dart';

/// 数值录入 ↔ 二次确认共享锚点变形的两个阶段（借鉴 OpenUI Shots 1402 Keypad to Confirm Morph）。
enum MoxtonMorphStage { entry, confirm }

/// 二次确认态的键值对汇总行。
class MoxtonConfirmSummaryRow {
  const MoxtonConfirmSummaryRow({
    required this.label,
    required this.value,
    this.valueColor,
    this.icon,
  });

  final String label;
  final String value;
  final Color? valueColor;
  final IconData? icon;
}

/// 数值录入与二次确认共享锚点变形骨架（Shots 1402 骨架 + Moxton 深炭黑/品牌橙/合规红皮肤）：
/// - 顶部持久共享锚点卡展示主数值（`tabularFigures()`）、单位、业务对象与阶段标识，切换阶段时不跳动；
/// - 录入态与确认态平滑淡入微移（严格 `Curves.easeOutCubic`，无 overshoot 过冲，`reduced motion` 下直接切换）；
/// - 保留键盘弹出时的校验提示可见，返回录入态不丢已填数值；
/// - 支持停药期红标 `W` 合规高亮确认（使用 `MoxtonColors.error`）。
class MoxtonValueConfirmMorph extends StatelessWidget {
  const MoxtonValueConfirmMorph({
    required this.stage,
    required this.anchorLabel,
    required this.anchorValue,
    required this.entryChild,
    required this.confirmRows,
    required this.continueLabel,
    required this.confirmLabel,
    required this.onContinue,
    required this.onBack,
    required this.onConfirm,
    this.anchorUnit,
    this.anchorSubtitle,
    this.anchorBadge,
    this.anchorHighlightColor,
    this.validationError,
    this.confirmBanner,
    this.confirmExtra,
    this.backLabel,
    this.canContinue = true,
    this.canConfirm = true,
    this.loading = false,
    this.destructiveConfirm = false,
    this.showFooter = true,
    super.key,
  });

  final MoxtonMorphStage stage;
  final String anchorLabel;
  final String anchorValue;
  final String? anchorUnit;
  final String? anchorSubtitle;
  final Widget? anchorBadge;
  final Color? anchorHighlightColor;
  final String? validationError;
  final Widget entryChild;
  final List<MoxtonConfirmSummaryRow> confirmRows;
  final Widget? confirmBanner;
  final Widget? confirmExtra;
  final String continueLabel;
  final String confirmLabel;
  final String? backLabel;
  final bool canContinue;
  final bool canConfirm;
  final bool loading;
  final bool destructiveConfirm;
  final bool showFooter;
  final VoidCallback? onContinue;
  final VoidCallback? onBack;
  final VoidCallback? onConfirm;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 200);
    final isConfirm = stage == MoxtonMorphStage.confirm;
    final strings = Localizations.of<RanchStrings>(context, RanchStrings);
    final effectiveBackLabel =
        backLabel ?? strings?.text('morphBackToEdit') ?? 'Back to edit';
    final stageBadgeLabel = strings != null
        ? strings.text(isConfirm ? 'morphStageConfirm' : 'morphStageEntry')
        : (isConfirm ? 'Review & confirm' : 'Enter details');
    final accentColor =
        anchorHighlightColor ??
        (destructiveConfirm ? MoxtonColors.error : MoxtonColors.accentBright);

    final anchor = Semantics(
      container: true,
      liveRegion: isConfirm,
      child: AnimatedContainer(
        duration: duration,
        curve: Curves.easeOutCubic,
        padding: EdgeInsets.all(
          isConfirm ? MoxtonSpacing.regular : MoxtonSpacing.tight,
        ),
        decoration: BoxDecoration(
          color: isConfirm
              ? (destructiveConfirm
                    ? Color.alphaBlend(
                        MoxtonColors.error.withValues(alpha: 0.12),
                        MoxtonColors.surface,
                      )
                    : MoxtonColors.surfaceSelected)
              : MoxtonColors.surface,
          borderRadius: BorderRadius.circular(
            isConfirm ? MoxtonRadius.card : MoxtonRadius.control,
          ),
          border: Border.all(
            color: isConfirm
                ? accentColor
                : (anchorHighlightColor != null
                      ? anchorHighlightColor!.withValues(alpha: 0.65)
                      : MoxtonColors.border),
            width: isConfirm ? 1.5 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: MoxtonSpacing.iconGap,
              runSpacing: MoxtonSpacing.inline,
              children: [
                Text(
                  anchorLabel,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(
                    color: isConfirm ? accentColor : MoxtonColors.textSecondary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: MoxtonSpacing.iconGap,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: isConfirm
                        ? accentColor.withValues(alpha: 0.16)
                        : MoxtonColors.surfaceRaised,
                    borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                    border: Border.all(
                      color: isConfirm
                          ? accentColor.withValues(alpha: 0.45)
                          : MoxtonColors.border,
                    ),
                  ),
                  child: Text(
                    stageBadgeLabel,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: isConfirm
                          ? accentColor
                          : MoxtonColors.textSecondary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: MoxtonSpacing.iconGap),
            FittedBox(
              alignment: AlignmentDirectional.centerStart,
              fit: BoxFit.scaleDown,
              child: Text.rich(
                TextSpan(
                  text: anchorValue,
                  children: [
                    if (anchorUnit != null && anchorUnit!.isNotEmpty)
                      TextSpan(
                        text: ' $anchorUnit',
                        style: MoxtonType.unit.copyWith(
                          color: isConfirm
                              ? MoxtonColors.textPrimary
                              : MoxtonColors.textSecondary,
                        ),
                      ),
                  ],
                ),
                maxLines: 1,
                style: (isConfirm ? MoxtonType.value : MoxtonType.count)
                    .copyWith(
                      color: destructiveConfirm && isConfirm
                          ? MoxtonColors.error
                          : MoxtonColors.textPrimary,
                      fontFeatures: MoxtonType.figures,
                    ),
              ),
            ),
            if (anchorSubtitle != null && anchorSubtitle!.isNotEmpty) ...[
              const SizedBox(height: MoxtonSpacing.inline),
              Text(
                anchorSubtitle!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
            if (anchorBadge != null) ...[
              const SizedBox(height: MoxtonSpacing.iconGap),
              anchorBadge!,
            ],
          ],
        ),
      ),
    );

    final confirmView = Column(
      key: const ValueKey('morph-confirm'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (confirmBanner != null) ...[
          confirmBanner!,
          const SizedBox(height: MoxtonSpacing.tight),
        ],
        MoxtonCard(
          borderRadius: MoxtonRadius.control,
          borderColor: destructiveConfirm
              ? MoxtonColors.error.withValues(alpha: 0.45)
              : MoxtonColors.border,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < confirmRows.length; i++) ...[
                if (i > 0)
                  const Padding(
                    padding: EdgeInsets.symmetric(
                      vertical: MoxtonSpacing.iconGap,
                    ),
                    child: Divider(),
                  ),
                _SummaryRowTile(row: confirmRows[i]),
              ],
            ],
          ),
        ),
        if (confirmExtra != null) ...[
          const SizedBox(height: MoxtonSpacing.tight),
          confirmExtra!,
        ],
      ],
    );

    final stageBody = AnimatedSwitcher(
      duration: duration,
      switchInCurve: Curves.easeOutCubic,
      switchOutCurve: Curves.easeOutCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.topCenter,
        children: [
          for (final child in previousChildren)
            IgnorePointer(child: ExcludeSemantics(child: child)),
          ?currentChild,
        ],
      ),
      transitionBuilder: (child, animation) {
        if (reduced) return child;
        final isIncomingConfirm = child.key == const ValueKey('morph-confirm');
        final beginOffset = isIncomingConfirm
            ? const Offset(0, 0.04)
            : const Offset(0, -0.04);
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: beginOffset,
              end: Offset.zero,
            ).animate(curved),
            child: child,
          ),
        );
      },
      child: isConfirm
          ? confirmView
          : KeyedSubtree(key: const ValueKey('morph-entry'), child: entryChild),
    );

    final bodyWithSize = reduced
        ? stageBody
        : AnimatedSize(
            duration: duration,
            curve: Curves.easeOutCubic,
            alignment: Alignment.topCenter,
            child: stageBody,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        anchor,
        if (validationError != null && validationError!.isNotEmpty) ...[
          const SizedBox(height: MoxtonSpacing.tight),
          MoxtonInlineAlert(
            type: MoxtonAlertType.error,
            message: validationError,
          ),
        ],
        const SizedBox(height: MoxtonSpacing.tight),
        bodyWithSize,
        if (showFooter) ...[
          const SizedBox(height: MoxtonSpacing.regular),
          _MorphFooter(
            isConfirm: isConfirm,
            reduced: reduced,
            continueLabel: continueLabel,
            confirmLabel: confirmLabel,
            backLabel: effectiveBackLabel,
            canContinue: canContinue,
            canConfirm: canConfirm,
            loading: loading,
            destructiveConfirm: destructiveConfirm,
            onContinue: onContinue,
            onBack: onBack,
            onConfirm: onConfirm,
          ),
        ],
      ],
    );
  }
}

class _SummaryRowTile extends StatelessWidget {
  const _SummaryRowTile({required this.row});
  final MoxtonConfirmSummaryRow row;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (row.icon != null) ...[
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              row.icon,
              size: MoxtonIconSize.small,
              color: row.valueColor ?? MoxtonColors.textSecondary,
            ),
          ),
          const SizedBox(width: MoxtonSpacing.iconGap),
        ],
        Expanded(
          flex: 2,
          child: Text(
            row.label,
            style: text.bodySmall?.copyWith(color: MoxtonColors.textSecondary),
          ),
        ),
        const SizedBox(width: MoxtonSpacing.tight),
        Expanded(
          flex: 3,
          child: Text(
            row.value,
            textAlign: TextAlign.end,
            style: text.bodyMedium?.copyWith(
              color: row.valueColor ?? MoxtonColors.textPrimary,
              fontWeight: FontWeight.w600,
              fontFeatures: MoxtonType.figures,
            ),
          ),
        ),
      ],
    );
  }
}

class _MorphFooter extends StatelessWidget {
  const _MorphFooter({
    required this.isConfirm,
    required this.reduced,
    required this.continueLabel,
    required this.confirmLabel,
    required this.backLabel,
    required this.canContinue,
    required this.canConfirm,
    required this.loading,
    required this.destructiveConfirm,
    required this.onContinue,
    required this.onBack,
    required this.onConfirm,
  });

  final bool isConfirm;
  final bool reduced;
  final String continueLabel;
  final String confirmLabel;
  final String backLabel;
  final bool canContinue;
  final bool canConfirm;
  final bool loading;
  final bool destructiveConfirm;
  final VoidCallback? onContinue;
  final VoidCallback? onBack;
  final VoidCallback? onConfirm;

  @override
  Widget build(BuildContext context) {
    if (!isConfirm) {
      return FilledButton(
        onPressed: !loading && canContinue && onContinue != null
            ? () {
                FocusScope.of(context).unfocus();
                MoxtonHaptics.selection();
                onContinue!();
              }
            : null,
        child: Text(
          continueLabel,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      );
    }

    final confirmBtnStyle = destructiveConfirm
        ? FilledButton.styleFrom(
            backgroundColor: MoxtonColors.error,
            foregroundColor: MoxtonColors.canvas,
          )
        : null;

    final backButton = OutlinedButton.icon(
      onPressed: loading || onBack == null
          ? null
          : () {
              MoxtonHaptics.selection();
              onBack!();
            },
      icon: const Icon(Icons.arrow_back_rounded, size: MoxtonIconSize.small),
      label: Text(backLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
    );

    final confirmButton = FilledButton(
      style: confirmBtnStyle,
      onPressed: !loading && canConfirm && onConfirm != null
          ? () {
              if (destructiveConfirm) {
                MoxtonHaptics.warning();
              } else {
                MoxtonHaptics.medium();
              }
              onConfirm!();
            }
          : null,
      child: loading
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(confirmLabel, maxLines: 1, overflow: TextOverflow.ellipsis),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final stacked =
            constraints.maxWidth < 320 ||
            MediaQuery.textScalerOf(context).scale(14) > 17;
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              confirmButton,
              const SizedBox(height: MoxtonSpacing.iconGap),
              backButton,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: backButton),
            const SizedBox(width: MoxtonSpacing.tight),
            Expanded(flex: 2, child: confirmButton),
          ],
        );
      },
    );
  }
}

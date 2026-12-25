import 'package:flutter/material.dart';

import 'moxton_components.dart';
import 'moxton_feedback.dart';
import 'moxton_haptics.dart';
import 'moxton_theme.dart';
import 'ranch_strings.dart';

/// 离线同步队列单步状态（借鉴 OpenUI Shots 1605 Particle News Step Check）。
enum MoxtonSyncStepStatus { active, pending, synced, conflict, failed }

/// 离线同步队列单条记录的展示模型。
class MoxtonSyncStepItem {
  const MoxtonSyncStepItem({
    required this.id,
    required this.title,
    required this.categoryLabel,
    required this.status,
    this.subtitle,
    this.photoUploaded,
    this.photoTotal,
    this.httpStatusLabel,
    this.errorReason,
    this.retryable = false,
    this.onRetry,
    this.diagnosticBuilder,
  });

  final String id;
  final String title;
  final String categoryLabel;
  final MoxtonSyncStepStatus status;
  final String? subtitle;
  final int? photoUploaded;
  final int? photoTotal;
  final String? httpStatusLabel;
  final String? errorReason;
  final bool retryable;
  final VoidCallback? onRetry;
  final WidgetBuilder? diagnosticBuilder;
}

/// 轻量全局离线同步队列胶囊 Pill（Shots 1605 裁剪落地：去掉新手引导装饰图，改为 999 胶囊 + 展开抽屉）。
class MoxtonSyncQueuePill extends StatelessWidget {
  const MoxtonSyncQueuePill({
    required this.label,
    required this.onTap,
    this.doneCount = 0,
    this.totalCount = 0,
    this.failedCount = 0,
    this.photoPendingCount = 0,
    this.busy = false,
    super.key,
  });

  final String label;
  final VoidCallback onTap;
  final int doneCount;
  final int totalCount;
  final int failedCount;
  final int photoPendingCount;
  final bool busy;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final hasIssue = failedCount > 0;
    final allDone = totalCount > 0 && doneCount >= totalCount && !hasIssue;
    final accent = hasIssue
        ? MoxtonColors.error
        : allDone
        ? MoxtonColors.success
        : MoxtonColors.accentBright;
    final icon = hasIssue
        ? Icons.sync_problem_rounded
        : allDone
        ? Icons.cloud_done_outlined
        : Icons.sync_rounded;
    final text = Theme.of(context).textTheme;

    return Semantics(
      button: true,
      liveRegion: true,
      label: label,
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
              minWidth: kMinInteractiveDimension,
            ),
            child: Center(
              widthFactor: 1,
              child: AnimatedContainer(
                duration: reduced
                    ? Duration.zero
                    : const Duration(milliseconds: 180),
                curve: Curves.easeOutCubic,
                padding: const EdgeInsets.symmetric(
                  horizontal: MoxtonSpacing.regular,
                  vertical: MoxtonSpacing.iconGap,
                ),
                decoration: BoxDecoration(
                  color: hasIssue
                      ? Color.alphaBlend(
                          MoxtonColors.error.withValues(alpha: 0.14),
                          MoxtonColors.surfaceRaised,
                        )
                      : MoxtonColors.surfaceRaised,
                  borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                  border: Border.all(
                    color: accent.withValues(alpha: hasIssue ? 0.7 : 0.45),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (busy && !reduced && !hasIssue)
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: accent,
                        ),
                      )
                    else
                      Icon(icon, size: MoxtonIconSize.small, color: accent),
                    const SizedBox(width: MoxtonSpacing.iconGap),
                    Flexible(
                      child: Text(
                        label,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelLarge?.copyWith(
                          color: MoxtonColors.textPrimary,
                          fontFeatures: MoxtonType.figures,
                        ),
                      ),
                    ),
                    if (totalCount > 0) ...[
                      const SizedBox(width: MoxtonSpacing.iconGap),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 7,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(
                            MoxtonRadius.pill,
                          ),
                        ),
                        child: Text(
                          '$doneCount/$totalCount',
                          style: text.labelSmall?.copyWith(
                            color: accent,
                            fontWeight: FontWeight.w600,
                            fontFeatures: MoxtonType.figures,
                          ),
                        ),
                      ),
                    ],
                    if (photoPendingCount > 0) ...[
                      const SizedBox(width: 6),
                      Icon(
                        Icons.photo_camera_outlined,
                        size: 14,
                        color: MoxtonColors.info,
                      ),
                      const SizedBox(width: 2),
                      Text(
                        '$photoPendingCount',
                        style: text.labelSmall?.copyWith(
                          color: MoxtonColors.info,
                          fontFeatures: MoxtonType.figures,
                        ),
                      ),
                    ],
                    const SizedBox(width: MoxtonSpacing.inline),
                    const Icon(
                      Icons.expand_less_rounded,
                      size: MoxtonIconSize.small,
                      color: MoxtonColors.textSecondary,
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

/// 逐条推进的离线同步检查列表（Shots 1605 骨架 + Moxton 深炭黑/品牌橙/语义色皮肤）：
/// - 已完成条目序号平滑变为绿色对勾，文字淡化并绘制删除线，焦点边框平滑下移到下一条待传项；
/// - 清晰暴露整体进度与照片上传进度、409 冲突 / 网络失败原因及单条/全局重试入口；
/// - `MediaQuery.disableAnimationsOf(context)` 下零过冲直接切换状态。
class MoxtonSyncStepList extends StatelessWidget {
  const MoxtonSyncStepList({
    required this.items,
    this.progressTitle,
    this.progressSubtitle,
    this.onRetryAll,
    this.retryAllLabel,
    this.retryBusy = false,
    super.key,
  });

  final List<MoxtonSyncStepItem> items;
  final String? progressTitle;
  final String? progressSubtitle;
  final VoidCallback? onRetryAll;
  final String? retryAllLabel;
  final bool retryBusy;

  @override
  Widget build(BuildContext context) {
    final strings = Localizations.of<RanchStrings>(context, RanchStrings);
    final total = items.length;
    final done = items
        .where((item) => item.status == MoxtonSyncStepStatus.synced)
        .length;
    final ratio = total == 0 ? 1.0 : (done / total).clamp(0.0, 1.0);
    final hasFailure = items.any(
      (item) =>
          item.status == MoxtonSyncStepStatus.failed ||
          item.status == MoxtonSyncStepStatus.conflict,
    );
    final progressText = strings != null
        ? strings.text('syncQueueProgress', {'done': done, 'total': total})
        : '$done / $total';

    // 若调用方未显式标记 active，则自动将第一条 pending 视为当前焦点推进项。
    final explicitActive = items.any(
      (item) => item.status == MoxtonSyncStepStatus.active,
    );
    final autoActiveIndex = explicitActive
        ? -1
        : items.indexWhere(
            (item) => item.status == MoxtonSyncStepStatus.pending,
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (total > 0) ...[
          MoxtonCard(
            backgroundColor: MoxtonColors.surfaceRaised,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        progressTitle ??
                            strings?.text('syncQueueTitle') ??
                            'Offline sync queue',
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                    ),
                    const SizedBox(width: MoxtonSpacing.iconGap),
                    Text(
                      progressText,
                      style: Theme.of(context).textTheme.labelMedium?.copyWith(
                        color: hasFailure
                            ? MoxtonColors.warning
                            : done == total
                            ? MoxtonColors.success
                            : MoxtonColors.accentBright,
                        fontWeight: FontWeight.w600,
                        fontFeatures: MoxtonType.figures,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: MoxtonSpacing.iconGap),
                Semantics(
                  value: '${(ratio * 100).round()}%',
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(MoxtonRadius.pill),
                    child: LinearProgressIndicator(
                      minHeight: 6,
                      value: ratio,
                      color: hasFailure
                          ? MoxtonColors.warning
                          : done == total
                          ? MoxtonColors.success
                          : MoxtonColors.accentBright,
                      backgroundColor: MoxtonColors.surface,
                    ),
                  ),
                ),
                if (progressSubtitle != null &&
                    progressSubtitle!.isNotEmpty) ...[
                  const SizedBox(height: MoxtonSpacing.iconGap),
                  Text(
                    progressSubtitle!,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (onRetryAll != null) ...[
                  const SizedBox(height: MoxtonSpacing.tight),
                  OutlinedButton.icon(
                    onPressed: retryBusy ? null : onRetryAll,
                    icon: retryBusy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh_rounded),
                    label: Text(
                      retryAllLabel ??
                          strings?.text('syncQueueRetryAll') ??
                          'Retry all',
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: MoxtonSpacing.tight),
        ],
        for (var i = 0; i < items.length; i++) ...[
          if (i > 0) const SizedBox(height: MoxtonSpacing.iconGap),
          _SyncStepCard(
            key: ValueKey(items[i].id),
            stepNumber: i + 1,
            item: items[i],
            effectiveStatus: i == autoActiveIndex
                ? MoxtonSyncStepStatus.active
                : items[i].status,
          ),
        ],
      ],
    );
  }
}

class _SyncStepCard extends StatelessWidget {
  const _SyncStepCard({
    required this.stepNumber,
    required this.item,
    required this.effectiveStatus,
    super.key,
  });

  final int stepNumber;
  final MoxtonSyncStepItem item;
  final MoxtonSyncStepStatus effectiveStatus;

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = reduced
        ? Duration.zero
        : const Duration(milliseconds: 220);
    final strings = Localizations.of<RanchStrings>(context, RanchStrings);
    final text = Theme.of(context).textTheme;

    final isSynced = effectiveStatus == MoxtonSyncStepStatus.synced;
    final isActive = effectiveStatus == MoxtonSyncStepStatus.active;
    final isConflict = effectiveStatus == MoxtonSyncStepStatus.conflict;
    final isFailed = effectiveStatus == MoxtonSyncStepStatus.failed;

    final statusColor = switch (effectiveStatus) {
      MoxtonSyncStepStatus.synced => MoxtonColors.success,
      MoxtonSyncStepStatus.active => MoxtonColors.accentBright,
      MoxtonSyncStepStatus.conflict => MoxtonColors.warning,
      MoxtonSyncStepStatus.failed => MoxtonColors.error,
      MoxtonSyncStepStatus.pending => MoxtonColors.textSecondary,
    };

    final statusLabel = strings == null
        ? effectiveStatus.name
        : switch (effectiveStatus) {
            MoxtonSyncStepStatus.active => strings.text(
              'syncQueueStatusActive',
            ),
            MoxtonSyncStepStatus.pending => strings.text(
              'syncQueueStatusPending',
            ),
            MoxtonSyncStepStatus.synced => strings.text(
              'syncQueueStatusSynced',
            ),
            MoxtonSyncStepStatus.conflict => strings.text(
              'syncQueueStatusConflict',
            ),
            MoxtonSyncStepStatus.failed => strings.text(
              'syncQueueStatusFailed',
            ),
          };

    final bgColor = isActive
        ? MoxtonColors.surfaceSelected
        : isFailed
        ? Color.alphaBlend(
            MoxtonColors.error.withValues(alpha: 0.08),
            MoxtonColors.surface,
          )
        : isConflict
        ? Color.alphaBlend(
            MoxtonColors.warning.withValues(alpha: 0.08),
            MoxtonColors.surface,
          )
        : MoxtonColors.surface;

    final borderColor = isActive
        ? MoxtonColors.accentBright
        : isFailed
        ? MoxtonColors.error.withValues(alpha: 0.5)
        : isConflict
        ? MoxtonColors.warning.withValues(alpha: 0.5)
        : MoxtonColors.border;

    final badgeChild = switch (effectiveStatus) {
      MoxtonSyncStepStatus.synced => const Icon(
        Icons.check_rounded,
        key: ValueKey('check'),
        size: 16,
        color: MoxtonColors.canvas,
      ),
      MoxtonSyncStepStatus.conflict => const Icon(
        Icons.warning_amber_rounded,
        key: ValueKey('conflict'),
        size: 16,
        color: MoxtonColors.warning,
      ),
      MoxtonSyncStepStatus.failed => const Icon(
        Icons.error_outline_rounded,
        key: ValueKey('failed'),
        size: 16,
        color: MoxtonColors.error,
      ),
      MoxtonSyncStepStatus.active || MoxtonSyncStepStatus.pending => Text(
        '$stepNumber',
        key: ValueKey('num-$stepNumber'),
        style: text.labelMedium?.copyWith(
          color: isActive
              ? MoxtonColors.accentBright
              : MoxtonColors.textPrimary,
          fontWeight: FontWeight.w700,
          fontFeatures: MoxtonType.figures,
        ),
      ),
    };

    return AnimatedContainer(
      duration: duration,
      curve: Curves.easeOutCubic,
      padding: const EdgeInsets.all(MoxtonSpacing.tight),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        border: Border.all(color: borderColor, width: isActive ? 1.5 : 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedContainer(
                duration: duration,
                curve: Curves.easeOutCubic,
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: isSynced
                      ? MoxtonColors.success
                      : isActive
                      ? MoxtonColors.accent.withValues(alpha: 0.18)
                      : MoxtonColors.surfaceRaised,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: isSynced
                        ? MoxtonColors.success
                        : isActive
                        ? MoxtonColors.accentBright
                        : statusColor.withValues(alpha: 0.5),
                    width: isActive ? 1.5 : 1.0,
                  ),
                ),
                alignment: Alignment.center,
                child: AnimatedSwitcher(
                  duration: duration,
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeOutCubic,
                  child: badgeChild,
                ),
              ),
              const SizedBox(width: MoxtonSpacing.tight),
              Expanded(
                child: AnimatedOpacity(
                  duration: duration,
                  opacity: isSynced ? 0.56 : 1.0,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: MoxtonSpacing.iconGap,
                        runSpacing: MoxtonSpacing.inline,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            item.categoryLabel,
                            style: text.labelSmall?.copyWith(
                              color: statusColor,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          if (item.httpStatusLabel != null &&
                              item.httpStatusLabel!.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1,
                              ),
                              decoration: BoxDecoration(
                                color: statusColor.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(
                                  MoxtonRadius.pill,
                                ),
                                border: Border.all(
                                  color: statusColor.withValues(alpha: 0.45),
                                ),
                              ),
                              child: Text(
                                item.httpStatusLabel!,
                                style: text.labelSmall?.copyWith(
                                  color: statusColor,
                                  fontWeight: FontWeight.w700,
                                  fontFeatures: MoxtonType.figures,
                                ),
                              ),
                            ),
                          Text(
                            statusLabel,
                            style: text.labelSmall?.copyWith(
                              color: statusColor,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      _AnimatedStrikeText(
                        text: item.title,
                        struck: isSynced,
                        reduced: reduced,
                        style: text.bodyMedium?.copyWith(
                          color: MoxtonColors.textPrimary,
                          fontWeight: isActive
                              ? FontWeight.w600
                              : FontWeight.w500,
                        ),
                      ),
                      if (item.subtitle != null &&
                          item.subtitle!.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          item.subtitle!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall?.copyWith(
                            fontFeatures: MoxtonType.figures,
                          ),
                        ),
                      ],
                      if (item.photoTotal != null && item.photoTotal! > 0) ...[
                        const SizedBox(height: MoxtonSpacing.inline),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.photo_camera_outlined,
                              size: 14,
                              color: MoxtonColors.info,
                            ),
                            const SizedBox(width: 4),
                            Flexible(
                              child: Text(
                                strings != null
                                    ? strings.text('syncQueuePhotosProgress', {
                                        'uploaded': item.photoUploaded ?? 0,
                                        'total': item.photoTotal!,
                                      })
                                    : '${item.photoUploaded ?? 0}/${item.photoTotal}',
                                style: text.labelSmall?.copyWith(
                                  color: MoxtonColors.info,
                                  fontFeatures: MoxtonType.figures,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (item.retryable && item.onRetry != null) ...[
                const SizedBox(width: MoxtonSpacing.inline),
                TextButton(
                  onPressed: () {
                    MoxtonHaptics.selection();
                    item.onRetry!();
                  },
                  child: Text(strings?.text('syncQueueRetryItem') ?? 'Retry'),
                ),
              ],
            ],
          ),
          if (item.errorReason != null && item.errorReason!.isNotEmpty) ...[
            const SizedBox(height: MoxtonSpacing.iconGap),
            MoxtonInlineAlert(
              type: isConflict
                  ? MoxtonAlertType.warning
                  : MoxtonAlertType.error,
              message: item.errorReason,
            ),
          ],
          if (item.diagnosticBuilder != null) ...[
            const SizedBox(height: MoxtonSpacing.inline),
            item.diagnosticBuilder!(context),
          ],
        ],
      ),
    );
  }
}

class _AnimatedStrikeText extends StatelessWidget {
  const _AnimatedStrikeText({
    required this.text,
    required this.struck,
    required this.reduced,
    required this.style,
  });

  final String text;
  final bool struck;
  final bool reduced;
  final TextStyle? style;

  @override
  Widget build(BuildContext context) {
    if (reduced) {
      return Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: style?.copyWith(
          decoration: struck ? TextDecoration.lineThrough : TextDecoration.none,
          decorationColor: MoxtonColors.textMuted,
        ),
      );
    }
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: struck ? 1.0 : 0.0),
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      builder: (context, progress, child) => CustomPaint(
        foregroundPainter: progress > 0.01
            ? _StrikeLinePainter(
                progress: progress,
                color: MoxtonColors.textMuted,
              )
            : null,
        child: child,
      ),
      child: Text(
        text,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: style,
      ),
    );
  }
}

class _StrikeLinePainter extends CustomPainter {
  const _StrikeLinePainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    final y = size.height * 0.52;
    canvas.drawLine(Offset(0, y), Offset(size.width * progress, y), paint);
  }

  @override
  bool shouldRepaint(_StrikeLinePainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.color != color;
}

/// 展开离线同步明细抽屉（基于 `showMoxtonSheet`，关闭后恢复原焦点，无新手引导装饰图）。
Future<void> showMoxtonSyncQueueDrawer(
  BuildContext context, {
  required String title,
  required WidgetBuilder builder,
  String? subtitle,
  WidgetBuilder? footer,
}) => showMoxtonSheet<void>(
  context,
  builder,
  title: title,
  subtitle: subtitle,
  footer: footer,
);

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'moxton_theme.dart';
import 'moxton_toast.dart';
import 'moxton_transitions.dart';
import 'ranch_strings.dart';

class MoxtonFailureNotice {
  const MoxtonFailureNotice(
    this.message, {
    this.code,
    this.requestId,
    this.showDiagnostic = false,
    this.retryable = false,
  });
  final String message;
  final String? code, requestId;
  final bool showDiagnostic, retryable;
}

enum MoxtonAlertType {
  error(MoxtonColors.error, Icons.error_outline),
  warning(MoxtonColors.warning, Icons.warning_amber_rounded),
  offline(MoxtonColors.offline, Icons.cloud_off_outlined),
  info(MoxtonColors.info, Icons.info_outline),
  success(MoxtonColors.success, Icons.check_circle_outline);

  const MoxtonAlertType(this.color, this.icon);
  final Color color;
  final IconData icon;
}

class MoxtonErrorBanner extends StatelessWidget {
  const MoxtonErrorBanner({
    super.key,
    required this.notice,
    this.onDismiss,
    this.onRetry,
  });
  final MoxtonFailureNotice? notice;
  final VoidCallback? onDismiss, onRetry;
  @override
  Widget build(BuildContext context) => MoxtonInlineAlert(
    message: notice?.message,
    diagnosticCode: notice?.showDiagnostic == true ? notice?.requestId : null,
    onDismiss: onDismiss,
    onRetry: notice?.retryable == true ? onRetry : null,
  );
}

class MoxtonInlineAlert extends StatelessWidget {
  const MoxtonInlineAlert({
    super.key,
    required this.message,
    this.type = MoxtonAlertType.error,
    this.description,
    this.diagnosticCode,
    this.onRetry,
    this.actionLabel,
    this.onDismiss,
  });
  final String? message, description, diagnosticCode, actionLabel;
  final MoxtonAlertType type;
  final VoidCallback? onRetry, onDismiss;

  @override
  Widget build(BuildContext context) {
    final duration = moxtonDuration(context);
    final color = type.color;
    final text = Theme.of(context).textTheme;
    final code = diagnosticCode?.trim() ?? '';
    final copy = code.isNotEmpty && type == MoxtonAlertType.error;
    return AnimatedSize(
      duration: duration,
      alignment: Alignment.topCenter,
      curve: Curves.easeOutCubic,
      child: AnimatedSwitcher(
        duration: duration,
        switchInCurve: Curves.easeOutCubic,
        layoutBuilder: (current, previous) => Stack(
          clipBehavior: Clip.none,
          alignment: Alignment.topCenter,
          children: [
            for (final old in previous)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: IgnorePointer(child: ExcludeSemantics(child: old)),
              ),
            ?current,
          ],
        ),
        child: message == null
            ? const SizedBox(width: double.infinity)
            : Semantics(
                key: ValueKey((message, type, code)),
                liveRegion: true,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: MoxtonSpacing.tight,
                    vertical: MoxtonSpacing.iconGap,
                  ),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .10),
                    border: Border.all(color: color.withValues(alpha: .32)),
                    borderRadius: BorderRadius.circular(MoxtonRadius.control),
                  ),
                  child: Row(
                    children: [
                      Icon(type.icon, size: 18, color: color),
                      const SizedBox(width: MoxtonSpacing.iconGap),
                      Expanded(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              message!,
                              style: text.bodyMedium?.copyWith(
                                color: MoxtonColors.textPrimary,
                              ),
                            ),
                            if (description != null)
                              Text(description!, style: text.bodySmall),
                            if (copy)
                              Tooltip(
                                message: RanchStrings.of(
                                  context,
                                ).text('copyDiagnostic'),
                                child: TextButton(
                                  style: TextButton.styleFrom(
                                    foregroundColor: MoxtonColors.textSecondary,
                                    padding: EdgeInsets.zero,
                                  ),
                                  onPressed: () async {
                                    final strings = RanchStrings.of(context);
                                    try {
                                      await Clipboard.setData(
                                        ClipboardData(text: code),
                                      );
                                      if (context.mounted) {
                                        showMoxtonToast(
                                          context,
                                          strings.text('diagnosticCopied'),
                                          type: MoxtonToastType.success,
                                        );
                                      }
                                    } on Exception {
                                      if (context.mounted) {
                                        showMoxtonToast(
                                          context,
                                          strings.text('error'),
                                          type: MoxtonToastType.error,
                                        );
                                      }
                                    }
                                  },
                                  child: DecoratedBox(
                                    decoration: const ShapeDecoration(
                                      shape: StadiumBorder(),
                                      color: MoxtonColors.surfaceRaised,
                                    ),
                                    child: Padding(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                        vertical: 4,
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Flexible(
                                            child: Text(
                                              RanchStrings.of(
                                                context,
                                              ).text('diagnosticCode', {
                                                'code': code.substring(
                                                  0,
                                                  code.length.clamp(0, 8),
                                                ),
                                              }),
                                              style: text.labelSmall,
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          const Icon(
                                            Icons.copy_outlined,
                                            size: 14,
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      if (onRetry != null)
                        TextButton(
                          onPressed: onRetry,
                          child: Text(
                            actionLabel ??
                                RanchStrings.of(context).text('retry'),
                          ),
                        )
                      else if (onDismiss != null)
                        IconButton(
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).closeButtonTooltip,
                          onPressed: onDismiss,
                          icon: const Icon(Icons.close, size: 18),
                        ),
                    ],
                  ),
                ),
              ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'moxton_haptics.dart';
import 'moxton_loading.dart';
import 'moxton_theme.dart';
import 'moxton_transitions.dart';
import 'ranch_strings.dart';

Future<void> showMoxtonNoticeDialog(
  BuildContext context, {
  required String title,
  String? message,
  Widget? content,
  String? actionLabel,
  IconData icon = Icons.info_outline,
  bool barrierDismissible = true,
}) async {
  await showMoxtonConfirmDialog(
    context,
    title: title,
    message: message,
    content: content,
    confirmLabel: actionLabel ?? RanchStrings.of(context).text('noticeClose'),
    icon: icon,
    barrierDismissible: barrierDismissible,
    showCancel: false,
  );
}

Future<bool> showMoxtonConfirmDialog(
  BuildContext context, {
  required String title,
  required String confirmLabel,
  String? message,
  Widget? content,
  String? cancelLabel,
  bool destructive = false,
  bool barrierDismissible = true,
  IconData? icon,
  bool showCancel = true,
  Future<void> Function()? onConfirm,
}) async {
  final strings = RanchStrings.of(context);
  var busy = false;
  var failed = false;
  final color = destructive ? MoxtonColors.error : MoxtonColors.accentBright;
  final time = moxtonDuration(context);
  return await showDialog<bool>(
        context: context,
        useRootNavigator: true,
        animationStyle: AnimationStyle(
          duration: time,
          reverseDuration: time,
          curve: Curves.easeOutCubic,
        ),
        barrierColor: MoxtonColors.dialogBarrier,
        barrierDismissible: barrierDismissible,
        builder: (context) => StatefulBuilder(
          builder: (context, update) {
            final text = Theme.of(context).textTheme;
            Future<void> submit() async {
              if (busy) return;
              if (destructive) {
                MoxtonHaptics.warning();
              } else {
                MoxtonHaptics.light();
              }
              if (onConfirm != null) {
                update(() {
                  busy = true;
                  failed = false;
                });
                try {
                  await onConfirm();
                } catch (_) {
                  if (context.mounted) {
                    update(() {
                      busy = false;
                      failed = true;
                    });
                  }
                  return;
                }
              }
              if (context.mounted) Navigator.pop(context, true);
            }

            return PopScope(
              canPop: !busy,
              child: Dialog(
                insetPadding: MoxtonSpacing.cardPadding,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 420),
                  child: Padding(
                    padding: const EdgeInsets.all(MoxtonSpacing.page),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Flexible(
                          child: SingleChildScrollView(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                CircleAvatar(
                                  radius: 22,
                                  backgroundColor: color.withValues(alpha: .12),
                                  child: Icon(
                                    icon ??
                                        (destructive
                                            ? Icons.warning_amber_rounded
                                            : Icons.help_outline),
                                    color: color,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(title, style: text.titleLarge),
                                const SizedBox(height: 8),
                                if (message != null)
                                  Text(
                                    message,
                                    style: text.bodyMedium?.copyWith(
                                      height: 1.45,
                                    ),
                                  ),
                                ?content,
                                if (failed)
                                  Text(
                                    strings.text('failureGeneric'),
                                    style: text.bodySmall?.copyWith(
                                      color: MoxtonColors.error,
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 20),
                        Row(
                          children: [
                            if (showCancel) ...[
                              Expanded(
                                child: MoxtonButton(
                                  variant: MoxtonButtonVariant.secondary,
                                  label: cancelLabel ?? strings.text('cancel'),
                                  onPressed: busy
                                      ? null
                                      : () => Navigator.pop(context, false),
                                ),
                              ),
                              const SizedBox(width: 12),
                            ],
                            Expanded(
                              child: MoxtonButton(
                                label: confirmLabel,
                                loading: busy,
                                variant: destructive
                                    ? MoxtonButtonVariant.destructive
                                    : MoxtonButtonVariant.primary,
                                onPressed: submit,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ) ??
      false;
}

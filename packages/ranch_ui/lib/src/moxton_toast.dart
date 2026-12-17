import 'package:flutter/material.dart';
import 'moxton_theme.dart';
import 'moxton_transitions.dart';

enum MoxtonToastType {
  info(MoxtonColors.info, Icons.info_outline),
  success(MoxtonColors.success, Icons.check_circle_outline),
  warning(MoxtonColors.warning, Icons.warning_amber_rounded),
  error(MoxtonColors.error, Icons.error_outline);

  const MoxtonToastType(this.color, this.icon);
  final Color color;
  final IconData icon;
}

void showMoxtonToast(
  BuildContext context,
  String message, {
  MoxtonToastType type = MoxtonToastType.info,
  String? actionLabel,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 3),
}) {
  final messenger = ScaffoldMessenger.of(context);
  final time = moxtonDuration(context);
  messenger.clearSnackBars();
  messenger.removeCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      duration: duration,
      behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.all(MoxtonSpacing.regular),
      backgroundColor: MoxtonColors.surfaceRaised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        side: BorderSide(color: type.color.withValues(alpha: .36)),
      ),
      content: Row(
        children: [
          Icon(type.icon, size: 18, color: type.color),
          const SizedBox(width: MoxtonSpacing.iconGap),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: MoxtonColors.textPrimary),
            ),
          ),
        ],
      ),
      action: actionLabel != null && onAction != null
          ? SnackBarAction(label: actionLabel, onPressed: onAction)
          : null,
    ),
    snackBarAnimationStyle: AnimationStyle(
      duration: time,
      reverseDuration: time,
    ),
  );
}

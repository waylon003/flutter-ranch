import 'package:flutter/material.dart';
import 'moxton_theme.dart';

enum RanchViewState { loading, empty, ready, error, offline }

enum RanchEmptyLevel { page, section }

class RanchEmptyState extends StatelessWidget {
  const RanchEmptyState({
    super.key,
    required this.title,
    this.description,
    this.actionLabel,
    this.onAction,
    this.level = RanchEmptyLevel.section,
    this.icon = Icons.grass_outlined,
  });
  final String title;
  final String? description;
  final String? actionLabel;
  final VoidCallback? onAction;
  final RanchEmptyLevel level;
  final IconData icon;

  @override
  Widget build(BuildContext context) => Center(
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: MoxtonSpacing.regular),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            icon,
            size: level == RanchEmptyLevel.page
                ? MoxtonIconSize.empty
                : MoxtonIconSize.navigation,
            color: MoxtonColors.accentBright,
          ),
          const SizedBox(height: MoxtonSpacing.tight),
          Text(
            title,
            textAlign: TextAlign.center,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          if (description != null) ...[
            const SizedBox(height: MoxtonSpacing.tight),
            Text(description!, textAlign: TextAlign.center),
          ],
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: MoxtonSpacing.tight),
            OutlinedButton(onPressed: onAction, child: Text(actionLabel!)),
          ],
        ],
      ),
    ),
  );
}

class RanchStateView extends StatelessWidget {
  const RanchStateView({
    super.key,
    required this.state,
    required this.title,
    this.description,
    this.content,
    this.actionLabel,
    this.onAction,
  });
  final RanchViewState state;
  final String title;
  final String? description;
  final Widget? content;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    if (state == RanchViewState.ready) {
      return content ?? const SizedBox.shrink();
    }
    if (state == RanchViewState.loading) {
      return const Center(child: CircularProgressIndicator());
    }
    if (state == RanchViewState.empty) {
      return RanchEmptyState(
        title: title,
        description: description,
        actionLabel: actionLabel,
        onAction: onAction,
        level: RanchEmptyLevel.page,
      );
    }
    final message = Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(
          state == RanchViewState.offline
              ? Icons.cloud_off_outlined
              : Icons.error_outline,
          color: state == RanchViewState.offline
              ? MoxtonColors.info
              : MoxtonColors.error,
        ),
        const SizedBox(width: MoxtonSpacing.iconGap),
        Flexible(child: Text(title, textAlign: TextAlign.center)),
        if (actionLabel != null && onAction != null) ...[
          const SizedBox(width: MoxtonSpacing.iconGap),
          TextButton(onPressed: onAction, child: Text(actionLabel!)),
        ],
      ],
    );
    if (content == null) {
      return Center(child: message);
    }
    return LayoutBuilder(
      builder: (context, constraints) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.all(MoxtonSpacing.tight),
            child: message,
          ),
          if (constraints.hasBoundedHeight)
            Expanded(child: content!)
          else
            content!,
        ],
      ),
    );
  }
}

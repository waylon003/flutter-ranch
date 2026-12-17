import 'package:flutter/material.dart';
import 'moxton_theme.dart';
import 'moxton_loading.dart';
import 'moxton_feedback.dart';
import 'moxton_transitions.dart';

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
    this.iconColor = MoxtonColors.accentBright,
    this.icon = Icons.grass_outlined,
  });
  final String title;
  final String? description;
  final String? actionLabel;
  final VoidCallback? onAction;
  final RanchEmptyLevel level;
  final IconData icon;
  final Color iconColor;

  @override
  Widget build(BuildContext context) => Center(
    child: SingleChildScrollView(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 280),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: MoxtonSpacing.regular),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: level == RanchEmptyLevel.page ? 56 : 44,
                height: level == RanchEmptyLevel.page ? 56 : 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: MoxtonColors.surfaceRaised,
                  border: Border.all(color: MoxtonColors.border),
                ),
                child: Icon(
                  icon,
                  size: level == RanchEmptyLevel.page
                      ? MoxtonIconSize.empty
                      : MoxtonIconSize.navigation,
                  color: iconColor,
                ),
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
    this.loadingBuilder,
    this.actionLabel,
    this.onAction,
  });
  final RanchViewState state;
  final String title;
  final String? description;
  final Widget? content;
  final WidgetBuilder? loadingBuilder;
  final String? actionLabel;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: moxtonDuration(context),
      switchInCurve: Curves.easeOutCubic,
      child: KeyedSubtree(key: ValueKey(state), child: _view(context)),
    );
  }

  Widget _view(BuildContext context) {
    if (state == RanchViewState.ready) {
      return content ?? const SizedBox.shrink();
    }
    if (state == RanchViewState.loading) {
      return loadingBuilder?.call(context) ??
          Center(
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const MoxtonSpinner(size: 28),
                  const SizedBox(height: 12),
                  Text(title, textAlign: TextAlign.center),
                  if (description != null)
                    Text(description!, textAlign: TextAlign.center),
                ],
              ),
            ),
          );
    }
    final offline = state == RanchViewState.offline;
    final empty = state == RanchViewState.empty;
    if (empty || content == null) {
      return RanchEmptyState(
        title: title,
        description: description,
        actionLabel: actionLabel,
        onAction: onAction,
        level: RanchEmptyLevel.page,
        icon: empty
            ? Icons.grass_outlined
            : offline
            ? Icons.cloud_off_outlined
            : Icons.error_outline,
        iconColor: empty
            ? MoxtonColors.accentBright
            : offline
            ? MoxtonColors.offline
            : MoxtonColors.error,
      );
    }
    final message = MoxtonInlineAlert(
      type: offline ? MoxtonAlertType.offline : MoxtonAlertType.error,
      message: title,
      description: description,
      actionLabel: actionLabel,
      onRetry: onAction,
    );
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

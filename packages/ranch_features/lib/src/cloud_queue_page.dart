import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'identity_feedback.dart';
import 'ranch_database_provider.dart';

/// 展示一个牧场的同步任务和原图备份状态。
/// 冲突项只允许查看证据，普通重试不会覆盖本机或云端内容。
class RanchCloudQueuePage extends ConsumerWidget {
  const RanchCloudQueuePage({
    required this.scope,
    this.onRequestAccess,
    super.key,
  });

  final RanchScope scope;
  final VoidCallback? onRequestAccess;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(ranchDatabaseProvider);
    final strings = RanchStrings.of(context);
    final authorized = ref.watch(ranchCloudAuthorizedProvider);
    final canWrite =
        authorized &&
        !ref.watch(ranchCloudPausedRanchesProvider).contains(scope) &&
        ref
            .watch(ranchMembershipsProvider)
            .any((m) => m.id == scope.ranchId && m.role.canImport);
    return Scaffold(
      appBar: AppBar(title: Text(strings.text('cloudQueue'))),
      body: StreamBuilder(
        stream: db
            .customSelect(
              'SELECT 1',
              readsFrom: {db.cloudQueue, db.contractCache, db.photoIndex},
            )
            .watch(),
        builder: (context, snapshot) => FutureBuilder(
          future: Future.wait<Object>([
            db.unresolvedCloudTasks(scope),
            db.pendingOriginalPhotos(scope),
          ]),
          builder: (context, tasks) {
            final items =
                tasks.data?[0] as List<CloudQueueData>? ??
                const <CloudQueueData>[];
            final photos =
                tasks.data?[1] as List<PhotoIndexData>? ??
                const <PhotoIndexData>[];
            final hasPending = items.isNotEmpty || photos.isNotEmpty;
            final hasRetryable = items.any(
              (task) =>
                  task.status == 'pending' ||
                  (task.status == 'blocked' &&
                      !_permissionError(task.errorCode)),
            );
            return ListView(
              padding: MoxtonSpacing.pageInsets(context),
              children: [
                if (hasPending)
                  MoxtonCard(
                    backgroundColor: MoxtonColors.surfaceRaised,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          strings.text('cloudQueue'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: MoxtonSpacing.iconGap),
                        Text(
                          strings.text('cloudQueueProtectionHint'),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                        if (photos.isNotEmpty) ...[
                          const SizedBox(height: MoxtonSpacing.tight),
                          Text(
                            strings.text('cloudPhotosPending', {
                              'count': photos.length,
                            }),
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        ],
                      ],
                    ),
                  ),
                if (hasPending) const SizedBox(height: MoxtonSpacing.tight),
                if (hasRetryable) _QueueRetryButton(scope: scope),
                for (final (index, task) in items.indexed) ...[
                  if (index > 0) const SizedBox(height: MoxtonSpacing.tight),
                  _CloudTaskCard(scope: scope, task: task),
                ],
                if (photos.isNotEmpty) ...[
                  if (items.isNotEmpty)
                    const SizedBox(height: MoxtonSpacing.tight),
                  MoxtonCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MoxtonStatusBadge(
                          label: strings.text('cloudPhotosPendingBadge'),
                          color: MoxtonColors.warning,
                        ),
                        const SizedBox(height: MoxtonSpacing.tight),
                        Text(
                          strings.text('cloudPhotosPendingHint'),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                ],
                if (!hasPending)
                  Padding(
                    padding: const EdgeInsets.only(top: MoxtonSpacing.section),
                    child: RanchEmptyState(
                      title: strings.text('cloudQueueEmpty'),
                      icon: Icons.cloud_done_outlined,
                    ),
                  ),
                if (!authorized ||
                    (!canWrite &&
                        hasPending &&
                        !items.any(
                          (task) => _permissionError(task.errorCode),
                        ))) ...[
                  const SizedBox(height: MoxtonSpacing.section),
                  MoxtonInlineAlert(
                    type: MoxtonAlertType.warning,
                    message: strings.text(
                      authorized
                          ? 'permissionDenied'
                          : 'cloudTaskPermissionHint',
                    ),
                    description: strings.text('cloudTaskHelp'),
                  ),
                  if (!authorized && onRequestAccess != null) ...[
                    const SizedBox(height: MoxtonSpacing.tight),
                    MoxtonButton(
                      variant: MoxtonButtonVariant.secondary,
                      label: strings.text('reauthenticate'),
                      onPressed: onRequestAccess,
                    ),
                  ],
                ],
              ],
            );
          },
        ),
      ),
    );
  }
}

class _CloudTaskCard extends ConsumerWidget {
  const _CloudTaskCard({required this.scope, required this.task});

  final RanchScope scope;
  final CloudQueueData task;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = RanchStrings.of(context);
    final code = task.errorCode ?? '';
    final hint = _cloudTaskHint(strings, task);
    final tone = task.status == 'conflict'
        ? MoxtonAlertType.warning
        : task.status == 'blocked'
        ? MoxtonAlertType.error
        : MoxtonAlertType.info;
    return MoxtonCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: MoxtonSpacing.tight,
            runSpacing: MoxtonSpacing.inline,
            children: [
              MoxtonStatusBadge(
                label: strings.text('cloudState_${task.status}'),
                color: switch (task.status) {
                  'conflict' => MoxtonColors.warning,
                  'blocked' => MoxtonColors.error,
                  _ => MoxtonColors.textSecondary,
                },
              ),
              Text(
                _shortRecordRef(task.recordId),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
          if (code.isNotEmpty) ...[
            const SizedBox(height: MoxtonSpacing.tight),
            Text(
              _friendlyCloudError(strings, code),
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: tone.color),
            ),
          ],
          const SizedBox(height: MoxtonSpacing.tight),
          MoxtonInlineAlert(
            type: tone,
            message: strings.text('cloudTaskNextStep'),
            description: hint,
          ),
          if (task.status == 'conflict')
            FutureBuilder(
              future: ref
                  .read(ranchDatabaseProvider)
                  .readCloudCache(scope, 'conflict:${task.recordId}'),
              builder: (context, evidence) => ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: Text(strings.text('cloudTaskDiagnostic')),
                children: [
                  if (evidence.connectionState != ConnectionState.done)
                    const Padding(
                      padding: EdgeInsets.all(MoxtonSpacing.tight),
                      child: LinearProgressIndicator(),
                    )
                  else ...[
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SelectableText(
                        const JsonEncoder.withIndent(
                          '  ',
                        ).convert(evidence.data),
                      ),
                    ),
                    const SizedBox(height: MoxtonSpacing.tight),
                    Text(strings.text('conflictKeepBoth')),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

String _shortRecordRef(String id) =>
    id.length <= 12 ? id : '#${id.substring(0, 8)}';

bool _permissionError(String? code) =>
    const {'FORBIDDEN', 'PERMISSION_REVOKED'}.contains(code);

String _friendlyCloudError(RanchStrings strings, String code) {
  final upper = code.toUpperCase();
  if (_permissionError(code)) return strings.text('permissionDenied');
  if (upper.contains('OBJECT_STORAGE') || upper.contains('PHOTO_STORAGE')) {
    return strings.text('cloudErrorStorage');
  }
  if (upper.contains('UNCLAIMED') || upper.contains('DEVICE_NOT_FOUND')) {
    return strings.text('cloudErrorUnclaimed');
  }
  if (upper.contains('CONFLICT')) {
    return strings.text('cloudErrorConflict');
  }
  if (upper.contains('NETWORK') || upper.contains('TIMEOUT')) {
    return strings.text('cloudErrorNetwork');
  }
  if (upper.contains('AUTH') ||
      upper.contains('SESSION') ||
      upper.contains('FORBIDDEN') ||
      upper.contains('PERMISSION')) {
    return strings.text('cloudErrorAuth');
  }
  return '${strings.text('cloudErrorGeneric')} ($code)';
}

String _cloudTaskHint(RanchStrings strings, CloudQueueData task) {
  final upper = (task.errorCode ?? '').toUpperCase();
  if (_permissionError(task.errorCode)) return strings.text('cloudTaskHelp');
  if (upper.contains('OBJECT_STORAGE') || upper.contains('PHOTO_STORAGE')) {
    return strings.text('cloudTaskStorageHint');
  }
  if (task.status == 'conflict' || upper.contains('CONFLICT')) {
    return strings.text('cloudTaskConflictHint');
  }
  if (upper.contains('AUTH') ||
      upper.contains('SESSION') ||
      upper.contains('FORBIDDEN') ||
      upper.contains('PERMISSION')) {
    return strings.text('cloudTaskPermissionHint');
  }
  return strings.text('cloudTaskRetryHint');
}

class _QueueRetryButton extends ConsumerStatefulWidget {
  const _QueueRetryButton({required this.scope});
  final RanchScope scope;

  @override
  ConsumerState<_QueueRetryButton> createState() => _QueueRetryState();
}

class _QueueRetryState extends ConsumerState<_QueueRetryButton> {
  bool _busy = false;

  bool get allowed =>
      ref.read(ranchCloudAuthorizedProvider) &&
      ref.read(ranchAuthSessionProvider)?.userId == widget.scope.userId &&
      !ref.read(ranchCloudPausedRanchesProvider).contains(widget.scope) &&
      ref
          .read(ranchMembershipsProvider)
          .any((m) => m.id == widget.scope.ranchId && m.role.canImport);

  Future<void> _retry() async {
    if (_busy || !allowed) return;
    setState(() => _busy = true);
    try {
      final db = ref.read(ranchDatabaseProvider);
      await db.resumeCloudTasks(widget.scope, includeFailures: true);
      await CloudWoolSyncEngine(
        database: db,
        client: ref.read(cloudHttpClientProvider),
        isAuthorized: (_) => allowed,
        onPermissionRevoked: (scope) {
          ref.read(ranchCloudPausedRanchesProvider.notifier).state = {
            ...ref.read(ranchCloudPausedRanchesProvider),
            scope,
          };
        },
      ).run(widget.scope);
    } catch (e) {
      if (mounted) {
        identityMessage(
          context,
          identityFailureText(context, e),
          type: MoxtonToastType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(ranchAuthSessionProvider);
    ref.watch(ranchMembershipsProvider);
    ref.watch(ranchCloudPausedRanchesProvider);
    return allowed
        ? Padding(
            padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
            child: MoxtonButton(
              variant: MoxtonButtonVariant.secondary,
              icon: Icons.refresh,
              loading: _busy,
              onPressed: _retry,
              label: RanchStrings.of(context).text('cloudRetry'),
            ),
          )
        : const SizedBox.shrink();
  }
}

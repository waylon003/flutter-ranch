import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'field_mutation_sync.dart';
import 'identity_feedback.dart';
import 'ranch_database_provider.dart';

class _DriftQueueSnapshot {
  const _DriftQueueSnapshot({
    required this.cloudTasks,
    required this.pendingPhotos,
    required this.fieldMutations,
  });

  final List<CloudQueueData> cloudTasks;
  final List<PhotoIndexData> pendingPhotos;
  final List<OfflineFieldQueueData> fieldMutations;

  List<CloudQueueData> get unresolvedCloud =>
      cloudTasks.where((task) => task.status != 'synced').toList();

  List<OfflineFieldQueueData> get unresolvedField =>
      fieldMutations.where((row) => row.status != 'synced').toList();

  int get totalCount =>
      cloudTasks.length + pendingPhotos.length + fieldMutations.length;

  int get unresolvedCount =>
      unresolvedCloud.length + pendingPhotos.length + unresolvedField.length;

  int get doneCount => totalCount - unresolvedCount;

  int get failedCount {
    final cloudIssues = unresolvedCloud
        .where(
          (t) =>
              t.status == 'conflict' ||
              t.status == 'blocked' ||
              (t.errorCode?.isNotEmpty ?? false),
        )
        .length;
    final fieldIssues = unresolvedField
        .where(
          (r) => r.status == 'failed' || (r.errorCode?.isNotEmpty ?? false),
        )
        .length;
    return cloudIssues + fieldIssues;
  }

  int get pendingPhotoUploads {
    var count = pendingPhotos.length;
    for (final row in unresolvedField) {
      final pair = _fieldPhotoCounts(row);
      if (pair != null && pair.total > pair.uploaded) {
        count += pair.total - pair.uploaded;
      }
    }
    return count;
  }

  bool get hasRetryableCloud => unresolvedCloud.any(
    (task) =>
        task.status == 'pending' ||
        (task.status == 'blocked' && !_permissionError(task.errorCode)),
  );

  bool get hasRetryableField => unresolvedField.any(
    (row) =>
        !_isPermanentConflictCode(row.errorCode) &&
        !_permissionError(row.errorCode),
  );
}

Future<_DriftQueueSnapshot> _readQueueSnapshot(
  RanchDatabase db,
  RanchScope scope,
) async {
  final results = await Future.wait<Object>([
    db.cloudTasks(scope),
    db.pendingOriginalPhotos(scope),
    db.fieldMutationHistory(scope),
  ]);
  return _DriftQueueSnapshot(
    cloudTasks: results[0] as List<CloudQueueData>,
    pendingPhotos: results[1] as List<PhotoIndexData>,
    fieldMutations: results[2] as List<OfflineFieldQueueData>,
  );
}

Stream<List<Object?>> _watchQueueTables(RanchDatabase db) => db
    .customSelect(
      'SELECT 1',
      readsFrom: {
        db.cloudQueue,
        db.contractCache,
        db.photoIndex,
        db.offlineFieldQueue,
      },
    )
    .watch();

({int uploaded, int total})? _fieldPhotoCounts(OfflineFieldQueueData row) {
  try {
    final paths = (jsonDecode(row.photoPathsJson) as List).cast<String>();
    if (paths.isEmpty) return null;
    final payload =
        (jsonDecode(row.payloadJson) as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    final uploaded = switch (row.kind) {
      'finance_transaction' =>
        (payload['receipt_photos'] as List?)?.length ?? 0,
      'fixed_asset_issue' => (payload['photos'] as List?)?.length ?? 0,
      'task_update' => (payload['uploaded_keys'] as List?)?.length ?? 0,
      _ => 0,
    };
    return (uploaded: uploaded.clamp(0, paths.length), total: paths.length);
  } on Object {
    return null;
  }
}

bool _isPermanentConflictCode(String? code) {
  final upper = (code ?? '').toUpperCase();
  if (upper.isEmpty) return false;
  return upper.contains('CONFLICT') ||
      upper == 'INSUFFICIENT_STOCK' ||
      upper == 'TASK_DONE' ||
      upper == 'TASK_CANCELLED';
}

bool _isNetworkErrorCode(String? code) {
  final upper = (code ?? '').toUpperCase();
  if (upper.isEmpty) return false;
  return upper.contains('NETWORK') ||
      upper.contains('TIMEOUT') ||
      upper.endsWith('_RETRY');
}

/// 轻量全局离线同步队列胶囊（Shots 1605：去掉装饰图，无待同步/失败项时自动隐藏，点击展开步进明细抽屉）。
class RanchSyncQueuePill extends ConsumerWidget {
  const RanchSyncQueuePill({
    required this.scope,
    this.padding = const EdgeInsets.fromLTRB(
      MoxtonSpacing.page,
      MoxtonSpacing.iconGap,
      MoxtonSpacing.page,
      MoxtonSpacing.iconGap,
    ),
    this.onRequestAccess,
    super.key,
  });

  final RanchScope scope;
  final EdgeInsetsGeometry padding;
  final VoidCallback? onRequestAccess;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(ranchDatabaseProvider);
    final strings = RanchStrings.of(context);
    return StreamBuilder(
      stream: _watchQueueTables(db),
      builder: (context, _) => FutureBuilder<_DriftQueueSnapshot>(
        future: _readQueueSnapshot(db, scope),
        builder: (context, snap) {
          final data = snap.data;
          if (data == null || data.unresolvedCount == 0) {
            return const SizedBox.shrink();
          }
          final label = data.failedCount > 0
              ? strings.text('syncQueuePillAttention', {
                  'failed': data.failedCount,
                })
              : strings.text('syncQueuePillPending', {
                  'pending': data.unresolvedCount,
                });
          return Padding(
            padding: padding,
            child: Align(
              alignment: Alignment.center,
              child: MoxtonSyncQueuePill(
                label: label,
                doneCount: data.doneCount,
                totalCount: data.totalCount,
                failedCount: data.failedCount,
                photoPendingCount: data.pendingPhotoUploads,
                onTap: () => showRanchSyncQueueDrawer(
                  context,
                  ref,
                  scope,
                  onRequestAccess: onRequestAccess,
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 展开全局离线同步队列明细抽屉（Shots 1605 步进变暗、焦点下移 + 409/网络失败原因及重试）。
Future<void> showRanchSyncQueueDrawer(
  BuildContext context,
  WidgetRef ref,
  RanchScope scope, {
  VoidCallback? onRequestAccess,
}) {
  final strings = RanchStrings.of(context);
  return showMoxtonSyncQueueDrawer(
    context,
    title: strings.text('syncQueueTitle'),
    subtitle: strings.text('cloudQueueProtectionHint'),
    builder: (sheetContext) => _RanchSyncQueueBody(
      scope: scope,
      compact: true,
      onRequestAccess: onRequestAccess,
    ),
    footer: (sheetContext) => OutlinedButton.icon(
      onPressed: () {
        Navigator.of(sheetContext).pop();
        Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute<void>(
            builder: (_) => RanchCloudQueuePage(
              scope: scope,
              onRequestAccess: onRequestAccess,
            ),
          ),
        );
      },
      icon: const Icon(Icons.open_in_new_rounded, size: MoxtonIconSize.small),
      label: Text(strings.text('syncQueueOpenFull')),
    ),
  );
}

/// 展示一个牧场的同步任务、现场离线变更队列和原图备份状态。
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
    final strings = RanchStrings.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(strings.text('cloudQueue'))),
      body: ListView(
        padding: MoxtonSpacing.pageInsets(context),
        children: [
          _CloudQueueLocalSummaryCard(scope: scope),
          const SizedBox(height: MoxtonSpacing.regular),
          _RanchSyncQueueBody(
            scope: scope,
            compact: false,
            onRequestAccess: onRequestAccess,
          ),
        ],
      ),
    );
  }
}

class _CloudQueueLocalSummaryCard extends ConsumerWidget {
  const _CloudQueueLocalSummaryCard({required this.scope});

  final RanchScope scope;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = RanchStrings.of(context);
    return ref
        .watch(ranchLocalSummaryProvider(scope))
        .when(
          loading: () => const MoxtonSkeletonCard(),
          error: (_, _) => const SizedBox.shrink(),
          data: (value) => MoxtonCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MoxtonSectionTitle(
                  title: strings.text('uiOnDeviceSyncSummary9835a6'),
                  trailing: const Icon(
                    Icons.sync,
                    color: MoxtonColors.textSecondary,
                    size: MoxtonIconSize.regular,
                  ),
                ),
                const SizedBox(height: MoxtonSpacing.regular),
                Row(
                  children: [
                    Expanded(
                      child: _metric(
                        context,
                        strings.text('profileSyncLocalRecords'),
                        value.recordCount,
                      ),
                    ),
                    const SizedBox(width: MoxtonSpacing.tight),
                    Expanded(
                      child: _metric(
                        context,
                        strings.text('profileSyncEarTags'),
                        value.uniqueAnimalCount,
                      ),
                    ),
                    const SizedBox(width: MoxtonSpacing.tight),
                    Expanded(
                      child: _metric(
                        context,
                        strings.text('temporaryTests'),
                        value.temporaryCount,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: MoxtonSpacing.tight),
                Row(
                  children: [
                    Expanded(
                      child: _metric(
                        context,
                        strings.text('profileSyncDeviceConfirm'),
                        value.pendingAckCount,
                        highlight: value.pendingAckCount > 0,
                      ),
                    ),
                    const SizedBox(width: MoxtonSpacing.tight),
                    Expanded(
                      child: _metric(
                        context,
                        strings.text('profileSyncCloudPending'),
                        value.pendingCloudCount,
                        highlight: value.pendingCloudCount > 0,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
  }

  Widget _metric(
    BuildContext context,
    String label,
    int count, {
    bool highlight = false,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: MoxtonSpacing.inline),
      Text(
        '$count',
        style: MoxtonType.count.copyWith(
          color: highlight
              ? MoxtonColors.accentBright
              : MoxtonColors.textPrimary,
        ),
      ),
    ],
  );
}

class _RanchSyncQueueBody extends ConsumerStatefulWidget {
  const _RanchSyncQueueBody({
    required this.scope,
    required this.compact,
    this.onRequestAccess,
  });

  final RanchScope scope;
  final bool compact;
  final VoidCallback? onRequestAccess;

  @override
  ConsumerState<_RanchSyncQueueBody> createState() =>
      _RanchSyncQueueBodyState();
}

class _RanchSyncQueueBodyState extends ConsumerState<_RanchSyncQueueBody> {
  bool _retrying = false;

  RanchScope get scope => widget.scope;

  bool get _cloudWriteAllowed =>
      ref.read(ranchCloudAuthorizedProvider) &&
      ref.read(ranchAuthSessionProvider)?.userId == scope.userId &&
      !ref.read(ranchCloudPausedRanchesProvider).contains(scope) &&
      ref
          .read(ranchMembershipsProvider)
          .any((m) => m.id == scope.ranchId && m.role.canImport);

  Future<void> _retryAll({
    bool includeCloud = true,
    bool includeField = true,
  }) async {
    if (_retrying) return;
    setState(() => _retrying = true);
    try {
      final db = ref.read(ranchDatabaseProvider);
      if (includeCloud && _cloudWriteAllowed) {
        await db.resumeCloudTasks(scope, includeFailures: true);
        await CloudWoolSyncEngine(
          database: db,
          client: ref.read(cloudHttpClientProvider),
          isAuthorized: (_) => _cloudWriteAllowed,
          onPermissionRevoked: (revokedScope) {
            ref.read(ranchCloudPausedRanchesProvider.notifier).state = {
              ...ref.read(ranchCloudPausedRanchesProvider),
              revokedScope,
            };
          },
        ).run(scope);
      }
      if (includeField) {
        final member = ref.read(activeRanchMembershipProvider);
        final fieldSync = ref.read(ranchFieldMutationSyncProvider);
        await db.retryFailedFieldMutations(scope);
        await fieldSync.sync(scope);
        if (member != null && member.canOperateTasks) {
          await fieldSync.syncTasks(scope, member);
        }
      }
    } catch (e) {
      if (mounted) {
        identityMessage(
          context,
          identityFailureText(context, e),
          type: MoxtonToastType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _retrying = false);
    }
  }

  List<MoxtonSyncStepItem> _buildStepItems(
    BuildContext context,
    RanchStrings strings,
    _DriftQueueSnapshot data,
  ) {
    final items = <MoxtonSyncStepItem>[];

    // 1. 已完成的云端测毛任务与现场队列项（仅在队列仍有未完成项时置顶呈现已完成变暗+删除线，
    //    让用户清晰看到进度推进与焦点下移到下一条待传项）。
    final showSyncedSteps = data.unresolvedCount > 0;
    if (showSyncedSteps) {
      for (final task in data.cloudTasks.where((t) => t.status == 'synced')) {
        items.add(
          MoxtonSyncStepItem(
            id: 'cloud-${task.recordId}',
            title: _shortRecordRef(task.recordId),
            categoryLabel: strings.text('syncQueueKindWool'),
            status: MoxtonSyncStepStatus.synced,
          ),
        );
      }
      for (final row in data.fieldMutations.where(
        (r) => r.status == 'synced',
      )) {
        final photos = _fieldPhotoCounts(row);
        items.add(
          MoxtonSyncStepItem(
            id: 'field-${row.mutationId}',
            title: _fieldTitle(strings, row),
            categoryLabel: _fieldCategoryLabel(strings, row),
            status: MoxtonSyncStepStatus.synced,
            photoUploaded: photos?.total,
            photoTotal: photos?.total,
          ),
        );
      }
    }

    // 2. 未完成云端测毛同步项（待传、阻塞、409 冲突）。
    for (final task in data.unresolvedCloud) {
      final code = task.errorCode ?? '';
      final isConflict =
          task.status == 'conflict' || _isPermanentConflictCode(code);
      final isBlocked = task.status == 'blocked';
      final isNet = _isNetworkErrorCode(code);
      final retryable =
          _cloudWriteAllowed &&
          (task.status == 'pending' || (isBlocked && !_permissionError(code)));
      final status = isConflict
          ? MoxtonSyncStepStatus.conflict
          : (isBlocked || code.isNotEmpty)
          ? MoxtonSyncStepStatus.failed
          : MoxtonSyncStepStatus.pending;
      final errorReason = code.isNotEmpty
          ? _friendlyCloudError(strings, code)
          : isConflict
          ? strings.text('syncQueueReason409')
          : null;

      items.add(
        MoxtonSyncStepItem(
          id: 'cloud-${task.recordId}',
          title: _shortRecordRef(task.recordId),
          subtitle: _cloudTaskHint(strings, task),
          categoryLabel: strings.text('syncQueueKindWool'),
          status: status,
          httpStatusLabel: isConflict
              ? '409'
              : isNet
              ? 'NET'
              : null,
          errorReason: errorReason,
          retryable: retryable && !_retrying,
          onRetry: retryable
              ? () => _retryAll(includeCloud: true, includeField: false)
              : null,
          diagnosticBuilder: task.status == 'conflict'
              ? (ctx) =>
                    _ConflictEvidenceTile(scope: scope, recordId: task.recordId)
              : null,
        ),
      );
    }

    // 3. 待上传原图备份项。
    for (final photo in data.pendingPhotos) {
      final kb = photo.byteSize != null
          ? '${(photo.byteSize! / 1024).toStringAsFixed(0)} KB'
          : null;
      items.add(
        MoxtonSyncStepItem(
          id: 'photo-${photo.recordId}-${photo.photoIndex}',
          title: '${_shortRecordRef(photo.recordId)} #${photo.photoIndex + 1}',
          subtitle: kb == null
              ? strings.text('cloudPhotosPendingHint')
              : '$kb · ${strings.text('cloudPhotosPendingHint')}',
          categoryLabel: strings.text('syncQueueKindPhoto'),
          status: MoxtonSyncStepStatus.pending,
          photoUploaded: 0,
          photoTotal: 1,
        ),
      );
    }

    // 4. 未完成现场离线队列项（任务、财务+发票照片、报修+现场照片、施药/畜群、日程）。
    for (final row in data.unresolvedField) {
      final code = row.errorCode ?? '';
      final isConflict = _isPermanentConflictCode(code);
      final isNet = _isNetworkErrorCode(code);
      final isFailed = row.status == 'failed';
      final photos = _fieldPhotoCounts(row);
      final status = isConflict
          ? MoxtonSyncStepStatus.conflict
          : (isFailed || code.isNotEmpty)
          ? MoxtonSyncStepStatus.failed
          : MoxtonSyncStepStatus.pending;
      final retryable = !isConflict && !_permissionError(code);
      final errorReason = _fieldErrorReason(strings, row);

      items.add(
        MoxtonSyncStepItem(
          id: 'field-${row.mutationId}',
          title: _fieldTitle(strings, row),
          subtitle: _fieldSubtitle(strings, row),
          categoryLabel: _fieldCategoryLabel(strings, row),
          status: status,
          photoUploaded: photos?.uploaded,
          photoTotal: photos?.total,
          httpStatusLabel: isConflict
              ? '409'
              : isNet
              ? 'NET'
              : null,
          errorReason: errorReason,
          retryable: retryable && !_retrying,
          onRetry: retryable
              ? () => _retryAll(includeCloud: false, includeField: true)
              : null,
        ),
      );
    }

    return items;
  }

  String _fieldCategoryLabel(RanchStrings strings, OfflineFieldQueueData row) =>
      switch (row.kind) {
        'task_update' => strings.text('syncQueueKindTask'),
        'finance_transaction' => strings.text('syncQueueKindFinance'),
        'fixed_asset_issue' => strings.text('syncQueueKindAsset'),
        'farm_note' => strings.text('syncQueueKindNote'),
        _ => strings.text('syncQueueKindLivestock'),
      };

  String _fieldTitle(RanchStrings strings, OfflineFieldQueueData row) {
    try {
      final payload =
          (jsonDecode(row.payloadJson) as Map?)?.cast<String, dynamic>() ??
          const <String, dynamic>{};
      if (row.kind == 'finance_transaction') {
        final dir = payload['direction'] == 'IN'
            ? strings.text('financeIncome')
            : strings.text('financeExpense');
        final amt = (payload['amount'] as num?)?.toDouble();
        return amt != null ? '$dir · \$${amt.toStringAsFixed(2)}' : dir;
      }
      if (row.kind == 'task_update') {
        final st = payload['status'] as String? ?? 'IN_PROGRESS';
        return '${strings.text('taskStatus_$st')} · ${_shortRecordRef(row.targetId)}';
      }
      if (row.kind == 'fixed_asset_issue') {
        final notes = (payload['notes'] as String? ?? '').trim();
        return notes.isNotEmpty ? notes : _shortRecordRef(row.targetId);
      }
      if (row.kind == 'farm_note') {
        final title = (payload['title'] as String? ?? '').trim();
        return title.isNotEmpty ? title : _shortRecordRef(row.mutationId);
      }
      if (payload['operation'] == 'inventory_apply') {
        return '${strings.text('inventoryApply')} · ${payload['quantity_used'] ?? ''}';
      }
      final eventType = payload['event_type'] as String?;
      if (eventType != null && eventType.isNotEmpty) {
        return '${strings.text('movement_$eventType')} · ${_shortRecordRef(row.targetId)}';
      }
    } on Object {
      // 回退到短编号展示。
    }
    return _shortRecordRef(row.targetId);
  }

  String? _fieldSubtitle(RanchStrings strings, OfflineFieldQueueData row) {
    if (row.attempts > 0) {
      return '${_shortRecordRef(row.clientUuid)} · #${row.attempts}';
    }
    return _shortRecordRef(row.clientUuid);
  }

  String? _fieldErrorReason(RanchStrings strings, OfflineFieldQueueData row) {
    final code = row.errorCode ?? '';
    if (code.isEmpty) return null;
    if (code == 'INSUFFICIENT_STOCK') {
      return strings.text('inventoryInsufficientStock');
    }
    if (_isPermanentConflictCode(code)) {
      return strings.text('syncQueueReason409');
    }
    if (_isNetworkErrorCode(code)) {
      return strings.text('syncQueueReasonNetwork');
    }
    return _friendlyCloudError(strings, code);
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(ranchDatabaseProvider);
    final strings = RanchStrings.of(context);
    final authorized = ref.watch(ranchCloudAuthorizedProvider);
    ref.watch(ranchAuthSessionProvider);
    ref.watch(ranchMembershipsProvider);
    ref.watch(ranchCloudPausedRanchesProvider);
    final canWrite =
        authorized &&
        !ref.watch(ranchCloudPausedRanchesProvider).contains(scope) &&
        ref
            .watch(ranchMembershipsProvider)
            .any((m) => m.id == scope.ranchId && m.role.canImport);

    return StreamBuilder(
      stream: _watchQueueTables(db),
      builder: (context, snapshot) => FutureBuilder<_DriftQueueSnapshot>(
        future: _readQueueSnapshot(db, scope),
        builder: (context, tasks) {
          final data = tasks.data;
          if (data == null) {
            return const Padding(
              padding: EdgeInsets.symmetric(vertical: MoxtonSpacing.regular),
              child: Center(child: CircularProgressIndicator()),
            );
          }
          final hasUnresolved = data.unresolvedCount > 0;
          final stepItems = hasUnresolved
              ? _buildStepItems(context, strings, data)
              : const <MoxtonSyncStepItem>[];
          final canRetryAny =
              (data.hasRetryableCloud && _cloudWriteAllowed) ||
              data.hasRetryableField;

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (hasUnresolved)
                MoxtonSyncStepList(
                  items: stepItems,
                  progressTitle: strings.text('syncQueueTitle'),
                  progressSubtitle: data.pendingPhotoUploads > 0
                      ? strings.text('cloudPhotosPending', {
                          'count': data.pendingPhotoUploads,
                        })
                      : (widget.compact
                            ? null
                            : strings.text('cloudQueueProtectionHint')),
                  onRetryAll: canRetryAny ? () => _retryAll() : null,
                  retryAllLabel: strings.text('cloudRetry'),
                  retryBusy: _retrying,
                ),
              if (data.pendingPhotos.isNotEmpty) ...[
                const SizedBox(height: MoxtonSpacing.tight),
                Align(
                  alignment: AlignmentDirectional.centerStart,
                  child: MoxtonStatusBadge(
                    label: strings.text('cloudPhotosPendingBadge'),
                    color: MoxtonColors.warning,
                  ),
                ),
              ],
              if (!hasUnresolved)
                Padding(
                  padding: EdgeInsets.only(
                    top: widget.compact
                        ? MoxtonSpacing.tight
                        : MoxtonSpacing.section,
                  ),
                  child: RanchEmptyState(
                    title: strings.text('cloudQueueEmpty'),
                    icon: Icons.cloud_done_outlined,
                  ),
                ),
              if (!authorized ||
                  (!canWrite &&
                      data.unresolvedCloud.isNotEmpty &&
                      !data.unresolvedCloud.any(
                        (task) => _permissionError(task.errorCode),
                      ))) ...[
                const SizedBox(height: MoxtonSpacing.section),
                MoxtonInlineAlert(
                  type: MoxtonAlertType.warning,
                  message: strings.text(
                    authorized ? 'permissionDenied' : 'cloudTaskPermissionHint',
                  ),
                  description: strings.text('cloudTaskHelp'),
                ),
                if (!authorized && widget.onRequestAccess != null) ...[
                  const SizedBox(height: MoxtonSpacing.tight),
                  MoxtonButton(
                    variant: MoxtonButtonVariant.secondary,
                    label: strings.text('reauthenticate'),
                    onPressed: widget.onRequestAccess,
                  ),
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}

class _ConflictEvidenceTile extends ConsumerWidget {
  const _ConflictEvidenceTile({required this.scope, required this.recordId});

  final RanchScope scope;
  final String recordId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = RanchStrings.of(context);
    return FutureBuilder(
      future: ref
          .read(ranchDatabaseProvider)
          .readCloudCache(scope, 'conflict:$recordId'),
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
                const JsonEncoder.withIndent('  ').convert(evidence.data),
              ),
            ),
            const SizedBox(height: MoxtonSpacing.tight),
            Text(strings.text('conflictKeepBoth')),
          ],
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

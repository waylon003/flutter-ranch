import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'field_mutation_sync.dart';
import 'identity_feedback.dart';
import 'ranch_database_provider.dart';
import 'zone_repository.dart';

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
        db.ackQueue,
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

/// 首页顶栏按需展示同步状态的轻量快照。
class RanchSyncAttentionSummary {
  const RanchSyncAttentionSummary({
    required this.unresolvedCount,
    required this.failedCount,
  });

  final int unresolvedCount;
  final int failedCount;

  bool get hasAttention => unresolvedCount > 0 || failedCount > 0;
}

/// 监听离线同步队列（云端测毛、原图与现场离线变更），供首页顶栏按需浮现同步入口。
final ranchSyncAttentionProvider = StreamProvider.autoDispose
    .family<RanchSyncAttentionSummary, RanchScope>((ref, scope) {
      final db = ref.watch(ranchDatabaseProvider);
      return _watchQueueTables(db).asyncMap((_) async {
        final snapshot = await _readQueueSnapshot(db, scope);
        return RanchSyncAttentionSummary(
          unresolvedCount: snapshot.unresolvedCount,
          failedCount: snapshot.failedCount,
        );
      });
    });

/// 轻量全局离线同步队列胶囊：
/// - 在线且无待同步/失败项时自动隐藏；
/// - 离线模式（即使 0 待同步）或存在待同步/受阻项时在全局左下角浮现，点击展开步进明细抽屉。
class RanchSyncQueuePill extends ConsumerWidget {
  const RanchSyncQueuePill({
    required this.scope,
    this.padding = const EdgeInsets.fromLTRB(
      MoxtonSpacing.page,
      MoxtonSpacing.iconGap,
      MoxtonSpacing.page,
      MoxtonSpacing.iconGap,
    ),
    this.alignment = Alignment.center,
    this.onRequestAccess,
    super.key,
  });

  final RanchScope scope;
  final EdgeInsetsGeometry padding;
  final AlignmentGeometry alignment;
  final VoidCallback? onRequestAccess;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(ranchDatabaseProvider);
    final strings = RanchStrings.of(context);
    final isOffline = ref.watch(ranchInternetProvider).valueOrNull == false;
    final failedAckCount =
        ref
            .watch(ranchLocalSummaryProvider(scope))
            .valueOrNull
            ?.failedAckCount ??
        0;
    return StreamBuilder(
      stream: _watchQueueTables(db),
      builder: (context, _) => FutureBuilder<_DriftQueueSnapshot>(
        future: _readQueueSnapshot(db, scope),
        builder: (context, snap) {
          final data = snap.data;
          final unresolvedCount = data?.unresolvedCount ?? 0;
          final failedCount = (data?.failedCount ?? 0) + failedAckCount;
          final hasQueueWork = unresolvedCount > 0 || failedCount > 0;
          if (!isOffline && !hasQueueWork) {
            return const SizedBox.shrink();
          }
          final label = failedCount > 0
              ? strings.text('syncQueuePillAttention', {'failed': failedCount})
              : isOffline && unresolvedCount > 0
              ? strings.text('syncQueuePillOfflinePending', {
                  'pending': unresolvedCount,
                })
              : unresolvedCount > 0
              ? strings.text('syncQueuePillPending', {
                  'pending': unresolvedCount,
                })
              : strings.text('syncQueuePillOffline');
          final showProgress =
              hasQueueWork && data != null && data.totalCount > 0;
          return Padding(
            padding: padding,
            child: Align(
              alignment: alignment,
              widthFactor: 1,
              heightFactor: 1,
              child: MoxtonSyncQueuePill(
                key: const ValueKey('global-sync-queue-pill'),
                label: label,
                offline: isOffline,
                doneCount: showProgress ? data.doneCount : 0,
                totalCount: showProgress ? data.totalCount : 0,
                failedCount: failedCount,
                photoPendingCount: data?.pendingPhotoUploads ?? 0,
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

/// 展示一个牧场的离线同步队列、现场离线变更、原图备份与设备确认状态。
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
      appBar: AppBar(title: Text(strings.text('syncQueueTitle'))),
      body: ListView(
        padding: MoxtonSpacing.pageInsets(context),
        children: [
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

class _SyncQueueOverviewCard extends StatelessWidget {
  const _SyncQueueOverviewCard({
    required this.pendingCount,
    required this.failedCount,
    required this.photoPendingCount,
    required this.pendingAckCount,
    required this.failedAckCount,
  });

  final int pendingCount;
  final int failedCount;
  final int photoPendingCount;
  final int pendingAckCount;
  final int failedAckCount;

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    final text = Theme.of(context).textTheme;
    final blockedTotal = failedCount + failedAckCount;
    final ackTotal = pendingAckCount + failedAckCount;

    final IconData statusIcon;
    final Color statusColor;
    final String headline;
    final String subtitle;
    if (blockedTotal > 0) {
      statusIcon = Icons.sync_problem_rounded;
      statusColor = MoxtonColors.error;
      headline = strings.text('syncQueuePillAttention', {
        'failed': blockedTotal,
      });
      subtitle = strings.text('cloudQueueProtectionHint');
    } else if (pendingCount > 0) {
      statusIcon = Icons.cloud_upload_outlined;
      statusColor = MoxtonColors.accentBright;
      headline = strings.text('syncQueuePillPending', {
        'pending': pendingCount,
      });
      subtitle = strings.text('cloudQueueProtectionHint');
    } else {
      statusIcon = Icons.cloud_done_outlined;
      statusColor = MoxtonColors.success;
      headline = strings.text('syncQueuePillSynced');
      subtitle = strings.text('cloudQueueEmpty');
    }

    return MoxtonCard(
      key: const ValueKey('sync-queue-overview-card'),
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: MoxtonSpacing.cardPadding,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: statusColor.withValues(alpha: 0.36),
                    ),
                  ),
                  child: Icon(
                    statusIcon,
                    size: MoxtonIconSize.regular,
                    color: statusColor,
                  ),
                ),
                const SizedBox(width: MoxtonSpacing.tight),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        headline,
                        style: text.titleMedium?.copyWith(
                          color: MoxtonColors.textPrimary,
                        ),
                      ),
                      const SizedBox(height: MoxtonSpacing.inline),
                      Text(
                        subtitle,
                        style: text.bodySmall?.copyWith(
                          color: MoxtonColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const Divider(),
          _metricRow(
            context,
            label: strings.text('syncQueueMetricPending'),
            value: pendingCount,
            valueColor: pendingCount > 0 ? MoxtonColors.accentBright : null,
          ),
          const Divider(
            indent: MoxtonSpacing.card,
            endIndent: MoxtonSpacing.card,
          ),
          _metricRow(
            context,
            label: strings.text('syncQueueMetricBlocked'),
            value: blockedTotal,
            valueColor: blockedTotal > 0 ? MoxtonColors.error : null,
          ),
          const Divider(
            indent: MoxtonSpacing.card,
            endIndent: MoxtonSpacing.card,
          ),
          _metricRow(
            context,
            label: strings.text('syncQueueMetricPhotos'),
            value: photoPendingCount,
            valueColor: photoPendingCount > 0 ? MoxtonColors.warning : null,
          ),
          if (ackTotal > 0) ...[
            const Divider(
              indent: MoxtonSpacing.card,
              endIndent: MoxtonSpacing.card,
            ),
            _metricRow(
              context,
              label: strings.text('profileSyncDeviceConfirm'),
              subtitle: pendingAckCount > 0
                  ? strings.text('syncQueueDeviceAckHint', {
                      'count': pendingAckCount,
                    })
                  : null,
              value: ackTotal,
              valueColor: failedAckCount > 0
                  ? MoxtonColors.error
                  : MoxtonColors.accentBright,
            ),
          ],
        ],
      ),
    );
  }

  Widget _metricRow(
    BuildContext context, {
    required String label,
    required int value,
    String? subtitle,
    Color? valueColor,
  }) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: MoxtonSpacing.card,
      vertical: MoxtonSpacing.tight,
    ),
    child: Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: MoxtonColors.textSecondary,
                ),
              ),
              if (subtitle != null && subtitle.isNotEmpty) ...[
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: MoxtonColors.textMuted,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: MoxtonSpacing.tight),
        Text(
          '$value',
          style: MoxtonType.count.copyWith(
            fontSize: 16,
            color:
                valueColor ??
                (value == 0
                    ? MoxtonColors.textMuted
                    : MoxtonColors.textPrimary),
          ),
        ),
      ],
    ),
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
        'map_pin' => strings.text('mapPins'),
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
      if (row.kind == 'map_pin') {
        return payload['name'] as String? ?? strings.text('pinResolve');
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

  List<({String title, String category})> _recentSyncedItems(
    RanchStrings strings,
    _DriftQueueSnapshot data,
  ) {
    final items = <({String title, String category})>[
      for (final row in data.fieldMutations.reversed)
        if (row.status == 'synced')
          (
            title: _fieldTitle(strings, row),
            category: _fieldCategoryLabel(strings, row),
          ),
      for (final task in data.cloudTasks.reversed)
        if (task.status == 'synced')
          (
            title: _shortRecordRef(task.recordId),
            category: strings.text('syncQueueKindWool'),
          ),
    ];
    return items.take(8).toList(growable: false);
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(ranchDatabaseProvider);
    final strings = RanchStrings.of(context);
    final authorized = ref.watch(ranchCloudAuthorizedProvider);
    final localSummary = ref
        .watch(ranchLocalSummaryProvider(scope))
        .valueOrNull;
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
              child: Center(child: MoxtonSpinner()),
            );
          }
          final hasUnresolved = data.unresolvedCount > 0;
          final stepItems = hasUnresolved
              ? _buildStepItems(context, strings, data)
              : const <MoxtonSyncStepItem>[];
          final canRetryAny =
              (data.hasRetryableCloud && _cloudWriteAllowed) ||
              data.hasRetryableField;
          final recentSynced = !widget.compact && !hasUnresolved
              ? _recentSyncedItems(strings, data)
              : const <({String title, String category})>[];

          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (!widget.compact) ...[
                _SyncQueueOverviewCard(
                  pendingCount: data.unresolvedCount,
                  failedCount: data.failedCount,
                  photoPendingCount: data.pendingPhotoUploads,
                  pendingAckCount: localSummary?.pendingAckCount ?? 0,
                  failedAckCount: localSummary?.failedAckCount ?? 0,
                ),
                if (hasUnresolved)
                  const SizedBox(height: MoxtonSpacing.regular),
              ],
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
              if (!hasUnresolved && widget.compact)
                const Padding(
                  padding: EdgeInsets.only(top: MoxtonSpacing.tight),
                  child: _CompactQueueEmptyState(),
                ),
              if (recentSynced.isNotEmpty) ...[
                const SizedBox(height: MoxtonSpacing.section),
                MoxtonFlatSection(
                  key: const ValueKey('sync-queue-recent-synced'),
                  title: strings.text('syncQueueRecentSynced'),
                  children: [
                    for (final entry in recentSynced)
                      MoxtonFlatListRow(
                        leading: const Icon(
                          Icons.check_circle_outline_rounded,
                          size: MoxtonIconSize.regular,
                          color: MoxtonColors.success,
                        ),
                        title: entry.title,
                        subtitle: entry.category,
                        trailing: Text(
                          strings.text('syncQueueStatusSynced'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: MoxtonColors.textMuted),
                        ),
                      ),
                  ],
                ),
              ],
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

class _CompactQueueEmptyState extends StatelessWidget {
  const _CompactQueueEmptyState();

  @override
  Widget build(BuildContext context) => RanchEmptyState(
    title: RanchStrings.of(context).text('cloudQueueEmpty'),
    icon: Icons.cloud_done_outlined,
  );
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
              child: MoxtonSpinner(size: 16),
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

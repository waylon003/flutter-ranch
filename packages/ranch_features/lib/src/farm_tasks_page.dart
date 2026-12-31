import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'field_mutation_sync.dart';
import 'field_photo.dart';
import 'ranch_database_provider.dart';
import 'ranch_day.dart';
import 'ranch_maps.dart';
import 'task_targets.dart';
import 'zone_repository.dart';
import 'task_templates.dart';

part 'transfer_completion.dart';

final _changesProvider = StreamProvider.autoDispose
    .family<List<OfflineFieldQueueData>, RanchScope>(
      (ref, scope) => ref.watch(ranchDatabaseProvider).watchTaskChanges(scope),
    );

DateTime? _historyDate(Map<String, dynamic> task) =>
    DateTime.tryParse(task['completed_at'] as String? ?? '') ??
    DateTime.tryParse(task['planned_date'] as String? ?? '');

typedef _TaskZone = ({String id, String name, Color color});
typedef _TaskLocation = ({String? target, _TaskZone? zone});

class FarmTasksPage extends ConsumerStatefulWidget {
  const FarmTasksPage({
    required this.scope,
    this.embedded = false,
    this.refreshToken = 0,
    this.addToken = 0,
    super.key,
  });
  final RanchScope scope;
  final bool embedded;
  final int refreshToken;
  final int addToken;
  @override
  ConsumerState<FarmTasksPage> createState() => _FarmTasksPageState();
}

class _FarmTasksPageState extends ConsumerState<FarmTasksPage> {
  RanchScope get scope => widget.scope;
  bool _loading = false;
  bool _closed = false;
  String? _notice;
  final _starting = <String>{};
  final _topToast = MoxtonTopToastController();

  @override
  void initState() {
    super.initState();
    Future.microtask(_refresh);
  }

  @override
  void didUpdateWidget(covariant FarmTasksPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope) _closed = false;
    if (oldWidget.scope != widget.scope ||
        oldWidget.refreshToken != widget.refreshToken) {
      Future.microtask(_refresh);
    }
    if (oldWidget.addToken != widget.addToken) {
      Future.microtask(_openTaskForm);
    }
  }

  Future<void> _openTaskForm([Map<String, dynamic>? existingTask]) async {
    if (!mounted || ref.read(activeRanchScopeProvider) != scope) return;
    final member = ref.read(activeRanchMembershipProvider);
    if (!canCreateFarmTask(member)) return;
    final saved = await showFarmTaskFormSheet(
      context,
      scope: scope,
      existingTask: existingTask,
    );
    if (saved == null ||
        !mounted ||
        ref.read(activeRanchScopeProvider) != scope) {
      return;
    }
    _topToast.show(
      RanchStrings.of(
        context,
      ).text(existingTask == null ? 'taskCreated' : 'taskUpdated'),
      type: MoxtonToastType.success,
    );
    unawaited(_refresh());
  }

  @override
  void dispose() {
    _topToast.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    if (!mounted || ref.read(activeRanchScopeProvider) != scope) {
      return;
    }
    final member = ref.read(activeRanchMembershipProvider);
    if (member == null || !member.canReadTasks) return;
    final sync = ref.read(ranchFieldMutationSyncProvider);
    // 列表刷新可以合并，但新打卡或完工仍须通知在途同步。
    final refreshList = !_loading;
    final current = scope;
    if (refreshList) setState(() => _loading = true);
    String? notice;
    try {
      await sync.syncTasks(current, member);
      if (refreshList) await sync.refreshTasks(current, member);
    } on RanchFailure catch (e) {
      notice =
          const {FailureKind.forbidden, FailureKind.notFound}.contains(e.kind)
          ? 'permissionDenied'
          : 'taskOffline';
    } on Object {
      notice = 'taskOffline';
    } finally {
      if (mounted && refreshList) {
        setState(() {
          _loading = false;
          _notice = notice;
        });
      }
    }
  }

  Future<void> _quickSwipeCommit(Map<String, dynamic> task, bool start) async {
    if (!start) return;
    final id = task['id'] as String;
    final member = ref.read(activeRanchMembershipProvider);
    if (member == null ||
        !member.canOperateTasks ||
        !member.canSeeTask(scope, task) ||
        ref.read(activeRanchScopeProvider) != scope) {
      return;
    }
    if (!_starting.add(id)) return;
    setState(() {});
    try {
      await ref
          .read(ranchDatabaseProvider)
          .queueTaskChange(
            scope,
            taskId: id,
            clientUuid: newFieldUuid(),
            status: 'IN_PROGRESS',
          );
      if (mounted) {
        final tr = RanchStrings.of(context).text;
        _topToast.show(tr('taskSwipedStarted'), type: MoxtonToastType.info);
      }
    } on Object {
      if (mounted) {
        _topToast.show(
          RanchStrings.of(context).text('failureGeneric'),
          type: MoxtonToastType.error,
        );
      }
      return;
    } finally {
      if (mounted) setState(() => _starting.remove(id));
    }
    if (mounted) unawaited(_refresh());
  }

  Future<void> _advance(Map<String, dynamic> task, bool start) async {
    if (start) return _quickSwipeCommit(task, true);
    final member = ref.read(activeRanchMembershipProvider);
    if (member == null ||
        !member.canOperateTasks ||
        !member.canSeeTask(scope, task) ||
        ref.read(activeRanchScopeProvider) != scope) {
      return;
    }
    final transfer = _isTransfer(task);
    final saved = await showMoxtonSheet<bool>(
      context,
      (_) => transfer
          ? _TransferCompletion(scope: scope, task: task)
          : _TaskCompletion(scope: scope, task: task),
      title: RanchStrings.of(
        context,
      ).text(transfer ? 'transferFinish' : 'taskFinish'),
    );
    if (saved != true) return;
    if (mounted) {
      _topToast.show(
        RanchStrings.of(context).text('taskSwipedCompleted'),
        type: MoxtonToastType.success,
      );
    }
    if (mounted) unawaited(_refresh());
  }

  @override
  Widget build(BuildContext context) {
    final member = ref.watch(activeRanchMembershipProvider);
    final tr = RanchStrings.of(context).text;
    if (ref.watch(activeRanchScopeProvider) != scope ||
        member == null ||
        !member.canReadTasks) {
      final denied = Center(child: Text(tr('permissionDenied')));
      return widget.embedded ? denied : Scaffold(body: denied);
    }
    ref.watch(ranchTemplateCacheProvider(scope));
    final tasks = ref.watch(farmTasksProvider(scope));
    final mutations = ref.watch(_changesProvider(scope));
    final changes = <String, OfflineFieldQueueData>{};
    for (final row in mutations.valueOrNull ?? <OfflineFieldQueueData>[]) {
      if (!changes.containsKey(row.targetId) ||
          jsonDecode(row.payloadJson)['status'] == 'DONE') {
        changes[row.targetId] = row;
      }
    }
    final allowed = (tasks.valueOrNull ?? [])
        .where((t) => member.canSeeTask(scope, t))
        .toList();
    final visible = allowed.where((task) {
      // 未同步完工和冲突留在待处理，直到收到服务端回执。
      if (changes.containsKey(task['id'])) return !_closed;
      return _closed
          ? const {'DONE', 'CANCELLED'}.contains(task['status'])
          : const {'TODO', 'IN_PROGRESS'}.contains(task['status']);
    }).toList();
    if (_closed) {
      visible.sort((a, b) {
        final left = _historyDate(a), right = _historyDate(b);
        if (left == null) return right == null ? 0 : 1;
        return right == null ? -1 : right.compareTo(left);
      });
    }
    final hidden = _closed
        ? 0
        : changes.keys.toSet().difference({
            for (final t in allowed) t['id'] as String,
          }).length;
    final targets = ref.watch(taskTargetsProvider(scope));
    final zones = {
      for (final z
          in ref.watch(ranchCachedZonesProvider(scope)).valueOrNull ??
              const <LocalZone>[])
        z.zoneId: z.name,
    };
    final today = ranchDay(
      DateTime.now(),
      member.ranch['time_zone'] as String?,
    );
    _TaskLocation location(Map<String, dynamic> task) {
      final target = targets[task['id']];
      final name = target?.name?.trim();
      final zoneId = target?.zoneId;
      final zone = zones[zoneId];
      return (
        target: name != null && name.isNotEmpty && name != task['target_id']
            ? name
            : task['target_type'] == 'FIXED_ASSET'
            ? tr('taskFixedAsset')
            : null,
        zone: zoneId == null || zone == null || zone.isEmpty || zone == zoneId
            ? null
            : (
                id: zoneId,
                name: zone,
                color: MoxtonColors.zoneColor(zoneId, zones.keys),
              ),
      );
    }

    final bottomInset = math.max(
      96.0,
      MediaQuery.paddingOf(context).bottom + 84.0,
    );
    final listPadding = EdgeInsets.fromLTRB(
      MoxtonSpacing.page,
      MoxtonSpacing.tight,
      MoxtonSpacing.page,
      bottomInset,
    );
    final list = tasks.hasError || mutations.hasError
        ? RanchStateView(
            state: RanchViewState.error,
            title: tr('failureGeneric'),
            actionLabel: tr('retry'),
            onAction: _refresh,
          )
        : _notice == 'permissionDenied'
        ? RanchStateView(
            state: RanchViewState.error,
            title: tr('permissionDenied'),
            actionLabel: tr('retry'),
            onAction: _refresh,
          )
        : (!tasks.hasValue || !mutations.hasValue)
        ? Padding(
            padding: listPadding,
            child: const MoxtonSkeletonList(count: 3),
          )
        : RefreshIndicator(
            onRefresh: _refresh,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: listPadding,
              children: [
                if (!canCreateFarmTask(member)) RanchTemplateList(scope: scope),
                if (_notice != null && visible.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
                    child: Text(
                      tr(_notice!),
                      style: const TextStyle(color: MoxtonColors.offline),
                    ),
                  ),
                if (hidden > 0)
                  Padding(
                    padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
                    child: MoxtonInlineAlert(
                      type: MoxtonAlertType.warning,
                      message: tr('taskBlocked', {'count': hidden}),
                    ),
                  ),
                if (visible.isEmpty && !_loading && hidden == 0)
                  Padding(
                    padding: const EdgeInsets.only(top: MoxtonSpacing.section),
                    child: RanchEmptyState(
                      icon: _closed
                          ? Icons.task_alt_outlined
                          : Icons.assignment_outlined,
                      title: tr(
                        _notice != null && allowed.isEmpty
                            ? 'taskNoCache'
                            : _closed
                            ? 'taskClosedEmpty'
                            : 'taskEmpty',
                      ),
                    ),
                  )
                else if (_closed)
                  MoxtonFlatSection(
                    children: [
                      for (final task in visible)
                        _closedRow(task, location(task)),
                    ],
                  )
                else
                  for (final task in visible)
                    Padding(
                      padding: const EdgeInsets.only(
                        bottom: MoxtonSpacing.tight,
                      ),
                      child: _card(
                        task,
                        changes[task['id']],
                        !_closed && member.canOperateTasks,
                        location(task),
                        today,
                      ),
                    ),
              ],
            ),
          );
    final content = Column(
      children: [
        if (!tasks.hasError &&
            !mutations.hasError &&
            _notice != 'permissionDenied')
          Padding(
            padding: const EdgeInsets.fromLTRB(
              MoxtonSpacing.page,
              0,
              MoxtonSpacing.page,
              MoxtonSpacing.inline,
            ),
            child: DecoratedBox(
              key: const ValueKey('task-status-segment'),
              decoration: const BoxDecoration(
                border: Border(bottom: BorderSide(color: MoxtonColors.border)),
              ),
              child: Row(
                children: [
                  _TaskSubTab(
                    label: tr('taskOpenTab'),
                    selected: !_closed,
                    onTap: () {
                      if (_closed) setState(() => _closed = false);
                    },
                  ),
                  const SizedBox(width: MoxtonSpacing.regular),
                  _TaskSubTab(
                    label: tr('taskClosedTab'),
                    selected: _closed,
                    onTap: () {
                      if (!_closed) setState(() => _closed = true);
                    },
                  ),
                ],
              ),
            ),
          ),
        Expanded(
          child: MoxtonTopToastHost(controller: _topToast, child: list),
        ),
      ],
    );
    if (widget.embedded) return content;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('farmTasks')),
        actions: [
          if (canCreateFarmTask(member))
            IconButton(
              key: const ValueKey('task-create-btn'),
              tooltip: tr('taskCreate'),
              onPressed: _openTaskForm,
              icon: const Icon(Icons.add),
            ),
          IconButton(
            tooltip: tr('refresh'),
            onPressed: _loading ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: content,
    );
  }

  Widget _zoneBadge(
    Map<String, dynamic> task,
    _TaskZone zone, {
    bool detail = false,
  }) {
    final current = scope;
    return Tooltip(
      message: RanchStrings.of(
        context,
      ).text('taskShowZone', {'zone': zone.name}),
      child: MoxtonZoneBadge(
        key: ValueKey('task-${detail ? "detail-" : ""}zone-${task['id']}'),
        label: zone.name,
        color: zone.color,
        onTap: () {
          if (ref.read(activeRanchScopeProvider) != current ||
              ref
                      .read(activeRanchMembershipProvider)
                      ?.canSeeTask(current, task) !=
                  true) {
            return;
          }
          Navigator.of(context, rootNavigator: true).push<String>(
            MaterialPageRoute<String>(
              builder: (_) => RanchMapWorkspacePage(
                scope: current,
                selectedZoneId: zone.id,
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _showDetails(
    Map<String, dynamic> task,
    _TaskLocation location,
    String plan,
    Widget status,
  ) async {
    final notes = (task['notes'] as String? ?? '').trim();
    final tr = RanchStrings.of(context).text;
    final canEdit =
        canCreateFarmTask(ref.read(activeRanchMembershipProvider)) &&
        const {'TODO', 'IN_PROGRESS'}.contains(task['status']);
    final editRequested = await showMoxtonSheet<bool>(
      context,
      (_) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            task['title'] as String,
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: MoxtonSpacing.iconGap),
          status,
          if (_isTransfer(task))
            _TransferRoute(scope: scope, task: task)
          else if (location.target case final name?)
            Text(name),
          if (!_isTransfer(task) && location.zone != null)
            _zoneBadge(task, location.zone!, detail: true),
          if (plan.isNotEmpty) Text(plan),
          if (task['weather_sensitive'] == true)
            Text(tr('taskWeatherSensitive')),
          if (notes.isNotEmpty) ...[
            const SizedBox(height: MoxtonSpacing.iconGap),
            Text(notes),
          ],
        ],
      ),
      title: tr('taskDetail'),
      footer: canEdit
          ? (sheet) => OutlinedButton.icon(
              key: const ValueKey('task-edit-btn'),
              onPressed: () => Navigator.of(sheet).pop(true),
              icon: const Icon(Icons.edit_outlined),
              label: Text(tr('taskEdit')),
            )
          : null,
    );
    if (editRequested == true && mounted) {
      await _openTaskForm(task);
    }
  }

  Widget _closedRow(Map<String, dynamic> task, _TaskLocation location) {
    final tr = RanchStrings.of(context).text;
    final status = task['status'] as String? ?? 'DONE';
    final isCancelled = status == 'CANCELLED';
    final costItems = task['cost_items'] as List?;
    final result = [
      if (task['actual_qty'] != null)
        tr('taskActualSummary', {
          'qty': task['actual_qty'],
          'unit': task['qty_unit'] ?? '',
        }).trim(),
      if (costItems != null && costItems.isNotEmpty)
        tr('taskCostCount', {'count': costItems.length}),
    ].join(' · ');
    final plan = [
      if (task['planned_date'] != null) task['planned_date'],
      ?location.target,
      if (result.isNotEmpty) result,
    ].join(' · ');
    final notes = (task['notes'] as String? ?? '').trim();
    return MoxtonFlatListRow(
      onTap: () => _showDetails(
        task,
        (target: null, zone: location.zone),
        plan,
        Text(tr('taskStatus_$status')),
      ),
      meta: location.zone == null ? null : _zoneBadge(task, location.zone!),
      title: task['title'] as String,
      subtitle: [
        if (plan.isNotEmpty) plan,
        if (notes.isNotEmpty) notes,
      ].join(' · '),
      trailing: isCancelled
          ? MoxtonStatusBadge(
              label: tr('taskStatus_CANCELLED'),
              color: MoxtonColors.textMuted,
            )
          : null,
    );
  }

  Widget _card(
    Map<String, dynamic> task,
    OfflineFieldQueueData? row,
    bool operate,
    _TaskLocation location,
    DateTime today,
  ) {
    final target = location.target;
    final tr = RanchStrings.of(context).text;
    final pending = row?.status == 'pending';
    final status = pending
        ? jsonDecode(row!.payloadJson)['status'] as String
        : task['status'] as String;
    final start = status == 'TODO';
    final done = status == 'DONE';
    final failed = row?.status == 'failed';
    final overdueDays = !done && status != 'CANCELLED'
        ? taskOverdueDays(task, today)
        : 0;
    final canAct =
        operate &&
        !failed &&
        const {'TODO', 'IN_PROGRESS'}.contains(status) &&
        !_starting.contains(task['id']);
    final costItems = task['cost_items'] as List?;
    final result = [
      if (task['actual_qty'] != null)
        tr('taskActualSummary', {
          'qty': task['actual_qty'],
          'unit': task['qty_unit'] ?? '',
        }).trim(),
      if (costItems != null && costItems.isNotEmpty)
        tr('taskCostCount', {'count': costItems.length}),
    ].join(' · ');
    final plan = [
      if (task['planned_date'] != null) task['planned_date'],
      if (task['planned_qty'] != null)
        tr('taskPlanned', {
          'qty': task['planned_qty'],
          'unit': task['qty_unit'] ?? '',
        }),
    ].join(' · ');
    final statusWidget = overdueDays > 0
        ? MoxtonStatusBadge(
            label: tr('taskOverdueDays', {'days': overdueDays}),
            color: MoxtonColors.error,
          )
        : status == 'IN_PROGRESS'
        ? Text(
            tr('taskStatus_IN_PROGRESS'),
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: MoxtonColors.info,
              fontWeight: FontWeight.w600,
            ),
          )
        : done
        ? Text(
            tr('taskStatus_DONE'),
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
              color: MoxtonColors.success,
              fontWeight: FontWeight.w600,
            ),
          )
        : Text(
            tr('taskStatus_$status'),
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: MoxtonColors.textMuted),
          );
    return MoxtonSwipeCheckCard(
      key: ValueKey('task-swipe-${task['id']}'),
      enabled: canAct,
      idleLabel: tr(start ? 'taskSwipeToStart' : 'taskSwipeToComplete'),
      releaseLabel: tr(
        start ? 'taskSwipeReleaseStart' : 'taskSwipeReleaseComplete',
      ),
      actionColor: start ? MoxtonColors.info : MoxtonColors.success,
      actionIcon: start ? Icons.play_arrow_rounded : Icons.edit_note_rounded,
      completedVisual: done && !_closed,
      onCommit: () => unawaited(
        start ? _quickSwipeCommit(task, true) : _advance(task, false),
      ),
      child: MoxtonCard(
        onTap: () => _showDetails(task, location, plan, statusWidget),
        borderColor: overdueDays > 0
            ? MoxtonColors.error.withValues(alpha: 0.45)
            : MoxtonColors.border,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MoxtonAdaptiveHeader(
              title: Text(
                task['title'] as String,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  decoration: done && !_closed
                      ? TextDecoration.lineThrough
                      : TextDecoration.none,
                  decorationColor: MoxtonColors.textMuted,
                ),
              ),
              status: statusWidget,
            ),
            if (_isTransfer(task))
              _TransferRoute(scope: scope, task: task)
            else if (location.zone != null ||
                target != null ||
                task['weather_sensitive'] == true) ...[
              const SizedBox(height: MoxtonSpacing.iconGap),
              Wrap(
                spacing: MoxtonSpacing.iconGap,
                runSpacing: MoxtonSpacing.inline,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (location.zone case final zone?) _zoneBadge(task, zone),
                  if (target != null)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          switch (task['target_type']) {
                            'FLOCK' => Icons.pets_outlined,
                            'DEVICE' => Icons.sensors_outlined,
                            _ => Icons.inventory_2_outlined,
                          },
                          color: MoxtonColors.textSecondary,
                          size: MoxtonIconSize.small,
                        ),
                        const SizedBox(width: MoxtonSpacing.iconGap),
                        Flexible(
                          child: Text(
                            target,
                            style: Theme.of(context).textTheme.bodyMedium,
                          ),
                        ),
                      ],
                    ),
                  if (task['weather_sensitive'] == true)
                    MoxtonStatusBadge(
                      label: tr('taskWeatherSensitive'),
                      color: MoxtonColors.warning,
                      icon: Icons.cloud_outlined,
                    ),
                ],
              ),
            ],
            if (plan.isNotEmpty) ...[
              const SizedBox(height: MoxtonSpacing.iconGap),
              Text(
                plan,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: overdueDays > 0
                      ? MoxtonColors.error
                      : MoxtonColors.textSecondary,
                  fontFeatures: MoxtonType.figures,
                ),
              ),
            ],
            if (_closed && result.isNotEmpty) ...[
              const SizedBox(height: MoxtonSpacing.iconGap),
              Text(
                result,
                style: Theme.of(context).textTheme.titleSmall?.copyWith(
                  fontFeatures: MoxtonType.figures,
                ),
              ),
            ],
            if ((task['notes'] as String? ?? '').isNotEmpty) ...[
              const SizedBox(height: MoxtonSpacing.iconGap),
              Text(task['notes'] as String),
            ],
            if (pending || failed) ...[
              const SizedBox(height: MoxtonSpacing.tight),
              Text(
                tr(failed ? 'taskConflict' : 'taskPending'),
                style: TextStyle(
                  color: failed ? MoxtonColors.warning : MoxtonColors.offline,
                ),
              ),
            ],
            if (operate &&
                !failed &&
                const {'TODO', 'IN_PROGRESS'}.contains(status)) ...[
              const SizedBox(height: MoxtonSpacing.tight),
              OutlinedButton(
                style: OutlinedButton.styleFrom(
                  backgroundColor: MoxtonColors.surfaceSelected,
                  foregroundColor: MoxtonColors.accentBright,
                  side: BorderSide(
                    color: MoxtonColors.accent.withValues(alpha: 0.65),
                  ),
                ),
                onPressed: _starting.contains(task['id'])
                    ? null
                    : () => _advance(task, start),
                child: Text(tr(start ? 'taskStart' : 'taskFinish')),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _TaskSubTab extends StatelessWidget {
  const _TaskSubTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: MoxtonSpacing.inline),
          decoration: BoxDecoration(
            border: Border(
              bottom: BorderSide(
                color: selected
                    ? MoxtonColors.accentBright
                    : Colors.transparent,
                width: 2,
              ),
            ),
          ),
          child: Text(
            label,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: selected
                  ? MoxtonColors.accentBright
                  : MoxtonColors.textSecondary,
              fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }
}

class _CostEntryControllers {
  _CostEntryControllers({
    String name = '',
    String quantity = '',
    String unit = '',
    String unitCost = '',
  }) : name = TextEditingController(text: name),
       quantity = TextEditingController(text: quantity),
       unit = TextEditingController(text: unit),
       unitCost = TextEditingController(text: unitCost);

  final TextEditingController name;
  final TextEditingController quantity;
  final TextEditingController unit;
  final TextEditingController unitCost;

  void dispose() {
    name.dispose();
    quantity.dispose();
    unit.dispose();
    unitCost.dispose();
  }
}

class _TaskCompletion extends ConsumerStatefulWidget {
  const _TaskCompletion({required this.scope, required this.task});
  final RanchScope scope;
  final Map<String, dynamic> task;
  @override
  ConsumerState<_TaskCompletion> createState() => _TaskCompletionState();
}

class _TaskCompletionState extends ConsumerState<_TaskCompletion> {
  static const _unitPresets = ['h', 'kg', 'L', 'm', 'pcs', 'head', 'bag', 'km'];
  final _uuid = newFieldUuid();
  final _photos = <String>[];
  final _errorKey = GlobalKey();
  late final TextEditingController _actualController = TextEditingController(
    text: widget.task['actual_qty']?.toString() ?? '',
  );
  late final List<_CostEntryControllers> _costs = [
    for (final item in widget.task['cost_items'] as List? ?? [])
      if (item['synced_tx_id'] == null)
        _CostEntryControllers(
          name: item['item_name']?.toString() ?? '',
          quantity: item['quantity']?.toString() ?? '',
          unit: item['unit']?.toString() ?? '',
          unitCost: item['unit_cost']?.toString() ?? '',
        ),
  ];
  bool _busy = false;
  bool _submitted = false;
  bool _validatedOnce = false;
  String? _error;

  @override
  void dispose() {
    _actualController.dispose();
    for (final item in _costs) {
      item.dispose();
    }
    if (!_submitted) {
      for (final path in _photos) {
        unawaited(_discard(path));
      }
    }
    super.dispose();
  }

  Future<void> _discard(String path) async {
    try {
      await File(path).delete();
    } on FileSystemException {
      return;
    }
  }

  Future<void> _capture() async {
    setState(() => _busy = true);
    try {
      final path = await captureFieldPhoto(widget.scope);
      if (path != null) {
        if (mounted) {
          _photos.add(path);
        } else {
          await _discard(path);
        }
      }
    } on Object {
      _error = 'cameraPermissionHint';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _pickUnit(_CostEntryControllers entry) async {
    final tr = RanchStrings.of(context).text;
    final current = entry.unit.text.trim();
    final chosen = await showMoxtonPickerSheet<String>(
      context,
      title: tr('taskPickUnit'),
      subtitle: tr('taskUnitCustomHint'),
      items: _unitPresets,
      selected: _unitPresets.contains(current) ? current : null,
      label: (unit) => tr('taskUnit_$unit'),
      detail: (unit) => unit,
    );
    if (!mounted || chosen == null) return;
    setState(() {
      entry.unit.value = TextEditingValue(
        text: chosen,
        selection: TextSelection.collapsed(offset: chosen.length),
      );
    });
  }

  bool get _actualInvalid {
    final raw = _actualController.text.trim();
    return raw.isNotEmpty && !RegExp(r'^\d{1,10}(\.\d{1,2})?$').hasMatch(raw);
  }

  void _scrollErrorIntoView() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _errorKey.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.2,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    });
  }

  Future<void> _save() async {
    final scope = widget.scope;
    final member = ref.read(activeRanchMembershipProvider);
    if (member == null ||
        !member.canOperateTasks ||
        !member.canSeeTask(scope, widget.task) ||
        ref.read(activeRanchScopeProvider) != scope) {
      return;
    }
    final actual = _actualController.text.trim();
    final costs = _costs.map(_cost).toList();
    if (_actualInvalid || costs.contains(null)) {
      setState(() {
        _validatedOnce = true;
        _error = 'taskInvalid';
      });
      _scrollErrorIntoView();
      return;
    }
    setState(() {
      _busy = true;
      _submitted = true;
      _error = null;
    });
    try {
      await ref
          .read(ranchDatabaseProvider)
          .queueTaskChange(
            scope,
            taskId: widget.task['id'] as String,
            clientUuid: _uuid,
            status: 'DONE',
            actualQty: num.tryParse(actual),
            photoPaths: _photos,
            costItems:
                costs.isEmpty &&
                    (widget.task['cost_items'] as List? ?? []).isEmpty
                ? null
                : costs.cast<Map<String, dynamic>>(),
          );
      if (mounted) Navigator.pop(context, true);
    } on Object {
      if (mounted) {
        setState(() {
          _submitted = false;
          _busy = false;
          _error = 'failureGeneric';
        });
        _scrollErrorIntoView();
      }
    }
  }

  Map<String, dynamic>? _cost(_CostEntryControllers item) {
    final name = item.name.text.trim();
    final qty = item.quantity.text.trim();
    final price = item.unitCost.text.trim();
    final valid = RegExp(r'^\d{1,8}(\.\d{1,4})?$');
    if (name.isEmpty || !valid.hasMatch(qty) || !valid.hasMatch(price)) {
      return null;
    }
    // 两个四位小数相乘后按分取整，避免浮点舍入造成一分钱偏差。
    BigInt scaled(String value) {
      final parts = value.split('.');
      return BigInt.parse(
        parts.first + (parts.length == 2 ? parts.last : '').padRight(4, '0'),
      );
    }

    final cents =
        (scaled(qty) * scaled(price) + BigInt.from(500000)) ~/
        BigInt.from(1000000);
    if (cents >= BigInt.from(100000000000000)) return null;
    return {
      'item_name': name,
      'unit': item.unit.text.trim(),
      'quantity': num.parse(qty),
      'unit_cost': num.parse(price),
      'total_cost': cents.toInt() / 100,
    };
  }

  @override
  Widget build(BuildContext context) {
    final tr = RanchStrings.of(context).text;
    final member = ref.watch(activeRanchMembershipProvider);
    if (ref.watch(activeRanchScopeProvider) != widget.scope ||
        member == null ||
        !member.canOperateTasks ||
        !member.canSeeTask(widget.scope, widget.task)) {
      return Text(tr('permissionDenied'));
    }
    const number = TextInputType.numberWithOptions(decimal: true);
    const gap = SizedBox(height: MoxtonSpacing.tight);
    final validNumber = RegExp(r'^\d{1,8}(\.\d{1,4})?$');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.task['title'] as String),
        if (_error != null) ...[
          gap,
          KeyedSubtree(
            key: _errorKey,
            child: MoxtonInlineAlert(
              type: MoxtonAlertType.error,
              message: tr(_error!),
              onDismiss: () => setState(() => _error = null),
            ),
          ),
        ],
        gap,
        TextFormField(
          controller: _actualController,
          keyboardType: number,
          decoration: InputDecoration(
            labelText: tr('taskActual'),
            suffixText: widget.task['qty_unit'] as String?,
            errorText: _validatedOnce && _actualInvalid
                ? tr('taskInvalid')
                : null,
          ),
          onChanged: (_) {
            if (_error != null || _validatedOnce) setState(() {});
          },
        ),
        for (final item in _costs) ...[
          gap,
          MoxtonCard(
            key: ObjectKey(item),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: item.name,
                  keyboardType: TextInputType.text,
                  maxLength: 100,
                  decoration: InputDecoration(
                    labelText: tr('taskCostName'),
                    counterText: '',
                    errorText: _validatedOnce && item.name.text.trim().isEmpty
                        ? tr('taskInvalid')
                        : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                gap,
                TextFormField(
                  controller: item.quantity,
                  keyboardType: number,
                  decoration: InputDecoration(
                    labelText: tr('taskQuantity'),
                    errorText:
                        _validatedOnce &&
                            !validNumber.hasMatch(item.quantity.text.trim())
                        ? tr('taskInvalid')
                        : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                gap,
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: TextFormField(
                        controller: item.unit,
                        keyboardType: TextInputType.text,
                        maxLength: 16,
                        decoration: InputDecoration(
                          labelText: tr('taskUnit'),
                          counterText: '',
                        ),
                        onChanged: (_) => setState(() {}),
                      ),
                    ),
                    const SizedBox(width: MoxtonSpacing.iconGap),
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: MoxtonColors.surfaceRaised,
                          borderRadius: BorderRadius.circular(
                            MoxtonRadius.control,
                          ),
                          border: Border.all(color: MoxtonColors.border),
                        ),
                        child: IconButton(
                          tooltip: tr('taskPickUnit'),
                          onPressed: _busy ? null : () => _pickUnit(item),
                          icon: const Icon(Icons.unfold_more_rounded),
                        ),
                      ),
                    ),
                  ],
                ),
                gap,
                TextFormField(
                  controller: item.unitCost,
                  keyboardType: number,
                  decoration: InputDecoration(
                    labelText: tr('taskUnitCost'),
                    errorText:
                        _validatedOnce &&
                            !validNumber.hasMatch(item.unitCost.text.trim())
                        ? tr('taskInvalid')
                        : null,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                gap,
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('taskTotal', {
                          'total':
                              _cost(item)?['total_cost']?.toStringAsFixed(2) ??
                              '—',
                        }),
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          fontFeatures: MoxtonType.figures,
                        ),
                      ),
                    ),
                    IconButton(
                      tooltip: tr('delete'),
                      onPressed: _busy
                          ? null
                          : () {
                              setState(() => _costs.remove(item));
                              item.dispose();
                            },
                      icon: const Icon(Icons.remove_circle_outline),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
        gap,
        OutlinedButton.icon(
          onPressed: _busy
              ? null
              : () => setState(() => _costs.add(_CostEntryControllers())),
          icon: const Icon(Icons.add),
          label: Text(tr('taskAddCost')),
        ),
        gap,
        OutlinedButton.icon(
          onPressed: _busy ? null : _capture,
          icon: const Icon(Icons.camera_alt_outlined),
          label: Text(tr('takePhoto')),
        ),
        if (_photos.isNotEmpty) ...[
          gap,
          Text(tr('assetPhotoCount', {'count': _photos.length})),
        ],
        gap,
        FilledButton(
          onPressed: _busy ? null : _save,
          child: Text(tr('taskFinish')),
        ),
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: Text(tr('cancel')),
        ),
      ],
    );
  }
}

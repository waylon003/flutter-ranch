import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'field_mutation_sync.dart';
import 'field_photo.dart';
import 'ranch_database_provider.dart';

final _tasksProvider = StreamProvider.autoDispose
    .family<List<Map<String, dynamic>>, RanchScope>(
      (ref, scope) => ref.watch(ranchDatabaseProvider).watchTasks(scope),
    );
final _changesProvider = StreamProvider.autoDispose
    .family<List<OfflineFieldQueueData>, RanchScope>(
      (ref, scope) => ref.watch(ranchDatabaseProvider).watchTaskChanges(scope),
    );

class FarmTasksPage extends ConsumerStatefulWidget {
  const FarmTasksPage({required this.scope, super.key});
  final RanchScope scope;
  @override
  ConsumerState<FarmTasksPage> createState() => _FarmTasksPageState();
}

class _FarmTasksPageState extends ConsumerState<FarmTasksPage> {
  RanchScope get scope => widget.scope;
  bool _loading = false;
  String? _notice;
  final _starting = <String>{};

  @override
  void initState() {
    super.initState();
    Future.microtask(_refresh);
  }

  Future<void> _refresh() async {
    if (!mounted || _loading || ref.read(activeRanchScopeProvider) != scope) {
      return;
    }
    final member = ref.read(activeRanchMembershipProvider);
    if (member == null || !member.canReadTasks) return;
    final sync = ref.read(ranchFieldMutationSyncProvider);
    setState(() => _loading = true);
    String? notice;
    try {
      await sync.syncTasks(scope, member);
      await sync.refreshTasks(scope, member);
    } on RanchFailure catch (e) {
      notice =
          const {FailureKind.forbidden, FailureKind.notFound}.contains(e.kind)
          ? 'permissionDenied'
          : 'taskOffline';
    } on Object {
      notice = 'taskOffline';
    } finally {
      if (mounted) {
        setState(() {
          _loading = false;
          _notice = notice;
        });
      }
    }
  }

  Future<void> _advance(Map<String, dynamic> task, bool start) async {
    final id = task['id'] as String;
    final member = ref.read(activeRanchMembershipProvider);
    if (member == null ||
        !member.canOperateTasks ||
        !member.canSeeTask(scope, task) ||
        ref.read(activeRanchScopeProvider) != scope) {
      return;
    }
    if (start) {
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
      } on Object {
        if (mounted) {
          showMoxtonToast(
            context,
            RanchStrings.of(context).text('failureGeneric'),
            type: MoxtonToastType.error,
          );
        }
        return;
      } finally {
        if (mounted) setState(() => _starting.remove(id));
      }
    } else {
      final saved = await showMoxtonSheet<bool>(
        context,
        (_) => _TaskCompletion(scope: scope, task: task),
        title: RanchStrings.of(context).text('taskFinish'),
      );
      if (saved != true) return;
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
      return Scaffold(body: Center(child: Text(tr('permissionDenied'))));
    }
    final tasks = ref.watch(_tasksProvider(scope));
    final mutations = ref.watch(_changesProvider(scope));
    final changes = <String, OfflineFieldQueueData>{};
    for (final row in mutations.valueOrNull ?? <OfflineFieldQueueData>[]) {
      if (!changes.containsKey(row.targetId) ||
          jsonDecode(row.payloadJson)['status'] == 'DONE') {
        changes[row.targetId] = row;
      }
    }
    final visible = (tasks.valueOrNull ?? [])
        .where(
          (t) =>
              member.canSeeTask(scope, t) &&
              (const {'TODO', 'IN_PROGRESS'}.contains(t['status']) ||
                  changes.containsKey(t['id'])),
        )
        .toList();
    final hidden = changes.keys
        .where((id) => !visible.any((task) => task['id'] == id))
        .length;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('farmTasks')),
        actions: [
          IconButton(
            tooltip: tr('refresh'),
            onPressed: _loading ? null : _refresh,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _refresh,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: MoxtonSpacing.pageInsets(context),
          children: [
            if (_loading) const LinearProgressIndicator(),
            if (tasks.hasError || mutations.hasError)
              Text(tr('failureGeneric'))
            else if (_notice == 'permissionDenied')
              Text(tr('permissionDenied'))
            else if (tasks.hasValue && mutations.hasValue) ...[
              if (_notice != null && visible.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
                  child: Text(
                    tr(_notice!),
                    style: const TextStyle(color: MoxtonColors.offline),
                  ),
                ),
              if (hidden > 0)
                MoxtonCard(child: Text(tr('taskBlocked', {'count': hidden}))),
              if (visible.isEmpty && !_loading && hidden == 0)
                MoxtonCard(
                  child: Text(
                    tr(_notice == null ? 'taskEmpty' : 'taskNoCache'),
                  ),
                ),
              for (final task in visible)
                Padding(
                  padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
                  child: _card(
                    task,
                    changes[task['id']],
                    member.canOperateTasks,
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _card(
    Map<String, dynamic> task,
    OfflineFieldQueueData? row,
    bool operate,
  ) {
    final tr = RanchStrings.of(context).text;
    final pending = row?.status == 'pending';
    final status = pending
        ? jsonDecode(row!.payloadJson)['status'] as String
        : task['status'] as String;
    final start = status == 'TODO';
    final failed = row?.status == 'failed';
    final plan = [
      if (task['planned_date'] != null) task['planned_date'],
      if (task['planned_qty'] != null)
        tr('taskPlanned', {
          'qty': task['planned_qty'],
          'unit': task['qty_unit'] ?? '',
        }),
    ].join(' · ');
    return MoxtonCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MoxtonAdaptiveHeader(
            title: Text(
              task['title'] as String,
              style: Theme.of(context).textTheme.titleMedium,
            ),
            status: MoxtonStatusBadge(
              label: tr('taskStatus_$status'),
              color: start ? MoxtonColors.textSecondary : MoxtonColors.info,
            ),
          ),
          if (plan.isNotEmpty) ...[
            const SizedBox(height: MoxtonSpacing.iconGap),
            Text(plan),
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
            const SizedBox(height: MoxtonSpacing.regular),
            OutlinedButton(
              onPressed: _starting.contains(task['id'])
                  ? null
                  : () => _advance(task, start),
              child: Text(tr(start ? 'taskStart' : 'taskFinish')),
            ),
          ],
        ],
      ),
    );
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
  final _uuid = newFieldUuid();
  final _photos = <String>[];
  late String _actual = widget.task['actual_qty']?.toString() ?? '';
  late final _costs = [
    for (final item in widget.task['cost_items'] as List? ?? [])
      if (item['synced_tx_id'] == null)
        {
          for (final key in ['item_name', 'quantity', 'unit', 'unit_cost'])
            key: item[key]?.toString() ?? '',
        },
  ];
  bool _busy = false;
  bool _submitted = false;
  String? _error;

  @override
  void dispose() {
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

  Future<void> _save() async {
    final scope = widget.scope;
    final member = ref.read(activeRanchMembershipProvider);
    if (member == null ||
        !member.canOperateTasks ||
        !member.canSeeTask(scope, widget.task) ||
        ref.read(activeRanchScopeProvider) != scope) {
      return;
    }
    final costs = _costs.map(_cost).toList();
    if ((_actual.isNotEmpty &&
            !RegExp(r'^\d{1,10}(\.\d{1,2})?$').hasMatch(_actual)) ||
        costs.contains(null)) {
      setState(() => _error = 'taskInvalid');
      return;
    }
    setState(() {
      _busy = true;
      _submitted = true;
    });
    try {
      await ref
          .read(ranchDatabaseProvider)
          .queueTaskChange(
            scope,
            taskId: widget.task['id'] as String,
            clientUuid: _uuid,
            status: 'DONE',
            actualQty: num.tryParse(_actual),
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
      }
    }
  }

  Map<String, dynamic>? _cost(Map<String, String> item) {
    final name = item['item_name']?.trim() ?? '';
    final qty = item['quantity'] ?? '';
    final price = item['unit_cost'] ?? '';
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
      'unit': item['unit']?.trim() ?? '',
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(widget.task['title'] as String),
        gap,
        TextFormField(
          initialValue: _actual,
          keyboardType: number,
          decoration: InputDecoration(
            labelText: tr('taskActual'),
            suffixText: widget.task['qty_unit'] as String?,
          ),
          onChanged: (v) => _actual = v.trim(),
        ),
        for (final item in _costs) ...[
          gap,
          MoxtonCard(
            key: ObjectKey(item),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final field in const {
                  'item_name': 'taskCostName',
                  'quantity': 'taskQuantity',
                  'unit': 'taskUnit',
                  'unit_cost': 'taskUnitCost',
                }.entries) ...[
                  TextFormField(
                    initialValue: item[field.key],
                    keyboardType:
                        const {'quantity', 'unit_cost'}.contains(field.key)
                        ? number
                        : TextInputType.text,
                    maxLength: switch (field.key) {
                      'unit' => 16,
                      'item_name' => 100,
                      _ => null,
                    },
                    decoration: InputDecoration(
                      labelText: tr(field.value),
                      counterText: '',
                    ),
                    onChanged: (v) =>
                        setState(() => item[field.key] = v.trim()),
                  ),
                  gap,
                ],
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('taskTotal', {
                          'total':
                              _cost(item)?['total_cost']?.toStringAsFixed(2) ??
                              '—',
                        }),
                      ),
                    ),
                    IconButton(
                      tooltip: tr('delete'),
                      onPressed: _busy
                          ? null
                          : () => setState(() => _costs.remove(item)),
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
              : () => setState(() => _costs.add(<String, String>{})),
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
        if (_error != null) ...[
          gap,
          Text(tr(_error!), style: const TextStyle(color: MoxtonColors.error)),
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

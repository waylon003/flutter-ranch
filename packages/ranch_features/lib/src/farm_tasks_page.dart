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

final _tasksProvider = StreamProvider.autoDispose
    .family<List<Map<String, dynamic>>, RanchScope>(
      (ref, scope) => ref.watch(ranchDatabaseProvider).watchTasks(scope),
    );
final _changesProvider = StreamProvider.autoDispose
    .family<List<OfflineFieldQueueData>, RanchScope>(
      (ref, scope) => ref.watch(ranchDatabaseProvider).watchTaskChanges(scope),
    );

class FarmTasksPage extends ConsumerStatefulWidget {
  const FarmTasksPage({
    required this.scope,
    this.embedded = false,
    this.refreshToken = 0,
    super.key,
  });
  final RanchScope scope;
  final bool embedded;
  final int refreshToken;
  @override
  ConsumerState<FarmTasksPage> createState() => _FarmTasksPageState();
}

class _FarmTasksPageState extends ConsumerState<FarmTasksPage> {
  RanchScope get scope => widget.scope;
  bool _loading = false;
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
    if (oldWidget.scope != widget.scope ||
        oldWidget.refreshToken != widget.refreshToken) {
      Future.microtask(_refresh);
    }
  }

  @override
  void dispose() {
    _topToast.dispose();
    super.dispose();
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

  Future<void> _quickSwipeCommit(Map<String, dynamic> task, bool start) async {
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
            status: start ? 'IN_PROGRESS' : 'DONE',
          );
      if (mounted) {
        final tr = RanchStrings.of(context).text;
        _topToast.show(
          tr(start ? 'taskSwipedStarted' : 'taskSwipedCompleted'),
          type: start ? MoxtonToastType.info : MoxtonToastType.success,
        );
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
    final member = ref.read(activeRanchMembershipProvider);
    if (member == null ||
        !member.canOperateTasks ||
        !member.canSeeTask(scope, task) ||
        ref.read(activeRanchScopeProvider) != scope) {
      return;
    }
    if (start) {
      await _quickSwipeCommit(task, true);
      return;
    } else {
      final saved = await showMoxtonSheet<bool>(
        context,
        (_) => _TaskCompletion(scope: scope, task: task),
        title: RanchStrings.of(context).text('taskFinish'),
      );
      if (saved != true) return;
      if (mounted) {
        _topToast.show(
          RanchStrings.of(context).text('taskSwipedCompleted'),
          type: MoxtonToastType.success,
        );
      }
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
    final bottomInset = math.max(
      96.0,
      MediaQuery.paddingOf(context).bottom + 84.0,
    );
    final listPadding = EdgeInsets.fromLTRB(
      MoxtonSpacing.page,
      widget.embedded ? MoxtonSpacing.inline : MoxtonSpacing.tight,
      MoxtonSpacing.page,
      bottomInset,
    );
    final content = MoxtonTopToastHost(
      controller: _topToast,
      child: tasks.hasError || mutations.hasError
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
          : MoxtonTopProgressBar(
              visible: _loading,
              child: RefreshIndicator(
                onRefresh: _refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(),
                  padding: listPadding,
                  children: [
                    if (_notice != null && visible.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(
                          bottom: MoxtonSpacing.tight,
                        ),
                        child: Text(
                          tr(_notice!),
                          style: const TextStyle(color: MoxtonColors.offline),
                        ),
                      ),
                    if (member.canOperateTasks && visible.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(
                          bottom: MoxtonSpacing.tight,
                        ),
                        child: Text(
                          tr('taskQuickCompleteHint'),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ),
                    if (hidden > 0)
                      MoxtonCard(
                        child: Text(tr('taskBlocked', {'count': hidden})),
                      ),
                    if (visible.isEmpty && !_loading && hidden == 0)
                      MoxtonCard(
                        child: Text(
                          tr(_notice == null ? 'taskEmpty' : 'taskNoCache'),
                        ),
                      ),
                    for (final task in visible)
                      Padding(
                        padding: const EdgeInsets.only(
                          bottom: MoxtonSpacing.tight,
                        ),
                        child: _card(
                          task,
                          changes[task['id']],
                          member.canOperateTasks,
                        ),
                      ),
                  ],
                ),
              ),
            ),
    );
    if (widget.embedded) return content;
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
      body: content,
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
    final done = status == 'DONE';
    final failed = row?.status == 'failed';
    final canAct =
        operate &&
        !failed &&
        const {'TODO', 'IN_PROGRESS'}.contains(status) &&
        !_starting.contains(task['id']);
    final plan = [
      if (task['planned_date'] != null) task['planned_date'],
      if (task['planned_qty'] != null)
        tr('taskPlanned', {
          'qty': task['planned_qty'],
          'unit': task['qty_unit'] ?? '',
        }),
    ].join(' · ');
    final badgeColor = done
        ? MoxtonColors.success
        : start
        ? MoxtonColors.textSecondary
        : MoxtonColors.info;
    return MoxtonSwipeCheckCard(
      key: ValueKey('task-swipe-${task['id']}'),
      enabled: canAct,
      idleLabel: tr(start ? 'taskSwipeToStart' : 'taskSwipeToComplete'),
      releaseLabel: tr(
        start ? 'taskSwipeReleaseStart' : 'taskSwipeReleaseComplete',
      ),
      actionColor: start ? MoxtonColors.info : MoxtonColors.success,
      actionIcon: start ? Icons.play_arrow_rounded : Icons.check_rounded,
      completedVisual: done,
      onCommit: () => unawaited(_quickSwipeCommit(task, start)),
      child: MoxtonCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MoxtonAdaptiveHeader(
              title: Text(
                task['title'] as String,
                style: Theme.of(context).textTheme.titleMedium?.copyWith(
                  decoration: done
                      ? TextDecoration.lineThrough
                      : TextDecoration.none,
                  decorationColor: MoxtonColors.textMuted,
                ),
              ),
              status: MoxtonStatusBadge(
                label: tr('taskStatus_$status'),
                color: badgeColor,
              ),
            ),
            if (plan.isNotEmpty) ...[
              const SizedBox(height: MoxtonSpacing.iconGap),
              Text(
                plan,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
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

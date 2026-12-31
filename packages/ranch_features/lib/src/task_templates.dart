import 'dart:async';
import 'dart:convert';

import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'field_photo.dart';
import 'ranch_database_provider.dart';
import 'zone_repository.dart';

part 'ranch_task_templates.dart';

/// 牧场任务内置高频模板定义（固定 9 项，与牧场业务标准字段严格一致）。
class FarmTaskTemplate {
  const FarmTaskTemplate({
    required this.id,
    required this.taskCategory,
    required this.activityCode,
    required this.defaultTargetType,
    required this.weatherSensitive,
    required this.titleKey,
    required this.notesKey,
    required this.icon,
  });

  final String id;
  final String taskCategory;
  final String activityCode;
  final String defaultTargetType;
  final bool weatherSensitive;
  final String titleKey;
  final String notesKey;
  final IconData icon;
}

const builtInFarmTaskTemplates = <FarmTaskTemplate>[
  FarmTaskTemplate(
    id: 'drenching',
    taskCategory: 'LIVESTOCK',
    activityCode: 'DRENCHING',
    defaultTargetType: 'FLOCK',
    weatherSensitive: false,
    titleKey: 'taskTemplate_drenching_title',
    notesKey: 'taskTemplate_drenching_notes',
    icon: Icons.medication_outlined,
  ),
  FarmTaskTemplate(
    id: 'shearing',
    taskCategory: 'LIVESTOCK',
    activityCode: 'SHEARING',
    defaultTargetType: 'FLOCK',
    weatherSensitive: true,
    titleKey: 'taskTemplate_shearing_title',
    notesKey: 'taskTemplate_shearing_notes',
    icon: Icons.content_cut_outlined,
  ),
  FarmTaskTemplate(
    id: 'vaccination',
    taskCategory: 'LIVESTOCK',
    activityCode: 'VACCINATION',
    defaultTargetType: 'FLOCK',
    weatherSensitive: false,
    titleKey: 'taskTemplate_vaccination_title',
    notesKey: 'taskTemplate_vaccination_notes',
    icon: Icons.vaccines_outlined,
  ),
  FarmTaskTemplate(
    id: 'rotational_move',
    taskCategory: 'LIVESTOCK',
    activityCode: 'ROTATIONAL_MOVE',
    defaultTargetType: 'FLOCK',
    weatherSensitive: false,
    titleKey: 'taskTemplate_rotational_move_title',
    notesKey: 'taskTemplate_rotational_move_notes',
    icon: Icons.swap_horiz_rounded,
  ),
  FarmTaskTemplate(
    id: 'feeding',
    taskCategory: 'LIVESTOCK',
    activityCode: 'FEEDING',
    defaultTargetType: 'FLOCK',
    weatherSensitive: false,
    titleKey: 'taskTemplate_feeding_title',
    notesKey: 'taskTemplate_feeding_notes',
    icon: Icons.agriculture_outlined,
  ),
  FarmTaskTemplate(
    id: 'spray_fertilise',
    taskCategory: 'PADDOCK',
    activityCode: 'SPRAY_FERTILISE',
    defaultTargetType: 'ZONE',
    weatherSensitive: true,
    titleKey: 'taskTemplate_spray_fertilise_title',
    notesKey: 'taskTemplate_spray_fertilise_notes',
    icon: Icons.grass_outlined,
  ),
  FarmTaskTemplate(
    id: 'fence_water_repair',
    taskCategory: 'MAINTENANCE',
    activityCode: 'FENCE_WATER_REPAIR',
    defaultTargetType: 'FIXED_ASSET',
    weatherSensitive: false,
    titleKey: 'taskTemplate_fence_water_repair_title',
    notesKey: 'taskTemplate_fence_water_repair_notes',
    icon: Icons.handyman_outlined,
  ),
  FarmTaskTemplate(
    id: 'device_check',
    taskCategory: 'MAINTENANCE',
    activityCode: 'DEVICE_CHECK',
    defaultTargetType: 'DEVICE',
    weatherSensitive: false,
    titleKey: 'taskTemplate_device_check_title',
    notesKey: 'taskTemplate_device_check_notes',
    icon: Icons.sensors_outlined,
  ),
  FarmTaskTemplate(
    id: 'routine_check',
    taskCategory: 'GENERAL',
    activityCode: 'ROUTINE_CHECK',
    defaultTargetType: 'ZONE',
    weatherSensitive: false,
    titleKey: 'taskTemplate_routine_check_title',
    notesKey: 'taskTemplate_routine_check_notes',
    icon: Icons.fact_check_outlined,
  ),
];

const farmTaskCategories = <String>[
  'LIVESTOCK',
  'PADDOCK',
  'MAINTENANCE',
  'GENERAL',
];

const farmTaskTargetTypes = <String>[
  'NONE',
  'ZONE',
  'FLOCK',
  'FIXED_ASSET',
  'DEVICE',
];

/// 任务新建/编辑草稿快照，用于纯函数防呆校验与模板预填计算。
class FarmTaskDraft {
  const FarmTaskDraft({
    required this.title,
    required this.taskCategory,
    required this.activityCode,
    required this.targetType,
    required this.targetId,
    required this.weatherSensitive,
    required this.notes,
    this.qtyUnit = '',
  });

  final String title;
  final String taskCategory;
  final String activityCode;
  final String targetType;
  final String? targetId;
  final bool weatherSensitive;
  final String notes, qtyUnit;
}

/// 套用内置任务模板并执行关键目标防呆：
/// 1) 若由地图选中分区带入初始目标，则保留原目标不被模板覆盖；
/// 2) 若普通新建模式下套用模板引起 `target_type` 变化，必须清空已选 `target_id` 防止跨类型脏 ID 提交。
FarmTaskDraft applyFarmTaskTemplate({
  required FarmTaskDraft current,
  required FarmTaskTemplate template,
  required RanchStrings strings,
  String? initialTargetType,
  String? initialTargetId,
}) {
  return applyTaskDraft(
    current: current,
    template: FarmTaskDraft(
      title: strings.text(template.titleKey),
      taskCategory: template.taskCategory,
      activityCode: template.activityCode,
      targetType: template.defaultTargetType,
      targetId: null,
      weatherSensitive: template.weatherSensitive,
      notes: strings.text(template.notesKey),
    ),
    initialTargetType: initialTargetType,
    initialTargetId: initialTargetId,
  );
}

FarmTaskDraft applyTaskDraft({
  required FarmTaskDraft current,
  required FarmTaskDraft template,
  String? initialTargetType,
  String? initialTargetId,
}) {
  final preserveInitialTarget =
      initialTargetType != null &&
      initialTargetType.isNotEmpty &&
      initialTargetId != null &&
      initialTargetId.isNotEmpty;
  final String nextTargetType;
  final String? nextTargetId;
  if (preserveInitialTarget) {
    nextTargetType = initialTargetType;
    nextTargetId = initialTargetId;
  } else {
    nextTargetType = template.targetType;
    nextTargetId = current.targetType == nextTargetType
        ? current.targetId
        : null;
  }
  return FarmTaskDraft(
    title: template.title,
    qtyUnit: template.qtyUnit.isEmpty ? current.qtyUnit : template.qtyUnit,
    taskCategory: template.taskCategory,
    activityCode: template.activityCode,
    targetType: nextTargetType,
    targetId: nextTargetId,
    weatherSensitive: template.weatherSensitive,
    notes: template.notes,
  );
}

bool canCreateFarmTask(RanchMembership? member) =>
    switch (member?.effectivePerms['task']) {
      {'level': 'admin'} => true,
      _ => false,
    };

typedef FarmTaskFooterState = ({bool saving, String? error});
typedef _TaskTargetOption = ({String id, String name});

/// 统一弹出任务新建或编辑底部表单：
/// - 新建模式顶部展示横向可滚动的 9 个紧凑高频模板胶囊；
/// - 编辑模式隐藏模板栏；
/// - 底部提交按钮与错误提示常驻固定区，确保 1.3x 字号及小屏下无需额外滚动即可触达。
Future<Map<String, dynamic>?> showFarmTaskFormSheet(
  BuildContext context, {
  required RanchScope scope,
  Map<String, dynamic>? existingTask,
  String? initialTargetType,
  String? initialTargetId,
  String? initialTargetLabel,
  Key? titleFieldKey,
  Key? submitButtonKey,
}) async {
  final formKey = GlobalKey<FarmTaskFormSheetState>();
  final footerState = ValueNotifier<FarmTaskFooterState>((
    saving: false,
    error: null,
  ));
  final isEditing = existingTask != null;
  try {
    return await showMoxtonSheet<Map<String, dynamic>>(
      context,
      (_) => FarmTaskFormSheet(
        key: formKey,
        scope: scope,
        existingTask: existingTask,
        initialTargetType: initialTargetType,
        initialTargetId: initialTargetId,
        initialTargetLabel: initialTargetLabel,
        titleFieldKey: titleFieldKey,
        submitButtonKey: submitButtonKey,
        footerNotifier: footerState,
      ),
      title: RanchStrings.of(
        context,
      ).text(isEditing ? 'taskEdit' : 'taskCreate'),
      footer: (sheet) => Consumer(
        builder: (context, ref, _) {
          final allowed =
              ref.watch(activeRanchScopeProvider) == scope &&
              canCreateFarmTask(ref.watch(activeRanchMembershipProvider));
          if (!allowed) return const SizedBox.shrink();
          final tr = RanchStrings.of(context).text;
          return ValueListenableBuilder<FarmTaskFooterState>(
            valueListenable: footerState,
            builder: (context, state, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (state.error != null) ...[
                  MoxtonInlineAlert(
                    type: MoxtonAlertType.error,
                    message: tr(state.error!),
                  ),
                  const SizedBox(height: MoxtonSpacing.iconGap),
                ],
                FilledButton(
                  key:
                      submitButtonKey ?? const ValueKey('farm-task-submit-btn'),
                  onPressed: state.saving
                      ? null
                      : () => formKey.currentState?.save(),
                  child: Text(tr('save')),
                ),
              ],
            ),
          );
        },
      ),
    );
  } finally {
    footerState.dispose();
  }
}

class FarmTaskFormSheet extends ConsumerStatefulWidget {
  const FarmTaskFormSheet({
    required this.scope,
    this.existingTask,
    this.initialTargetType,
    this.initialTargetId,
    this.initialTargetLabel,
    this.titleFieldKey,
    this.submitButtonKey,
    this.footerNotifier,
    super.key,
  });

  final RanchScope scope;
  final Map<String, dynamic>? existingTask;
  final String? initialTargetType;
  final String? initialTargetId;
  final String? initialTargetLabel;
  final Key? titleFieldKey;
  final Key? submitButtonKey;
  final ValueNotifier<FarmTaskFooterState>? footerNotifier;

  @override
  ConsumerState<FarmTaskFormSheet> createState() => FarmTaskFormSheetState();
}

class FarmTaskFormSheetState extends ConsumerState<FarmTaskFormSheet> {
  final _uuid = newFieldUuid();
  late final TextEditingController _title;
  late final TextEditingController _notes, _unit;
  late String _taskCategory;
  late String _activityCode;
  late String _targetType;
  String? _targetId;
  DateTime? _plannedDate;
  late bool _weatherSensitive;
  String? _selectedTemplateId;
  bool _saving = false;
  String? _error;

  Map<String, List<_TaskTargetOption>> _targetOptions = const {
    'ZONE': [],
    'FLOCK': [],
    'FIXED_ASSET': [],
    'DEVICE': [],
  };

  bool get _isEditing => widget.existingTask != null;
  bool get _hasLockedInitialTarget =>
      !_isEditing &&
      widget.initialTargetType != null &&
      widget.initialTargetType!.isNotEmpty &&
      widget.initialTargetId != null &&
      widget.initialTargetId!.isNotEmpty;

  @override
  void initState() {
    super.initState();
    final existing = widget.existingTask;
    _title = TextEditingController(text: existing?['title'] as String? ?? '');
    _unit = TextEditingController(text: existing?['qty_unit'] as String? ?? '');
    _notes = TextEditingController(text: existing?['notes'] as String? ?? '');
    final rawCategory = existing?['task_category'] as String?;
    _taskCategory =
        rawCategory != null && farmTaskCategories.contains(rawCategory)
        ? rawCategory
        : 'GENERAL';
    _activityCode = (existing?['activity_code'] as String? ?? '').trim();
    if (_hasLockedInitialTarget) {
      _targetType = widget.initialTargetType!;
      _targetId = widget.initialTargetId;
    } else {
      final rawType = existing?['target_type'] as String?;
      _targetType = rawType != null && farmTaskTargetTypes.contains(rawType)
          ? rawType
          : 'NONE';
      _targetId = _targetType == 'NONE'
          ? null
          : existing?['target_id'] as String?;
    }
    final rawDate = existing?['planned_date'] as String?;
    _plannedDate = rawDate != null && rawDate.isNotEmpty
        ? DateTime.tryParse(rawDate)
        : null;
    _weatherSensitive = existing?['weather_sensitive'] == true;
    if (!_hasLockedInitialTarget) {
      unawaited(_loadTargetOptions());
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _notes.dispose();
    _unit.dispose();
    super.dispose();
  }

  void _syncFooter() {
    widget.footerNotifier?.value = (saving: _saving, error: _error);
  }

  void _setError(String? code) {
    setState(() => _error = code);
    _syncFooter();
  }

  String _isoDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  Future<void> _loadTargetOptions() async {
    final scope = widget.scope;
    final db = ref.read(ranchDatabaseProvider);

    final zones = <String, String>{};
    final flocks = <String, String>{};
    final assets = <String, String>{};
    final devices = <String, String>{};

    void addList(
      Map<String, String> bucket,
      Object? raw, {
      bool skipUnbound = false,
      bool activeOnly = false,
    }) {
      if (raw is! List) return;
      for (final item in raw.whereType<Map>()) {
        final id = item['id'];
        if (id is! String || id.isEmpty) continue;
        if (skipUnbound && item['status'] == 'unbound') continue;
        if (activeOnly &&
            item['status'] != null &&
            item['status'] != 'active') {
          continue;
        }
        final name = (item['name'] as String? ?? '').trim();
        if (name.isNotEmpty) bucket[id] = name;
      }
    }

    try {
      final localZones =
          await (db.select(db.localZones)..where(
                (z) =>
                    z.accountId.equals(scope.userId) &
                    z.ranchId.equals(scope.ranchId),
              ))
              .get();
      for (final z in localZones) {
        if (z.name.trim().isNotEmpty) zones[z.zoneId] = z.name.trim();
      }
      final localFlocks =
          await (db.select(db.localFlocks)..where(
                (f) =>
                    f.accountId.equals(scope.userId) &
                    f.ranchId.equals(scope.ranchId) &
                    f.status.equals('active'),
              ))
              .get();
      for (final f in localFlocks) {
        if (f.name.trim().isNotEmpty) flocks[f.flockId] = f.name.trim();
      }
      final snapshot = await db.readAssets(scope).catchError((_) => null);
      if (snapshot != null) {
        addList(assets, snapshot.assets);
        addList(flocks, snapshot.flocks, activeOnly: true);
        addList(zones, snapshot.zones);
      }
      addList(zones, await db.readCloudCache(scope, 'cloud:zones'));
      addList(
        flocks,
        await db.readCloudCache(scope, 'cloud:flocks'),
        activeOnly: true,
      );
      addList(assets, await db.readCloudCache(scope, 'cloud:fixed-assets'));
      addList(
        devices,
        await db.readCloudCache(scope, 'cloud:devices'),
        skipUnbound: true,
      );
    } on Object {
      // 缓存读取异常不影响表单手动录入。
    }

    void publish() {
      if (!mounted || widget.scope != scope) return;
      List<_TaskTargetOption> toSorted(Map<String, String> source) {
        final list = [
          for (final entry in source.entries)
            (id: entry.key, name: entry.value),
        ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        return list;
      }

      setState(() {
        _targetOptions = {
          'ZONE': toSorted(zones),
          'FLOCK': toSorted(flocks),
          'FIXED_ASSET': toSorted(assets),
          'DEVICE': toSorted(devices),
        };
      });
    }

    publish();

    final client = ref.read(cloudHttpClientProvider);
    final root = '/ranches/${Uri.encodeComponent(scope.ranchId)}';

    Future<void> fetchEndpoint(
      String path,
      Map<String, String> bucket, {
      bool skipUnbound = false,
      bool activeOnly = false,
    }) async {
      try {
        final response = await client.request(
          'GET',
          '$root$path',
          scope: scope,
        );
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        addList(
          bucket,
          decoded,
          skipUnbound: skipUnbound,
          activeOnly: activeOnly,
        );
      } on Object {
        // 离线或无某子模块只读权限时静默沿用本地缓存。
      }
    }

    await Future.wait([
      fetchEndpoint('/zones', zones),
      fetchEndpoint('/flocks', flocks, activeOnly: true),
      fetchEndpoint('/fixed-assets', assets),
      fetchEndpoint('/devices', devices, skipUnbound: true),
    ]);
    publish();
  }

  FarmTaskDraft get _draft => FarmTaskDraft(
    title: _title.text,
    taskCategory: _taskCategory,
    activityCode: _activityCode,
    targetType: _targetType,
    targetId: _targetId,
    weatherSensitive: _weatherSensitive,
    notes: _notes.text,
    qtyUnit: _unit.text,
  );

  void _applyTemplate(FarmTaskTemplate template) {
    _fill(
      template.id,
      applyFarmTaskTemplate(
        current: _draft,
        template: template,
        strings: RanchStrings.of(context),
        initialTargetType: _hasLockedInitialTarget
            ? widget.initialTargetType
            : null,
        initialTargetId: _hasLockedInitialTarget
            ? widget.initialTargetId
            : null,
      ),
    );
  }

  void _applyCustom(RanchTaskTemplate item) {
    _fill(
      item.id,
      applyTaskDraft(
        current: _draft,
        template: item.draft,
        initialTargetType: _hasLockedInitialTarget
            ? widget.initialTargetType
            : null,
        initialTargetId: _hasLockedInitialTarget
            ? widget.initialTargetId
            : null,
      ),
    );
  }

  void _fill(String id, FarmTaskDraft next) {
    setState(() {
      _selectedTemplateId = id;
      _unit.text = next.qtyUnit;
      _title.text = next.title;
      _taskCategory = next.taskCategory;
      _activityCode = next.activityCode;
      _targetType = next.targetType;
      _targetId = next.targetId;
      _weatherSensitive = next.weatherSensitive;
      _notes.text = next.notes;
      _error = null;
    });
    _syncFooter();
  }

  void _onTargetTypeChanged(String? next) {
    if (next == null || next == _targetType) return;
    setState(() {
      _targetType = next;
      _targetId = null;
      _error = null;
    });
    _syncFooter();
  }

  Future<void> save() async {
    final scope = widget.scope;
    final member = ref.read(activeRanchMembershipProvider);
    if (_saving ||
        ref.read(activeRanchScopeProvider) != scope ||
        !canCreateFarmTask(member)) {
      return;
    }
    final title = _title.text.trim();
    if (title.isEmpty) {
      _setError('taskTitleRequired');
      return;
    }
    if (title.runes.length > 120) {
      _setError('taskTitleLimit');
      return;
    }
    if (_targetType != 'NONE' && (_targetId == null || _targetId!.isEmpty)) {
      _setError('taskTargetRequired');
      return;
    }
    final notes = _notes.text.trim();
    setState(() {
      _saving = true;
      _error = null;
    });
    _syncFooter();
    try {
      final root = '/ranches/${Uri.encodeComponent(scope.ranchId)}/tasks';
      final isEditing = _isEditing;
      final body = <String, dynamic>{
        'title': title,
        if (!isEditing) 'client_uuid': _uuid,
        if (isEditing) 'version': widget.existingTask!['version'],
        'task_category': _taskCategory,
        if (isEditing || _unit.text.trim().isNotEmpty)
          'qty_unit': _unit.text.trim(),
        if (isEditing || _activityCode.isNotEmpty)
          'activity_code': _activityCode,
        'target_type': _targetType,
        if (_targetType != 'NONE')
          'target_id': _targetId
        else if (isEditing)
          'target_id': null,
        if (_plannedDate != null)
          'planned_date': _isoDate(_plannedDate!)
        else if (isEditing)
          'planned_date': null,
        'weather_sensitive': _weatherSensitive,
        if (isEditing || notes.isNotEmpty) 'notes': notes,
        if (!isEditing &&
            member!.effectivePerms['task']['scope'] == 'assigned_only')
          'assignee_user_id': scope.userId,
      };
      final response = await ref
          .read(cloudHttpClientProvider)
          .request(
            isEditing ? 'PATCH' : 'POST',
            isEditing
                ? '$root/${Uri.encodeComponent(widget.existingTask!['id'] as String)}'
                : root,
            scope: scope,
            body: body,
          );
      if (!mounted || ref.read(activeRanchScopeProvider) != scope) return;
      final task =
          jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
      // 服务端已写入。缓存写入失败不阻断返回，避免重复提交。
      try {
        if (ref.read(activeRanchMembershipProvider)?.canSeeTask(scope, task) ==
            true) {
          final db = ref.read(ranchDatabaseProvider);
          await db.transaction(() async {
            final tasks = await db.cachedTasks(scope);
            await db.saveTasks(scope, [
              task,
              ...tasks.where((t) => t['id'] != task['id']),
            ]);
          });
        }
      } on Object {
        // 由外层按需刷新任务列表。
      }
      if (mounted) Navigator.of(context).pop(task);
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = switch (error) {
            RanchFailure(kind: FailureKind.forbidden) => 'permissionDenied',
            RanchFailure(kind: FailureKind.network) => 'onlineRequired',
            RanchFailure(kind: FailureKind.conflict) =>
              'fieldMutationVersionConflict',
            RanchFailure(kind: FailureKind.validation) => 'failureValidation',
            _ => 'failureGeneric',
          };
        });
        _syncFooter();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = RanchStrings.of(context).text;
    if (ref.watch(activeRanchScopeProvider) != widget.scope ||
        !canCreateFarmTask(ref.watch(activeRanchMembershipProvider))) {
      return Text(tr('permissionDenied'));
    }
    final templates = ref.watch(_templates(widget.scope));
    final writable = ref.watch(_templateWrite(widget.scope));
    final locale = Localizations.localeOf(context);
    String formatDate(DateTime date) => locale.languageCode == 'zh'
        ? _isoDate(date)
        : '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
    final options = _targetOptions[_targetType] ?? const <_TaskTargetOption>[];
    final targetIds = [
      for (final item in options) item.id,
      if (_targetId != null &&
          _targetId!.isNotEmpty &&
          !options.any((item) => item.id == _targetId))
        _targetId!,
    ];

    const gap = SizedBox(height: MoxtonSpacing.tight);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            TextButton.icon(
              key: const ValueKey('task-template-save'),
              icon: const Icon(Icons.bookmark_add_outlined),
              onPressed: !writable || _saving
                  ? null
                  : () {
                      if (_title.text.trim().isEmpty) {
                        _setError('taskTitleRequired');
                        return;
                      }
                      _editTemplate(
                        context,
                        widget.scope,
                        RanchTaskTemplate('', '', _draft),
                      );
                    },
              label: Text(tr('templateSave')),
            ),
            TextButton(
              key: const ValueKey('task-template-manage'),
              onPressed: !writable || _saving
                  ? null
                  : () => showMoxtonSheet<void>(
                      context,
                      (_) =>
                          RanchTemplateList(scope: widget.scope, manage: true),
                      title: tr('templateCustom'),
                    ),
              child: Text(tr('templateManage')),
            ),
          ],
        ),
        if (!writable || templates.error != null)
          Text(
            tr(!writable ? 'templateOnline' : templates.error!),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        if (!_isEditing) ...[
          if (templates.rows.isNotEmpty) ...[
            Text(
              tr('templateCustom'),
              style: Theme.of(context).textTheme.labelMedium,
            ),
            MoxtonEdgeFadeScroll(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final item in templates.rows)
                      Padding(
                        padding: const EdgeInsetsDirectional.only(
                          end: MoxtonSpacing.iconGap,
                        ),
                        child: MoxtonZoneTab(
                          key: ValueKey('task-template-custom-${item.id}'),
                          icon: Icons.bookmark_outline,
                          label: item.name,
                          selected: _selectedTemplateId == item.id,
                          onTap: () => _applyCustom(item),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ],
          Text(
            tr('taskTemplatesLabel'),
            style: Theme.of(context).textTheme.labelMedium,
          ),
          const SizedBox(height: MoxtonSpacing.inline),
          MoxtonEdgeFadeScroll(
            key: const ValueKey('task-template-bar'),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsetsDirectional.only(
                end: MoxtonSpacing.regular,
              ),
              child: Row(
                children: [
                  for (final template in builtInFarmTaskTemplates)
                    Padding(
                      padding: const EdgeInsetsDirectional.only(
                        end: MoxtonSpacing.iconGap,
                      ),
                      child: MoxtonZoneTab(
                        key: ValueKey('task-template-${template.id}'),
                        icon: template.icon,
                        label: tr(template.titleKey),
                        selected: _selectedTemplateId == template.id,
                        onTap: () => _applyTemplate(template),
                      ),
                    ),
                ],
              ),
            ),
          ),
          gap,
        ],
        if (_hasLockedInitialTarget &&
            widget.initialTargetLabel != null &&
            widget.initialTargetLabel!.isNotEmpty) ...[
          MoxtonZoneBadge(label: widget.initialTargetLabel!),
          const SizedBox(height: MoxtonSpacing.iconGap),
        ],
        TextFormField(
          key: widget.titleFieldKey ?? const ValueKey('farm-task-title-field'),
          controller: _title,
          maxLength: 120,
          enabled: !_saving,
          decoration: InputDecoration(
            labelText: tr('taskTitle'),
            counterText: '',
          ),
          onChanged: (_) {
            if (_error != null) _setError(null);
          },
          onFieldSubmitted: (_) => save(),
        ),
        gap,
        MoxtonSelectField<String>(
          key: const ValueKey('farm-task-category-field'),
          label: tr('taskCategoryLabel'),
          value: _taskCategory,
          items: farmTaskCategories,
          itemLabel: (value) => tr('taskCategory_$value'),
          enabled: !_saving,
          onChanged: (value) {
            if (value != null) {
              setState(() => _taskCategory = value);
            }
          },
        ),
        if (!_hasLockedInitialTarget) ...[
          gap,
          MoxtonSelectField<String>(
            key: const ValueKey('farm-task-target-type-field'),
            label: tr('taskTargetTypeLabel'),
            value: _targetType,
            items: farmTaskTargetTypes,
            itemLabel: (value) => tr('taskTargetType_$value'),
            enabled: !_saving,
            onChanged: _onTargetTypeChanged,
          ),
          if (_targetType != 'NONE') ...[
            gap,
            MoxtonSelectField<String>(
              key: const ValueKey('farm-task-target-id-field'),
              label: tr('taskTargetItemLabel'),
              value: _targetId,
              items: targetIds,
              itemLabel: (id) =>
                  options.where((o) => o.id == id).firstOrNull?.name ??
                  tr('taskTargetType_$_targetType'),
              allowClear: true,
              emptyLabel: tr('taskTargetEmpty'),
              enabled: !_saving,
              onChanged: (value) {
                setState(() {
                  _targetId = value;
                  _error = null;
                });
                _syncFooter();
              },
            ),
          ],
        ],
        gap,
        TextFormField(
          key: const ValueKey('farm-task-unit'),
          controller: _unit,
          enabled: !_saving,
          maxLength: 16,
          decoration: InputDecoration(
            labelText: tr('taskUnit'),
            counterText: '',
          ),
        ),
        gap,
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('farm-task-planned-date-btn'),
                onPressed: _saving
                    ? null
                    : () async {
                        final picked = await showMoxtonDatePicker(
                          context,
                          initialDate: _plannedDate ?? DateTime.now(),
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100),
                        );
                        if (picked != null && mounted) {
                          setState(() => _plannedDate = picked);
                        }
                      },
                icon: const Icon(Icons.calendar_today_outlined),
                label: Text(
                  _plannedDate == null
                      ? tr('taskPlannedDate')
                      : formatDate(_plannedDate!),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (_plannedDate != null) ...[
              const SizedBox(width: MoxtonSpacing.iconGap),
              IconButton(
                tooltip: tr('taskClearDate'),
                onPressed: _saving
                    ? null
                    : () => setState(() => _plannedDate = null),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ],
        ),
        const SizedBox(height: MoxtonSpacing.inline),
        SwitchListTile.adaptive(
          key: const ValueKey('farm-task-weather-switch'),
          contentPadding: EdgeInsets.zero,
          title: Text(tr('taskWeatherSensitive')),
          value: _weatherSensitive,
          onChanged: _saving
              ? null
              : (value) => setState(() => _weatherSensitive = value),
        ),
        const SizedBox(height: MoxtonSpacing.inline),
        TextFormField(
          key: const ValueKey('farm-task-notes-field'),
          controller: _notes,
          enabled: !_saving,
          minLines: 2,
          maxLines: 4,
          decoration: InputDecoration(labelText: tr('taskNotesLabel')),
        ),
        if (widget.footerNotifier == null) ...[
          if (_error != null) ...[
            gap,
            MoxtonInlineAlert(
              type: MoxtonAlertType.error,
              message: tr(_error!),
            ),
          ],
          gap,
          FilledButton(
            key:
                widget.submitButtonKey ??
                const ValueKey('farm-task-submit-btn'),
            onPressed: _saving ? null : save,
            child: Text(tr('save')),
          ),
        ],
      ],
    );
  }
}

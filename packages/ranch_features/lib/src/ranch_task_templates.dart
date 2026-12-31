part of 'task_templates.dart';

class RanchTaskTemplate {
  const RanchTaskTemplate(this.id, this.name, this.draft);
  final String id, name;
  final FarmTaskDraft draft;

  factory RanchTaskTemplate.fromJson(
    RanchScope scope,
    Map<String, dynamic> json,
  ) {
    if (json['ranch_id'] != scope.ranchId) throw const FormatException();
    return RanchTaskTemplate(
      json['id'] as String,
      json['name'] as String,
      FarmTaskDraft(
        title: json['title'] as String,
        taskCategory: json['task_category'] as String,
        activityCode: json['activity_code'] as String? ?? '',
        targetType: json['default_target_type'] as String,
        qtyUnit: json['default_qty_unit'] as String? ?? '',
        targetId: null,
        weatherSensitive: json['weather_sensitive'] as bool,
        notes: json['notes'] as String,
      ),
    );
  }

  Map<String, Object?> body() => {
    'name': name.trim(),
    'title': draft.title.trim(),
    'task_category': draft.taskCategory,
    'activity_code': draft.activityCode.trim().isEmpty
        ? null
        : draft.activityCode.trim(),
    'default_target_type': draft.targetType,
    'default_qty_unit': draft.qtyUnit.trim().isEmpty
        ? null
        : draft.qtyUnit.trim(),
    'weather_sensitive': draft.weatherSensitive,
    'notes': draft.notes,
  };
}

final _templateAccess = Provider.autoDispose.family<bool, RanchScope>(
  (ref, scope) =>
      ref.watch(activeRanchScopeProvider) == scope &&
      ref.watch(activeRanchMembershipProvider)?.canReadTasks == true,
);

final _templateOnline = Provider.autoDispose.family<bool, RanchScope>(
  (ref, scope) =>
      ref.watch(_templateAccess(scope)) &&
      ref.watch(ranchCloudAuthorizedProvider) &&
      ref.watch(ranchInternetProvider).asData?.value == true,
);

final _templateWrite = Provider.autoDispose.family<bool, RanchScope>(
  (ref, scope) =>
      ref.watch(_templateOnline(scope)) &&
      canCreateFarmTask(ref.watch(activeRanchMembershipProvider)),
);

typedef _TemplateState = ({List<RanchTaskTemplate> rows, String? error});

// 进入任务中心即预热离线模板；新建表单与管理弹窗共享同一个牧场实例。
final ranchTemplateCacheProvider = Provider.autoDispose
    .family<void, RanchScope>((ref, scope) {
      ref.watch(_templates(scope).notifier);
    });

final _templates = StateNotifierProvider.autoDispose
    .family<_TemplateStore, _TemplateState, RanchScope>((ref, scope) {
      final store = _TemplateStore(ref, scope);
      if (ref.watch(_templateAccess(scope))) {
        ref.listen(_templateOnline(scope), (_, online) {
          if (online) store.reload();
        });
        store.reload();
      }
      return store;
    });

class _TemplateStore extends StateNotifier<_TemplateState> {
  _TemplateStore(this.ref, this.scope) : super((rows: const [], error: null));
  final Ref ref;
  final RanchScope scope;
  static const key = 'task-templates';
  String get path =>
      '/ranches/${Uri.encodeComponent(scope.ranchId)}/task-templates';
  Future<void> _pending = Future.value();

  // 读取与写入按牧场串行，避免慢 GET 覆盖刚保存或已删除的模板。
  Future<void> reload() {
    final online = ref.read(_templateOnline(scope));
    return _pending = _pending.then((_) async {
      if (!mounted) return;
      final db = ref.read(ranchDatabaseProvider);
      List<RanchTaskTemplate> parse(Object? json) => (json as List)
          .map(
            (item) =>
                RanchTaskTemplate.fromJson(scope, item as Map<String, dynamic>),
          )
          .toList();
      try {
        final cached = await db.readCloudCache(scope, key);
        if (mounted && cached != null) {
          state = (rows: parse(cached), error: null);
        }
      } catch (_) {
        if (mounted) state = (rows: state.rows, error: 'templateLoadError');
      }
      if (!mounted || !online || !ref.read(_templateOnline(scope))) return;
      try {
        final response = await ref
            .read(cloudHttpClientProvider)
            .request('GET', path, scope: scope);
        final rows = parse(jsonDecode(utf8.decode(response.bodyBytes)));
        if (mounted) await _publish(rows);
      } catch (error) {
        if (!mounted) return;
        if (error is RanchFailure && error.kind == FailureKind.forbidden) {
          await _publish([]);
          if (mounted) state = (rows: const [], error: 'permissionDenied');
        } else {
          state = (rows: state.rows, error: 'templateLoadError');
        }
      }
    });
  }

  Future<void> _publish(List<RanchTaskTemplate> rows) async {
    state = (rows: rows, error: null);
    try {
      await ref.read(ranchDatabaseProvider).putCloudCache(scope, key, [
        for (final t in rows)
          {'id': t.id, 'ranch_id': scope.ranchId, ...t.body()},
      ]);
    } catch (_) {
      if (mounted) state = (rows: rows, error: 'templateCacheError');
    }
  }

  Future<void> change(RanchTaskTemplate item, {bool delete = false}) {
    final action = _pending.then((_) async {
      if (!mounted || !ref.read(_templateWrite(scope))) {
        throw const RanchFailure(FailureKind.forbidden);
      }
      final create = item.id.isEmpty;
      final response = await ref
          .read(cloudHttpClientProvider)
          .request(
            delete
                ? 'DELETE'
                : create
                ? 'POST'
                : 'PATCH',
            create ? path : '$path/${Uri.encodeComponent(item.id)}',
            scope: scope,
            body: delete ? null : item.body(),
          );
      if (!mounted) return;
      final saved = delete
          ? null
          : RanchTaskTemplate.fromJson(
              scope,
              jsonDecode(utf8.decode(response.bodyBytes))
                  as Map<String, dynamic>,
            );
      await _publish([
        if (create) saved!,
        for (final row in state.rows)
          if (row.id != item.id) row else ?saved,
      ]);
    });
    _pending = action.catchError((Object _) {});
    return action;
  }
}

String _templateError(Object error) => switch (error) {
  RanchFailure(code: 'TASK_TEMPLATE_LIMIT') => 'templateLimit',
  RanchFailure(kind: FailureKind.forbidden) => 'permissionDenied',
  RanchFailure(kind: FailureKind.network) => 'onlineRequired',
  RanchFailure(kind: FailureKind.validation) => 'failureValidation',
  _ => 'failureGeneric',
};

class RanchTemplateList extends ConsumerStatefulWidget {
  const RanchTemplateList({
    super.key,
    required this.scope,
    this.manage = false,
  });
  final RanchScope scope;
  final bool manage;
  @override
  ConsumerState<RanchTemplateList> createState() => _RanchTemplateListState();
}

class _RanchTemplateListState extends ConsumerState<RanchTemplateList> {
  bool busy = false;
  String? error;
  Future<void> remove(RanchTaskTemplate item) async {
    final tr = RanchStrings.of(context).text;
    if (await showMoxtonConfirmDialog(
              context,
              title: tr('templateDelete'),
              message: tr('templateDeleteConfirm', {'name': item.name}),
              confirmLabel: tr('delete'),
              destructive: true,
            ) !=
            true ||
        !mounted) {
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ref
          .read(_templates(widget.scope).notifier)
          .change(item, delete: true);
    } catch (e) {
      if (mounted) setState(() => error = _templateError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scope = widget.scope;
    final state = ref.watch(_templates(scope));
    final tr = RanchStrings.of(context).text;
    final admin =
        widget.manage &&
        canCreateFarmTask(ref.watch(activeRanchMembershipProvider));
    final writable = ref.watch(_templateWrite(scope));
    final message = admin && !writable
        ? 'onlineRequired'
        : error ?? state.error;
    if (!widget.manage && state.rows.isEmpty) return const SizedBox.shrink();
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (message != null) Text(tr(message)),
        if (state.rows.isEmpty) Text(tr('templateEmpty')),
        if (state.rows.isNotEmpty)
          MoxtonFlatSection(
            surface: false,
            dividerIndent: 0,
            children: [
              for (final item in state.rows)
                Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: MoxtonSpacing.iconGap,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.name,
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      Text(item.draft.title),
                      Text(
                        [
                          tr('taskCategory_${item.draft.taskCategory}'),
                          tr('taskTargetType_${item.draft.targetType}'),
                          if (item.draft.qtyUnit.isNotEmpty) item.draft.qtyUnit,
                        ].join(' · '),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      if (item.draft.notes.isNotEmpty) Text(item.draft.notes),
                      if (admin)
                        Wrap(
                          children: [
                            TextButton(
                              onPressed: busy || !writable
                                  ? null
                                  : () => _editTemplate(context, scope, item),
                              child: Text(tr('edit')),
                            ),
                            TextButton(
                              style: TextButton.styleFrom(
                                foregroundColor: MoxtonColors.error,
                              ),
                              onPressed: busy || !writable
                                  ? null
                                  : () => remove(item),
                              child: Text(tr('delete')),
                            ),
                          ],
                        ),
                    ],
                  ),
                ),
            ],
          ),
      ],
    );
    return widget.manage
        ? content
        : ExpansionTile(title: Text(tr('templateCustom')), children: [content]);
  }
}

Future<void> _editTemplate(
  BuildContext context,
  RanchScope scope,
  RanchTaskTemplate item,
) => showMoxtonSheet<void>(
  context,
  (_) => _TemplateEditor(scope, item),
  title: RanchStrings.of(
    context,
  ).text(item.id.isEmpty ? 'templateSave' : 'templateEdit'),
);

class _TemplateEditor extends ConsumerStatefulWidget {
  const _TemplateEditor(this.scope, this.item);
  final RanchScope scope;
  final RanchTaskTemplate item;
  @override
  ConsumerState<_TemplateEditor> createState() => _TemplateEditorState();
}

class _TemplateEditorState extends ConsumerState<_TemplateEditor> {
  late final draft = widget.item.draft;
  late String name = widget.item.name,
      title = draft.title,
      category = draft.taskCategory,
      activity = draft.activityCode,
      target = draft.targetType,
      unit = draft.qtyUnit,
      notes = draft.notes;
  late bool weather = draft.weatherSensitive;
  bool busy = false;
  String? error;
  Future<void> save() async {
    if (busy || !ref.read(_templateWrite(widget.scope))) return;
    if (name.trim().isEmpty || title.trim().isEmpty) {
      setState(() => error = 'templateRequired');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await ref
          .read(_templates(widget.scope).notifier)
          .change(
            RanchTaskTemplate(
              widget.item.id,
              name,
              FarmTaskDraft(
                title: title,
                taskCategory: category,
                activityCode: activity,
                targetType: target,
                targetId: null,
                weatherSensitive: weather,
                notes: notes,
                qtyUnit: unit,
              ),
            ),
          );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          error = _templateError(e);
          busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final writable = ref.watch(_templateWrite(widget.scope));
    final tr = RanchStrings.of(context).text;
    const gap = SizedBox(height: MoxtonSpacing.tight);
    Widget field(
      String label,
      String value,
      ValueChanged<String> change,
      int limit,
    ) => TextFormField(
      enabled: !busy,
      initialValue: value,
      decoration: InputDecoration(labelText: tr(label), counterText: ''),
      maxLength: limit,
      onChanged: change,
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        field('templateName', name, (v) => name = v, 80),
        gap,
        if (widget.item.id.isNotEmpty) ...[
          field('taskTitle', title, (v) => title = v, 160),
          gap,
          MoxtonSelectField<String>(
            label: tr('taskCategoryLabel'),
            items: farmTaskCategories,
            value: category,
            itemLabel: (v) => tr('taskCategory_$v'),
            onChanged: (v) => setState(() => category = v ?? category),
          ),
          gap,
          field('templateActivity', activity, (v) => activity = v, 40),
          gap,
          MoxtonSelectField<String>(
            label: tr('taskTargetTypeLabel'),
            items: farmTaskTargetTypes,
            value: target,
            itemLabel: (v) => tr('taskTargetType_$v'),
            onChanged: (v) => setState(() => target = v ?? target),
          ),
          gap,
          field('taskUnit', unit, (v) => unit = v, 16),
          SwitchListTile.adaptive(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('taskWeatherSensitive')),
            value: weather,
            onChanged: (v) => setState(() => weather = v),
          ),
          TextFormField(
            initialValue: notes,
            maxLines: 3,
            onChanged: (v) => notes = v,
            decoration: InputDecoration(labelText: tr('taskNotesLabel')),
          ),
          gap,
        ],
        if (!writable || error != null)
          Text(tr(!writable ? 'onlineRequired' : error!)),
        FilledButton(
          onPressed: busy || !writable ? null : save,
          child: Text(tr('save')),
        ),
      ],
    );
  }
}

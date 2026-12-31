part of 'farm_tasks_page.dart';

bool _isTransfer(Map<String, dynamic> task) =>
    task['target_type'] == 'FLOCK' && task['to_zone_id'] != null;

typedef _Transfer = ({String name, String route, int? quantity});

_Transfer _transferInfo(
  BuildContext context,
  WidgetRef ref,
  RanchScope scope,
  Map<String, dynamic> task,
) {
  final summary = ref.watch(ranchZoneMapSummaryProvider(scope)).valueOrNull;
  final target = ref.watch(taskTargetsProvider(scope))[task['id']];
  final names = {
    for (final z
        in ref.watch(ranchCachedZonesProvider(scope)).valueOrNull ??
            const <LocalZone>[])
      z.zoneId: z.name,
    for (final z in summary?.zones ?? const <ZoneMapZoneSummary>[])
      z.id: z.name,
  };
  final from = summary?.zones
      .where((z) => z.flocks.any((f) => f.id == task['target_id']))
      .firstOrNull;
  final flock = from?.flocks
      .where((f) => f.id == task['target_id'])
      .firstOrNull;
  final tr = RanchStrings.of(context).text;
  final origin = names[from?.id ?? target?.zoneId] ?? tr('unassigned');
  final destination = names[task['to_zone_id']] ?? tr('transferUnknown');
  return (
    name: flock?.name ?? target?.name ?? tr('transferMob'),
    route: '$origin → $destination',
    quantity: flock == null ? target?.quantity : flock.quantity,
  );
}

class _TransferRoute extends ConsumerWidget {
  const _TransferRoute({required this.scope, required this.task});
  final RanchScope scope;
  final Map<String, dynamic> task;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final info = _transferInfo(context, ref, scope, task);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: MoxtonSpacing.iconGap),
        Text(info.name, style: Theme.of(context).textTheme.labelLarge),
        Text(info.route),
        TextButton.icon(
          key: ValueKey('transfer-map-${task['id']}'),
          onPressed: () {
            if (ref.read(activeRanchScopeProvider) != scope ||
                ref
                        .read(activeRanchMembershipProvider)
                        ?.canSeeTask(scope, task) !=
                    true) {
              return;
            }
            Navigator.of(context, rootNavigator: true).push<String>(
              MaterialPageRoute(
                builder: (_) => RanchMapWorkspacePage(
                  scope: scope,
                  transferRoute: info.route,
                ),
              ),
            );
          },
          icon: const Icon(Icons.map_outlined),
          label: Text(RanchStrings.of(context).text('transferMap')),
        ),
      ],
    );
  }
}

typedef _CountSession = ({
  String device,
  String key,
  String name,
  int total,
  int start,
});

final _recentCounts = StreamProvider.autoDispose
    .family<List<_CountSession>, RanchScope>((ref, scope) async* {
      final member = ref.watch(activeRanchMembershipProvider);
      if (ref.watch(activeRanchScopeProvider) != scope ||
          member == null ||
          !const {
            'read',
            'operate',
            'admin',
          }.contains((member.effectivePerms['iot'] as Map?)?['level'])) {
        yield [];
        return;
      }
      final db = ref.watch(ranchDatabaseProvider);
      final client = ref.watch(cloudHttpClientProvider);
      final epoch = db.accountWriteEpoch(scope.userId);
      const cacheKey = 'transfer-camera-counts';
      final cached = await db.readCloudCache(scope, cacheKey) as List? ?? [];
      List<_CountSession> parse(List rows) => [
        for (final r in rows)
          (
            device: r['source_ref_id'] as String,
            key: r['source_ref_key'] as String,
            name: r['name'] as String,
            total: r['total'] as int,
            start: r['started_at_ms'] as int,
          ),
      ];
      if (cached.isNotEmpty) yield parse(cached);
      final root = '/ranches/${Uri.encodeComponent(scope.ranchId)}/devices';
      Future<dynamic> get(String path) async => jsonDecode(
        utf8.decode(
          (await client.request('GET', path, scope: scope)).bodyBytes,
        ),
      );
      try {
        final devices = (await get(root) as List).cast<Map<String, dynamic>>();
        final rows = <Map<String, dynamic>>[];
        for (final d in devices) {
          if (d['ranch_id'] != scope.ranchId ||
              d['product_type'] != 'ai_camera' ||
              d['status'] != 'active' ||
              d['unbound_at'] != null) {
            continue;
          }
          final id = d['id'] as String;
          try {
            final page = await get(
              '$root/${Uri.encodeComponent(id)}/camera-sessions?limit=20',
            );
            for (final item in page['items'] as List) {
              if (item
                  case {
                    'id': String key,
                    'total': int total,
                    'started_at_ms': int start,
                    'ended_at_ms': int end,
                  }
                  when total >= 0 &&
                      total <= 2147483647 &&
                      start > 0 &&
                      end >= start) {
                rows.add({
                  'source_ref_id': id,
                  'source_ref_key': key,
                  'total': total,
                  'started_at_ms': start,
                  'name': d['name'],
                });
              }
            }
          } on RanchFailure catch (e) {
            if (e.kind == FailureKind.unauthorized) rethrow;
            if (e.kind != FailureKind.notFound &&
                e.kind != FailureKind.forbidden) {
              rows.addAll(
                cached.cast<Map<String, dynamic>>().where(
                  (r) => r['source_ref_id'] == id,
                ),
              );
            }
          }
        }
        rows.sort(
          (a, b) =>
              (b['started_at_ms'] as int).compareTo(a['started_at_ms'] as int),
        );
        final recent = rows.take(20).toList();
        db.checkAccountWriteEpoch(scope.userId, epoch);
        await db.putCloudCache(scope, cacheKey, recent);
        yield parse(recent);
      } on Object {
        yield parse(cached);
      }
    });

class _TransferCompletion extends ConsumerStatefulWidget {
  const _TransferCompletion({required this.scope, required this.task});
  final RanchScope scope;
  final Map<String, dynamic> task;
  @override
  ConsumerState<_TransferCompletion> createState() =>
      _TransferCompletionState();
}

class _TransferCompletionState extends ConsumerState<_TransferCompletion> {
  final _manual = TextEditingController(), _reason = TextEditingController();
  bool _edited = false, _ai = false, _busy = false, _failed = false;
  _CountSession? _choice;
  final _uuid = newFieldUuid();

  @override
  void dispose() {
    _manual.dispose();
    _reason.dispose();
    super.dispose();
  }

  Future<void> _submit(int count, _CountSession? session, String notes) async {
    if (_busy) return;
    final scope = widget.scope;
    final member = ref.read(activeRanchMembershipProvider);
    if (ref.read(activeRanchScopeProvider) != scope ||
        member == null ||
        !member.canOperateTasks ||
        !member.canSeeTask(scope, widget.task)) {
      return;
    }
    setState(() => _busy = true);
    try {
      await ref
          .read(ranchDatabaseProvider)
          .queueTaskChange(
            scope,
            taskId: widget.task['id'] as String,
            clientUuid: _uuid,
            status: 'DONE',
            actualQty: count,
            notes: notes,
            sourceRefId: session?.device,
            sourceRefKey: session?.key,
          );
      if (mounted) Navigator.pop(context, true);
    } on Object {
      if (mounted) {
        setState(() {
          _failed = true;
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = RanchStrings.of(context).text;
    final info = _transferInfo(context, ref, widget.scope, widget.task);
    final book = info.quantity;
    // 已由别处回填的任务在后端以会话为准。设备仅绑定牧场时，手动模式完全独立。
    final linked = widget.task['camera_source_ref_id'] != null
        ? (widget.task['actual_qty'] as num?)?.toInt()
        : null;
    if (!_edited && book != null && _manual.text != '$book') {
      _manual.text = '$book';
    }
    final sessions = ref.watch(_recentCounts(widget.scope));
    final choices = sessions.valueOrNull ?? const <_CountSession>[];
    final selected = _ai && choices.contains(_choice) ? _choice : null;
    final raw = _manual.text.trim();
    final actual = _ai
        ? selected?.total
        : RegExp(r'^[0-9]{1,10}$').hasMatch(raw)
        ? int.tryParse(raw)
        : null;
    final delta = book == null || actual == null ? null : actual - book;
    final changed = delta != null && delta != 0;
    final notes = changed ? _reason.text.trim() : '';
    final valid =
        book != null &&
        actual != null &&
        actual <= 2147483647 &&
        (_ai || linked == null || actual == linked) &&
        (!changed || notes.isNotEmpty);
    final text = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(info.name, style: text.titleMedium),
        Text(info.route),
        const SizedBox(height: MoxtonSpacing.tight),
        if (book != null)
          Text(tr('transferBook', {'count': book}), style: text.titleMedium)
        else
          Text(
            tr('transferNoBook'),
            style: text.bodyMedium?.copyWith(color: MoxtonColors.warning),
          ),
        Wrap(
          spacing: MoxtonSpacing.iconGap,
          children: [
            for (final ai in [false, true])
              ChoiceChip(
                key: ValueKey(ai ? 'count-ai' : 'count-manual'),
                label: Text(tr(ai ? 'transferAi' : 'transferManual')),
                selected: _ai == ai,
                showCheckmark: false,
                onSelected: (_) => setState(() => _ai = ai),
              ),
          ],
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        if (!_ai && linked != null)
          Text(
            tr('transferLinked', {'count': linked}),
            style: text.bodyMedium?.copyWith(color: MoxtonColors.warning),
          ),
        if (!_ai)
          TextField(
            key: const ValueKey('transfer-qty'),
            controller: _manual,
            style: MoxtonType.count,
            keyboardType: TextInputType.number,
            onChanged: (_) => setState(() => _edited = true),
            decoration: InputDecoration(
              labelText: tr('transferActual'),
              suffixText: tr('mapHeadUnit'),
              errorText: actual == null || actual > 2147483647
                  ? tr('transferInvalid')
                  : null,
            ),
          )
        else if (sessions.isLoading && choices.isEmpty)
          const LinearProgressIndicator()
        else if (choices.isEmpty)
          Text(tr('transferNoCounts'))
        else ...[
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 216),
            child: ListView(
              shrinkWrap: true,
              primary: false,
              children: [
                for (final session in choices)
                  ListTile(
                    key: ValueKey('count-${session.key}'),
                    contentPadding: EdgeInsets.zero,
                    selected: session == selected,
                    leading: Icon(
                      session == selected
                          ? Icons.check_circle
                          : Icons.radio_button_unchecked,
                    ),
                    title: Text(session.name),
                    subtitle: Text(
                      DateTime.fromMillisecondsSinceEpoch(
                        session.start,
                      ).toString().substring(0, 16),
                    ),
                    trailing: MoxtonMeasurement(
                      '${session.total}',
                      unit: tr('mapHeadUnit'),
                    ),
                    onTap: () => setState(() => _choice = session),
                  ),
              ],
            ),
          ),
          if (selected != null)
            Text(
              tr('transferMeasured', {'count': selected.total}),
              style: text.titleMedium,
            ),
        ],
        if (changed) ...[
          const SizedBox(height: MoxtonSpacing.tight),
          Text(
            tr('transferDifference', {
              'book': book!,
              'actual': actual!,
              'delta': delta > 0 ? '+$delta' : '$delta',
            }),
            key: const ValueKey('transfer-difference'),
            style: text.titleMedium?.copyWith(color: MoxtonColors.warning),
          ),
          const SizedBox(height: MoxtonSpacing.iconGap),
          TextField(
            key: const ValueKey('transfer-reason'),
            controller: _reason,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(labelText: tr('transferReason')),
          ),
        ],
        if (_failed) Text(tr('failureGeneric')),
        const SizedBox(height: MoxtonSpacing.section),
        FilledButton(
          key: const ValueKey('transfer-submit'),
          onPressed: valid && !_busy
              ? () => _submit(actual, selected, notes)
              : null,
          child: Text(tr('transferFinish')),
        ),
      ],
    );
  }
}

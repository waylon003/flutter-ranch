import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';
import 'ranch_database_provider.dart';
import 'external_data_widgets.dart';
import 'field_mutation_sync.dart';
import 'field_photo.dart';
import 'inventory_application_sheet.dart';

class FixedAssetsPage extends ConsumerStatefulWidget {
  const FixedAssetsPage({required this.scope, this.onOpenReports, super.key});
  final RanchScope scope;
  final VoidCallback? onOpenReports;

  @override
  ConsumerState<FixedAssetsPage> createState() => _FixedAssetsPageState();
}

class _FixedAssetsPageState extends ConsumerState<FixedAssetsPage> {
  List<Map<String, dynamic>> _assets = [];
  List<Map<String, dynamic>> _flocks = [];
  List<Map<String, dynamic>> _zones = [];
  List<Map<String, dynamic>> _enterprises = [];
  List<OfflineFieldQueueData> _queue = [];
  String _tab = 'assets';
  String _group = '', _status = '';
  bool _loading = false;
  String? _error;
  RanchScope get scope => widget.scope;
  RanchStrings get strings => RanchStrings.of(context);
  String tr(String key, [Map<String, Object> args = const {}]) =>
      strings.text(key, args);

  Map<String, dynamic> get _perms =>
      ref.read(activeRanchMembershipProvider)?.effectivePerms ?? const {};
  String get _assetLevel =>
      ((_perms['asset'] as Map?)?['level'] as String?) ?? 'none';
  bool get _canRead => const {'read', 'operate', 'admin'}.contains(_assetLevel);
  bool get _canOperate => const {'operate', 'admin'}.contains(_assetLevel);
  bool get _canAdmin => _assetLevel == 'admin';
  bool get _canSeeCost =>
      ((_perms['finance'] as Map?)?['sensitive'] as bool?) ?? false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<Map<String, dynamic>> _request(
    String path, {
    String method = 'GET',
    Object? body,
  }) async {
    final response = await ref
        .read(cloudHttpClientProvider)
        .request(
          method,
          '/ranches/${Uri.encodeComponent(scope.ranchId)}$path',
          scope: scope,
          body: body,
        );
    if (response.body.isEmpty) return const {};
    return (jsonDecode(response.body) as Map).cast<String, dynamic>();
  }

  Future<List<Map<String, dynamic>>> _list(String path) async {
    final client = ref.read(cloudHttpClientProvider);
    final requestPath = '/ranches/${Uri.encodeComponent(scope.ranchId)}$path';
    final response = await client.request('GET', requestPath, scope: scope);
    return (jsonDecode(response.body) as List)
        .whereType<Map>()
        .map((value) => value.cast<String, dynamic>())
        .toList(growable: false);
  }

  Future<void> _load() async {
    if (!_canRead) return;
    ref.invalidate(mlaMarketIndicatorsProvider(scope));
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final assets = await _list('/fixed-assets');
      final flocks = await _list('/flocks');
      final zones = await _list('/zones');
      final enterprises = await _list(
        '/enterprises',
      ).catchError((_) => <Map<String, dynamic>>[]);
      final queue = await ref
          .read(ranchDatabaseProvider)
          .fieldMutationHistory(scope);
      if (!mounted || scope != ref.read(activeRanchScopeProvider)) return;
      setState(() {
        _assets = assets;
        _flocks = flocks;
        _zones = zones;
        _enterprises = enterprises;
        _queue = queue
            .where(
              (item) => item.kind != 'task_update' && item.status != 'synced',
            )
            .toList();
      });
    } on RanchFailure catch (failure) {
      if (mounted) setState(() => _error = failure.code);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  String _zoneName(Object? id) {
    if (id == null) return '—';
    return _zones.where((zone) => zone['id'] == id).firstOrNull?['name']
            as String? ??
        id.toString();
  }

  Future<void> _editAsset([Map<String, dynamic>? asset]) async {
    if (!_canAdmin) return;
    final name = TextEditingController(text: asset?['name'] as String? ?? '');
    final identifier = TextEditingController(
      text: asset?['identifier'] as String? ?? '',
    );
    final subtype = TextEditingController(
      text: asset?['sub_type'] as String? ?? '',
    );
    final cost = TextEditingController(
      text: _canSeeCost ? (asset?['purchase_cost']?.toString() ?? '') : '',
    );
    final reading = TextEditingController(
      text: asset?['meter_reading']?.toString() ?? '',
    );
    var group = asset?['asset_group'] as String? ?? 'EQUIPMENT';
    var status = asset?['status'] as String? ?? 'ACTIVE';
    var zoneId = asset?['zone_id'] as String?;
    var meter = asset?['meter_type'] as String? ?? 'NONE';
    await showMoxtonSheet<void>(
      context,
      (sheet) => StatefulBuilder(
        builder: (context, update) => Padding(
          padding: const EdgeInsets.only(bottom: MoxtonSpacing.regular),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              TextField(
                controller: name,
                maxLength: 100,
                decoration: InputDecoration(labelText: tr('assetName')),
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              MoxtonSelectField<String>(
                label: tr('assetGroup'),
                value: group,
                items: const [
                  'BUILDING',
                  'VEHICLE',
                  'STRUCTURE',
                  'PLANT',
                  'EQUIPMENT',
                ],
                itemLabel: (value) => tr('assetType_$value'),
                onChanged: (value) => update(() => group = value ?? group),
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              TextField(
                controller: subtype,
                maxLength: 40,
                decoration: InputDecoration(labelText: tr('assetSubType')),
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              TextField(
                controller: identifier,
                maxLength: 64,
                decoration: InputDecoration(labelText: tr('identifier')),
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              MoxtonSelectField<String>(
                label: tr('zone'),
                hint: tr('unassigned'),
                value: zoneId,
                items: [for (final zone in _zones) zone['id'] as String],
                itemLabel: (id) =>
                    _zones.where((z) => z['id'] == id).firstOrNull?['name']
                        as String? ??
                    id,
                allowClear: true,
                clearLabel: tr('unassigned'),
                onChanged: (value) => update(() => zoneId = value),
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              MoxtonSelectField<String>(
                label: tr('status'),
                value: status,
                items: const ['ACTIVE', 'MAINTENANCE', 'BROKEN', 'DISPOSED'],
                itemLabel: (value) => tr('assetStatus_$value'),
                onChanged: (value) => update(() => status = value ?? status),
              ),
              if (_canSeeCost) ...[
                const SizedBox(height: MoxtonSpacing.tight),
                TextField(
                  controller: cost,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(labelText: tr('purchaseCost')),
                ),
              ],
              const SizedBox(height: MoxtonSpacing.tight),
              MoxtonSelectField<String>(
                label: tr('meterType'),
                value: meter,
                items: const ['NONE', 'KM', 'HOURS'],
                itemLabel: (value) => tr('meterType_$value'),
                onChanged: (value) => update(() => meter = value ?? meter),
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              TextField(
                controller: reading,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: InputDecoration(labelText: tr('meterReading')),
              ),
              const SizedBox(height: MoxtonSpacing.regular),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(sheet),
                      child: Text(tr('cancel')),
                    ),
                  ),
                  const SizedBox(width: MoxtonSpacing.tight),
                  Expanded(
                    child: FilledButton(
                      onPressed: () async {
                        final payload = <String, dynamic>{
                          'asset_group': group,
                          'sub_type': subtype.text.trim(),
                          'name': name.text.trim(),
                          'identifier': identifier.text.trim(),
                          'zone_id': zoneId,
                          'status': status,
                          'meter_type': meter,
                          'meter_reading': double.tryParse(reading.text),
                          if (_canSeeCost)
                            'purchase_cost': double.tryParse(cost.text),
                        };
                        if (asset != null) {
                          payload['version'] = asset['version'];
                        }
                        try {
                          await _request(
                            asset == null
                                ? '/fixed-assets'
                                : '/fixed-assets/${asset['id']}',
                            method: asset == null ? 'POST' : 'PATCH',
                            body: {
                              ...payload,
                              if (asset == null) 'client_uuid': newFieldUuid(),
                            },
                          );
                          if (!sheet.mounted) {
                            return;
                          }
                          Navigator.pop(sheet);
                          await _load();
                        } on RanchFailure catch (failure) {
                          if (sheet.mounted) {
                            showMoxtonToast(
                              sheet,
                              tr(failure.code ?? 'loadError'),
                              type: MoxtonToastType.error,
                            );
                          }
                        }
                      },
                      child: Text(tr('save')),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      title: tr(asset == null ? 'assetCreate' : 'assetEdit'),
    );
    name.dispose();
    subtype.dispose();
    identifier.dispose();
    cost.dispose();
    reading.dispose();
  }

  Future<void> _reportIssue(Map<String, dynamic> asset) async {
    if (!_canOperate) return;
    final notes = TextEditingController();
    final photos = <String>[];
    await showMoxtonSheet<void>(
      context,
      (sheet) => StatefulBuilder(
        builder: (context, update) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              controller: notes,
              minLines: 3,
              maxLines: 6,
              maxLength: 2000,
              decoration: InputDecoration(labelText: tr('issueNotes')),
            ),
            const SizedBox(height: MoxtonSpacing.tight),
            OutlinedButton.icon(
              onPressed: () async {
                try {
                  final path = await captureFieldPhoto(scope);
                  if (path != null) photos.add(path);
                  update(() {});
                } on Object {
                  if (sheet.mounted) {
                    showMoxtonToast(
                      sheet,
                      tr('cameraPermissionHint'),
                      type: MoxtonToastType.error,
                    );
                  }
                }
              },
              icon: const Icon(Icons.camera_alt_outlined),
              label: Text(tr('takePhoto')),
            ),
            if (photos.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: MoxtonSpacing.tight),
                child: MoxtonStatusBadge(
                  label: tr('assetPhotoCount', {'count': photos.length}),
                  color: MoxtonColors.info,
                  icon: Icons.photo_camera_outlined,
                ),
              ),
            const SizedBox(height: MoxtonSpacing.regular),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(sheet),
                    child: Text(tr('cancel')),
                  ),
                ),
                const SizedBox(width: MoxtonSpacing.tight),
                Expanded(
                  child: FilledButton(
                    onPressed: () async {
                      if (notes.text.trim().isEmpty) return;
                      final clientUuid = newFieldUuid();
                      final mutationId = newFieldUuid();
                      try {
                        await ref
                            .read(ranchDatabaseProvider)
                            .queueFieldMutation(
                              scope,
                              mutationId: mutationId,
                              kind: 'fixed_asset_issue',
                              targetId: asset['id'] as String,
                              clientUuid: clientUuid,
                              payload: {
                                'version': asset['version'],
                                'client_uuid': clientUuid,
                                'notes': notes.text.trim(),
                              },
                              photoPaths: photos,
                            );
                        if (!context.mounted) {
                          return;
                        }
                        await ref
                            .read(ranchFieldMutationSyncProvider)
                            .sync(scope);
                        await _load();
                        if (!context.mounted) return;
                        showMoxtonToast(
                          context,
                          tr('mutationQueued'),
                          type: MoxtonToastType.success,
                        );
                        Navigator.pop(sheet);
                      } on Object {
                        if (context.mounted) {
                          showMoxtonToast(
                            context,
                            tr('loadError'),
                            type: MoxtonToastType.error,
                          );
                        }
                      }
                    },
                    child: Text(tr('assetReportIssue')),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      title: tr('assetReportIssue'),
      subtitle: asset['name'] as String?,
    );
    notes.dispose();
  }

  Future<void> _deleteAsset(Map<String, dynamic> asset) async {
    if (!_canAdmin) return;
    final confirmed = await showMoxtonSheet<bool>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MoxtonInlineAlert(
            type: MoxtonAlertType.error,
            message: tr('confirmDeleteAsset'),
          ),
          const SizedBox(height: MoxtonSpacing.regular),
          Row(
            children: [
              Expanded(
                child: MoxtonButton(
                  variant: MoxtonButtonVariant.secondary,
                  label: tr('cancel'),
                  onPressed: () => Navigator.pop(sheet, false),
                ),
              ),
              const SizedBox(width: MoxtonSpacing.tight),
              Expanded(
                child: MoxtonButton(
                  variant: MoxtonButtonVariant.destructive,
                  label: tr('delete'),
                  onPressed: () {
                    MoxtonHaptics.warning();
                    Navigator.pop(sheet, true);
                  },
                ),
              ),
            ],
          ),
        ],
      ),
      title: tr('assetDelete'),
      subtitle: asset['name'] as String?,
    );
    if (confirmed != true) return;
    try {
      await _request(
        '/fixed-assets/${asset['id']}?version=${asset['version']}',
        method: 'DELETE',
      );
      await _load();
    } on RanchFailure catch (failure) {
      if (mounted) {
        showMoxtonToast(
          context,
          tr(failure.code ?? 'loadError'),
          type: MoxtonToastType.error,
        );
      }
    }
  }

  Future<void> _showMovements(Map<String, dynamic> flock) async {
    final id = flock['id'] as String;
    var rows = await _list('/flocks/$id/movements');
    if (!mounted) return;
    await showMoxtonSheet<void>(
      context,
      (sheet) => StatefulBuilder(
        builder: (context, update) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (final row in rows)
              MoxtonCard(
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('movement_${row['event_type']}'),
                        maxLines: 2,
                      ),
                    ),
                    Text(
                      '${(row['headcount_delta'] as num) > 0 ? '+' : ''}${row['headcount_delta']}',
                      style: MoxtonType.count,
                    ),
                  ],
                ),
              ),
            if (rows.isEmpty)
              Padding(
                padding: MoxtonSpacing.cardPadding,
                child: Text(tr('emptyMovements')),
              ),
            if (_canOperate) ...[
              const SizedBox(height: MoxtonSpacing.tight),
              FilledButton.icon(
                onPressed: () async {
                  final created = await _newMovement(flock);
                  if (created && sheet.mounted) {
                    rows = await _list('/flocks/$id/movements');
                    update(() {});
                  }
                },
                icon: const Icon(Icons.add),
                label: Text(tr('recordMovement')),
              ),
            ],
          ],
        ),
      ),
      title: tr('movementHistory'),
      subtitle:
          '${flock['name']} · ${tr('quantity')} ${flock['quantity'] ?? '—'}',
    );
  }

  Future<bool> _newMovement(Map<String, dynamic> flock) async {
    var type = 'BIRTH';
    var delta = 1;
    final notes = TextEditingController();
    final date = DateTime.now();
    var saved = false;
    await showMoxtonSheet<void>(
      context,
      (sheet) => StatefulBuilder(
        builder: (context, update) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MoxtonSelectField<String>(
              label: tr('movementType'),
              value: type,
              items: const [
                'BIRTH',
                'PURCHASE',
                'SALE',
                'DEATH',
                'RECLASS',
                'COUNT_ADJUST',
              ],
              itemLabel: (value) => tr('movement_$value'),
              onChanged: (value) => update(() => type = value ?? type),
            ),
            const SizedBox(height: MoxtonSpacing.tight),
            TextFormField(
              initialValue: '$delta',
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: tr('headcountDelta')),
              onChanged: (value) => delta = int.tryParse(value) ?? 0,
            ),
            const SizedBox(height: MoxtonSpacing.tight),
            TextField(
              controller: notes,
              maxLength: 2000,
              decoration: InputDecoration(labelText: tr('movementNotes')),
            ),
            const SizedBox(height: MoxtonSpacing.regular),
            FilledButton(
              onPressed: () async {
                if (delta == 0 && type != 'COUNT_ADJUST') return;
                final withholding = flock['in_withholding'] == true;
                final until = formatWithholdingDate(
                  context,
                  flock['withholding_until'],
                );
                if (type == 'SALE' && withholding) {
                  final confirmed = await showMoxtonSheet<bool>(
                    context,
                    (confirmSheet) => Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        MoxtonInlineAlert(
                          type: MoxtonAlertType.error,
                          message: tr('withholdingSaleWarning', {
                            'date': until,
                          }),
                        ),
                        const SizedBox(height: MoxtonSpacing.regular),
                        Row(
                          children: [
                            Expanded(
                              child: MoxtonButton(
                                variant: MoxtonButtonVariant.secondary,
                                label: tr('cancel'),
                                onPressed: () =>
                                    Navigator.pop(confirmSheet, false),
                              ),
                            ),
                            const SizedBox(width: MoxtonSpacing.tight),
                            Expanded(
                              child: MoxtonButton(
                                variant: MoxtonButtonVariant.destructive,
                                label: tr('withholdingConfirm'),
                                onPressed: () =>
                                    Navigator.pop(confirmSheet, true),
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                    title: tr('withholdingBadge', {'date': until}),
                  );
                  if (confirmed != true || !context.mounted) return;
                }
                final signed = const {'SALE', 'DEATH'}.contains(type)
                    ? -delta.abs()
                    : delta.abs();
                final clientUuid = newFieldUuid();
                final payload = {
                  'client_uuid': clientUuid,
                  'event_type': type,
                  'event_date':
                      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
                  'headcount_delta': signed,
                  'source_ref_type': 'MANUAL',
                  'notes': notes.text.trim(),
                };
                try {
                  await ref
                      .read(ranchDatabaseProvider)
                      .queueFieldMutation(
                        scope,
                        mutationId: newFieldUuid(),
                        kind: 'livestock_movement',
                        targetId: flock['id'] as String,
                        clientUuid: clientUuid,
                        payload: payload,
                      );
                  await ref.read(ranchFieldMutationSyncProvider).sync(scope);
                  await _load();
                  saved = true;
                  if (!context.mounted) {
                    return;
                  }
                  showMoxtonToast(
                    context,
                    tr('movementOffline'),
                    type: MoxtonToastType.success,
                  );
                  Navigator.pop(sheet);
                } on Object {
                  if (context.mounted) {
                    showMoxtonToast(
                      context,
                      tr('loadError'),
                      type: MoxtonToastType.error,
                    );
                  }
                }
              },
              child: Text(tr('recordMovement')),
            ),
          ],
        ),
      ),
      title: tr('recordMovement'),
    );
    notes.dispose();
    return saved;
  }

  @override
  Widget build(BuildContext context) {
    if (!_canRead) {
      return Scaffold(
        backgroundColor: MoxtonColors.canvas,
        body: Center(child: Text(tr('assetPermissionDenied'))),
      );
    }
    final visibleAssets = _assets
        .where((asset) {
          return (_group.isEmpty || asset['asset_group'] == _group) &&
              (_status.isEmpty || asset['status'] == _status);
        })
        .toList(growable: false);
    final pendingCount = _queue
        .where((entry) => entry.status == 'pending')
        .length;
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('assetsTabTitle')),
        actions: [
          if (_tab == 'flocks' && widget.onOpenReports != null)
            Tooltip(
              message: tr('woolHardwareReports'),
              child: TextButton.icon(
                key: const ValueKey('livestock-reports-entry-btn'),
                onPressed: widget.onOpenReports,
                style: TextButton.styleFrom(
                  minimumSize: const Size(
                    kMinInteractiveDimension,
                    kMinInteractiveDimension,
                  ),
                  padding: const EdgeInsets.symmetric(
                    horizontal: MoxtonSpacing.tight,
                  ),
                ),
                icon: const Icon(
                  Icons.bar_chart_rounded,
                  size: MoxtonIconSize.regular,
                ),
                label: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 168),
                  child: Text(
                    tr('woolHardwareReportsAction'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
            ),
          IconButton(
            tooltip: tr('retry'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading && _assets.isEmpty && _flocks.isEmpty
          ? Padding(
              padding: MoxtonSpacing.pageInsets(context),
              child: const MoxtonSkeletonList(count: 3),
            )
          : _error != null && _assets.isEmpty && _flocks.isEmpty
          ? RanchStateView(
              state: RanchViewState.error,
              title: tr(_error!),
              actionLabel: tr('retry'),
              onAction: _load,
            )
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: EdgeInsets.fromLTRB(
                  MoxtonSpacing.page,
                  MoxtonSpacing.tight,
                  MoxtonSpacing.page,
                  math.max(96.0, MediaQuery.paddingOf(context).bottom + 84.0),
                ),
                children: [
                  SegmentedButton<String>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: 'assets',
                        label: Text(
                          tr('fixedAssets'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        icon: const Icon(Icons.home_work_outlined),
                      ),
                      ButtonSegment(
                        value: 'flocks',
                        label: Text(
                          tr('livestock'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        icon: const Icon(Icons.pets_outlined),
                      ),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (value) =>
                        setState(() => _tab = value.first),
                  ),
                  if (pendingCount > 0) ...[
                    const SizedBox(height: MoxtonSpacing.tight),
                    MoxtonStatusBadge(
                      label: tr('fieldQueueCount', {'count': pendingCount}),
                      color: MoxtonColors.warning,
                      icon: Icons.sync_problem_outlined,
                    ),
                  ],
                  if (_queue.any(
                    (item) => item.errorCode == 'INSUFFICIENT_STOCK',
                  )) ...[
                    const SizedBox(height: MoxtonSpacing.tight),
                    MoxtonStatusBadge(
                      label: tr('inventoryInsufficientStock'),
                      color: MoxtonColors.error,
                      icon: Icons.error_outline,
                    ),
                  ],
                  if (_error != null) ...[
                    const SizedBox(height: MoxtonSpacing.tight),
                    MoxtonInlineAlert(
                      type: MoxtonAlertType.error,
                      message: tr(_error!),
                      actionLabel: tr('retry'),
                      onRetry: _load,
                    ),
                  ],
                  const SizedBox(height: MoxtonSpacing.section),
                  if (_tab == 'assets') ...[
                    MoxtonSectionTitle(
                      title: tr('fixedAssets'),
                      subtitle: tr('assetItemCount', {
                        'count': visibleAssets.length,
                      }),
                      trailing: _canAdmin
                          ? FilledButton.icon(
                              onPressed: () => _editAsset(),
                              icon: const Icon(Icons.add),
                              label: Text(tr('assetCreate')),
                            )
                          : null,
                    ),
                    const SizedBox(height: MoxtonSpacing.tight),
                    MoxtonSelectField<String>(
                      label: tr('filterGroup'),
                      hint: tr('assetGroupFilterAll'),
                      value: _group.isEmpty ? null : _group,
                      items: const [
                        'BUILDING',
                        'VEHICLE',
                        'STRUCTURE',
                        'PLANT',
                        'EQUIPMENT',
                      ],
                      itemLabel: (value) => tr('assetType_$value'),
                      allowClear: true,
                      clearLabel: tr('assetGroupFilterAll'),
                      onChanged: (value) =>
                          setState(() => _group = value ?? ''),
                    ),
                    const SizedBox(height: MoxtonSpacing.tight),
                    MoxtonSelectField<String>(
                      label: tr('filterStatus'),
                      hint: tr('assetStatusFilterAll'),
                      value: _status.isEmpty ? null : _status,
                      items: const [
                        'ACTIVE',
                        'MAINTENANCE',
                        'BROKEN',
                        'DISPOSED',
                      ],
                      itemLabel: (value) => tr('assetStatus_$value'),
                      allowClear: true,
                      clearLabel: tr('assetStatusFilterAll'),
                      onChanged: (value) =>
                          setState(() => _status = value ?? ''),
                    ),
                    const SizedBox(height: MoxtonSpacing.regular),
                    if (visibleAssets.isEmpty)
                      MoxtonCard(child: Text(tr('noAssets')))
                    else
                      for (final asset in visibleAssets) ...[
                        MoxtonCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      asset['name'] as String? ?? '',
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleMedium,
                                    ),
                                  ),
                                  MoxtonStatusBadge(
                                    label: tr('assetStatus_${asset['status']}'),
                                    color: asset['status'] == 'BROKEN'
                                        ? MoxtonColors.error
                                        : MoxtonColors.info,
                                  ),
                                ],
                              ),
                              const SizedBox(height: MoxtonSpacing.tight),
                              Text(
                                '${tr('assetType_${asset['asset_group']}')} · ${asset['identifier'] ?? '—'} · ${_zoneName(asset['zone_id'])}',
                                maxLines: 2,
                              ),
                              if (_canSeeCost &&
                                  asset['purchase_cost'] != null) ...[
                                const SizedBox(height: MoxtonSpacing.tight),
                                Text(
                                  '${tr('purchaseCost')} · ${asset['purchase_cost']}',
                                ),
                              ],
                              const SizedBox(height: MoxtonSpacing.tight),
                              Wrap(
                                spacing: MoxtonSpacing.inline,
                                runSpacing: MoxtonSpacing.inline,
                                children: [
                                  if (_canOperate &&
                                      asset['status'] != 'DISPOSED')
                                    OutlinedButton.icon(
                                      onPressed: () => _reportIssue(asset),
                                      icon: const Icon(Icons.build_outlined),
                                      label: Text(tr('assetReportIssue')),
                                    ),
                                  if (_canAdmin) ...[
                                    OutlinedButton(
                                      onPressed: () => _editAsset(asset),
                                      child: Text(tr('edit')),
                                    ),
                                    TextButton(
                                      style: TextButton.styleFrom(
                                        foregroundColor: MoxtonColors.error,
                                      ),
                                      onPressed: () => _deleteAsset(asset),
                                      child: Text(tr('delete')),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: MoxtonSpacing.tight),
                      ],
                  ] else ...[
                    MlaMarketSection(scope: scope),
                    MoxtonSectionTitle(
                      title: tr('livestock'),
                      subtitle: tr('movementRequiredHint'),
                      trailing: _canOperate
                          ? OutlinedButton.icon(
                              key: const ValueKey('inventory-apply-entry-btn'),
                              onPressed: () => showInventoryApplicationSheet(
                                context,
                                ref,
                                scope,
                              ),
                              icon: const Icon(Icons.medication_outlined),
                              label: Text(tr('inventoryApply')),
                            )
                          : null,
                    ),
                    const SizedBox(height: MoxtonSpacing.regular),
                    for (final flock in _flocks) ...[
                      MoxtonCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(
                              flock['name'] as String? ?? '',
                              style: Theme.of(context).textTheme.titleMedium,
                            ),
                            if (flock['in_withholding'] == true) ...[
                              const SizedBox(height: MoxtonSpacing.inline),
                              MoxtonStatusBadge(
                                label: tr('withholdingBadge', {
                                  'date': formatWithholdingDate(
                                    context,
                                    flock['withholding_until'],
                                  ),
                                }),
                                color: MoxtonColors.error,
                                icon: Icons.warning_amber_rounded,
                              ),
                            ],
                            const SizedBox(height: MoxtonSpacing.inline),
                            Text(
                              '${flock['number'] ?? ''} · ${tr('species')} ${flock['species'] ?? 'SHEEP'} · ${tr('quantity')} ${flock['quantity'] ?? '—'}',
                              maxLines: 2,
                            ),
                            if (_enterprises.isNotEmpty)
                              Text(
                                '${tr('enterprise')} · ${_enterprises.where((value) => value['id'] == flock['enterprise_id']).firstOrNull?['name'] ?? '—'}',
                              ),
                            if (_canRead)
                              Align(
                                alignment: AlignmentDirectional.centerStart,
                                child: TextButton.icon(
                                  onPressed: () => _showMovements(flock),
                                  icon: const Icon(Icons.history),
                                  label: Text(tr('movementHistory')),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: MoxtonSpacing.tight),
                    ],
                  ],
                ],
              ),
            ),
    );
  }
}

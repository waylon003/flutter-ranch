import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';
import 'ranch_database_provider.dart';
import 'external_data_widgets.dart';
import 'field_mutation_sync.dart';
import 'field_photo.dart';
import 'inventory_application_sheet.dart';
import 'ranch_maps.dart';

typedef FixedAssetPhotoPicker =
    Future<String?> Function(RanchScope scope, ImageSource source);

typedef FixedAssetPhotoUploader =
    Future<String> Function({
      required RanchScope scope,
      required String assetId,
      required File file,
      required CloudHttpClient client,
      required SignedMediaTransport media,
    });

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

  String _speciesLabel(Object? species) => switch (species) {
    null || 'SHEEP' => tr('species_SHEEP'),
    'CATTLE' => tr('species_CATTLE'),
    'OTHER' => tr('species_OTHER'),
    _ => species.toString(),
  };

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

  IconData _assetIcon(Object? group) => switch (group) {
    'BUILDING' => Icons.warehouse_outlined,
    'VEHICLE' => Icons.local_shipping_outlined,
    'STRUCTURE' => Icons.fence_outlined,
    'PLANT' => Icons.agriculture_outlined,
    _ => Icons.construction_outlined,
  };

  Future<void> _openZoneMap(String zoneId) async {
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            RanchMapWorkspacePage(scope: scope, selectedZoneId: zoneId),
      ),
    );
  }

  Future<void> _editAsset([Map<String, dynamic>? asset]) async {
    if (!_canAdmin) return;
    final saved = await Navigator.of(context, rootNavigator: true).push<bool>(
      MaterialPageRoute<bool>(
        builder: (_) => FixedAssetFormPage(
          scope: scope,
          asset: asset,
          zones: _zones,
          canSeeCost: _canSeeCost,
        ),
      ),
    );
    if (saved == true && mounted) {
      await _load();
    }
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
                                  Icon(
                                    _assetIcon(asset['asset_group']),
                                    size: MoxtonIconSize.regular,
                                    color: MoxtonColors.textSecondary,
                                  ),
                                  const SizedBox(width: MoxtonSpacing.iconGap),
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
                                '${tr('assetType_${asset['asset_group']}')} · ${asset['identifier'] ?? '—'}',
                                maxLines: 2,
                              ),
                              const SizedBox(height: MoxtonSpacing.inline),
                              Builder(
                                builder: (context) {
                                  final zoneId = asset['zone_id'] as String?;
                                  final zoneIds = _zones
                                      .map((zone) => zone['id'] as String)
                                      .toList(growable: false);
                                  return MoxtonZoneBadge(
                                    label: _zoneName(zoneId),
                                    assigned: zoneId != null,
                                    color: zoneId == null
                                        ? null
                                        : MoxtonColors.zoneColor(
                                            zoneId,
                                            zoneIds,
                                          ),
                                    onTap: zoneId == null
                                        ? null
                                        : () => _openZoneMap(zoneId),
                                  );
                                },
                              ),
                              if (_canSeeCost &&
                                  asset['purchase_cost'] != null) ...[
                                const SizedBox(height: MoxtonSpacing.tight),
                                Text(
                                  '${tr('purchaseCost')} · ${asset['purchase_cost']}',
                                ),
                              ],
                              if ((asset['photos'] as List?)?.isNotEmpty ==
                                  true) ...[
                                const SizedBox(height: MoxtonSpacing.iconGap),
                                Align(
                                  alignment: AlignmentDirectional.centerStart,
                                  child: MoxtonStatusBadge(
                                    label: tr('assetPhotoCount', {
                                      'count': (asset['photos'] as List).length,
                                    }),
                                    color: MoxtonColors.info,
                                    icon: Icons.photo_library_outlined,
                                  ),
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
                            Row(
                              children: [
                                Icon(
                                  flock['species'] == 'CATTLE'
                                      ? Icons.agriculture_outlined
                                      : Icons.pets_outlined,
                                  color: MoxtonColors.textSecondary,
                                  size: MoxtonIconSize.regular,
                                ),
                                const SizedBox(width: MoxtonSpacing.iconGap),
                                Expanded(
                                  child: Text(
                                    flock['name'] as String? ?? '',
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleMedium,
                                  ),
                                ),
                              ],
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
                              '${flock['number'] ?? ''} · ${tr('species')} ${_speciesLabel(flock['species'])} · ${tr('quantity')} ${flock['quantity'] ?? '—'}',
                              maxLines: 2,
                            ),
                            const SizedBox(height: MoxtonSpacing.inline),
                            Builder(
                              builder: (context) {
                                final zoneId = flock['zone_id'] as String?;
                                final zoneIds = _zones
                                    .map((zone) => zone['id'] as String)
                                    .toList(growable: false);
                                return MoxtonZoneBadge(
                                  label: _zoneName(zoneId),
                                  assigned: zoneId != null,
                                  color: zoneId == null
                                      ? null
                                      : MoxtonColors.zoneColor(zoneId, zoneIds),
                                  onTap: zoneId == null
                                      ? null
                                      : () => _openZoneMap(zoneId),
                                );
                              },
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

/// 独立全屏固定资产新增 / 编辑表单页，按「基本信息 / 位置与状态 / 计量与成本 / 资产照片」分组。
class FixedAssetFormPage extends ConsumerStatefulWidget {
  const FixedAssetFormPage({
    required this.scope,
    required this.zones,
    required this.canSeeCost,
    this.asset,
    this.photoPicker,
    this.photoUploader,
    super.key,
  });

  final RanchScope scope;
  final Map<String, dynamic>? asset;
  final List<Map<String, dynamic>> zones;
  final bool canSeeCost;
  final FixedAssetPhotoPicker? photoPicker;
  final FixedAssetPhotoUploader? photoUploader;

  @override
  ConsumerState<FixedAssetFormPage> createState() => _FixedAssetFormPageState();
}

class _FixedAssetFormPageState extends ConsumerState<FixedAssetFormPage> {
  late final TextEditingController _name;
  late final TextEditingController _subtype;
  late final TextEditingController _identifier;
  late final TextEditingController _cost;
  late final TextEditingController _reading;

  late String _group;
  late String _status;
  String? _zoneId;

  Future<void> _openZoneMap(String zoneId) async {
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (_) =>
            RanchMapWorkspacePage(scope: widget.scope, selectedZoneId: zoneId),
      ),
    );
  }

  late String _meter;
  final List<String> _existingPhotos = [];
  final List<String> _localPhotoPaths = [];
  String? _createdAssetId;
  int? _createdVersion;
  String? _nameError;
  bool _saving = false;

  bool get _isEdit => widget.asset != null;

  @override
  void initState() {
    super.initState();
    final asset = widget.asset;
    _name = TextEditingController(text: asset?['name'] as String? ?? '');
    _subtype = TextEditingController(text: asset?['sub_type'] as String? ?? '');
    _identifier = TextEditingController(
      text: asset?['identifier'] as String? ?? '',
    );
    _cost = TextEditingController(
      text: widget.canSeeCost
          ? (asset?['purchase_cost']?.toString() ?? '')
          : '',
    );
    _reading = TextEditingController(
      text: asset?['meter_reading']?.toString() ?? '',
    );
    _group = asset?['asset_group'] as String? ?? 'EQUIPMENT';
    _status = asset?['status'] as String? ?? 'ACTIVE';
    _zoneId = asset?['zone_id'] as String?;
    _meter = asset?['meter_type'] as String? ?? 'NONE';
    for (final raw in (asset?['photos'] as List? ?? const [])) {
      if (raw is String && raw.isNotEmpty) {
        _existingPhotos.add(raw);
      } else if (raw is Map) {
        final candidate = raw['object_key'] ?? raw['url'];
        if (candidate is String && candidate.isNotEmpty) {
          _existingPhotos.add(candidate);
        }
      }
    }
  }

  @override
  void dispose() {
    _name.dispose();
    _subtype.dispose();
    _identifier.dispose();
    _cost.dispose();
    _reading.dispose();
    super.dispose();
  }

  Future<Map<String, dynamic>> _request(
    String path, {
    required String method,
    Object? body,
  }) async {
    final response = await ref
        .read(cloudHttpClientProvider)
        .request(
          method,
          '/ranches/${Uri.encodeComponent(widget.scope.ranchId)}$path',
          scope: widget.scope,
          body: body,
        );
    if (response.body.isEmpty) return const {};
    return (jsonDecode(response.body) as Map).cast<String, dynamic>();
  }

  Future<void> _pickPhoto(ImageSource source) async {
    if (_saving) return;
    final strings = RanchStrings.of(context);
    try {
      final picker =
          widget.photoPicker ??
          (scope, src) => pickFieldPhoto(scope, source: src);
      final path = await picker(widget.scope, source);
      if (path != null && path.isNotEmpty && mounted) {
        setState(() => _localPhotoPaths.add(path));
      }
    } on Object {
      if (mounted) {
        showMoxtonToast(
          context,
          strings.text('cameraPermissionHint'),
          type: MoxtonToastType.error,
        );
      }
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final strings = RanchStrings.of(context);
    final trimmedName = _name.text.trim();
    if (trimmedName.isEmpty) {
      setState(() => _nameError = strings.text('assetNameRequired'));
      return;
    }
    setState(() {
      _saving = true;
      _nameError = null;
    });

    final payload = <String, dynamic>{
      'asset_group': _group,
      'sub_type': _subtype.text.trim(),
      'name': trimmedName,
      'identifier': _identifier.text.trim(),
      'zone_id': _zoneId,
      'status': _status,
      'meter_type': _meter,
      'meter_reading': double.tryParse(_reading.text.trim()),
      if (widget.canSeeCost)
        'purchase_cost': double.tryParse(_cost.text.trim()),
    };

    final client = ref.read(cloudHttpClientProvider);
    final media = ref.read(ranchFieldMutationSyncProvider).media;
    final uploader = widget.photoUploader ?? uploadFixedAssetPhoto;

    try {
      String assetId;
      int version;
      final bool isExistingTarget = _isEdit || _createdAssetId != null;

      if (!isExistingTarget) {
        final created = await _request(
          '/fixed-assets',
          method: 'POST',
          body: {...payload, 'client_uuid': newFieldUuid()},
        );
        assetId = created['id'] as String;
        version = (created['version'] as num?)?.toInt() ?? 1;
        _createdAssetId = assetId;
        _createdVersion = version;

        if (_localPhotoPaths.isNotEmpty) {
          final pending = List<String>.from(_localPhotoPaths);
          for (final localPath in pending) {
            final key = await uploader(
              scope: widget.scope,
              assetId: assetId,
              file: File(localPath),
              client: client,
              media: media,
            );
            _existingPhotos.add(key);
            _localPhotoPaths.remove(localPath);
            try {
              final f = File(localPath);
              if (f.existsSync()) f.deleteSync();
            } on Object {
              // 清理本地临时副本失败不阻塞保存结果。
            }
          }
          await _request(
            '/fixed-assets/$assetId',
            method: 'PATCH',
            body: {
              'version': version,
              'photos': List<String>.from(_existingPhotos),
            },
          );
        }
      } else {
        assetId = (_createdAssetId ?? widget.asset!['id']) as String;
        version =
            _createdVersion ??
            ((widget.asset!['version'] as num?)?.toInt() ?? 1);
        final pending = List<String>.from(_localPhotoPaths);
        for (final localPath in pending) {
          final key = await uploader(
            scope: widget.scope,
            assetId: assetId,
            file: File(localPath),
            client: client,
            media: media,
          );
          _existingPhotos.add(key);
          _localPhotoPaths.remove(localPath);
          try {
            final f = File(localPath);
            if (f.existsSync()) f.deleteSync();
          } on Object {
            // 清理本地临时副本失败不阻塞保存结果。
          }
        }
        await _request(
          '/fixed-assets/$assetId',
          method: 'PATCH',
          body: {
            ...payload,
            'version': version,
            'photos': List<String>.from(_existingPhotos),
          },
        );
      }

      if (!mounted) return;
      Navigator.pop(context, true);
    } on RanchFailure catch (failure) {
      if (mounted) {
        showMoxtonToast(
          context,
          strings.text(failure.code ?? 'loadError'),
          type: MoxtonToastType.error,
        );
      }
    } on Object {
      if (mounted) {
        showMoxtonToast(
          context,
          strings.text('loadError'),
          type: MoxtonToastType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    String tr(String key, [Map<String, Object> args = const {}]) =>
        strings.text(key, args);
    final totalPhotos = _existingPhotos.length + _localPhotoPaths.length;

    return Scaffold(
      backgroundColor: MoxtonColors.canvas,
      appBar: AppBar(title: Text(tr(_isEdit ? 'assetEdit' : 'assetCreate'))),
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          MoxtonSpacing.page,
          MoxtonSpacing.tight,
          MoxtonSpacing.page,
          MoxtonSpacing.section,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1. 基本信息
            MoxtonCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MoxtonSectionTitle(title: tr('assetSectionBasic')),
                  const SizedBox(height: MoxtonSpacing.regular),
                  TextField(
                    key: const ValueKey('asset-form-name-field'),
                    controller: _name,
                    maxLength: 100,
                    onChanged: (_) {
                      if (_nameError != null) setState(() => _nameError = null);
                    },
                    decoration: InputDecoration(
                      labelText: tr('assetName'),
                      errorText: _nameError,
                    ),
                  ),
                  const SizedBox(height: MoxtonSpacing.tight),
                  MoxtonSelectField<String>(
                    label: tr('assetGroup'),
                    value: _group,
                    items: const [
                      'BUILDING',
                      'VEHICLE',
                      'STRUCTURE',
                      'PLANT',
                      'EQUIPMENT',
                    ],
                    itemLabel: (value) => tr('assetType_$value'),
                    onChanged: (value) =>
                        setState(() => _group = value ?? _group),
                  ),
                  const SizedBox(height: MoxtonSpacing.tight),
                  TextField(
                    controller: _subtype,
                    maxLength: 40,
                    decoration: InputDecoration(labelText: tr('assetSubType')),
                  ),
                  const SizedBox(height: MoxtonSpacing.tight),
                  TextField(
                    controller: _identifier,
                    maxLength: 64,
                    decoration: InputDecoration(labelText: tr('identifier')),
                  ),
                ],
              ),
            ),
            const SizedBox(height: MoxtonSpacing.regular),

            // 2. 位置与状态
            MoxtonCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MoxtonSectionTitle(title: tr('assetSectionLocationStatus')),
                  const SizedBox(height: MoxtonSpacing.regular),
                  MoxtonSelectField<String>(
                    label: tr('zone'),
                    hint: tr('unassigned'),
                    value: _zoneId,
                    items: [
                      for (final zone in widget.zones) zone['id'] as String,
                    ],
                    itemLabel: (id) =>
                        widget.zones
                                .where((z) => z['id'] == id)
                                .firstOrNull?['name']
                            as String? ??
                        id,
                    allowClear: true,
                    clearLabel: tr('unassigned'),
                    onChanged: (value) => setState(() => _zoneId = value),
                  ),
                  if (_zoneId != null) ...[
                    const SizedBox(height: MoxtonSpacing.inline),
                    MoxtonZoneBadge(
                      label:
                          widget.zones
                                  .where((zone) => zone['id'] == _zoneId)
                                  .firstOrNull?['name']
                              as String? ??
                          _zoneId!,
                      color: MoxtonColors.zoneColor(
                        _zoneId!,
                        widget.zones.map((zone) => zone['id'] as String),
                      ),
                      onTap: () => _openZoneMap(_zoneId!),
                    ),
                  ],
                  const SizedBox(height: MoxtonSpacing.tight),
                  MoxtonSelectField<String>(
                    label: tr('status'),
                    value: _status,
                    items: const [
                      'ACTIVE',
                      'MAINTENANCE',
                      'BROKEN',
                      'DISPOSED',
                    ],
                    itemLabel: (value) => tr('assetStatus_$value'),
                    onChanged: (value) =>
                        setState(() => _status = value ?? _status),
                  ),
                ],
              ),
            ),
            const SizedBox(height: MoxtonSpacing.regular),

            // 3. 计量与成本
            MoxtonCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MoxtonSectionTitle(title: tr('assetSectionMeterCost')),
                  const SizedBox(height: MoxtonSpacing.regular),
                  MoxtonSelectField<String>(
                    label: tr('meterType'),
                    value: _meter,
                    items: const ['NONE', 'KM', 'HOURS'],
                    itemLabel: (value) => tr('meterType_$value'),
                    onChanged: (value) =>
                        setState(() => _meter = value ?? _meter),
                  ),
                  const SizedBox(height: MoxtonSpacing.tight),
                  TextField(
                    controller: _reading,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                      fontFeatures: MoxtonType.figures,
                    ),
                    decoration: InputDecoration(labelText: tr('meterReading')),
                  ),
                  if (widget.canSeeCost) ...[
                    const SizedBox(height: MoxtonSpacing.tight),
                    TextField(
                      controller: _cost,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                        fontFeatures: MoxtonType.figures,
                      ),
                      decoration: InputDecoration(
                        labelText: tr('purchaseCost'),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: MoxtonSpacing.regular),

            // 4. 资产照片
            MoxtonCard(
              key: const ValueKey('asset-form-photos-section'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MoxtonSectionTitle(
                    title: tr('assetSectionPhotos'),
                    trailing: totalPhotos > 0
                        ? MoxtonStatusBadge(
                            label: tr('assetPhotoCount', {
                              'count': totalPhotos,
                            }),
                            color: MoxtonColors.info,
                            icon: Icons.photo_library_outlined,
                          )
                        : null,
                  ),
                  const SizedBox(height: MoxtonSpacing.tight),
                  Wrap(
                    spacing: MoxtonSpacing.tight,
                    runSpacing: MoxtonSpacing.tight,
                    children: [
                      OutlinedButton.icon(
                        key: const ValueKey('asset-photo-camera-btn'),
                        onPressed: _saving
                            ? null
                            : () => _pickPhoto(ImageSource.camera),
                        icon: const Icon(Icons.camera_alt_outlined),
                        label: Text(tr('takePhoto')),
                      ),
                      OutlinedButton.icon(
                        key: const ValueKey('asset-photo-gallery-btn'),
                        onPressed: _saving
                            ? null
                            : () => _pickPhoto(ImageSource.gallery),
                        icon: const Icon(Icons.photo_library_outlined),
                        label: Text(tr('pickFromGallery')),
                      ),
                    ],
                  ),
                  const SizedBox(height: MoxtonSpacing.tight),
                  if (totalPhotos == 0)
                    Text(
                      tr('assetPhotosEmpty'),
                      style: Theme.of(context).textTheme.bodySmall,
                    )
                  else
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      itemCount: totalPhotos,
                      gridDelegate:
                          const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            mainAxisSpacing: MoxtonSpacing.iconGap,
                            crossAxisSpacing: MoxtonSpacing.iconGap,
                          ),
                      itemBuilder: (context, index) {
                        final isRemote = index < _existingPhotos.length;
                        final value = isRemote
                            ? _existingPhotos[index]
                            : _localPhotoPaths[index - _existingPhotos.length];
                        return _AssetPhotoTile(
                          key: ValueKey('asset-photo-tile-$index'),
                          isRemote: isRemote,
                          value: value,
                          badgeLabel: tr(
                            isRemote
                                ? 'assetPhotoUploadedTag'
                                : 'assetPhotoPendingTag',
                          ),
                          removeTooltip: tr('assetPhotoRemoveTooltip'),
                          enabled: !_saving,
                          onRemove: () => setState(() {
                            if (isRemote) {
                              _existingPhotos.removeAt(index);
                            } else {
                              _localPhotoPaths.removeAt(
                                index - _existingPhotos.length,
                              );
                            }
                          }),
                        );
                      },
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: Material(
        color: MoxtonColors.surface,
        shape: const Border(top: BorderSide(color: MoxtonColors.border)),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              MoxtonSpacing.page,
              MoxtonSpacing.tight,
              MoxtonSpacing.page,
              MoxtonSpacing.tight,
            ),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: _saving
                        ? null
                        : () => Navigator.pop(context, false),
                    child: Text(tr('cancel')),
                  ),
                ),
                const SizedBox(width: MoxtonSpacing.tight),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    key: const ValueKey('asset-form-save-btn'),
                    onPressed: _saving ? null : _save,
                    child: _saving
                        ? const MoxtonSpinner(
                            size: 18,
                            color: MoxtonColors.accentOn,
                          )
                        : Text(tr('save')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _AssetPhotoTile extends StatelessWidget {
  const _AssetPhotoTile({
    required this.isRemote,
    required this.value,
    required this.badgeLabel,
    required this.removeTooltip,
    required this.enabled,
    required this.onRemove,
    super.key,
  });

  final bool isRemote;
  final String value;
  final String badgeLabel;
  final String removeTooltip;
  final bool enabled;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final isHttpUrl =
        value.startsWith('http://') || value.startsWith('https://');
    final preview = isRemote
        ? (isHttpUrl
              ? Image.network(
                  value,
                  fit: BoxFit.cover,
                  errorBuilder: (_, _, _) => _placeholder(context),
                )
              : _placeholder(context))
        : Image.file(
            File(value),
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _placeholder(context),
          );

    return ClipRRect(
      borderRadius: BorderRadius.circular(MoxtonRadius.control),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: MoxtonColors.surfaceRaised,
          borderRadius: BorderRadius.circular(MoxtonRadius.control),
          border: Border.all(color: MoxtonColors.border),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            preview,
            Positioned(
              left: 4,
              bottom: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: MoxtonColors.overlay,
                  borderRadius: BorderRadius.circular(MoxtonRadius.label),
                ),
                child: Text(
                  badgeLabel,
                  style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    color: isRemote
                        ? MoxtonColors.success
                        : MoxtonColors.accentBright,
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
            PositionedDirectional(
              top: 0,
              end: 0,
              child: Tooltip(
                message: removeTooltip,
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    customBorder: const CircleBorder(),
                    onTap: enabled ? onRemove : null,
                    child: SizedBox.square(
                      dimension: kMinInteractiveDimension,
                      child: Align(
                        alignment: AlignmentDirectional.topEnd,
                        child: Container(
                          margin: const EdgeInsets.all(4),
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: MoxtonColors.overlay,
                            shape: BoxShape.circle,
                            border: Border.all(color: MoxtonColors.border),
                          ),
                          child: const Icon(
                            Icons.close,
                            size: 14,
                            color: MoxtonColors.textPrimary,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _placeholder(BuildContext context) => Center(
    child: Icon(
      isRemote ? Icons.cloud_done_outlined : Icons.photo_outlined,
      size: MoxtonIconSize.prominent,
      color: MoxtonColors.textSecondary,
    ),
  );
}

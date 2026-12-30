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
import 'field_mutation_feedback.dart';
import 'field_mutation_sync.dart';
import 'field_photo.dart';
import 'inventory_application_sheet.dart';
import 'ranch_maps.dart';
import 'private_photo.dart';
import 'zone_repository.dart';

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
  bool _offline = false;
  bool _hasSnapshot = false;
  int _revision = 0;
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

  @override
  void didUpdateWidget(FixedAssetsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != scope) {
      _reset();
      Future.microtask(_load);
    }
  }

  void _reset() {
    _revision++;
    _assets = [];
    _flocks = [];
    _zones = [];
    _enterprises = [];
    _queue = [];
    _loading = _offline = _hasSnapshot = false;
    _error = null;
  }

  void _display(AssetSnapshot snapshot, {required bool offline}) {
    _assets = snapshot.assets;
    _flocks = snapshot.flocks;
    _zones = snapshot.zones;
    _enterprises = snapshot.enterprises;
    _hasSnapshot = true;
    _offline = offline;
  }

  Future<void> _load() async {
    if (!mounted || !_canRead || scope != ref.read(activeRanchScopeProvider)) {
      return;
    }
    final current = scope;
    final revision = ++_revision;
    bool valid() =>
        mounted &&
        revision == _revision &&
        current == ref.read(activeRanchScopeProvider) &&
        _canRead;
    final db = ref.read(ranchDatabaseProvider);
    ref.invalidate(mlaMarketIndicatorsProvider(current));
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      if (!_hasSnapshot) {
        final cached = await db.readAssets(current).catchError((_) => null);
        if (!valid()) return;
        if (cached != null) setState(() => _display(cached, offline: true));
      }
      final queue = await db.fieldMutationHistory(current);
      if (!valid()) return;
      setState(
        () => _queue = queue
            .where(
              (item) => item.kind != 'task_update' && item.status != 'synced',
            )
            .toList(),
      );
      if (ref.read(ranchInternetProvider).valueOrNull == false) {
        setState(() => _offline = true);
        return;
      }
      final assets = await _list('/fixed-assets');
      if (!valid()) return;
      final flocks = await _list('/flocks');
      if (!valid()) return;
      final zones = await _list('/zones');
      if (!valid()) return;
      final enterprises = await _list(
        '/enterprises',
      ).catchError((_) => <Map<String, dynamic>>[]);
      if (!valid()) return;
      final snapshot = AssetSnapshot(assets, flocks, zones, enterprises);
      setState(() => _display(snapshot, offline: false));
      try {
        await db.saveAssets(current, snapshot);
      } on Object {
        // 本机存储不可用时仍保留本次在线结果。
      }
    } on Object catch (error) {
      if (!valid()) return;
      if (error is RanchFailure && error.kind == FailureKind.forbidden) {
        setState(() {
          _reset();
          _error = 'assetPermissionDenied';
        });
        await Future.wait([
          db.clearAssets(current.userId, ranchId: current.ranchId),
          ref
              .read(privatePhotoCacheProvider)
              .clear(current.userId, ranchId: current.ranchId),
        ]);
      } else {
        setState(() {
          _offline = true;
          if (!_hasSnapshot) {
            _error = error is RanchFailure
                ? error.code ?? 'loadError'
                : 'loadError';
          }
        });
      }
    } finally {
      if (mounted && revision == _revision) setState(() => _loading = false);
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

  Future<void> _preview(
    Map<String, dynamic> asset,
    List<String> photos,
    String metadata,
  ) {
    final zone = asset['zone_id'];
    final current = scope;
    return showMoxtonSheet<void>(
      context,
      (sheet) => Consumer(
        builder: (context, ref, _) {
          ref.watch(activeRanchMembershipProvider);
          if (!mounted ||
              ref.watch(activeRanchScopeProvider) != current ||
              !_canRead) {
            return const SizedBox.shrink();
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(metadata, style: Theme.of(context).textTheme.bodyMedium),
              if (zone != null) MoxtonZoneBadge(label: _zoneName(zone)),
              if (photos.isNotEmpty) ...[
                const SizedBox(height: MoxtonSpacing.tight),
                if (photos.length > 1)
                  Text(tr('assetPhotoCount', {'count': photos.length})),
                AspectRatio(
                  aspectRatio: 1,
                  child: PageView.builder(
                    itemCount: photos.length,
                    itemBuilder: (_, index) => InteractiveViewer(
                      child: _AssetImage(
                        scope: current,
                        assetId: asset['id'] as String,
                        value: photos[index],
                        fit: BoxFit.contain,
                        placeholder: Icon(
                          _assetIcon(asset['asset_group']),
                          size: MoxtonIconSize.empty,
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ],
          );
        },
      ),
      title: asset['name'] as String?,
      subtitle: tr('assetStatus_${asset['status'] ?? 'ACTIVE'}'),
    );
  }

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
    var notes = '';
    final photos = <String>[];
    String? notesError;
    var submitting = false;
    await showMoxtonSheet<void>(
      context,
      (sheet) => StatefulBuilder(
        builder: (context, update) => Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TextField(
              minLines: 3,
              maxLines: 6,
              maxLength: 2000,
              onChanged: (value) {
                notes = value;
                if (notesError != null) update(() => notesError = null);
              },
              decoration: InputDecoration(
                labelText: tr('issueNotes'),
                errorText: notesError,
              ),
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
                padding: const EdgeInsets.only(top: MoxtonSpacing.iconGap),
                child: Text(
                  tr('assetPhotoCount', {'count': photos.length}),
                  style: Theme.of(context).textTheme.bodySmall?.copyWith(
                    color: MoxtonColors.info,
                    fontFeatures: MoxtonType.figures,
                  ),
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
                    onPressed: submitting
                        ? null
                        : () async {
                            if (notes.trim().isEmpty) {
                              update(
                                () =>
                                    notesError = tr('assetIssueNotesRequired'),
                              );
                              return;
                            }
                            final clientUuid = newFieldUuid();
                            update(() => submitting = true);
                            try {
                              final result = await ref
                                  .read(ranchFieldMutationSyncProvider)
                                  .submit(
                                    scope,
                                    kind: 'fixed_asset_issue',
                                    targetId: asset['id'] as String,
                                    clientUuid: clientUuid,
                                    payload: {
                                      'version': asset['version'],
                                      'client_uuid': clientUuid,
                                      'notes': notes.trim(),
                                    },
                                    photoPaths: photos,
                                  );
                              if (!context.mounted) return;
                              showFieldMutationToast(context, result);
                              Navigator.pop(sheet);
                              await _load();
                            } on Object {
                              if (context.mounted) {
                                update(() => submitting = false);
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
    final rows = await _list('/flocks/$id/movements');
    if (!mounted) return;
    await showMoxtonSheet<void>(
      context,
      (sheet) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (rows.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(
                vertical: MoxtonSpacing.regular,
              ),
              child: Text(
                tr('emptyMovements'),
                style: Theme.of(context).textTheme.bodyMedium,
              ),
            )
          else
            MoxtonFlatSection(
              surface: false,
              dividerIndent: 0,
              children: [
                for (final row in rows)
                  () {
                    final type = row['event_type'] as String? ?? '';
                    final delta =
                        (row['headcount_delta'] as num?)?.toInt() ?? 0;
                    final transferQty = (row['transfer_headcount'] as num?)
                        ?.toInt();
                    final fromId = row['from_zone_id'];
                    final toId = row['to_zone_id'];
                    final fromName =
                        (row['from_zone_name'] as String?)?.trim() ??
                        (fromId != null ? _zoneName(fromId) : '');
                    final toName =
                        (row['to_zone_name'] as String?)?.trim() ??
                        (toId != null ? _zoneName(toId) : '');
                    final route = (fromName.isNotEmpty || toName.isNotEmpty)
                        ? '${fromName.isEmpty ? '—' : fromName} → ${toName.isEmpty ? '—' : toName}'
                        : '';
                    final dateRaw =
                        (row['event_date'] as String?)?.trim() ?? '';
                    final notes = (row['notes'] as String?)?.trim() ?? '';
                    final subtitleParts = <String>[
                      if (dateRaw.isNotEmpty) dateRaw,
                      if (route.isNotEmpty) route,
                      if (notes.isNotEmpty) notes,
                    ];
                    final isTransfer = type == 'TRANSFER';
                    final trailingVal = isTransfer && delta == 0
                        ? (transferQty != null && transferQty > 0
                              ? '$transferQty'
                              : null)
                        : '${delta > 0 ? '+' : ''}$delta';
                    final trailingUnit =
                        isTransfer &&
                            delta == 0 &&
                            transferQty != null &&
                            transferQty > 0
                        ? tr('mapHeadUnit')
                        : null;
                    final trailingColor = delta > 0
                        ? MoxtonColors.success
                        : delta < 0
                        ? MoxtonColors.error
                        : MoxtonColors.textSecondary;
                    return MoxtonFlatListRow(
                      padding: const EdgeInsets.symmetric(
                        vertical: MoxtonSpacing.tight,
                      ),
                      title: tr('movement_$type'),
                      subtitle: subtitleParts.join(' · '),
                      trailingValue: trailingVal,
                      trailingUnit: trailingUnit,
                      trailingColor: trailingColor,
                    );
                  }(),
              ],
            ),
          if (_canOperate) ...[
            const SizedBox(height: MoxtonSpacing.regular),
            FilledButton.icon(
              onPressed: () async {
                // 收起历史抽屉，避免遮挡页面底部的同步结果。
                final submitted = await _newMovement(flock);
                if (submitted && sheet.mounted) Navigator.pop(sheet);
              },
              icon: const Icon(Icons.add),
              label: Text(tr('recordMovement')),
            ),
          ],
        ],
      ),
      title: tr('movementHistory'),
      subtitle:
          '${flock['name']} · ${tr('quantity')} ${flock['quantity'] ?? '—'}',
    );
  }

  Future<bool> _newMovement(Map<String, dynamic> flock) async {
    var type = 'BIRTH';
    var delta = 1;
    String? deltaError;
    var notes = '';
    final date = DateTime.now();
    var saved = false;
    var submitting = false;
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
              onChanged: (value) => update(() {
                type = value ?? type;
                deltaError = null;
              }),
            ),
            const SizedBox(height: MoxtonSpacing.tight),
            TextFormField(
              initialValue: '$delta',
              keyboardType: TextInputType.number,
              decoration: InputDecoration(
                labelText: tr('headcountDelta'),
                errorText: deltaError,
              ),
              onChanged: (value) => update(() {
                delta = int.tryParse(value) ?? 0;
                deltaError = null;
              }),
            ),
            const SizedBox(height: MoxtonSpacing.tight),
            TextField(
              onChanged: (value) => notes = value,
              maxLength: 2000,
              decoration: InputDecoration(labelText: tr('movementNotes')),
            ),
            const SizedBox(height: MoxtonSpacing.regular),
            FilledButton(
              onPressed: submitting
                  ? null
                  : () async {
                      if (delta == 0 && type != 'COUNT_ADJUST') {
                        update(() => deltaError = tr('movementInvalidDelta'));
                        return;
                      }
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
                        'notes': notes.trim(),
                      };
                      update(() => submitting = true);
                      try {
                        final result = await ref
                            .read(ranchFieldMutationSyncProvider)
                            .submit(
                              scope,
                              kind: 'livestock_movement',
                              targetId: flock['id'] as String,
                              clientUuid: clientUuid,
                              payload: payload,
                            );
                        saved = true;
                        if (!context.mounted) return;
                        showFieldMutationToast(context, result);
                        Navigator.pop(sheet);
                        await _load();
                      } on Object {
                        if (context.mounted) {
                          update(() => submitting = false);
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
    return saved;
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(activeRanchMembershipProvider);
    ref.listen(ranchInternetProvider, (before, after) {
      if (after.valueOrNull == true &&
          !_loading &&
          (_offline || before?.valueOrNull == false)) {
        _load();
      }
    });
    if (ref.watch(activeRanchScopeProvider) != scope || !_canRead) {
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
            tooltip: tr('refresh'),
            onPressed: _loading ? null : _load,
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: _loading && !_hasSnapshot
          ? Padding(
              padding: MoxtonSpacing.pageInsets(context),
              child: const MoxtonSkeletonList(count: 3),
            )
          : _error != null && !_hasSnapshot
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
                  if (_offline && _error == null) ...[
                    const SizedBox(height: MoxtonSpacing.tight),
                    MoxtonInlineAlert(
                      type: MoxtonAlertType.offline,
                      message: tr(_hasSnapshot ? 'offline' : 'failureNetwork'),
                    ),
                  ],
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
                    MoxtonEdgeFadeScroll(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsetsDirectional.only(
                          end: MoxtonSpacing.regular,
                        ),
                        child: Row(
                          children: [
                            MoxtonFilterPill(
                              label: _group.isEmpty
                                  ? tr('assetGroupFilterAll')
                                  : tr('assetType_$_group'),
                              active: _group.isNotEmpty,
                              onTap: () async {
                                final picked =
                                    await showMoxtonPickerSheet<String>(
                                      context,
                                      title: tr('filterGroup'),
                                      items: const [
                                        '',
                                        'BUILDING',
                                        'VEHICLE',
                                        'STRUCTURE',
                                        'PLANT',
                                        'EQUIPMENT',
                                      ],
                                      selected: _group,
                                      label: (v) => v.isEmpty
                                          ? tr('assetGroupFilterAll')
                                          : tr('assetType_$v'),
                                    );
                                if (picked != null && mounted) {
                                  setState(() => _group = picked);
                                }
                              },
                            ),
                            const SizedBox(width: MoxtonSpacing.iconGap),
                            MoxtonFilterPill(
                              label: _status.isEmpty
                                  ? tr('assetStatusFilterAll')
                                  : tr('assetStatus_$_status'),
                              active: _status.isNotEmpty,
                              onTap: () async {
                                final picked =
                                    await showMoxtonPickerSheet<String>(
                                      context,
                                      title: tr('filterStatus'),
                                      items: const [
                                        '',
                                        'ACTIVE',
                                        'MAINTENANCE',
                                        'BROKEN',
                                        'DISPOSED',
                                      ],
                                      selected: _status,
                                      label: (v) => v.isEmpty
                                          ? tr('assetStatusFilterAll')
                                          : tr('assetStatus_$v'),
                                    );
                                if (picked != null && mounted) {
                                  setState(() => _status = picked);
                                }
                              },
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: MoxtonSpacing.tight),
                    if (visibleAssets.isEmpty)
                      RanchEmptyState(
                        title: tr('noAssets'),
                        icon: Icons.home_work_outlined,
                      )
                    else
                      MoxtonFlatSection(
                        children: [
                          for (final asset in visibleAssets)
                            () {
                              final status =
                                  asset['status'] as String? ?? 'ACTIVE';
                              final isAbnormal = status != 'ACTIVE';
                              final statusColor = switch (status) {
                                'BROKEN' => MoxtonColors.error,
                                'MAINTENANCE' => MoxtonColors.warning,
                                _ => MoxtonColors.textMuted,
                              };
                              final identifier =
                                  (asset['identifier'] as String?)?.trim() ??
                                  '';
                              final photos =
                                  (asset['photos'] as List? ?? const [])
                                      .map(photoObjectKey)
                                      .whereType<String>()
                                      .toList();
                              final meta = <String>[
                                if (identifier.isNotEmpty) identifier,
                                tr('assetType_${asset['asset_group']}'),
                                if (_canSeeCost &&
                                    asset['purchase_cost'] != null)
                                  '${tr('purchaseCost')} ${asset['purchase_cost']}',
                              ].join(' · ');
                              final zoneId = asset['zone_id'] as String?;
                              final zoneIds = _zones
                                  .map((zone) => zone['id'] as String)
                                  .toList(growable: false);
                              final icon = Icon(
                                _assetIcon(asset['asset_group']),
                                size: MoxtonIconSize.prominent,
                                color: MoxtonColors.textSecondary,
                              );
                              return Padding(
                                padding: const EdgeInsets.fromLTRB(
                                  MoxtonSpacing.card,
                                  MoxtonSpacing.tight,
                                  MoxtonSpacing.card,
                                  MoxtonSpacing.iconGap,
                                ),
                                child: Column(
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    MoxtonFlatListRow(
                                      key: ValueKey('asset-row-${asset['id']}'),
                                      padding: EdgeInsets.zero,
                                      onTap: () =>
                                          _preview(asset, photos, meta),
                                      leading: SizedBox.square(
                                        key: ValueKey(
                                          'asset-cover-${asset['id']}',
                                        ),
                                        dimension: 56,
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            MoxtonRadius.control,
                                          ),
                                          child: ColoredBox(
                                            color: MoxtonColors.surfaceRaised,
                                            child: photos.isEmpty
                                                ? icon
                                                : _AssetImage(
                                                    scope: scope,
                                                    assetId:
                                                        asset['id'] as String,
                                                    value: photos.first,
                                                    variant: PhotoVariant.thumb,
                                                    allowNetwork: !_offline,
                                                    placeholder: icon,
                                                  ),
                                          ),
                                        ),
                                      ),
                                      title: asset['name'] as String? ?? '',
                                      subtitle: meta,
                                      meta: Wrap(
                                        spacing: MoxtonSpacing.iconGap,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          if (isAbnormal)
                                            MoxtonStatusBadge(
                                              label: tr('assetStatus_$status'),
                                              color: statusColor,
                                            )
                                          else
                                            Text(
                                              tr('assetStatus_$status'),
                                              style: Theme.of(
                                                context,
                                              ).textTheme.labelMedium,
                                            ),
                                          if (zoneId != null)
                                            MoxtonZoneBadge(
                                              label: _zoneName(zoneId),
                                              color: MoxtonColors.zoneColor(
                                                zoneId,
                                                zoneIds,
                                              ),
                                              onTap: () => _openZoneMap(zoneId),
                                            ),
                                        ],
                                      ),
                                    ),
                                    if ((_canOperate && status != 'DISPOSED') ||
                                        _canAdmin)
                                      Wrap(
                                        spacing: MoxtonSpacing.iconGap,
                                        children: [
                                          if (_canOperate &&
                                              status != 'DISPOSED')
                                            TextButton.icon(
                                              style: TextButton.styleFrom(
                                                foregroundColor:
                                                    MoxtonColors.textPrimary,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal:
                                                          MoxtonSpacing.iconGap,
                                                    ),
                                              ),
                                              onPressed: () =>
                                                  _reportIssue(asset),
                                              icon: const Icon(
                                                Icons.build_outlined,
                                                size: MoxtonIconSize.small,
                                              ),
                                              label: Text(
                                                tr('assetReportIssue'),
                                              ),
                                            ),
                                          if (_canAdmin) ...[
                                            TextButton(
                                              style: TextButton.styleFrom(
                                                foregroundColor:
                                                    MoxtonColors.textSecondary,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal:
                                                          MoxtonSpacing.iconGap,
                                                    ),
                                              ),
                                              onPressed: () =>
                                                  _editAsset(asset),
                                              child: Text(tr('edit')),
                                            ),
                                            TextButton(
                                              style: TextButton.styleFrom(
                                                foregroundColor:
                                                    MoxtonColors.error,
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                      horizontal:
                                                          MoxtonSpacing.iconGap,
                                                    ),
                                              ),
                                              onPressed: () =>
                                                  _deleteAsset(asset),
                                              child: Text(tr('delete')),
                                            ),
                                          ],
                                        ],
                                      ),
                                  ],
                                ),
                              );
                            }(),
                        ],
                      ),
                  ] else ...[
                    () {
                      final flockCount = _flocks.length;
                      final totalHead = _flocks.fold<int>(
                        0,
                        (sum, flock) =>
                            sum + ((flock['quantity'] as num?)?.toInt() ?? 0),
                      );
                      final whpCount = _flocks
                          .where((flock) => flock['in_withholding'] == true)
                          .length;
                      return MoxtonSectionTitle(
                        title: whpCount > 0
                            ? tr('livestockSummaryWithWhp', {
                                'flocks': flockCount,
                                'head': totalHead,
                                'whp': whpCount,
                              })
                            : tr('livestockSummary', {
                                'flocks': flockCount,
                                'head': totalHead,
                              }),
                        trailing: _canOperate
                            ? OutlinedButton.icon(
                                key: const ValueKey(
                                  'inventory-apply-entry-btn',
                                ),
                                onPressed: () => showInventoryApplicationSheet(
                                  context,
                                  ref,
                                  scope,
                                ),
                                icon: const Icon(Icons.medication_outlined),
                                label: Text(tr('inventoryApply')),
                              )
                            : null,
                      );
                    }(),
                    const SizedBox(height: MoxtonSpacing.tight),
                    if (_flocks.isEmpty)
                      RanchEmptyState(
                        title: tr('livestock'),
                        icon: Icons.pets_outlined,
                      )
                    else
                      MoxtonFlatSection(
                        children: [
                          for (final flock in _flocks)
                            () {
                              final zoneId = flock['zone_id'] as String?;
                              final zoneIds = _zones
                                  .map((zone) => zone['id'] as String)
                                  .toList(growable: false);
                              final entName =
                                  _enterprises
                                          .where(
                                            (value) =>
                                                value['id'] ==
                                                flock['enterprise_id'],
                                          )
                                          .firstOrNull?['name']
                                      as String?;
                              final number =
                                  (flock['number'] as String?)?.trim() ?? '';
                              final subParts = <String>[
                                if (number.isNotEmpty) number,
                                _speciesLabel(flock['species']),
                                if (entName != null && entName.isNotEmpty)
                                  entName,
                              ];
                              return InkWell(
                                onTap: _canRead
                                    ? () => _showMovements(flock)
                                    : null,
                                child: Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    MoxtonSpacing.card,
                                    MoxtonSpacing.tight,
                                    MoxtonSpacing.card,
                                    MoxtonSpacing.tight,
                                  ),
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.center,
                                    children: [
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.stretch,
                                          children: [
                                            Row(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.center,
                                              children: [
                                                Icon(
                                                  flock['species'] == 'CATTLE'
                                                      ? Icons
                                                            .agriculture_outlined
                                                      : Icons.pets_outlined,
                                                  color: MoxtonColors
                                                      .textSecondary,
                                                  size: MoxtonIconSize.regular,
                                                ),
                                                const SizedBox(
                                                  width: MoxtonSpacing.iconGap,
                                                ),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        flock['name']
                                                                as String? ??
                                                            '',
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: Theme.of(
                                                          context,
                                                        ).textTheme.titleMedium,
                                                      ),
                                                      if (subParts
                                                          .isNotEmpty) ...[
                                                        const SizedBox(
                                                          height: 2,
                                                        ),
                                                        Text(
                                                          subParts.join(' · '),
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: Theme.of(
                                                            context,
                                                          ).textTheme.bodySmall,
                                                        ),
                                                      ],
                                                    ],
                                                  ),
                                                ),
                                                const SizedBox(
                                                  width: MoxtonSpacing.tight,
                                                ),
                                                MoxtonMeasurement(
                                                  '${flock['quantity'] ?? '—'}',
                                                  unit: tr('mapHeadUnit'),
                                                ),
                                              ],
                                            ),
                                            if (flock['in_withholding'] ==
                                                true) ...[
                                              const SizedBox(
                                                height: MoxtonSpacing.iconGap,
                                              ),
                                              Align(
                                                alignment: AlignmentDirectional
                                                    .centerStart,
                                                child: MoxtonStatusBadge(
                                                  label: tr('withholdingBadge', {
                                                    'date': formatWithholdingDate(
                                                      context,
                                                      flock['withholding_until'],
                                                    ),
                                                  }),
                                                  color: MoxtonColors.error,
                                                  icon: Icons
                                                      .warning_amber_rounded,
                                                ),
                                              ),
                                            ],
                                            Align(
                                              alignment: AlignmentDirectional
                                                  .centerStart,
                                              child: MoxtonZoneBadge(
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
                                                    : () =>
                                                          _openZoneMap(zoneId),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                      if (_canRead) ...[
                                        const SizedBox(
                                          width: MoxtonSpacing.iconGap,
                                        ),
                                        const Icon(
                                          Icons.chevron_right,
                                          size: MoxtonIconSize.regular,
                                          color: MoxtonColors.textMuted,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              );
                            }(),
                        ],
                      ),
                    MlaMarketSection(
                      scope: scope,
                      topSpacing: MoxtonSpacing.section,
                      bottomSpacing: 0,
                    ),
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
    _existingPhotos.addAll(
      (asset?['photos'] as List? ?? const [])
          .map(photoObjectKey)
          .whereType<String>(),
    );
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
            MoxtonSectionTitle(title: tr('assetSectionBasic')),
            const SizedBox(height: MoxtonSpacing.tight),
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
                counterText: '',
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
              onChanged: (value) => setState(() => _group = value ?? _group),
            ),
            const SizedBox(height: MoxtonSpacing.tight),
            TextField(
              controller: _subtype,
              maxLength: 40,
              decoration: InputDecoration(
                labelText: tr('assetSubType'),
                counterText: '',
              ),
            ),
            const SizedBox(height: MoxtonSpacing.tight),
            TextField(
              controller: _identifier,
              maxLength: 64,
              decoration: InputDecoration(
                labelText: tr('identifier'),
                counterText: '',
              ),
            ),
            const SizedBox(height: MoxtonSpacing.section),
            const Divider(),
            const SizedBox(height: MoxtonSpacing.section),

            // 2. 位置与状态
            MoxtonSectionTitle(title: tr('assetSectionLocationStatus')),
            const SizedBox(height: MoxtonSpacing.tight),
            MoxtonSelectField<String>(
              label: tr('zone'),
              hint: tr('unassigned'),
              value: _zoneId,
              items: [for (final zone in widget.zones) zone['id'] as String],
              itemLabel: (id) =>
                  widget.zones.where((z) => z['id'] == id).firstOrNull?['name']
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
              items: const ['ACTIVE', 'MAINTENANCE', 'BROKEN', 'DISPOSED'],
              itemLabel: (value) => tr('assetStatus_$value'),
              onChanged: (value) => setState(() => _status = value ?? _status),
            ),
            const SizedBox(height: MoxtonSpacing.section),
            const Divider(),
            const SizedBox(height: MoxtonSpacing.section),

            // 3. 计量与成本
            MoxtonSectionTitle(title: tr('assetSectionMeterCost')),
            const SizedBox(height: MoxtonSpacing.tight),
            MoxtonSelectField<String>(
              label: tr('meterType'),
              value: _meter,
              items: const ['NONE', 'KM', 'HOURS'],
              itemLabel: (value) => tr('meterType_$value'),
              onChanged: (value) => setState(() => _meter = value ?? _meter),
            ),
            const SizedBox(height: MoxtonSpacing.tight),
            TextField(
              controller: _reading,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              style: Theme.of(
                context,
              ).textTheme.bodyLarge?.copyWith(fontFeatures: MoxtonType.figures),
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
                decoration: InputDecoration(labelText: tr('purchaseCost')),
              ),
            ],
            const SizedBox(height: MoxtonSpacing.section),
            const Divider(),
            const SizedBox(height: MoxtonSpacing.section),

            // 4. 资产照片
            KeyedSubtree(
              key: const ValueKey('asset-form-photos-section'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MoxtonSectionTitle(
                    title: tr('assetSectionPhotos'),
                    trailing: totalPhotos > 0
                        ? Text(
                            tr('assetPhotoCount', {'count': totalPhotos}),
                            style: Theme.of(context).textTheme.labelMedium
                                ?.copyWith(
                                  color: MoxtonColors.textSecondary,
                                  fontFeatures: MoxtonType.figures,
                                ),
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
                          scope: widget.scope,
                          assetId:
                              _createdAssetId ?? widget.asset?['id'] as String?,
                          isRemote: isRemote,
                          value: value,
                          badgeLabel: tr('assetPhotoPendingTag'),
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

class _AssetImage extends StatelessWidget {
  const _AssetImage({
    required this.scope,
    required this.assetId,
    required this.value,
    required this.placeholder,
    this.variant = PhotoVariant.original,
    this.fit = BoxFit.cover,
    this.allowNetwork = true,
  });
  final RanchScope scope;
  final String? assetId;
  final String value;
  final Widget placeholder;
  final PhotoVariant variant;
  final BoxFit fit;
  final bool allowNetwork;

  @override
  Widget build(BuildContext context) {
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return allowNetwork
          ? Image.network(
              value,
              fit: fit,
              errorBuilder: (_, _, _) => placeholder,
            )
          : placeholder;
    }
    if (assetId == null ||
        !value.startsWith('verified/fixed-assets/$assetId/')) {
      return placeholder;
    }
    return PrivatePhoto(
      scope: scope,
      objectKey: value,
      variant: variant,
      fit: fit,
      placeholder: placeholder,
      allowNetwork: allowNetwork,
    );
  }
}

class _AssetPhotoTile extends StatelessWidget {
  const _AssetPhotoTile({
    required this.scope,
    required this.assetId,
    required this.isRemote,
    required this.value,
    required this.badgeLabel,
    required this.removeTooltip,
    required this.enabled,
    required this.onRemove,
    super.key,
  });

  final RanchScope scope;
  final String? assetId;
  final bool isRemote;
  final String value;
  final String badgeLabel;
  final String removeTooltip;
  final bool enabled;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) {
    final preview = isRemote
        ? _AssetImage(
            scope: scope,
            assetId: assetId,
            value: value,
            allowNetwork: enabled && ModalRoute.isCurrentOf(context) != false,
            placeholder: _placeholder(context),
          )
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
            if (!isRemote)
              Positioned(
                left: MoxtonSpacing.inline,
                bottom: 4,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 6,
                    vertical: 2,
                  ),
                  decoration: BoxDecoration(
                    color: MoxtonColors.overlay,
                    borderRadius: BorderRadius.circular(MoxtonRadius.label),
                  ),
                  child: Text(
                    badgeLabel,
                    style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: MoxtonColors.accentBright,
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

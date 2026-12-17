import 'dart:convert';
import 'package:drift/drift.dart' show BooleanExpressionOperators;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_device_api/ranch_device_api.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'device_binding.dart';
import 'identity_pages.dart';
import 'ranch_pages.dart';

class RanchDeviceManagementPage extends ConsumerStatefulWidget {
  const RanchDeviceManagementPage({
    required this.scope,
    required this.sn,
    this.moveZone = false,
    this.camera = false,
    this.productType,
    super.key,
  });
  final RanchScope scope;
  final String sn;
  final bool moveZone, camera;
  final DeviceProductType? productType;
  @override
  ConsumerState<RanchDeviceManagementPage> createState() =>
      _DeviceManagementState();
}

class _DeviceManagementState extends ConsumerState<RanchDeviceManagementPage> {
  final _name = TextEditingController();
  String? _zone, _id;
  MoxtonFailureNotice? _error;
  bool _busy = false, _active = true;
  late DeviceProductType _productType;
  List<LocalZone> _zones = [];
  @override
  void initState() {
    super.initState();
    _productType =
        widget.productType ??
        (widget.camera
            ? DeviceProductType.aiCamera
            : DeviceProductType.woolAnalyzer);
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  bool get allowed =>
      ref.read(ranchAuthSessionProvider)?.userId == widget.scope.userId &&
      ref
          .read(ranchMembershipsProvider)
          .any((r) => r.id == widget.scope.ranchId && r.role.canManageDevices);
  Future<void> _load() async {
    final db = ref.read(ranchDatabaseProvider);
    final device = await findCachedDeviceRecord(
      database: db,
      scope: widget.scope,
      sn: widget.sn,
    );
    final localRow =
        await (db.select(db.localDevices)..where(
              (r) =>
                  r.accountId.equals(widget.scope.userId) &
                  r.ranchId.equals(widget.scope.ranchId) &
                  r.deviceSn.equals(widget.sn),
            ))
            .getSingleOrNull();
    final zones =
        await (db.select(db.localZones)..where(
              (r) =>
                  r.accountId.equals(widget.scope.userId) &
                  r.ranchId.equals(widget.scope.ranchId),
            ))
            .get();
    final rawType =
        (device?['product_type'] as String?) ?? localRow?.productType;
    final resolvedType = switch (rawType) {
      'ai_camera' => DeviceProductType.aiCamera,
      'rfid_printer' => DeviceProductType.rfidPrinter,
      'wool_analyzer' => DeviceProductType.woolAnalyzer,
      _ => _productType,
    };
    if (!mounted) return;
    setState(() {
      _id = device?['id'] as String?;
      _productType = resolvedType;
      _name.text = (device?['name'] as String?) ?? localRow?.name ?? widget.sn;
      _zone = (device?['zone_id'] as String?) ?? localRow?.zoneId;
      _active =
          ((device?['status'] as String?) ?? localRow?.status) != 'inactive';
      _zones = zones;
    });
  }

  Future<void> _save() async {
    if (!allowed || _name.text.trim().isEmpty) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final db = ref.read(ranchDatabaseProvider),
          client = ref.read(cloudHttpClientProvider);
      final engine = CloudWoolSyncEngine(
        database: db,
        client: client,
        isAuthorized: (_) => allowed && ref.read(ranchCloudAuthorizedProvider),
      );
      if (_id == null) {
        await bindDeviceBySn(
          database: db,
          client: client,
          scope: widget.scope,
          sn: widget.sn,
          productType: _productType,
          name: _name.text.trim(),
          zoneId: _zone,
          isAuthorized: allowed && ref.read(ranchCloudAuthorizedProvider),
        );
      } else if (isMockDeviceId(_id)) {
        await updateMockDeviceLocally(
          database: db,
          scope: widget.scope,
          sn: widget.sn,
          name: widget.moveZone ? null : _name.text.trim(),
          zoneId: _zone,
          status: widget.moveZone ? null : (_active ? 'active' : 'inactive'),
        );
      } else {
        await client.request(
          'PATCH',
          '/ranches/${widget.scope.ranchId}/devices/$_id',
          scope: widget.scope,
          body: widget.moveZone
              ? {'zone_id': _zone}
              : {
                  'name': _name.text.trim(),
                  'zone_id': _zone,
                  'status': _active ? 'active' : 'inactive',
                },
        );
        await engine.refreshDevices(widget.scope);
        await db.resumeCloudTasks(widget.scope);
      }
      if (mounted) Navigator.pop(context, true);
    } on RanchFailure catch (e) {
      if (mounted) {
        setState(
          () => _error = e.code == 'DEVICE_CLAIM_CONFLICT'
              ? MoxtonFailureNotice(
                  RanchStrings.of(context).text('addDeviceConflict'),
                )
              : identityFailure(context, e),
        );
      }
    } catch (e) {
      if (mounted) setState(() => _error = identityFailure(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    return IdentityScaffold(
      title: strings.text(
        widget.moveZone
            ? 'homeMoveZone'
            : widget.camera
            ? 'cameraManage'
            : 'deviceManage',
      ),
      busy: _busy,
      error: _error,
      onDismiss: () => setState(() => _error = null),
      children: [
        Text(widget.sn, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: MoxtonSpacing.regular),
        if (widget.moveZone && _id != null)
          Text(_name.text)
        else
          TextField(
            controller: _name,
            onChanged: (_) {
              if (_error != null) setState(() => _error = null);
            },
            enabled: allowed && !_busy,
            maxLength: 100,
            decoration: InputDecoration(
              labelText: strings.text('deviceName'),
              counterText: '',
            ),
          ),
        const SizedBox(height: MoxtonSpacing.tight),
        DropdownButtonFormField<String>(
          key: ValueKey(_id),
          isExpanded: true,
          initialValue: _zone,
          decoration: InputDecoration(labelText: strings.text('deviceZone')),
          items: [
            DropdownMenuItem(value: null, child: Text(strings.text('noZone'))),
            for (final z in _zones)
              DropdownMenuItem(value: z.zoneId, child: Text(z.name)),
          ],
          onChanged: allowed && !_busy
              ? (v) => setState(() {
                  _zone = v;
                  _error = null;
                })
              : null,
        ),
        if (_id == null) ...[
          const SizedBox(height: MoxtonSpacing.regular),
          Text(
            strings.text('deviceBindHint'),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ] else if (!widget.moveZone)
          SwitchListTile(
            title: Text(strings.text('deviceActive')),
            value: _active,
            onChanged: allowed && !_busy
                ? (v) => setState(() {
                    _active = v;
                    _error = null;
                  })
                : null,
          ),
        const SizedBox(height: MoxtonSpacing.section),
        MoxtonButton(
          loading: _busy,
          onPressed: allowed && !_busy ? _save : null,
          label: strings.text(_id == null ? 'deviceClaim' : 'save'),
        ),
        if (!widget.camera) ...[
          const SizedBox(height: MoxtonSpacing.tight),
          Text(
            strings.text('deviceOfflineSyncHint'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}

class RanchCloudQueuePage extends ConsumerWidget {
  const RanchCloudQueuePage({required this.scope, super.key});
  final RanchScope scope;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final db = ref.watch(ranchDatabaseProvider),
        strings = RanchStrings.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(strings.text('cloudQueue'))),
      body: StreamBuilder(
        stream: db
            .customSelect(
              'SELECT 1',
              readsFrom: {db.cloudQueue, db.contractCache},
            )
            .watch(),
        builder: (context, snapshot) => FutureBuilder(
          future: db.cloudTasks(scope),
          builder: (context, tasks) {
            final items = tasks.data ?? <CloudQueueData>[];
            final hasRetryable = items.any((task) => task.status != 'synced');
            return ListView(
              padding: MoxtonSpacing.pageInsets(context),
              children: [
                if (hasRetryable) _QueueRetryButton(scope: scope),
                for (final (index, task) in items.indexed) ...[
                  if (index > 0) const SizedBox(height: MoxtonSpacing.tight),
                  MoxtonCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: double.infinity,
                          child: Wrap(
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: MoxtonSpacing.tight,
                            runSpacing: MoxtonSpacing.inline,
                            children: [
                              MoxtonStatusBadge(
                                label: strings.text(
                                  'cloudState_${task.status}',
                                ),
                                color: switch (task.status) {
                                  'synced' => MoxtonColors.success,
                                  'conflict' ||
                                  'blocked' => MoxtonColors.warning,
                                  'failed' => MoxtonColors.error,
                                  _ => MoxtonColors.textSecondary,
                                },
                              ),
                              Text(
                                _shortRecordRef(task.recordId),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                        if (task.errorCode != null) ...[
                          const SizedBox(height: MoxtonSpacing.tight),
                          Text(
                            _friendlyCloudError(strings, task.errorCode!),
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: MoxtonColors.error),
                          ),
                        ],
                        if (task.status == 'conflict')
                          FutureBuilder(
                            future: db.readCloudCache(
                              scope,
                              'conflict:${task.recordId}',
                            ),
                            builder: (context, evidence) => ExpansionTile(
                              title: Text(strings.text('conflictDetails')),
                              children: [
                                SelectableText(
                                  const JsonEncoder.withIndent(
                                    '  ',
                                  ).convert(evidence.data),
                                ),
                                Text(strings.text('conflictKeepBoth')),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                ],
                if (items.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: MoxtonSpacing.section),
                    child: RanchEmptyState(
                      title: strings.text('cloudQueueEmpty'),
                      icon: Icons.cloud_done_outlined,
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }
}

String _shortRecordRef(String id) =>
    id.length <= 12 ? id : '#${id.substring(0, 8)}';

String _friendlyCloudError(RanchStrings strings, String code) {
  final upper = code.toUpperCase();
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
      upper.contains('FORBIDDEN')) {
    return strings.text('cloudErrorAuth');
  }
  return '${strings.text('cloudErrorGeneric')} ($code)';
}

class _QueueRetryButton extends ConsumerStatefulWidget {
  const _QueueRetryButton({required this.scope});
  final RanchScope scope;
  @override
  ConsumerState<_QueueRetryButton> createState() => _QueueRetryState();
}

class _QueueRetryState extends ConsumerState<_QueueRetryButton> {
  bool _busy = false;
  bool get allowed =>
      ref.read(ranchCloudAuthorizedProvider) &&
      ref.read(ranchAuthSessionProvider)?.userId == widget.scope.userId &&
      !ref.read(ranchCloudPausedRanchesProvider).contains(widget.scope) &&
      ref
          .read(ranchMembershipsProvider)
          .any((m) => m.id == widget.scope.ranchId && m.role.canImport);
  Future<void> _retry() async {
    if (_busy || !allowed) return;
    setState(() => _busy = true);
    try {
      final db = ref.read(ranchDatabaseProvider);
      await db.resumeCloudTasks(widget.scope, includeFailures: true);
      await CloudWoolSyncEngine(
        database: db,
        client: ref.read(cloudHttpClientProvider),
        isAuthorized: (_) => allowed,
      ).run(widget.scope);
    } catch (e) {
      if (mounted) {
        identityMessage(
          context,
          identityFailureText(context, e),
          type: MoxtonToastType.error,
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(ranchAuthSessionProvider);
    ref.watch(ranchMembershipsProvider);
    ref.watch(ranchCloudPausedRanchesProvider);
    return allowed
        ? Padding(
            padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _retry,
              icon: const Icon(Icons.refresh),
              label: Text(RanchStrings.of(context).text('cloudRetry')),
            ),
          )
        : const SizedBox.shrink();
  }
}

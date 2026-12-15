import 'dart:convert';
import 'package:drift/drift.dart' show BooleanExpressionOperators;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'identity_pages.dart';
import 'ranch_pages.dart';

class RanchDeviceManagementPage extends ConsumerStatefulWidget {
  const RanchDeviceManagementPage({
    required this.scope,
    required this.sn,
    this.moveZone = false,
    this.camera = false,
    super.key,
  });
  final RanchScope scope;
  final String sn;
  final bool moveZone, camera;
  @override
  ConsumerState<RanchDeviceManagementPage> createState() =>
      _DeviceManagementState();
}

class _DeviceManagementState extends ConsumerState<RanchDeviceManagementPage> {
  final _name = TextEditingController(), _proof = TextEditingController();
  String? _zone, _id, _error;
  bool _busy = false, _active = true;
  List<LocalZone> _zones = [];
  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _name.dispose();
    _proof.dispose();
    super.dispose();
  }

  bool get allowed =>
      ref.read(ranchAuthSessionProvider)?.userId == widget.scope.userId &&
      ref
          .read(ranchMembershipsProvider)
          .any((r) => r.id == widget.scope.ranchId && r.role.canManageDevices);
  Future<void> _load() async {
    final db = ref.read(ranchDatabaseProvider);
    final cached = await db.readCloudCache(widget.scope, 'cloud:devices');
    final device = (cached is List ? cached : const [])
        .cast<Map<String, dynamic>>()
        .where((d) => d['device_sn'] == widget.sn)
        .firstOrNull;
    final zones =
        await (db.select(db.localZones)..where(
              (r) =>
                  r.accountId.equals(widget.scope.userId) &
                  r.ranchId.equals(widget.scope.ranchId),
            ))
            .get();
    if (!mounted) return;
    setState(() {
      _id = device?['id'] as String?;
      _name.text = device?['name'] as String? ?? widget.sn;
      _zone = device?['zone_id'] as String?;
      _active = device?['status'] != 'inactive';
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
        if (widget.camera) {
          await client.request(
            'POST',
            '/ranches/${widget.scope.ranchId}/devices',
            scope: widget.scope,
            body: {
              'device_sn': widget.sn,
              'name': _name.text.trim(),
              'product_type': 'ai_camera',
              'zone_id': _zone,
              'claim_proof': _proof.text.trim(),
            },
          );
        } else {
          await engine.submitClaim(
            widget.scope,
            sn: widget.sn,
            name: _name.text.trim(),
            proof: _proof.text.trim(),
            zoneId: _zone,
          );
        }
        _proof.clear();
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
      }
      await engine.refreshDevices(widget.scope);
      await db.resumeCloudTasks(widget.scope);
      if (mounted) Navigator.pop(context, true);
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
      children: [
        Text(widget.sn, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: MoxtonSpacing.regular),
        if (widget.moveZone && _id != null)
          Text(_name.text)
        else
          TextField(
            controller: _name,
            enabled: allowed && !_busy,
            maxLength: 100,
            decoration: InputDecoration(labelText: strings.text('deviceName')),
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
              ? (v) => setState(() => _zone = v)
              : null,
        ),
        if (_id == null) ...[
          const SizedBox(height: MoxtonSpacing.regular),
          Text(strings.text('claimExplanation')),
          TextField(
            controller: _proof,
            enabled: allowed && !_busy,
            obscureText: true,
            enableSuggestions: false,
            autocorrect: false,
            decoration: InputDecoration(labelText: strings.text('claimProof')),
          ),
        ] else if (!widget.moveZone)
          SwitchListTile(
            title: Text(strings.text('deviceActive')),
            value: _active,
            onChanged: allowed && !_busy
                ? (v) => setState(() => _active = v)
                : null,
          ),
        const SizedBox(height: MoxtonSpacing.section),
        FilledButton(
          onPressed: allowed && !_busy ? _save : null,
          child: Text(strings.text(_id == null ? 'deviceClaim' : 'save')),
        ),
        if (!widget.camera) Text(strings.text('claimOfflineQueue')),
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
          builder: (context, tasks) => ListView(
            padding: MoxtonSpacing.pageInsets(context),
            children: [
              _QueueRetryButton(scope: scope),
              for (final (index, task)
                  in (tasks.data ?? <CloudQueueData>[]).indexed) ...[
                if (index > 0) const SizedBox(height: MoxtonSpacing.tight),
                MoxtonCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      MoxtonStatusBadge(
                        label: strings.text('cloudState_${task.status}'),
                        color: switch (task.status) {
                          'synced' => MoxtonColors.success,
                          'conflict' || 'blocked' => MoxtonColors.warning,
                          _ => MoxtonColors.textSecondary,
                        },
                      ),
                      const SizedBox(height: MoxtonSpacing.tight),
                      Text(
                        task.recordId,
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: MoxtonColors.textPrimary,
                        ),
                      ),
                      if (task.errorCode != null) ...[
                        const SizedBox(height: MoxtonSpacing.tight),
                        Text(
                          task.errorCode!,
                          style: Theme.of(context).textTheme.bodySmall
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
              if ((tasks.data ?? []).isEmpty)
                RanchEmptyState(
                  title: strings.text('cloudQueueEmpty'),
                  icon: Icons.cloud_done_outlined,
                ),
            ],
          ),
        ),
      ),
    );
  }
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
      if (mounted) identityMessage(context, identityFailure(context, e));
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

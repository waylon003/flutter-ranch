import 'dart:convert';
import 'dart:math' as math;

import 'package:ranch_core/ranch_core.dart';

import 'batch_attribution.dart';
import 'cloud_store.dart';
import 'ranch_database.dart';

class CloudSyncProgress {
  const CloudSyncProgress({
    this.awaitingChoice = 0,
    this.synced = 0,
    this.conflicts = 0,
    this.blocked = 0,
  });
  final int awaitingChoice;
  final int synced;
  final int conflicts;
  final int blocked;
}

class CloudWoolSyncEngine {
  CloudWoolSyncEngine({
    required this.database,
    required this.client,
    required this.isAuthorized,
    DeviceClaimProofStore? claims,
  }) : claims = claims ?? DeviceClaimProofStore();
  final RanchDatabase database;
  final CloudHttpClient client;
  final bool Function(RanchScope) isAuthorized;
  final DeviceClaimProofStore claims;
  final Set<RanchScope> _running = {};

  String _root(RanchScope scope) =>
      '/ranches/${Uri.encodeComponent(scope.ranchId)}';
  Map<String, dynamic> _object(String body) =>
      jsonDecode(body) as Map<String, dynamic>;

  void _checkDeviceScope(RanchScope scope, Map<String, dynamic> device) {
    if (device.containsKey('ranch_id') && device['ranch_id'] != scope.ranchId) {
      throw const RanchFailure(
        FailureKind.forbidden,
        code: 'CLOUD_SCOPE_MISMATCH',
      );
    }
  }

  Future<List<Map<String, dynamic>>> refreshDevices(RanchScope scope) async {
    final response = await client.request(
      'GET',
      '${_root(scope)}/devices',
      scope: scope,
    );
    final devices = (jsonDecode(response.body) as List)
        .cast<Map<String, dynamic>>();
    for (final device in devices) {
      _checkDeviceScope(scope, device);
    }
    await database.cacheDevices(scope, devices);
    return devices;
  }

  Future<void> submitClaim(
    RanchScope scope, {
    required String sn,
    required String name,
    required String proof,
    String? zoneId,
  }) async {
    if (!isAuthorized(scope)) {
      throw const RanchFailure(FailureKind.unauthorized);
    }
    if (proof == sn || !proof.contains('.') || proof.length < 32) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'DEVICE_CLAIM_REQUIRED',
      );
    }
    await claims.write(scope, sn, proof);
    await database.putCloudCache(scope, 'claim-context:$sn', {
      'name': name,
      'zone_id': ?zoneId,
    });
    await _claim(scope, sn, proof);
    await _resumeClaimTasks(scope, {sn});
    await database.resumeCloudTasks(scope);
  }

  Future<void> _resumeClaimTasks(
    RanchScope scope,
    Set<String> confirmed,
  ) async {
    for (final task in await database.cloudTasks(scope)) {
      if (task.errorCode != 'DEVICE_CLAIM_REQUIRED' &&
          task.errorCode != 'DEVICE_CLAIM_CONFLICT') {
        continue;
      }
      final record = await database.readRecord(scope, task.recordId);
      if (record != null &&
          (confirmed.contains(record.deviceSn) ||
              task.status == 'blocked' &&
                  task.errorCode == 'DEVICE_CLAIM_REQUIRED' &&
                  await claims.read(scope, record.deviceSn) != null)) {
        await database.updateCloudTask(
          scope,
          task.recordId,
          status: 'pending',
          attempts: 0,
        );
      }
    }
  }

  Future<Map<String, dynamic>> _claim(
    RanchScope scope,
    String sn,
    String proof,
  ) async {
    final cached = await database.readCloudCache(scope, 'claim-context:$sn');
    final context = cached is Map ? cached : const {};
    final response = await client.request(
      'POST',
      '${_root(scope)}/devices',
      scope: scope,
      body: {
        'device_sn': sn,
        'product_type': 'wool_analyzer',
        'name': context['name'] ?? sn,
        'claim_proof': proof,
        if (context.containsKey('zone_id')) 'zone_id': context['zone_id'],
      },
    );
    final device = _object(response.body);
    _checkDeviceScope(scope, device);
    await claims.delete(scope, sn);
    final existing = await database.readCloudCache(scope, 'cloud:devices');
    final devices = existing is List
        ? existing.cast<Map<String, dynamic>>()
        : <Map<String, dynamic>>[];
    await database.cacheDevices(scope, [
      ...devices.where((d) => d['device_sn'] != sn),
      device,
    ]);
    return device;
  }

  Future<BatchOptions> _refreshOptions(RanchScope scope) async {
    final data = await fetchBatchOptions(client, scope);
    final options = BatchOptions(data.flocks, data.zones);
    await database.transaction(() async {
      await database.putCloudCache(scope, 'cloud:flocks', data.flocks);
      await database.putCloudCache(scope, 'cloud:zones', data.zones);
    });
    return options;
  }

  Future<CloudSyncProgress> run(RanchScope scope, {DateTime? now}) async {
    if (!isAuthorized(scope) || !_running.add(scope)) {
      return const CloudSyncProgress();
    }
    var synced = 0, conflicts = 0, blocked = 0;
    final clock = now ?? DateTime.now().toUtc();
    try {
      final devices = await refreshDevices(scope);
      final bySn = {for (final d in devices) d['device_sn'] as String: d};
      await _resumeClaimTasks(scope, bySn.keys.toSet());
      final resolved = <String, String>{};
      final paused = <String>{};
      BatchOptions? options;
      for (final task in await database.cloudTasks(scope, status: 'pending')) {
        if (!isAuthorized(scope)) break;
        if (task.nextAttemptAt?.isAfter(clock) == true) continue;
        final local = await database.readRecord(scope, task.recordId);
        if (local == null || local.isArchived) continue;
        final key = '${local.deviceSn}:${local.batchId}';
        if (paused.contains(key)) continue;
        var resolving = false;
        try {
          var device = bySn[local.deviceSn];
          if (device == null) {
            final proof = await claims.read(scope, local.deviceSn);
            if (proof == null) {
              throw const RanchFailure(
                FailureKind.validation,
                code: 'DEVICE_CLAIM_REQUIRED',
              );
            }
            device = await _claim(scope, local.deviceSn, proof);
            bySn[local.deviceSn] = device;
          }
          if (device['status'] != 'active') {
            throw const RanchFailure(
              FailureKind.forbidden,
              code: 'DEVICE_INACTIVE',
            );
          }
          var cloudId = resolved[key];
          if (cloudId == null) {
            final batch = await database.sourceBatch(
              scope,
              local.deviceSn,
              local.batchId,
            );
            var choice = const BatchDecision(ready: true);
            if (batch?.cloudBatchId == null) {
              choice = await database.batchDecision(
                scope,
                local.deviceSn,
                local.batchId,
              );
              if (choice.ready == null) {
                options ??= await _refreshOptions(scope);
                choice = await database.prepareBatch(
                  scope,
                  local.deviceSn,
                  local.batchId,
                  empty: options.isEmpty,
                );
              }
              if (choice.ready != true) {
                paused.add(key);
                continue;
              }
            }
            if (!isAuthorized(scope)) break;
            resolving = true;
            final response = await client.request(
              'POST',
              '${_root(scope)}/wool-batches',
              scope: scope,
              body: {
                'device_id': device['id'],
                'source_batch_id': local.batchId,
                'name': local.batchName,
                ...choice.references,
              },
            );
            final remote = _object(response.body);
            cloudId = remote['id'] as String;
            resolving = false;
            _checkDeviceScope(scope, remote);
            if ((remote.containsKey('device_id') &&
                    remote['device_id'] != device['id']) ||
                (remote.containsKey('source_batch_id') &&
                    remote['source_batch_id'] != local.batchId)) {
              throw const RanchFailure(
                FailureKind.forbidden,
                code: 'CLOUD_SCOPE_MISMATCH',
              );
            }
            await database.confirmBatch(
              scope,
              local.deviceSn,
              local.batchId,
              remote,
            );
            resolved[key] = cloudId;
          }
          if (!isAuthorized(scope)) break;
          final response = await client.request(
            'POST',
            '${_root(scope)}/wool-records:ingest',
            scope: scope,
            body: {
              'items': [
                {
                  'device_id': device['id'],
                  'cloud_batch_id': cloudId,
                  'record': local.record,
                  'availability': {
                    'original_count': local.originalCount,
                    'details_available': local.detailsAvailable,
                  },
                },
              ],
            },
          );
          final results = _object(response.body)['items'] as List;
          final result = results
              .cast<Map<String, dynamic>>()
              .where((r) => r['record_id'] == local.recordId)
              .single;
          if (result['status'] == 'successful' ||
              result['status'] == 'duplicate') {
            await database.markCloudSynced(scope, local.recordId);
            await database.putCloudCache(
              scope,
              'cloud:receipt:${local.recordId}',
              result,
            );
            synced++;
          } else {
            final error = result['error'] as Map<String, dynamic>? ?? const {};
            throw RanchFailure(
              error['code'] == 'RECORD_CONFLICT' ||
                      error['code'] == 'BATCH_CONTEXT_CONFLICT'
                  ? FailureKind.conflict
                  : FailureKind.validation,
              code: error['code'] as String? ?? 'INGEST_REJECTED',
              message: error['message'] as String?,
            );
          }
        } on RanchFailure catch (failure) {
          final contextError =
              resolving &&
              (failure.code == 'BATCH_CONTEXT_INVALID' ||
                  failure.code == 'BATCH_CONTEXT_CONFLICT');
          if (contextError) {
            paused.add(key);
            if (failure.code == 'BATCH_CONTEXT_INVALID') {
              await database.pauseBatch(
                scope,
                local.deviceSn,
                local.batchId,
                failure.code!,
              );
              try {
                options = await _refreshOptions(scope);
              } on RanchFailure {
                /* 离线仍可跳过 */
              }
              blocked++;
              continue;
            }
          }
          final conflict = failure.kind == FailureKind.conflict;
          final permanent =
              conflict ||
              const {
                FailureKind.unauthorized,
                FailureKind.forbidden,
                FailureKind.validation,
              }.contains(failure.kind);
          final attempts = task.attempts + 1;
          final status = conflict
              ? 'conflict'
              : permanent || attempts >= 5
              ? 'blocked'
              : 'pending';
          final code =
              failure.code ??
              (failure.kind == FailureKind.unauthorized
                  ? 'UNAUTHORIZED'
                  : failure.kind.name);
          await database.transaction(() async {
            if (contextError) {
              await database.pauseBatch(
                scope,
                local.deviceSn,
                local.batchId,
                code,
              );
            }
            await database.updateCloudTask(
              scope,
              task.recordId,
              status: status,
              code: code,
              attempts: attempts,
              retryAt: permanent
                  ? null
                  : clock.add(
                      Duration(seconds: math.min(300, 5 * (1 << attempts))),
                    ),
            );
            if (conflict) {
              await database.putCloudCache(scope, 'conflict:${task.recordId}', {
                'code': code,
                'record_id': task.recordId,
                'local_record': local.record,
                'device_sn': local.deviceSn,
                'source_batch_id': local.batchId,
                'message': failure.message,
                'detected_at': clock.toIso8601String(),
              });
              conflicts++;
            } else if (status == 'blocked') {
              blocked++;
            }
          });
          if (failure.kind == FailureKind.unauthorized ||
              failure.kind == FailureKind.forbidden) {
            break;
          }
        }
      }
      return CloudSyncProgress(
        awaitingChoice: paused.length,
        synced: synced,
        conflicts: conflicts,
        blocked: blocked,
      );
    } finally {
      _running.remove(scope);
    }
  }
}

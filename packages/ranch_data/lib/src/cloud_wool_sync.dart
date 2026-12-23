import 'dart:convert';
import 'dart:math' as math;

import 'package:ranch_core/ranch_core.dart';

import 'batch_attribution.dart';
import 'board_import.dart';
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

class _ReadyRecordUpload {
  const _ReadyRecordUpload(
    this.task,
    this.local,
    this.deviceId,
    this.cloudBatchId,
  );
  final CloudQueueData task;
  final LocalWoolRecord local;
  final String deviceId;
  final String cloudBatchId;
  Map<String, dynamic> get item => {
    'device_id': deviceId,
    'cloud_batch_id': cloudBatchId,
    'record': local.record,
    'availability': {
      'original_count': local.originalCount,
      'details_available': local.detailsAvailable,
    },
  };
}

class CloudWoolSyncEngine {
  CloudWoolSyncEngine({
    required this.database,
    required this.client,
    required this.isAuthorized,
    DeviceClaimProofStore? claims,
    this.onPermissionRevoked,
  }) : claims = claims ?? DeviceClaimProofStore();
  final RanchDatabase database;
  final CloudHttpClient client;
  final bool Function(RanchScope) isAuthorized;
  final void Function(RanchScope)? onPermissionRevoked;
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
    if (!isAuthorized(scope)) return const [];
    final response = await client.request(
      'GET',
      '${_root(scope)}/devices',
      scope: scope,
    );
    if (!isAuthorized(scope)) return const [];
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
    if (!isAuthorized(scope)) {
      throw const RanchFailure(
        FailureKind.forbidden,
        code: 'PERMISSION_REVOKED',
      );
    }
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
    final data = await fetchBatchOptions(
      client,
      scope,
      isAuthorized: () => isAuthorized(scope),
    );
    if (!isAuthorized(scope)) {
      throw const RanchFailure(
        FailureKind.forbidden,
        code: 'PERMISSION_REVOKED',
      );
    }
    final options = BatchOptions(data.flocks, data.zones);
    await database.transaction(() async {
      await database.putCloudCache(scope, 'cloud:flocks', data.flocks);
      await database.putCloudCache(scope, 'cloud:zones', data.zones);
    });
    return options;
  }

  bool _permissionDenied(RanchFailure failure) =>
      failure.kind == FailureKind.forbidden &&
      const {'FORBIDDEN', 'PERMISSION_REVOKED'}.contains(failure.code);

  Future<CloudSyncProgress> run(RanchScope scope, {DateTime? now}) async {
    if (!isAuthorized(scope) || !_running.add(scope)) {
      return const CloudSyncProgress();
    }
    var synced = 0, conflicts = 0, blocked = 0;
    final clock = now ?? DateTime.now().toUtc();
    try {
      final devices = await refreshDevices(scope);
      if (!isAuthorized(scope)) return const CloudSyncProgress();
      final bySn = {for (final d in devices) d['device_sn'] as String: d};
      await _resumeClaimTasks(scope, bySn.keys.toSet());
      final resolved = <String, String>{};
      final paused = <String>{};
      BatchOptions? options;
      final ready = <_ReadyRecordUpload>[];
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
            if (!isAuthorized(scope)) break;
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
            if (!isAuthorized(scope)) break;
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
          ready.add(
            _ReadyRecordUpload(task, local, device['id'] as String, cloudId),
          );
        } on RanchFailure catch (failure) {
          if (_permissionDenied(failure)) rethrow;
          if (!isAuthorized(scope)) break;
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
          if (contextError) {
            await database.pauseBatch(
              scope,
              local.deviceSn,
              local.batchId,
              failure.code ?? 'BATCH_CONTEXT_CONFLICT',
            );
          }
          final outcome = await _persistFailure(
            scope,
            task,
            local,
            failure,
            clock,
          );
          conflicts += outcome.$1;
          blocked += outcome.$2;
          if (failure.kind == FailureKind.unauthorized ||
              failure.kind == FailureKind.forbidden) {
            break;
          }
        }
      }
      // 服务端逐条提交，最多 100 条一批。未收到响应时整批保留待传，重放依赖 record UUID 幂等。
      for (var start = 0; start < ready.length; start += 100) {
        if (!isAuthorized(scope)) break;
        final chunk = ready.sublist(start, math.min(start + 100, ready.length));
        try {
          final response = await client.request(
            'POST',
            '${_root(scope)}/wool-records:ingest',
            scope: scope,
            body: {
              'items': [for (final candidate in chunk) candidate.item],
            },
          );
          if (!isAuthorized(scope)) break;
          final raw = _object(response.body)['items'];
          if (raw is! List) throw const FormatException('Missing items');
          final results = raw.cast<Map<String, dynamic>>();
          final byId = {
            for (final result in results) result['record_id']: result,
          };
          if (results.length != chunk.length ||
              byId.length != chunk.length ||
              chunk.any((item) => !byId.containsKey(item.local.recordId))) {
            throw const FormatException('Missing record result');
          }
          var permissionRevoked = false;
          for (final candidate in chunk) {
            if (!isAuthorized(scope)) break;
            final result = byId[candidate.local.recordId]!;
            final status = result['status'];
            if (status == 'successful' || status == 'duplicate') {
              await database.markCloudSynced(scope, candidate.local.recordId);
              await database.putCloudCache(
                scope,
                'cloud:receipt:${candidate.local.recordId}',
                result,
              );
              synced++;
              continue;
            }
            final error = result['error'] as Map<String, dynamic>? ?? const {};
            final errorCode = error['code'] as String? ?? 'INGEST_REJECTED';
            final failure = RanchFailure(
              errorCode == 'RECORD_CONFLICT' ||
                      errorCode == 'BATCH_CONTEXT_CONFLICT'
                  ? FailureKind.conflict
                  : const {
                      'FORBIDDEN',
                      'PERMISSION_REVOKED',
                      'UNAUTHORIZED',
                      'SESSION_EXPIRED',
                    }.contains(errorCode)
                  ? FailureKind.forbidden
                  : FailureKind.validation,
              code: errorCode,
              message: error['message'] as String?,
            );
            final outcome = await _persistFailure(
              scope,
              candidate.task,
              candidate.local,
              failure,
              clock,
              cloudEvidence: {'result': result, 'error': error},
            );
            conflicts += outcome.$1;
            blocked += outcome.$2;
            if (const {
              'FORBIDDEN',
              'PERMISSION_REVOKED',
              'UNAUTHORIZED',
              'SESSION_EXPIRED',
            }.contains(errorCode)) {
              permissionRevoked = true;
            }
          }
          if (permissionRevoked) {
            // 先保留同批成功回执和冲突证据，再冻结其余待传任务。
            onPermissionRevoked?.call(scope);
            blocked += await database.blockPermissionCloudTasks(scope);
            break;
          }
        } on RanchFailure catch (failure) {
          if (_permissionDenied(failure)) rethrow;
          if (!isAuthorized(scope)) break;
          for (final candidate in chunk) {
            final outcome = await _persistFailure(
              scope,
              candidate.task,
              candidate.local,
              failure,
              clock,
            );
            conflicts += outcome.$1;
            blocked += outcome.$2;
          }
          break;
        } on FormatException {
          if (!isAuthorized(scope)) break;
          for (final candidate in chunk) {
            final outcome = await _persistFailure(
              scope,
              candidate.task,
              candidate.local,
              const RanchFailure(
                FailureKind.network,
                code: 'SYNC_RESPONSE_LOST',
              ),
              clock,
            );
            conflicts += outcome.$1;
            blocked += outcome.$2;
          }
          break;
        } on TypeError {
          if (!isAuthorized(scope)) break;
          for (final candidate in chunk) {
            final outcome = await _persistFailure(
              scope,
              candidate.task,
              candidate.local,
              const RanchFailure(
                FailureKind.network,
                code: 'SYNC_RESPONSE_LOST',
              ),
              clock,
            );
            conflicts += outcome.$1;
            blocked += outcome.$2;
          }
          break;
        }
      }
      return CloudSyncProgress(
        awaitingChoice: paused.length,
        synced: synced,
        conflicts: conflicts,
        blocked: blocked,
      );
    } on RanchFailure catch (failure) {
      if (!_permissionDenied(failure)) rethrow;
      onPermissionRevoked?.call(scope);
      return CloudSyncProgress(
        synced: synced,
        conflicts: conflicts,
        blocked: blocked + await database.blockPermissionCloudTasks(scope),
      );
    } finally {
      _running.remove(scope);
    }
  }

  Future<(int, int)> _persistFailure(
    RanchScope scope,
    CloudQueueData task,
    LocalWoolRecord local,
    RanchFailure failure,
    DateTime clock, {
    Map<String, dynamic>? cloudEvidence,
  }) async {
    if (!isAuthorized(scope)) return (0, 0);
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
    final code = failure.code ?? failure.kind.name;
    await database.transaction(() async {
      if (!isAuthorized(scope)) return;
      await database.updateCloudTask(
        scope,
        task.recordId,
        status: status,
        code: code,
        attempts: attempts,
        retryAt: permanent
            ? null
            : clock.add(Duration(seconds: math.min(300, 5 * (1 << attempts)))),
      );
      if (conflict) {
        await database.putCloudCache(scope, 'conflict:${task.recordId}', {
          'code': code,
          'record_id': task.recordId,
          'local_record': local.record,
          'device_sn': local.deviceSn,
          'source_batch_id': local.batchId,
          'message': failure.message,
          'cloud_evidence': cloudEvidence,
          'detected_at': clock.toIso8601String(),
        });
      }
    });
    return (conflict ? 1 : 0, status == 'blocked' ? 1 : 0);
  }
}

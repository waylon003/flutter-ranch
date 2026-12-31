import 'dart:convert';
import 'package:drift/drift.dart' show Value, BooleanExpressionOperators;
import 'zone_repository.dart';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'ranch_database_provider.dart';
import 'field_photo.dart';

part 'task_sync.dart';

// 每个范围只有一个执行者。后续调用合并为一次重读，并使用最新的成员权限。
// 返回 false 表示本轮遇到可重试故障，留给下次外部触发，不能立即重放。
typedef _SyncPass = Future<bool> Function();

class _SyncFlight {
  late final Future<void> done;
  _SyncPass? next;
}

class _ScopedSync {
  final _running = <RanchScope, _SyncFlight>{};

  Future<void> run(RanchScope scope, _SyncPass pass) {
    final active = _running[scope];
    if (active != null) {
      active.next = pass;
      return active.done;
    }
    final flight = _SyncFlight()..next = pass;
    _running[scope] = flight;
    flight.done = _drain(scope, flight);
    return flight.done;
  }

  Future<void> _drain(RanchScope scope, _SyncFlight flight) async {
    try {
      while (flight.next != null) {
        final pass = flight.next!;
        flight.next = null;
        if (!await pass()) break;
      }
    } finally {
      _running.remove(scope);
    }
  }
}

/// 按创建时的账号和牧场范围幂等重放现场操作。
class RanchFieldMutationSync {
  RanchFieldMutationSync(
    this.database,
    this.client,
    this.media, {
    RanchZoneRepository? zones,
  }) : zones =
           zones ??
           RanchZoneRepository(
             database: database,
             client: client,
             canManage: (_) => false,
           );
  final RanchZoneRepository zones;
  final RanchDatabase database;
  final CloudHttpClient client;
  final SignedMediaTransport media;
  final _fields = _ScopedSync();
  final _tasks = _ScopedSync();

  Future<OfflineFieldQueueData?> submit(
    RanchScope scope, {
    required String kind,
    required String targetId,
    required String clientUuid,
    required Map<String, dynamic> payload,
    List<String> photoPaths = const [],
  }) async {
    final mutationId = kind == 'finance_transaction'
        ? clientUuid
        : newFieldUuid();
    await database.queueFieldMutation(
      scope,
      mutationId: mutationId,
      kind: kind,
      targetId: targetId,
      clientUuid: clientUuid,
      payload: payload,
      photoPaths: photoPaths,
    );
    await sync(scope);
    return database.fieldMutation(scope, mutationId);
  }

  Future<void> sync(RanchScope scope) =>
      _fields.run(scope, () => _syncOnce(scope));

  Future<bool> _syncOnce(RanchScope scope) async {
    final queue = await database.pendingFieldMutations(scope);
    for (final item in queue) {
      if (item.kind == 'task_update') continue;
      final retryCode = item.kind == 'finance_transaction'
          ? 'FINANCE_SYNC_RETRY'
          : 'FIELD_SYNC_RETRY';
      try {
        final payload = (jsonDecode(item.payloadJson) as Map)
            .cast<String, dynamic>();
        if (item.kind == 'map_pin') {
          await _sendPin(scope, item, payload);
          continue;
        }
        if (item.kind == 'finance_transaction') {
          await _sendFinanceTransaction(scope, item, payload);
        } else if (item.kind == 'farm_note') {
          final prefix = '/ranches/${Uri.encodeComponent(scope.ranchId)}';
          final notes =
              (jsonDecode(
                        (await client.request(
                          'GET',
                          '$prefix/notes',
                          scope: scope,
                        )).body,
                      )
                      as List)
                  .cast<Map<String, dynamic>>();
          final exists = notes.any(
            (note) =>
                note['note_date'] == payload['note_date'] &&
                note['note_type'] == payload['note_type'] &&
                note['title'] == (payload['title'] ?? '') &&
                note['content'] == (payload['content'] ?? '') &&
                note['rainfall_mm'] == payload['rainfall_mm'] &&
                note['related_user_id'] == payload['related_user_id'],
          );
          if (!exists) {
            await client.request(
              'POST',
              '$prefix/notes',
              scope: scope,
              body: payload,
            );
          }
        } else if (item.kind == 'fixed_asset_issue') {
          final paths = (jsonDecode(item.photoPathsJson) as List)
              .cast<String>();
          final keys = List<String>.from(
            (payload['photos'] as List? ?? const []).cast<String>(),
          );
          for (var index = keys.length; index < paths.length; index++) {
            keys.add(
              await _uploadPhoto(scope, item.targetId, File(paths[index])),
            );
            payload['photos'] = keys;
            await database.updateFieldPayload(
              scope,
              item.mutationId,
              payload: payload,
              photoPaths: paths,
            );
          }
          payload['photos'] = keys;
          await client.request(
            'POST',
            '/ranches/${Uri.encodeComponent(scope.ranchId)}/fixed-assets/${Uri.encodeComponent(item.targetId)}/report-issue',
            scope: scope,
            body: payload,
          );
        } else if (item.kind == 'livestock_movement' &&
            payload['operation'] == 'inventory_apply') {
          await client.request(
            'POST',
            '/ranches/${Uri.encodeComponent(scope.ranchId)}/inventories/${Uri.encodeComponent(item.targetId)}/apply',
            scope: scope,
            body: payload,
          );
        } else if (item.kind == 'livestock_movement' &&
            payload['operation'] == 'apply_camera_count') {
          await client.request(
            'POST',
            '/ranches/${Uri.encodeComponent(scope.ranchId)}/tasks/${Uri.encodeComponent(item.targetId)}/apply-camera-count',
            scope: scope,
            body: {
              'source_ref_id': payload['source_ref_id'],
              'source_ref_key': payload['source_ref_key'],
            },
          );
        } else {
          await client.request(
            'POST',
            '/ranches/${Uri.encodeComponent(scope.ranchId)}/flocks/${Uri.encodeComponent(item.targetId)}/movements',
            scope: scope,
            body: payload,
          );
        }
        await database.finishFieldMutation(
          scope,
          item.mutationId,
          status: 'synced',
        );
        if (item.kind == 'fixed_asset_issue' ||
            item.kind == 'finance_transaction') {
          for (final path
              in (jsonDecode(item.photoPathsJson) as List).cast<String>()) {
            try {
              final file = File(path);
              if (await file.exists()) await file.delete();
            } on FileSystemException {
              // 已确认的记录不能因清理失败而再次提交。
            }
          }
        }
      } on RanchFailure catch (failure) {
        if (failure.kind == FailureKind.unauthorized ||
            failure.code == 'ACCOUNT_SCOPE_MISMATCH' ||
            failure.kind == FailureKind.network ||
            failure.kind == FailureKind.server ||
            failure.kind == FailureKind.rateLimited) {
          await database.recordFieldRetry(
            scope,
            item.mutationId,
            failure.code ?? retryCode,
          );
          return false;
        }
        await database.finishFieldMutation(
          scope,
          item.mutationId,
          status: 'failed',
          errorCode: failure.code ?? failure.kind.name,
        );
      } on Object {
        await database.recordFieldRetry(scope, item.mutationId, retryCode);
        return false;
      }
    }
    return true;
  }

  Future<void> queuePin(
    RanchScope scope, {
    required Map<String, dynamic> payload,
    String? resolveId,
  }) => database.transaction(() async {
    final uuid = newFieldUuid();
    var target = resolveId ?? 'local:$uuid';
    if (resolveId != null && resolveId.startsWith('local:')) {
      final create = await database.fieldMutation(
        scope,
        resolveId.substring(6),
      );
      if (create == null || create.kind != 'map_pin') {
        throw const FormatException();
      }
      target = create.targetId;
    }
    await database.queueFieldMutation(
      scope,
      mutationId: uuid,
      kind: 'map_pin',
      targetId: target,
      clientUuid: uuid,
      payload: payload,
    );
    await zones.mergeQueuedPins(scope);
  });

  Future<void> _sendPin(
    RanchScope scope,
    OfflineFieldQueueData item,
    Map<String, dynamic> payload,
  ) async {
    final base = '/ranches/${Uri.encodeComponent(scope.ranchId)}/map-pins';
    final resolve = payload['status'] == 'RESOLVED';
    final id = resolve
        ? (await database.fieldMutation(scope, item.mutationId))!.targetId
        : item.targetId;
    if (resolve && id.startsWith('local:')) return;
    Map<String, dynamic>? pin;
    // POST 不接收 client_uuid。回执丢失时先按创建人、精确坐标与内容核对。
    if (!resolve && item.attempts > 0) {
      final response = await client.request('GET', base, scope: scope);
      final list = (jsonDecode(utf8.decode(response.bodyBytes)) as List)
          .cast<Map<String, dynamic>>();
      pin = list
          .where(
            (p) =>
                p['created_by'] == scope.userId &&
                p['ranch_id'] == scope.ranchId &&
                payload.entries.every((e) => p[e.key] == e.value) &&
                (DateTime.tryParse(
                      p['created_at'] as String? ?? '',
                    )?.isBefore(item.createdAt) ==
                    false),
          )
          .firstOrNull;
    }
    pin ??=
        jsonDecode(
              utf8.decode(
                (await client.request(
                  resolve ? 'PATCH' : 'POST',
                  resolve ? '$base/${Uri.encodeComponent(id)}' : base,
                  scope: scope,
                  body: payload,
                )).bodyBytes,
              ),
            )
            as Map<String, dynamic>;
    final ack = ZoneMapPin.fromJson(pin);
    if (pin['ranch_id'] != scope.ranchId ||
        (resolve && (ack.id != id || ack.status != 'RESOLVED'))) {
      throw const FormatException();
    }
    await database.transaction(() async {
      if (!resolve) {
        // 同时改写离线创建后、云端回执前排入的解除操作。
        await (database.update(database.offlineFieldQueue)..where(
              (r) =>
                  r.accountId.equals(scope.userId) &
                  r.ranchId.equals(scope.ranchId) &
                  r.kind.equals('map_pin') &
                  r.targetId.equals(id),
            ))
            .write(OfflineFieldQueueCompanion(targetId: Value(ack.id)));
      }
      await database.finishFieldMutation(
        scope,
        item.mutationId,
        status: 'synced',
      );
      await zones.mergeQueuedPins(
        scope,
        replaceId: id,
        confirmed: ack.toJson(),
      );
    });
    await _refreshMap(scope);
  }

  Future<void> _refreshMap(RanchScope scope) async {
    try {
      await zones.refreshMapSummary(scope);
    } on Object {
      // 变更已确认。刷新失败交给下一轮地图刷新，不能重放已落账的写入。
    }
  }

  Future<void> _sendFinanceTransaction(
    RanchScope scope,
    OfflineFieldQueueData item,
    Map<String, dynamic> payload,
  ) async {
    final paths = (jsonDecode(item.photoPathsJson) as List).cast<String>();
    final keys = List<String>.from(
      payload['receipt_photos'] as List? ?? const [],
    );
    for (var index = keys.length; index < paths.length; index++) {
      final file = File(paths[index]);
      final extension = file.path.split('.').last.toLowerCase();
      final contentType = switch (extension) {
        'png' => 'image/png',
        'webp' => 'image/webp',
        _ => 'image/jpeg',
      };
      final digest = await sha256.bind(file.openRead()).first;
      final ticketResponse = await client.request(
        'POST',
        '/ranches/${Uri.encodeComponent(scope.ranchId)}/finance/receipts/sign-upload',
        scope: scope,
        body: {
          'content_type': contentType,
          'byte_size': await file.length(),
          'sha256': digest.toString(),
        },
      );
      final ticket = (jsonDecode(ticketResponse.body) as Map)
          .cast<String, dynamic>();
      await media.put(ticket, file);
      final photoId = ticket['upload_id'] as String;
      final complete = await client.request(
        'POST',
        '/ranches/${Uri.encodeComponent(scope.ranchId)}/finance/receipts/${Uri.encodeComponent(photoId)}/complete',
        scope: scope,
        body: {'completion_token': ticket['completion_token']},
      );
      final verified = (jsonDecode(complete.body) as Map)
          .cast<String, dynamic>();
      keys.add(verified['object_key'] as String);
      payload['receipt_photos'] = keys;
      await database.updateFieldPayload(
        scope,
        item.mutationId,
        payload: payload,
        photoPaths: paths,
      );
    }
    payload['receipt_photos'] = keys;
    await client.request(
      'POST',
      '/ranches/${Uri.encodeComponent(scope.ranchId)}/finance/transactions',
      scope: scope,
      body: payload,
    );
  }

  Future<String> _uploadPhoto(
    RanchScope scope,
    String targetId,
    File file, {
    String resource = 'fixed-assets',
  }) async {
    if (!await file.exists()) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'QUEUED_PHOTO_MISSING',
      );
    }
    final size = await file.length();
    if (size < 1 || size > 20 * 1024 * 1024) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'QUEUED_PHOTO_INVALID',
      );
    }
    final digest = await sha256.bind(file.openRead()).first;
    final extension = file.path.split('.').last.toLowerCase();
    final type = switch (extension) {
      'png' => 'image/png',
      'webp' => 'image/webp',
      _ => 'image/jpeg',
    };
    final prefix =
        '/ranches/${Uri.encodeComponent(scope.ranchId)}/$resource/${Uri.encodeComponent(targetId)}';
    final signed =
        jsonDecode(
              (await client.request(
                'POST',
                '$prefix/photo-uploads',
                scope: scope,
                body: {
                  'content_type': type,
                  'byte_size': size,
                  'sha256': digest.toString(),
                },
              )).body,
            )
            as Map<String, dynamic>;
    await media.put(signed, file).timeout(const Duration(minutes: 2));
    final completed =
        jsonDecode(
              (await client.request(
                'POST',
                '$prefix/photo-uploads/${Uri.encodeComponent(signed['upload_id'] as String)}/complete',
                scope: scope,
                body: {'completion_token': signed['completion_token']},
              )).body,
            )
            as Map<String, dynamic>;
    final key = completed['object_key'] as String;
    if (resource == 'tasks' &&
        (completed['photo_id'] != signed['upload_id'] ||
            key != 'verified/tasks/$targetId/${signed['upload_id']}')) {
      throw const FormatException();
    }
    return key;
  }
}

final ranchFieldMutationSyncProvider = Provider<RanchFieldMutationSync>((ref) {
  final media = SignedMediaTransport(allowInsecureLocal: true);
  ref.onDispose(media.close);
  return RanchFieldMutationSync(
    ref.watch(ranchDatabaseProvider),
    ref.watch(cloudHttpClientProvider),
    media,
    zones: ref.watch(ranchZoneRepositoryProvider),
  );
});

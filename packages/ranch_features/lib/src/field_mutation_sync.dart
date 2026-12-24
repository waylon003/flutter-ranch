import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'ranch_database_provider.dart';
import 'finance_page.dart' show syncFinanceTransactions;

part 'task_sync.dart';

/// 将持久化的资产报修和畜群异动按创建时的牧场范围幂等重放。
class RanchFieldMutationSync {
  RanchFieldMutationSync(this.database, this.client, this.media);
  final RanchDatabase database;
  final CloudHttpClient client;
  final SignedMediaTransport media;
  final Set<RanchScope> _running = {};
  final Set<RanchScope> _runningTasks = {};

  Future<void> sync(RanchScope scope) async {
    if (!_running.add(scope)) return;
    try {
      final queue = await database.pendingFieldMutations(scope);
      for (final item in queue) {
        if (item.kind == 'finance_transaction') {
          await syncFinanceTransactions(
            database: database,
            client: client,
            media: media,
            scope: scope,
          );
          continue;
        }
        if (item.kind == 'task_update') continue;
        try {
          final payload = (jsonDecode(item.payloadJson) as Map)
              .cast<String, dynamic>();
          if (item.kind == 'farm_note') {
            final prefix = '/ranches/${Uri.encodeComponent(scope.ranchId)}';
            final notes =
                (jsonDecode(
                          (await client.requestV2(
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
              await client.requestV2(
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
            await client.requestV2(
              'POST',
              '/ranches/${Uri.encodeComponent(scope.ranchId)}/fixed-assets/${Uri.encodeComponent(item.targetId)}/report-issue',
              scope: scope,
              body: payload,
            );
          } else if (item.kind == 'livestock_movement' &&
              payload['operation'] == 'inventory_apply') {
            await client.requestV2(
              'POST',
              '/ranches/${Uri.encodeComponent(scope.ranchId)}/inventories/${Uri.encodeComponent(item.targetId)}/apply',
              scope: scope,
              body: payload,
            );
          } else if (item.kind == 'livestock_movement' &&
              payload['operation'] == 'apply_camera_count') {
            await client.requestV2(
              'POST',
              '/ranches/${Uri.encodeComponent(scope.ranchId)}/tasks/${Uri.encodeComponent(item.targetId)}/apply-camera-count',
              scope: scope,
              body: {
                'source_ref_id': payload['source_ref_id'],
                'source_ref_key': payload['source_ref_key'],
              },
            );
          } else {
            await client.requestV2(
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
          if (item.kind == 'fixed_asset_issue') {
            for (final path
                in (jsonDecode(item.photoPathsJson) as List).cast<String>()) {
              final file = File(path);
              if (await file.exists()) await file.delete();
            }
          }
        } on RanchFailure catch (failure) {
          if (failure.kind == FailureKind.network ||
              failure.kind == FailureKind.server ||
              failure.kind == FailureKind.rateLimited) {
            await database.recordFieldRetry(
              scope,
              item.mutationId,
              failure.code ?? 'FIELD_SYNC_RETRY',
            );
            return;
          }
          await database.finishFieldMutation(
            scope,
            item.mutationId,
            status: 'failed',
            errorCode: failure.code,
          );
        } on Object {
          await database.recordFieldRetry(
            scope,
            item.mutationId,
            'FIELD_SYNC_RETRY',
          );
          return;
        }
      }
    } finally {
      _running.remove(scope);
    }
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
              (await client.requestV2(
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
              (await client.requestV2(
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
  );
});

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

typedef SignedPhotoTransport = SignedMediaTransport;

class CloudWoolPhotoService {
  CloudWoolPhotoService({
    required this.database,
    required this.client,
    SignedPhotoTransport? objects,
    this.supportDirectory,
    Future<bool> Function()? isCellular,
    bool Function(RanchScope)? isAuthorized,
  }) : objects =
           objects ??
           SignedPhotoTransport(
             allowInsecureLocal:
                 kDebugMode &&
                 const bool.fromEnvironment('ALLOW_DEV_CLOUD_HTTP'),
           ),
       isCellular = isCellular ?? _cellular,
       isAuthorized = isAuthorized ?? _alwaysAuthorized;
  final RanchDatabase database;
  final CloudHttpClient client;
  final SignedPhotoTransport objects;
  final Directory? supportDirectory;
  final Future<bool> Function() isCellular;
  final bool Function(RanchScope) isAuthorized;
  static bool _alwaysAuthorized(RanchScope _) => true;
  static Future<bool> _cellular() async {
    try {
      return await const MethodChannel(
            'moxton.ranch/network_settings',
          ).invokeMethod<String>('connectionType') !=
          'unmetered';
    } catch (_) {
      return true;
    } // 无法确认时仍要求流量确认。
  }

  String _root(RanchScope s, String id) =>
      '/ranches/${Uri.encodeComponent(s.ranchId)}/wool-records/${Uri.encodeComponent(id)}';

  Future<bool> uploadCached(
    RanchScope scope, {
    required Future<bool> Function(int bytes) confirmCellular,
  }) async {
    if (!isAuthorized(scope)) return false;
    final pending = <(String, PhotoIndexData)>[];
    for (final record in await database.listRecords(scope)) {
      if (record.isArchived) continue;
      final tasks = await database.cloudTasks(scope);
      if (!tasks.any(
        (t) => t.recordId == record.recordId && t.status == 'synced',
      )) {
        continue;
      }
      for (final photo in await database.listPhotos(scope, record.recordId)) {
        if (photo.downloadState == 'cached' &&
            photo.uploadState != 'uploaded' &&
            photo.localPath != null) {
          pending.add((record.recordId, photo));
        }
      }
    }
    var total = 0;
    for (final (_, photo) in pending) {
      total += await File(photo.localPath!).length();
    }
    if (total == 0) return true;
    if (await isCellular() && !await confirmCellular(total)) return false;
    for (final (id, photo) in pending) {
      if (!isAuthorized(scope)) return false;
      final file = File(photo.localPath!);
      final size = await file.length();
      final digest = (await sha256.bind(file.openRead()).first).toString();
      if (size != photo.byteSize || digest != photo.sha256) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'PHOTO_INTEGRITY_FAILED',
        );
      }
      final signedResponse = await client.request(
        'POST',
        '${_root(scope, id)}/photo-uploads',
        scope: scope,
        body: {
          'photo_index': photo.photoIndex,
          'variant': photo.variant,
          'content_type': file.path.toLowerCase().endsWith('.png')
              ? 'image/png'
              : 'image/jpeg',
          'byte_size': size,
          'sha256': digest,
        },
      );
      if (!isAuthorized(scope)) return false;
      final signed = jsonDecode(signedResponse.body) as Map<String, dynamic>;
      await objects.put(signed, file);
      if (!isAuthorized(scope)) return false;
      final complete = await client.request(
        'POST',
        '${_root(scope, id)}/photo-uploads/${signed['upload_id']}/complete',
        scope: scope,
        body: {'completion_token': signed['completion_token']},
      );
      if (!isAuthorized(scope)) return false;
      final confirmed = jsonDecode(complete.body) as Map<String, dynamic>;
      if (confirmed['sha256'] != digest || confirmed['byte_size'] != size) {
        throw const RanchFailure(
          FailureKind.validation,
          code: 'PHOTO_INTEGRITY_FAILED',
        );
      }
      await database.markCloudPhoto(scope, id, photo.photoIndex, photo.variant);
    }
    return true;
  }

  Future<File> download(
    RanchScope scope, {
    required String recordId,
    required int photoIndex,
    required String variant,
    int? expectedWriteEpoch,
  }) async {
    final writeEpoch =
        expectedWriteEpoch ?? database.accountWriteEpoch(scope.userId);
    database.checkAccountWriteEpoch(scope.userId, writeEpoch);
    final query = Uri(queryParameters: {'variant': variant}).query;
    final response = await client.request(
      'GET',
      '${_root(scope, recordId)}/photos/$photoIndex/download?$query',
      scope: scope,
    );
    final signed = jsonDecode(response.body) as Map<String, dynamic>;
    final directory =
        supportDirectory ?? await getApplicationSupportDirectory();
    String segment(String value) =>
        base64Url.encode(utf8.encode(value)).replaceAll('=', '');
    final path =
        '${directory.path}/wool/${segment(scope.userId)}/${segment(scope.ranchId)}/${segment(recordId)}/$photoIndex-$variant-${signed['sha256']}.jpg';
    final file = await objects.download(signed, File(path));
    await database.markPhotoCached(
      scope: scope,
      recordId: recordId,
      photoIndex: photoIndex,
      variant: variant,
      path: file.path,
      byteSize: signed['byte_size'] as int,
      sha256: signed['sha256'] as String,
      expectedWriteEpoch: writeEpoch,
    );
    return file;
  }
}

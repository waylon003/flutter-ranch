import 'dart:io';
import 'dart:math';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ranch_core/ranch_core.dart';

String newFieldUuid() {
  final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
  bytes[6] = (bytes[6] & 0x0f) | 0x40;
  bytes[8] = (bytes[8] & 0x3f) | 0x80;
  final hex = bytes
      .map((value) => value.toRadixString(16).padLeft(2, '0'))
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

Future<String?> captureFieldPhoto(RanchScope scope) async {
  return pickFieldPhoto(scope, source: ImageSource.camera);
}

Future<String?> pickFieldPhoto(
  RanchScope scope, {
  required ImageSource source,
  ImagePicker? picker,
}) async {
  final picked = await (picker ?? ImagePicker()).pickImage(
    source: source,
    imageQuality: 85,
  );
  if (picked == null) return null;
  return copyFieldPhoto(
    scope,
    File(picked.path),
    await getApplicationSupportDirectory(),
  );
}

/// 上传到固定资产私有媒体存储，返回可写入 photos 数组的 verified object key。
Future<String> uploadFixedAssetPhoto({
  required RanchScope scope,
  required String assetId,
  required File file,
  required CloudHttpClient client,
  required SignedMediaTransport media,
}) async {
  if (!await file.exists()) {
    throw const RanchFailure(FailureKind.validation, code: 'PHOTO_MISSING');
  }
  final size = await file.length();
  if (size < 1 || size > 20 * 1024 * 1024) {
    throw const RanchFailure(FailureKind.validation, code: 'PHOTO_INVALID');
  }
  final digest = await sha256.bind(file.openRead()).first;
  final type = switch (file.path.split('.').last.toLowerCase()) {
    'png' => 'image/png',
    'webp' => 'image/webp',
    _ => 'image/jpeg',
  };
  final prefix =
      '/ranches/${Uri.encodeComponent(scope.ranchId)}/fixed-assets/${Uri.encodeComponent(assetId)}';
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
  final complete =
      jsonDecode(
            (await client.request(
              'POST',
              '$prefix/photo-uploads/${Uri.encodeComponent(signed['upload_id'] as String)}/complete',
              scope: scope,
              body: {'completion_token': signed['completion_token']},
            )).body,
          )
          as Map<String, dynamic>;
  final key = complete['object_key'] as String;
  if (complete['photo_id'] != signed['upload_id'] ||
      key != 'verified/fixed-assets/$assetId/${signed['upload_id']}') {
    throw const FormatException('Invalid fixed asset photo response');
  }
  return key;
}

Future<String> copyFieldPhoto(
  RanchScope scope,
  File source,
  Directory root,
) async {
  final folder = Directory(
    '${root.path}/ranch-field/${scope.userId}/${scope.ranchId}',
  );
  await folder.create(recursive: true);
  final extension = switch (source.path.split('.').last.toLowerCase()) {
    'png' => 'png',
    'webp' => 'webp',
    _ => 'jpg',
  };
  final target = await source.copy(
    '${folder.path}/${newFieldUuid()}.$extension',
  );
  return target.path;
}

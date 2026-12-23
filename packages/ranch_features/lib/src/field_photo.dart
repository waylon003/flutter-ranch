import 'dart:io';
import 'dart:math';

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
  final picked = await ImagePicker().pickImage(
    source: ImageSource.camera,
    imageQuality: 85,
  );
  if (picked == null) return null;
  return copyFieldPhoto(
    scope,
    File(picked.path),
    await getApplicationSupportDirectory(),
  );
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

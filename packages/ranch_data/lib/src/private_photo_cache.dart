import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:ranch_core/ranch_core.dart';

enum PhotoVariant { thumb, original }

/// 财务收据以牧场而非流水作为对象目录，需要调用方另外给出流水 ID。
String? privatePhotoPath(
  RanchScope scope,
  String objectKey,
  PhotoVariant variant, {
  String? transactionId,
}) {
  final parts = objectKey.split('/');
  if (parts.length != 4 || parts.first != 'verified') return null;
  final id = RegExp(r'^[a-zA-Z0-9_-]+$');
  if (!id.hasMatch(parts[2]) || !id.hasMatch(parts[3])) return null;
  final resource = switch (parts[1]) {
    'fixed-assets' || 'tasks' => '${parts[1]}/${parts[2]}/photos',
    'finance'
        when parts[2] == scope.ranchId &&
            transactionId != null &&
            id.hasMatch(transactionId) =>
      'finance/transactions/$transactionId/receipts',
    _ => null,
  };
  if (resource == null) return null;
  return '/ranches/${Uri.encodeComponent(scope.ranchId)}/$resource/${parts[3]}/download?variant=${variant.name}';
}

// 限制文件名长度，兼容 Windows 与 Android 的应用私有目录。
String _hash(String value) =>
    sha256.convert(utf8.encode(value)).toString().substring(0, 32);

class PrivatePhotoCache {
  PrivatePhotoCache({
    required this.directory,
    required this.media,
    this.onEvict,
    this.maxBytes = 100 * 1024 * 1024,
  });

  final Future<Directory> Function() directory;
  final SignedMediaTransport media;
  final Future<void> Function(File)? onEvict;
  final int maxBytes;
  final _pending = <String, Future<File?>>{};
  final _generations = <RanchScope, int>{};
  final _cleared =
      StreamController<({String userId, String? ranchId})>.broadcast();
  Stream<({String userId, String? ranchId})> get cleared => _cleared.stream;

  // 磁盘索引按最近使用顺序排列。仅启动时扫描一次，网络请求不持有磁盘锁。
  final _sizes = <String, int>{};
  int _total = 0;
  Directory? _root;
  Future<void> _disk = Future.value();
  final _workers = List<Future<void>>.filled(4, Future.value());
  int _next = 0;

  Future<T> _locked<T>(Future<T> Function(Directory) action) {
    final result = _disk.then((_) async {
      final root = _root ?? await directory();
      if (_root == null) {
        await root.create(recursive: true);
        final files = <String, FileStat>{};
        await for (final entry in root.list(followLinks: false)) {
          if (entry is! File) continue;
          if (entry.path.endsWith('.part')) {
            await entry.delete();
          } else if (entry.path.endsWith('.photo')) {
            files[entry.path] = await entry.stat();
          }
        }
        final paths = files.keys.toList()
          ..sort((a, b) => files[a]!.modified.compareTo(files[b]!.modified));
        for (final path in paths) {
          _sizes[path] = files[path]!.size;
          _total += _sizes[path]!;
        }
        _root = root;
      }
      return action(root);
    });
    _disk = result.then<void>((_) {}, onError: (Object _) {});
    return result;
  }

  Future<void> _remove(String path) async {
    final file = File(path);
    if (await file.exists()) await file.delete();
    _total -= _sizes.remove(path) ?? 0;
    await onEvict?.call(file);
  }

  Future<void> clear(String userId, {String? ranchId}) async {
    final prefix = '${_hash(userId)}-${ranchId == null ? "" : _hash(ranchId)}';
    for (final scope in _generations.keys.toList()) {
      if (scope.userId == userId &&
          (ranchId == null || scope.ranchId == ranchId)) {
        _generations[scope] = _generations[scope]! + 1;
      }
    }
    _pending.removeWhere((key, _) => key.startsWith(prefix));
    _cleared.add((userId: userId, ranchId: ranchId));
    try {
      await _locked((root) async {
        final start = '${root.path}${Platform.pathSeparator}$prefix';
        for (final path
            in _sizes.keys.where((p) => p.startsWith(start)).toList()) {
          try {
            await _remove(path);
          } on FileSystemException {
            // 即使单个文件被占用，也不能中断其余文件的撤权清理。
            _total -= _sizes.remove(path) ?? 0;
            await onEvict?.call(File(path));
          }
        }
      });
    } on Object {
      // 存储插件不可用时也要先让界面和下载中的请求失效。
    }
  }

  Future<File?> resolve({
    required RanchScope scope,
    required String objectKey,
    required PhotoVariant variant,
    required CloudHttpClient client,
    required bool online,
    String? transactionId,
  }) async {
    final route = privatePhotoPath(
      scope,
      objectKey,
      variant,
      transactionId: transactionId,
    );
    if (route == null) return null;
    final name =
        '${_hash(scope.userId)}-${_hash(scope.ranchId)}-${_hash(objectKey)}-${variant.name}.photo';
    final generation = _generations.putIfAbsent(scope, () => 0);
    bool valid() => _generations[scope] == generation;
    try {
      final file = await _locked((root) async {
        final file = File('${root.path}${Platform.pathSeparator}$name');
        final size = _sizes.remove(file.path);
        if (size == null) return null;
        if (!await file.exists()) {
          _total -= size;
          return null;
        }
        _sizes[file.path] = size;
        await file.setLastModified(DateTime.now());
        return file;
      });
      if (!valid()) return null;
      if (file != null || !online) return file;
      final running = _pending[name];
      if (running != null) return await running;
      Future<File?> fetch() async {
        if (!valid()) return null;
        final response = await client.request('GET', route, scope: scope);
        if (!valid()) return null;
        final signed = jsonDecode(response.body) as Map;
        final bytes = await media.downloadPhoto(
          signed['download_url'] as String,
        );
        if (!valid() || bytes.length > maxBytes) return null;
        return _locked((root) async {
          if (!valid()) return null;
          while (_total + bytes.length > maxBytes) {
            await _remove(_sizes.keys.first);
          }
          final path = '${root.path}${Platform.pathSeparator}$name';
          final temp = File('$path.part');
          try {
            await temp.writeAsBytes(bytes, flush: true);
            if (!valid()) return null;
            final target = await temp.rename(path);
            _sizes[path] = bytes.length;
            _total += bytes.length;
            return valid() ? target : null;
          } finally {
            if (await temp.exists()) await temp.delete();
          }
        });
      }

      final slot = _next++ % _workers.length;
      final request = _workers[slot].then((_) => fetch());
      _workers[slot] = request.then<void>((_) {}, onError: (Object _) {});
      _pending[name] = request;
      try {
        return await request;
      } finally {
        if (identical(_pending[name], request)) _pending.remove(name);
      }
    } on RanchFailure catch (error) {
      if (valid() &&
          (error.kind == FailureKind.forbidden ||
              error.code == 'OBJECT_SIGNATURE_REJECTED')) {
        await clear(scope.userId, ranchId: scope.ranchId);
      }
      return null;
    } on Object {
      return null;
    }
  }

  void dispose() {
    _generations.clear();
    _cleared.close();
    media.close();
  }
}

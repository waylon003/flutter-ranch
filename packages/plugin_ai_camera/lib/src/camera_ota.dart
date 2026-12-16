import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';

/// 复刻旧版 moxton-camera 两段式 OTA 更新缓存（有网下载缓存 → 连设备热点分片上传安装）。

class CameraLocalUpdateItem {
  const CameraLocalUpdateItem({
    required this.skuId,
    required this.type, // 'app' | 'model' | 'firmware'
    required this.version,
    required this.filePath,
    required this.sizeBytes,
  });

  final String skuId;
  final String type;
  final String version;
  final String filePath;
  final int sizeBytes;

  /// 设备端只接受 app / model，外部类型 firmware 归一为 app。
  String get deviceKind => type == 'firmware' ? 'app' : type;
}

class CameraRemoteUpdateItem {
  const CameraRemoteUpdateItem({
    required this.type,
    required this.version,
    required this.sizeBytes,
    required this.sha256,
    this.downloadUrl,
    this.releaseId,
  });

  final String type;
  final String version;
  final int sizeBytes;
  final String sha256;
  final String? downloadUrl;
  final int? releaseId;

  bool get available =>
      version.trim().isNotEmpty &&
      ((downloadUrl?.trim().isNotEmpty ?? false) || releaseId != null);
}

class CameraRemoteUpdateInfo {
  const CameraRemoteUpdateInfo({required this.skuId, this.app, this.model});

  final String skuId;
  final CameraRemoteUpdateItem? app;
  final CameraRemoteUpdateItem? model;

  List<CameraRemoteUpdateItem> get availableItems => [
    if (app != null && app!.available) app!,
    if (model != null && model!.available) model!,
  ];
}

class CameraLocalUpdateStore {
  CameraLocalUpdateStore({Future<Directory> Function()? documentsDirProvider})
    : _documentsDirProvider =
          documentsDirProvider ?? getApplicationDocumentsDirectory;

  static const Set<String> _supportedTypes = <String>{
    'app',
    'model',
    'firmware',
  };

  final Future<Directory> Function() _documentsDirProvider;

  Future<List<CameraLocalUpdateItem>> listCached({
    required String skuId,
  }) async {
    final safeSku = _sanitizeSegment(skuId);
    if (safeSku.isEmpty) return const <CameraLocalUpdateItem>[];
    final baseDir = await _updatesDir(safeSku);
    if (!await baseDir.exists()) return const <CameraLocalUpdateItem>[];

    final byPath = <String, CameraLocalUpdateItem>{};
    await _collectFromLegacyDir(baseDir, safeSku, byPath);
    for (final type in _supportedTypes) {
      final typeDir = await _updatesTypeDir(safeSku, type);
      await _collectFromTypeDir(typeDir, safeSku, type, byPath);
    }

    final items = byPath.values.toList()
      ..sort((a, b) {
        final typeCmp = a.type.compareTo(b.type);
        if (typeCmp != 0) return typeCmp;
        return b.version.compareTo(a.version);
      });
    return items;
  }

  Future<void> deletePackage(CameraLocalUpdateItem item) async {
    final file = File(item.filePath);
    if (await file.exists()) {
      await file.delete();
    }
  }

  Future<Directory> updatesTypeDir({
    required String skuId,
    required String type,
  }) async {
    final normalizedType = type.trim().toLowerCase();
    if (!_supportedTypes.contains(normalizedType)) {
      throw ArgumentError.value(
        type,
        'type',
        'type must be app, model, or firmware',
      );
    }
    final safeSku = _sanitizeSegment(skuId);
    if (safeSku.isEmpty) {
      throw ArgumentError.value(skuId, 'skuId', 'skuId cannot be empty');
    }
    return _updatesTypeDir(safeSku, normalizedType);
  }

  Future<void> _collectFromLegacyDir(
    Directory dir,
    String skuId,
    Map<String, CameraLocalUpdateItem> byPath,
  ) async {
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = _basename(entity.path);
      if (!name.endsWith('.tar.gz')) continue;
      final match = RegExp(
        r'^(app|model|firmware)_(.+)\.tar\.gz$',
      ).firstMatch(name);
      if (match == null) continue;
      byPath[entity.path] = CameraLocalUpdateItem(
        skuId: skuId,
        type: match.group(1)!,
        version: match.group(2)!,
        filePath: entity.path,
        sizeBytes: await entity.length(),
      );
    }
  }

  Future<void> _collectFromTypeDir(
    Directory dir,
    String skuId,
    String type,
    Map<String, CameraLocalUpdateItem> byPath,
  ) async {
    if (!await dir.exists()) return;
    await for (final entity in dir.list()) {
      if (entity is! File) continue;
      final name = _basename(entity.path);
      if (!name.endsWith('.tar.gz')) continue;
      var version = name.replaceAll(RegExp(r'\.tar\.gz$'), '');
      final legacy = RegExp(r'^(app|model|firmware)_(.+)$').firstMatch(version);
      if (legacy != null &&
          legacy.group(1) == type &&
          legacy.group(2) != null) {
        version = legacy.group(2)!;
      }
      if (version.trim().isEmpty) continue;
      byPath[entity.path] = CameraLocalUpdateItem(
        skuId: skuId,
        type: type,
        version: version,
        filePath: entity.path,
        sizeBytes: await entity.length(),
      );
    }
  }

  String _basename(String path) {
    final parts = path.split(RegExp(r'[\\/]'));
    return parts.isEmpty ? path : parts.last;
  }

  String _sanitizeSegment(String raw) =>
      raw.trim().replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');

  Future<Directory> _updatesDir(String skuId) async {
    final root = await _documentsDirProvider();
    final dir = Directory('${root.path}/updates/$skuId');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }

  Future<Directory> _updatesTypeDir(String skuId, String type) async {
    final base = await _updatesDir(skuId);
    final dir = Directory('${base.path}/$type');
    if (!await dir.exists()) {
      await dir.create(recursive: true);
    }
    return dir;
  }
}

/// 可选云端 OTA 下载客户端（由 `--dart-define=CAMERA_UPDATE_BASE_URL=...` 启用）。
/// 同时兼容旧版 Java `/api/v1/release/latest` 与设备文档 `/api/latest?sku_id=...`。
class CameraUpdateServerClient {
  CameraUpdateServerClient({
    required this.baseUrl,
    CameraLocalUpdateStore? store,
    http.Client Function()? clientFactory,
  }) : _store = store ?? CameraLocalUpdateStore(),
       _clientFactory = clientFactory ?? http.Client.new;

  static const String configuredBaseUrl = String.fromEnvironment(
    'CAMERA_UPDATE_BASE_URL',
  );

  final String baseUrl;
  final CameraLocalUpdateStore _store;
  final http.Client Function() _clientFactory;

  Uri _uri(String path, [Map<String, String>? query]) {
    final base = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    final cleanPath = path.startsWith('/') ? path.substring(1) : path;
    final parsed = Uri.parse('$base$cleanPath');
    return query == null || query.isEmpty
        ? parsed
        : parsed.replace(queryParameters: query);
  }

  Future<CameraRemoteUpdateInfo?> fetchLatest(String skuId) async {
    final client = _clientFactory();
    try {
      final fw = await _fetchReleaseType(client, 'FIRMWARE', skuId);
      final model = await _fetchReleaseType(client, 'MODEL', skuId);
      if (fw != null || model != null) {
        return CameraRemoteUpdateInfo(
          skuId: skuId,
          app: _parseReleaseItem('firmware', fw),
          model: _parseReleaseItem('model', model),
        );
      }
      // 回退兼容文档中的 `/api/latest?sku_id=...` 格式。
      final legacyResp = await client
          .get(_uri('/api/latest', {'sku_id': skuId}))
          .timeout(const Duration(seconds: 8));
      if (legacyResp.statusCode != 200) return null;
      final decoded = jsonDecode(legacyResp.body);
      if (decoded is! Map) return null;
      final map = decoded.map((k, v) => MapEntry(k.toString(), v));
      return CameraRemoteUpdateInfo(
        skuId: skuId,
        app: _parseLegacyItem('app', map['app']),
        model: _parseLegacyItem('model', map['model']),
      );
    } finally {
      client.close();
    }
  }

  Future<File> downloadPackage({
    required String skuId,
    required CameraRemoteUpdateItem item,
    void Function(int received, int total)? onProgress,
  }) async {
    final client = _clientFactory();
    try {
      String downloadUrl;
      if (item.downloadUrl != null && item.downloadUrl!.isNotEmpty) {
        downloadUrl = item.downloadUrl!;
      } else if (item.releaseId != null) {
        downloadUrl = await _fetchDownloadUrl(client, item.releaseId!);
      } else {
        throw const HttpException('无可下载的更新包地址');
      }

      final resp = await client
          .send(http.Request('GET', Uri.parse(downloadUrl)))
          .timeout(const Duration(seconds: 20));
      if (resp.statusCode != 200) {
        throw HttpException('下载更新包失败: ${resp.statusCode}');
      }

      final total = resp.contentLength ?? item.sizeBytes;
      final dir = await _store.updatesTypeDir(skuId: skuId, type: item.type);
      final safeVersion = item.version.trim().replaceAll(
        RegExp(r'[\\/:*?"<>|]'),
        '_',
      );
      final partFile = File('${dir.path}/$safeVersion.tar.gz.part');
      final finalFile = File('${dir.path}/$safeVersion.tar.gz');
      final sink = partFile.openWrite();
      var received = 0;
      try {
        await for (final chunk in resp.stream) {
          received += chunk.length;
          sink.add(chunk);
          if (onProgress != null && total > 0) {
            onProgress(received, total);
          }
        }
        await sink.flush();
      } finally {
        await sink.close();
      }

      final expectedSha = item.sha256.trim().toLowerCase();
      if (expectedSha.isNotEmpty) {
        final actualSha = (await crypto.sha256.bind(partFile.openRead()).first)
            .toString()
            .toLowerCase();
        if (actualSha != expectedSha) {
          if (await partFile.exists()) await partFile.delete();
          throw const FormatException('更新包 SHA-256 校验失败');
        }
      }
      if (await finalFile.exists()) await finalFile.delete();
      return partFile.rename(finalFile.path);
    } finally {
      client.close();
    }
  }

  Future<Map<String, dynamic>?> _fetchReleaseType(
    http.Client client,
    String releaseType,
    String skuId,
  ) async {
    final resp = await client
        .get(
          _uri('/api/v1/release/latest', <String, String>{
            'releaseType': releaseType,
            if (skuId.isNotEmpty) 'skuCode': skuId,
            'currentVersionCode': '0',
          }),
        )
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) return null;
    final decoded = jsonDecode(resp.body);
    if (decoded is! Map) return null;
    final map = decoded.map((k, v) => MapEntry(k.toString(), v));
    if (map['isSuccess'] != true || map['result'] is! Map) return null;
    return (map['result'] as Map).map((k, v) => MapEntry(k.toString(), v));
  }

  CameraRemoteUpdateItem? _parseReleaseItem(
    String type,
    Map<String, dynamic>? result,
  ) {
    if (result == null || result['hasUpdate'] != true) return null;
    final url = result['downloadUrl']?.toString().trim();
    return CameraRemoteUpdateItem(
      type: type,
      version: '${result['versionName'] ?? ''}'.trim(),
      sizeBytes: _asInt(result['fileSize']),
      sha256: '${result['fileSha256'] ?? ''}'.trim(),
      downloadUrl: (url != null && url.isNotEmpty) ? url : null,
      releaseId: _asNullableInt(result['releaseId']),
    );
  }

  CameraRemoteUpdateItem? _parseLegacyItem(String type, dynamic raw) {
    if (raw is! Map) return null;
    final map = raw.map((k, v) => MapEntry(k.toString(), v));
    final rawUrl = map['url']?.toString().trim() ?? '';
    final resolvedUrl = rawUrl.isEmpty
        ? null
        : (rawUrl.startsWith('http://') || rawUrl.startsWith('https://')
              ? rawUrl
              : _uri(rawUrl).toString());
    return CameraRemoteUpdateItem(
      type: type,
      version: '${map['version'] ?? ''}'.trim(),
      sizeBytes: _asInt(map['size'] ?? map['size_bytes']),
      sha256: '${map['sha256'] ?? ''}'.trim(),
      downloadUrl: resolvedUrl,
    );
  }

  Future<String> _fetchDownloadUrl(http.Client client, int releaseId) async {
    final resp = await client
        .get(_uri('/api/v1/release/$releaseId/download'))
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) {
      throw HttpException('获取更新包下载链接失败: ${resp.statusCode}');
    }
    final decoded = jsonDecode(resp.body);
    if (decoded is! Map) throw const FormatException('更新下载链接响应格式异常');
    final map = decoded.map((k, v) => MapEntry(k.toString(), v));
    final url = map['result']?.toString().trim() ?? '';
    if (map['isSuccess'] != true || url.isEmpty) {
      throw HttpException('服务器未返回有效更新下载链接');
    }
    return url;
  }

  int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value) ?? 0;
    return 0;
  }

  int? _asNullableInt(dynamic value) {
    if (value == null) return null;
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }
}

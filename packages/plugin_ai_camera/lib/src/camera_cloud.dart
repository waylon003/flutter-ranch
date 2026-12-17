import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:path_provider/path_provider.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

import 'camera_board.dart';

const maxCameraBytes = 2147483648;

class CameraArchive {
  CameraArchive(this.db, this.cloud, this.scope, this.sn, {this.directory})
    : epoch = db.accountWriteEpoch(scope.userId);
  final RanchDatabase db;
  final CloudHttpClient Function() cloud;
  final RanchScope scope;
  final String sn;
  final Directory? directory;
  final int epoch;
  String get _prefix =>
      'camera.v1.${sha256.convert(utf8.encode(jsonEncode([scope.userId, scope.ranchId, sn])))}';
  String get _root => '/ranches/${Uri.encodeComponent(scope.ranchId)}/devices';
  final _objects = SignedMediaTransport(
    maxDownloadBytes: maxCameraBytes,
    allowInsecureLocal: const bool.fromEnvironment('ALLOW_DEV_CLOUD_HTTP'),
  );
  void close() => _objects.close();

  Stream<bool> watchBinding() =>
      (db.select(db.contractCache)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId) &
                row.cacheKey.equals('cloud:devices'),
          ))
          .watchSingleOrNull()
          .map((row) => row?.json)
          .distinct()
          .asyncMap((_) async {
            try {
              await requireBinding();
              return true;
            } catch (_) {
              return false;
            }
          })
          .distinct();

  /// 只有当前账号在当前牧场同步过的真实、有效绑定才能用于硬件控制。
  Future<void> requireBinding() async {
    db.checkAccountWriteEpoch(scope.userId, epoch);
    await deviceId(forControl: true);
    final device =
        await (db.select(db.localDevices)..where(
              (v) =>
                  v.accountId.equals(scope.userId) &
                  v.ranchId.equals(scope.ranchId) &
                  v.deviceSn.equals(sn),
            ))
            .getSingleOrNull();
    if (device?.productType != 'ai_camera' || device?.status != 'active') {
      throw const RanchFailure(FailureKind.forbidden, code: 'CAMERA_UNCLAIMED');
    }
  }

  /// 联网时先同步角色和归属。只有网络不可达时才允许沿用先前同步的绑定。
  Future<void> authorizeConnection({
    required Future<void> Function() refreshIdentity,
    required bool Function() canControl,
  }) async {
    void checkRole() {
      if (!canControl()) throw const RanchFailure(FailureKind.forbidden);
    }

    checkRole();
    try {
      await refreshIdentity();
      checkRole();
      await CloudWoolSyncEngine(
        database: db,
        client: cloud(),
        isAuthorized: (_) => canControl(),
      ).refreshDevices(scope);
    } on RanchFailure catch (error) {
      if (error.kind != FailureKind.network) rethrow;
    }
    await requireBinding();
    checkRole();
  }

  Future<void> remember(String ip) async {
    await db.transaction(() async {
      await requireBinding();
      await db.putCloudCache(scope, '$_prefix.ip', ip);
    });
  }

  Future<String?> address() async =>
      await db.readCloudCache(scope, '$_prefix.ip') as String?;
  Future<String> deviceId({bool forControl = false}) async {
    final items = await db.readCloudCache(scope, 'cloud:devices');
    if (items is List) {
      for (final v in items.whereType<CameraJson>()) {
        if (v['device_sn'] == sn &&
            v['product_type'] == 'ai_camera' &&
            v['ranch_id'] == scope.ranchId &&
            v['id'] is String) {
          final id = v['id'] as String;
          if (forControl &&
              (sn.trim().isEmpty ||
                  sn != sn.trim() ||
                  id.trim().isEmpty ||
                  id.startsWith('mock-') ||
                  v['status'] != 'active' ||
                  v['unbound_at'] != null)) {
            break;
          }
          return id;
        }
      }
    }
    throw const RanchFailure(FailureKind.conflict, code: 'CAMERA_UNCLAIMED');
  }

  Future<CameraJson> _request(String url, [CameraJson? data]) async {
    db.checkAccountWriteEpoch(scope.userId, epoch);
    final response = await cloud().request(
      data == null ? 'GET' : 'POST',
      url,
      scope: scope,
      body: data,
    );
    return jsonDecode(utf8.decode(response.bodyBytes)) as CameraJson;
  }

  Future<List<CameraJson>> history() async {
    final base = '$_root/${await deviceId()}/camera-sessions';
    final result = <CameraJson>[];
    String? cursor;
    final used = <String>{};
    do {
      final page = await _request(
        cursor == null
            ? base
            : '$base?cursor=${Uri.encodeQueryComponent(cursor)}',
      );
      result.addAll((page['items'] as List).cast<CameraJson>());
      cursor = page['next_cursor'] as String?;
      if (cursor != null && !used.add(cursor)) {
        throw const FormatException('Repeated cursor');
      }
    } while (cursor != null);
    return result;
  }

  static String sessionIdentity(CameraJson s) =>
      "${s['session_id']}-${s['started_at_ms']}";

  /// 将云端历史与本机待备份/缓存记录按场次与原始视频号去重合并，供「云端」页签统一展示。
  static List<CameraJson> mergeCloudAndLocal(
    List<CameraJson> cloud,
    List<CameraJson> local,
  ) {
    final localById = <String, CameraJson>{
      for (final item in local) sessionIdentity(item): item,
    };
    final seen = <String>{};
    final merged = <CameraJson>[];

    for (final remote in cloud) {
      final key = sessionIdentity(remote);
      seen.add(key);
      final cached = localById[key];
      final cachedVideos = <int, CameraJson>{
        for (final v in (cached?['videos'] as List? ?? []).cast<CameraJson>())
          if (v['id'] is int) v['id'] as int: v,
      };
      final remoteVideos = (remote['videos'] as List? ?? []).cast<CameraJson>();
      final videos = <CameraJson>[];
      final syncedIds = <int>{};
      for (final rv in remoteVideos) {
        final srcId = rv['source_video_id'];
        final lv = srcId is int ? cachedVideos[srcId] : null;
        if (srcId is int) syncedIds.add(srcId);
        videos.add({
          ...rv,
          'backed_up': true,
          if (rv['file_name'] == null && lv?['file_name'] is String)
            'file_name': lv!['file_name'],
          if (rv['started_at_ms'] == null && lv?['started_at_ms'] is int)
            'started_at_ms': lv!['started_at_ms'],
        });
      }
      for (final entry in cachedVideos.entries) {
        if (!syncedIds.contains(entry.key)) {
          videos.add({...entry.value, 'backed_up': false});
        }
      }
      merged.add({...remote, 'cloud_synced': true, 'videos': videos});
    }

    for (final item in local) {
      final key = sessionIdentity(item);
      if (seen.contains(key)) continue;
      final videos = [
        for (final v in (item['videos'] as List? ?? []).cast<CameraJson>())
          {...v, 'backed_up': v['backed_up'] == true},
      ];
      merged.add({...item, 'cloud_synced': false, 'videos': videos});
    }

    merged.sort(
      (a, b) => ((b['started_at_ms'] as int?) ?? 0).compareTo(
        (a['started_at_ms'] as int?) ?? 0,
      ),
    );
    return merged;
  }

  String _identity(CameraJson s) => sessionIdentity(s);
  Future<List<CameraJson>> local() async {
    final data = await db.readCloudCache(scope, '$_prefix.history');
    return data is List ? data.cast<CameraJson>().toList() : [];
  }

  Future<void> saveSession(CameraJson s, {CameraJson? video}) async {
    await db.transaction(() async {
      db.checkAccountWriteEpoch(scope.userId, epoch);
      final list = await local();
      final previous = list
          .where((v) => _identity(v) == _identity(s))
          .firstOrNull;
      final videos = [
        ...(previous?['videos'] as List? ?? []).cast<CameraJson>(),
      ];
      if (video != null) {
        videos.removeWhere((v) => v['id'] == video['id']);
        videos.add(video);
      }
      list.remove(previous);
      list.add({
        for (final field in [
          'session_id',
          'started_at_ms',
          'ended_at_ms',
          'total',
        ])
          field: s[field],
        'videos': videos,
      });
      list.sort(
        (a, b) =>
            (b['started_at_ms'] as int).compareTo(a['started_at_ms'] as int),
      );
      await db.putCloudCache(scope, '$_prefix.history', list);
    });
  }

  Future<File> file(CameraJson s, int id) async {
    final base = directory ?? await getApplicationSupportDirectory();
    final key = sha256.convert(utf8.encode('${_identity(s)}/$id'));
    return File('${base.path}/counter/$_prefix/$key.mp4');
  }

  Future<void> download(
    CameraBoard board,
    CameraJson s,
    CameraJson v,
    void Function(double?) progress,
  ) async {
    final id = v['id'] as int;
    final target = await file(s, id);
    final response = await board.download(id);
    final expected = v['file_size_bytes'] as int? ?? response.contentLength;
    final size = expected == 0 ? response.contentLength : expected;
    await target.parent.create(recursive: true);
    final part = File('${target.path}.part');
    var bytes = 0;
    try {
      await part.openWrite().addStreamAndClose(
        response.stream.timeout(const Duration(seconds: 25)).map((chunk) {
          bytes += chunk.length;
          if (bytes > maxCameraBytes || size != null && bytes > size) {
            throw const FormatException('Invalid file size');
          }
          progress(size == null ? null : bytes / size);
          return chunk;
        }),
      );
      if (bytes == 0 || size != null && bytes != size) {
        throw const FormatException('Incomplete file');
      }
      final hash = (await sha256.bind(part.openRead()).first).toString();
      db.checkAccountWriteEpoch(scope.userId, epoch);
      await part.rename(target.path);
      await saveSession(
        s,
        video: {
          'id': id,
          if (v['file_name'] is String) 'file_name': v['file_name'],
          if (v['started_at_ms'] is int) 'started_at_ms': v['started_at_ms'],
          'duration_ms': v['duration_ms'] ?? 0,
          'count_total': v['count_total'] ?? 0,
          'byte_size': bytes,
          'sha256': hash,
        },
      );
    } finally {
      if (await part.exists()) await part.delete();
    }
  }

  Future<void> upload(CameraJson s) async {
    final base = '$_root/${await deviceId()}/camera-sessions';
    final saved = (await local())
        .where((item) => _identity(item) == _identity(s))
        .firstOrNull;
    final pendingVideos =
        ((saved?['videos'] ?? s['videos']) as List? ?? const [])
            .cast<CameraJson>()
            .where((v) => v['id'] is int)
            .toList();
    final session = await _request(base, {
      for (final k in ['session_id', 'started_at_ms', 'ended_at_ms', 'total'])
        k: s[k],
    });
    final url = "$base/${session['id']}/video-uploads";
    for (final video in pendingVideos) {
      final f = await file(s, video['id']);
      final digest = (await sha256.bind(f.openRead()).first).toString();
      if (digest != video['sha256'] || await f.length() != video['byte_size']) {
        throw const FormatException('Local video mismatch');
      }
      final done = (session['videos'] as List).any(
        (v) => v['source_video_id'] == video['id'] && v['sha256'] == digest,
      );
      if (done) continue;
      final signed = await _request(url, {
        'source_video_id': video['id'],
        for (final k in ['duration_ms', 'count_total', 'sha256', 'byte_size'])
          k: video[k],
      });
      await _objects.put(signed, f);
      final confirmed = await _request("$url/${signed['upload_id']}/complete", {
        'completion_token': signed['completion_token'],
      });
      if (confirmed['sha256'] != digest) {
        throw const FormatException('Remote video mismatch');
      }
    }
    // 只标记这一次完整核验过的副本，不能把并发下载的新分段标成已备份。
    await db.transaction(() async {
      db.checkAccountWriteEpoch(scope.userId, epoch);
      final list = await local();
      final current = list
          .where((item) => _identity(item) == _identity(s))
          .firstOrNull;
      if (current == null) return;
      final verified = {for (final v in pendingVideos) v['id']: v['sha256']};
      for (final v in current['videos']) {
        if (verified[v['id']] == v['sha256']) v['backed_up'] = true;
      }
      await db.putCloudCache(scope, '$_prefix.history', list);
    });
  }

  Future<void> fromCloud(CameraJson s, CameraJson video) async {
    final base = '$_root/${await deviceId()}/camera-sessions';
    final signed = await _request(
      "$base/${s['id']}/videos/${video['id']}/download",
    );
    if (signed['sha256'] != video['sha256'] ||
        signed['byte_size'] != video['byte_size']) {
      throw const FormatException('Stale video');
    }
    final id = video['source_video_id'] as int;
    await _objects.download(signed, await file(s, id));
    await saveSession(s, video: {...video, 'id': id, 'backed_up': true});
  }
}

extension on IOSink {
  Future<void> addStreamAndClose(Stream<List<int>> data) async {
    try {
      await addStream(data);
    } finally {
      await close();
    }
  }
}

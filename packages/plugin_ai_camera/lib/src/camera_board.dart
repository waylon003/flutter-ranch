import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:ranch_core/ranch_core.dart';

import 'camera_ota.dart';

typedef CameraJson = Map<String, dynamic>;

/// 测试固件仅在设备 Wi-Fi 内提供 HTTP。此客户端不接触云令牌和设备同步令牌。
class CameraBoard {
  CameraBoard(
    String host, {
    http.Client? client,
    int port = 8080,
    this.authorize,
  }) : origin = Uri(scheme: 'http', host: host, port: port),
       _client =
           client ??
           IOClient(
             HttpClient()
               ..connectionTimeout = const Duration(seconds: 5)
               ..findProxy = (_) => 'DIRECT',
           ) {
    final a = InternetAddress.tryParse(host);
    if (port < 1 ||
        port > 65535 ||
        a == null ||
        a.type != InternetAddressType.IPv4 ||
        a.address != host ||
        !RegExp(
          r'^(10\.|192\.168\.|172\.(1[6-9]|2\d|3[01])\.)',
        ).hasMatch(host)) {
      _client.close();
      throw const FormatException('Invalid LAN address');
    }
  }
  final Uri origin;
  final Future<void> Function()? authorize;
  final http.Client _client;
  String? _sn;
  String? skuId;
  String? appVersion;
  String? modelVersion;
  bool collector = false;
  ({int total, int used})? storage;
  void close() => _client.close();

  Future<http.StreamedResponse> _request(
    String path, {
    String? body,
    String? type,
  }) async {
    await authorize?.call();
    final req = http.Request(
      body == null ? 'GET' : 'POST',
      origin.resolve(path),
    )..followRedirects = false;
    if (body != null) {
      req.headers['content-type'] = type ?? 'application/json';
      req.body = body;
    }
    if (path.startsWith('/api/events')) {
      req.headers['accept'] = 'text/event-stream';
    }
    final response = await _client
        .send(req)
        .timeout(const Duration(seconds: 10));
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await response.stream.listen(null).cancel();
      throw const RanchFailure(FailureKind.network);
    }
    return response;
  }

  Future<String> _text(String path, {String? body, String? type}) async {
    final response = await _request(path, body: body, type: type);
    final bytes = <int>[];
    await for (final part in response.stream.timeout(
      const Duration(seconds: 10),
    )) {
      if (bytes.length + part.length > 4 * 1024 * 1024) {
        throw const FormatException('Invalid payload');
      }
      bytes.addAll(part);
    }
    return utf8.decode(bytes);
  }

  Future<CameraJson> identify({required String expected}) async {
    if ((await _text('/api/ping')).trim().isEmpty) {
      throw const RanchFailure(FailureKind.network);
    }
    final info = jsonDecode(await _text('/api/info')) as CameraJson;
    final sn = info['device_sn'];
    if (sn is! String ||
        sn.trim().isEmpty ||
        sn.length > 128 ||
        sn != sn.trim() ||
        sn != expected ||
        (_sn != null && sn != _sn)) {
      throw const RanchFailure(FailureKind.conflict, code: 'CAMERA_IDENTITY');
    }
    final sku = info['sku_id'];
    final status = info['status'];
    if (info['ok'] == false ||
        !(sku is String &&
                (sku.toLowerCase().contains('sheep') ||
                    sku == 'rv1126b-datacollector') ||
            status is Map &&
                (status.containsKey('counter_total') ||
                    (status['data'] is Map &&
                        status['data'].containsKey('counter_total'))))) {
      throw const RanchFailure(FailureKind.conflict, code: 'CAMERA_IDENTITY');
    }
    collector = sku == 'rv1126b-datacollector';
    skuId = sku is String && sku.trim().isNotEmpty ? sku.trim() : null;
    final statusMap = status is Map
        ? (status['data'] is Map ? status['data'] as Map : status)
        : null;
    String? pickVersion(List<String> keys) {
      for (final key in keys) {
        final direct = info[key];
        if (direct is String && direct.trim().isNotEmpty) return direct.trim();
        final nested = statusMap?[key];
        if (nested is String && nested.trim().isNotEmpty) return nested.trim();
      }
      return null;
    }

    appVersion = pickVersion(['app_version', 'firmware_version', 'version']);
    modelVersion = pickVersion(['model_version']);
    _sn = sn;
    return info;
  }

  Future<void> _verify() async {
    final sn = _sn;
    if (sn == null) throw const RanchFailure(FailureKind.unauthorized);
    await identify(expected: sn);
  }

  Future<String> preview() async {
    await _verify();
    final sdp = await _text(
      '/api/preview.sdp?port=5601&ts=${DateTime.now().millisecondsSinceEpoch}',
    );
    // 只允许设备声明的 H.264 RTP 视频。不要把任意地址、播放列表或文件交给解码器。
    final lines = const LineSplitter().convert(sdp);
    final destinations = lines.where((l) => l.startsWith('c=')).toList();
    final receiver = destinations.length == 1
        ? InternetAddress.tryParse(destinations.single.split(' ').last)
        : null;
    if (receiver == null ||
        receiver.type != InternetAddressType.IPv4 ||
        receiver.isMulticast ||
        !lines.contains('v=0') ||
        lines.where((v) => v.startsWith('m=')).length != 1 ||
        !lines.any((v) => RegExp(r'^m=video 5601 RTP/AVP \d+').hasMatch(v)) ||
        !lines.any((v) => v.toUpperCase().contains('H264/90000'))) {
      throw const FormatException('Invalid camera SDP');
    }
    return '${lines.where((line) => RegExp(r'^(v=|o=|s=|t=|c=|m=|a=rtpmap:|a=fmtp:|a=recvonly|a=sendonly|a=rtcp-mux)').hasMatch(line)).join('\r\n')}\r\n';
  }

  Future<void> stopPreview() async {
    await _verify();
    await _text('/api/preview/stop', body: '');
  }

  Future<void> record(bool start) async {
    await _verify();
    final message = await _text(
      '/api/op',
      body: jsonEncode({'op': start ? 'counter_start' : 'counter_stop'}),
    );
    if (message.trim().startsWith('{') && jsonDecode(message)['ok'] == false) {
      throw const RanchFailure(FailureKind.server);
    }
  }

  Future<void> resetCounter() async {
    await _verify();
    final message = await _text(
      '/api/op',
      body: jsonEncode({'op': 'counter_reset'}),
    );
    if (message.trim().startsWith('{') && jsonDecode(message)['ok'] == false) {
      throw const RanchFailure(FailureKind.server);
    }
  }

  Future<void> setControlMode(String mode) async {
    await _verify();
    final normalized = mode.trim().toUpperCase();
    if (normalized != 'AUTO' && normalized != 'MANUAL') {
      throw ArgumentError.value(mode, 'mode', 'Expected AUTO or MANUAL');
    }
    final message = await _text(
      '/api/op',
      body: jsonEncode({'op': 'set_control_mode', 'mode': normalized}),
    );
    if (message.trim().startsWith('{') && jsonDecode(message)['ok'] == false) {
      throw const RanchFailure(FailureKind.server);
    }
  }

  Future<CameraJson> createUpdateSession(String kind) async {
    await _verify();
    final normalized = kind == 'firmware' ? 'app' : kind;
    final decoded =
        jsonDecode(
              await _text(
                '/api/update/session',
                body: jsonEncode({'kind': normalized}),
              ),
            )
            as CameraJson;
    if (decoded['ok'] == false) {
      throw const RanchFailure(FailureKind.server);
    }
    return decoded;
  }

  Future<CameraJson> queryUpdateSession(String sessionId) async {
    await _verify();
    return jsonDecode(await _text('/api/update/session/$sessionId'))
        as CameraJson;
  }

  Future<int> uploadUpdateChunk({
    required String sessionId,
    required int offset,
    required List<int> bytes,
  }) async {
    await _verify();
    final req = http.Request(
      'POST',
      origin.resolve('/api/update/chunk/$sessionId?offset=$offset'),
    )..followRedirects = false;
    req.headers['content-type'] = 'application/octet-stream';
    req.bodyBytes = bytes;
    final response = await _client
        .send(req)
        .timeout(const Duration(seconds: 20));
    final bodyBytes = await response.stream.toBytes();
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw const RanchFailure(FailureKind.network);
    }
    final decoded = jsonDecode(utf8.decode(bodyBytes)) as CameraJson;
    return (decoded['next_offset'] as num?)?.toInt() ?? offset + bytes.length;
  }

  Future<CameraJson> commitUpdate({
    required String sessionId,
    required String sha256,
    required int size,
  }) async {
    await _verify();
    final decoded =
        jsonDecode(
              await _text(
                '/api/update/commit/$sessionId',
                body: jsonEncode({'sha256': sha256, 'size': size}),
              ),
            )
            as CameraJson;
    if (decoded['ok'] == false) {
      throw const RanchFailure(FailureKind.server);
    }
    return decoded;
  }

  Future<CameraJson> installLocalUpdate(
    CameraLocalUpdateItem item, {
    void Function(double progress, String stage)? onProgress,
  }) async {
    final file = File(item.filePath);
    if (!await file.exists()) {
      throw FileSystemException('更新包不存在', item.filePath);
    }
    onProgress?.call(0.02, 'create_session');
    final created = await createUpdateSession(item.deviceKind);
    final sessionId = created['session_id']?.toString().trim() ?? '';
    if (sessionId.isEmpty) {
      throw const FormatException('Missing update session_id');
    }
    final chunkSize = ((created['chunk_size'] as num?)?.toInt() ?? 1024 * 1024)
        .clamp(4096, 4 * 1024 * 1024);

    onProgress?.call(0.06, 'hashing');
    final digest = (await crypto.sha256.bind(file.openRead()).first).toString();
    final total = await file.length();

    final raf = await file.open();
    var offset = 0;
    try {
      while (offset < total) {
        final remain = total - offset;
        final size = remain < chunkSize ? remain : chunkSize;
        final chunk = await raf.read(size);
        if (chunk.isEmpty) break;
        offset = await uploadUpdateChunk(
          sessionId: sessionId,
          offset: offset,
          bytes: chunk,
        );
        if (total > 0) {
          onProgress?.call(0.08 + 0.84 * (offset / total), 'uploading');
        }
      }
    } finally {
      await raf.close();
    }

    onProgress?.call(0.95, 'committing');
    final result = await commitUpdate(
      sessionId: sessionId,
      sha256: digest,
      size: total,
    );
    onProgress?.call(1.0, 'committed');
    return result;
  }

  Stream<CameraJson> events() async* {
    await _verify();
    final r = await _request('/api/events?tail=1&replay_session=0');
    var event = '';
    final data = StringBuffer();
    await for (final line
        in r.stream
            .timeout(const Duration(seconds: 22))
            .transform(utf8.decoder)
            .transform(const LineSplitter())) {
      if (line.startsWith('event:')) event = line.substring(6).trim();
      if (line.startsWith('data:')) data.writeln(line.substring(5).trimLeft());
      if (data.length > 65536) throw const FormatException('Invalid event');
      if (line.isNotEmpty) continue;
      final name = event, raw = data.toString();
      event = '';
      data.clear();
      if (raw.isEmpty) continue;
      try {
        final v = jsonDecode(raw);
        final eventName = v is CameraJson
            ? (v['event']?.toString() ?? name)
            : null;
        final isSupportedEvent =
            eventName == 'STATUS_REPORT' ||
            eventName == 'COUNTER_STATUS' ||
            (eventName != null && eventName.startsWith('UPDATE_'));
        if (v is! CameraJson || !isSupportedEvent) {
          continue;
        }
        final info = v['data'] ?? v;
        if (info is CameraJson &&
            (info['device_sn'] == null || info['device_sn'] == _sn)) {
          if (eventName != null && eventName.startsWith('UPDATE_')) {
            yield <String, dynamic>{...info, '_event': eventName};
          } else {
            yield info;
          }
        }
      } on FormatException {
        continue;
      }
    }
  }

  Future<List<CameraJson>> sessions({int offset = 0}) async {
    await _verify();
    final root =
        jsonDecode(await _text('/api/files?limit=50&offset=$offset'))
            as CameraJson;
    final disk = root['storage'];
    storage = null;
    if (disk case {
      'total_bytes': int total,
      'free_bytes': int free,
    } when total > 0 && free >= 0 && free <= total) {
      storage = (total: total, used: total - free);
    }
    return (root['sessions'] as List)
        .whereType<CameraJson>()
        .where((s) => positiveId(s['session_id']))
        .toList();
  }

  static bool positiveId(Object? id) => id is int && id > 0;
  Future<List<CameraJson>> videos(int sessionId) async {
    await _verify();
    final root =
        jsonDecode(await _text('/api/files/session/$sessionId')) as CameraJson;
    return (root['videos'] as List)
        .whereType<CameraJson>()
        .where(
          (v) =>
              v['file_deleted'] != true &&
              positiveId(v['id']) &&
              (v['session_id'] == null || v['session_id'] == sessionId),
        )
        .toList();
  }

  Future<void> deleteVideo(int id) async {
    await _verify();
    final message = await _text(
      '/api/files/video/delete',
      body: 'video_id=$id&delete_file=true&keep_record=true',
      type: 'application/x-www-form-urlencoded',
    );
    if (jsonDecode(message)['ok'] != true) {
      throw const RanchFailure(FailureKind.server);
    }
  }

  Future<void> deleteSession(int sessionId, {bool deleteFiles = true}) async {
    await _verify();
    final message = await _text(
      '/api/files/session/delete',
      body: jsonEncode({'session_id': sessionId, 'delete_files': deleteFiles}),
    );
    if (jsonDecode(message)['ok'] != true) {
      throw const RanchFailure(FailureKind.server);
    }
  }

  /// 只向已核对身份的同一台板端请求小图，不跟随外链，也不为取封面下载录像。
  Future<Uint8List?> cover(CameraJson video) async {
    for (final key in ['thumbnail_url', 'cover_url', 'preview_url']) {
      final raw = video[key];
      if (raw is! String || raw.trim().isEmpty) continue;
      final url = origin.resolve(raw);
      if (url.scheme != origin.scheme ||
          url.host != origin.host ||
          url.port != origin.port ||
          url.userInfo.isNotEmpty ||
          url.path.startsWith('//') ||
          url.path.startsWith('/api/files/download/')) {
        continue;
      }
      await _verify();
      final response = await _request(url.toString());
      const limit = 1024 * 1024;
      final type = response.headers['content-type']?.split(';').first;
      if ((response.contentLength ?? 0) > limit ||
          !const ['image/jpeg', 'image/png', 'image/webp'].contains(type)) {
        await response.stream.listen(null).cancel();
        return null;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.stream.timeout(
        const Duration(seconds: 5),
      )) {
        if (bytes.length + chunk.length > limit) return null;
        bytes.add(chunk);
      }
      return bytes.takeBytes();
    }
    return null;
  }

  Future<http.StreamedResponse> download(int id) async {
    await _verify();
    return _request('/api/files/download/$id');
  }
}

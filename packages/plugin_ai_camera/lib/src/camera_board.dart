import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:ranch_core/ranch_core.dart';

typedef CameraJson = Map<String, dynamic>;

/// 测试固件仅在设备 Wi-Fi 内提供 HTTP。此客户端不接触云令牌和设备同步令牌。
class CameraBoard {
  CameraBoard(String host, {http.Client? client, int port = 8080})
    : origin = Uri(scheme: 'http', host: host, port: port),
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
  final http.Client _client;
  String? _sn;
  bool collector = false;
  ({int total, int used})? storage;
  void close() => _client.close();

  Future<http.StreamedResponse> _request(
    String path, {
    String? body,
    String? type,
  }) async {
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

  Future<CameraJson> identify({String? expected}) async {
    if ((await _text('/api/ping')).trim().isEmpty) {
      throw const RanchFailure(FailureKind.network);
    }
    final info = jsonDecode(await _text('/api/info')) as CameraJson;
    final sn = info['device_sn'];
    if (sn is! String ||
        sn.trim().isEmpty ||
        sn.length > 128 ||
        sn != sn.trim() ||
        (expected != null && sn != expected)) {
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
        if (v is! CameraJson || (v['event'] ?? name) != 'STATUS_REPORT') {
          continue;
        }
        final info = v['data'] ?? v;
        if (info is CameraJson &&
            (info['device_sn'] == null || info['device_sn'] == _sn)) {
          yield info;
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

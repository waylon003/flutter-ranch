import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plugin_ai_camera/plugin_ai_camera.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

void main() {
  const scope = RanchScope(userId: 'user-a', ranchId: 'ranch-a');
  const info = {'ok': true, 'device_sn': 'SC-018', 'sku_id': 'rv1126b-sheep'};
  test('按板端协议连接、解析 SSE、收发录像指令，局域网不带云端凭据', () async {
    final ops = <String>[];
    final board = CameraBoard(
      '10.42.0.1',
      client: MockClient((req) async {
        expect(req.url.origin, 'http://10.42.0.1:8080');
        expect(req.headers.containsKey('authorization'), isFalse);
        expect(req.followRedirects, isFalse);
        switch (req.url.path) {
          case '/api/ping':
            return http.Response('{"ok":true}', 200);
          case '/api/info':
            return http.Response(jsonEncode(info), 200);
          case '/api/events':
            return http.Response(
              'event: STATUS_REPORT\ndata: {"data":{"counter_total":27,"battery_percent":84}}\n\n',
              200,
            );
          case '/api/op':
            ops.add(jsonDecode(req.body)['op']);
            return http.Response('{"ok":true}', 200);
          case '/api/preview.sdp':
            return http.Response(
              'v=0\nc=IN IP4 10.42.0.8\nt=0 0\nm=video 5601 RTP/AVP 96\na=rtpmap:96 H264/90000\n',
              200,
            );
          default:
            throw StateError(req.url.path);
        }
      }),
    );
    addTearDown(board.close);
    await board.identify(expected: 'SC-018');
    expect((await board.events().first)['counter_total'], 27);
    expect(await board.preview(), contains('10.42.0.8'));
    await board.record(true);
    await board.record(false);
    expect(ops, ['counter_start', 'counter_stop']);
  });
  test('禁止公网设备地址，换设备后拒绝发送控制命令', () async {
    expect(() => CameraBoard('8.8.8.8'), throwsFormatException);
    var sn = 'SC-018';
    final board = CameraBoard(
      '10.42.0.1',
      client: MockClient((req) async {
        expect(req.method, 'GET');
        return http.Response(jsonEncode({...info, 'device_sn': sn}), 200);
      }),
    );
    addTearDown(board.close);
    await board.identify();
    sn = 'SC-019';
    await expectLater(board.record(true), throwsA(isA<RanchFailure>()));
  });
  test('离线下载可回读，记录按账号和牧场隔离，未认领不能备份', () async {
    final db = RanchDatabase.memory();
    final dir = await Directory.systemTemp.createTemp('counter-test');
    addTearDown(db.close);
    addTearDown(() => dir.delete(recursive: true));
    final store = CameraArchive(
      db,
      () => throw StateError('unexpected cloud request'),
      scope,
      'SC-018',
      directory: dir,
    );
    addTearDown(store.close);
    await store.remember('10.42.0.1', 'counter');
    final board = CameraBoard(
      '10.42.0.1',
      client: MockClient(
        (req) async => req.url.path.endsWith('/84')
            ? http.Response.bytes([1, 2, 3, 4], 200)
            : http.Response(jsonEncode(info), 200),
      ),
    );
    addTearDown(board.close);
    await board.identify();
    const s = {
      'session_id': 12,
      'started_at_ms': 1234,
      'ended_at_ms': 5678,
      'total': 27,
    };
    await store.download(board, s, {
      'id': 84,
      'duration_ms': 4444,
      'file_size_bytes': 4,
      'count_total': 27,
    }, (_) {});
    await store.saveSession(s);
    final local = (await store.local()).single;
    expect(local['total'], 27);
    expect(local['videos'], hasLength(1));
    expect(await (await store.file(s, 84)).readAsBytes(), [1, 2, 3, 4]);
    await expectLater(store.upload(local), throwsA(isA<RanchFailure>()));
    for (final other in const [
      RanchScope(userId: 'user-b', ranchId: 'ranch-a'),
      RanchScope(userId: 'user-a', ranchId: 'ranch-b'),
    ]) {
      final archive = CameraArchive(
        db,
        () => throw StateError('cloud'),
        other,
        'SC-018',
        directory: dir,
      );
      addTearDown(archive.close);
      expect(await archive.local(), isEmpty);
      expect(await (await archive.file(s, 84)).exists(), isFalse);
    }
  });
}

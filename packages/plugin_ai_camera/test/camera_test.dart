import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:plugin_ai_camera/plugin_ai_camera.dart';
import 'package:plugin_ai_camera/src/camera_album.dart';
import 'package:plugin_ai_camera/src/camera_video.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

void main() {
  const scope = RanchScope(userId: 'user-a', ranchId: 'ranch-a');
  const info = {'ok': true, 'device_sn': 'SC-018', 'sku_id': 'rv1126b-sheep'};
  test('读取同设备封面与存储量，忽略外链、视频地址和过大的响应', () async {
    final paths = <String>[];
    final board = CameraBoard(
      '10.42.0.1',
      client: MockClient((r) async {
        expect(r.url.origin, 'http://10.42.0.1:8080');
        expect(r.followRedirects, isFalse);
        expect(r.headers.containsKey('authorization'), isFalse);
        if (r.url.path == '/api/files') {
          return http.Response(
            '{"storage":{"total_bytes":40,"free_bytes":32},"sessions":[]}',
            200,
          );
        }
        if (r.url.path.startsWith('/thumb')) {
          paths.add(r.url.path);
          return http.Response.bytes(
            r.url.path == '/thumb/big'
                ? List.filled(1024 * 1024 + 1, 0)
                : [1, 2, 3],
            200,
            headers: {'content-type': 'image/jpeg'},
          );
        }
        return http.Response(jsonEncode(info), 200);
      }),
    );
    addTearDown(board.close);
    await board.identify();
    await board.sessions();
    expect(board.storage, (total: 40, used: 8));
    expect(
      await board.cover({'thumbnail_url': 'https://example.com/thumb'}),
      isNull,
    );
    expect(
      await board.cover({'thumbnail_url': '//10.42.0.9:8080/thumb'}),
      isNull,
    );
    expect(
      await board.cover({'thumbnail_url': '/api/files/download/1'}),
      isNull,
    );
    expect(await board.cover({'cover_url': '/thumb/1'}), [1, 2, 3]);
    expect(
      await board.cover({'preview_url': 'http://10.42.0.1:8080/thumb/big'}),
      isNull,
    );
    expect(paths, ['/thumb/1', '/thumb/big']);
  });
  test('回放时长支持小时，采集版不显示假计数，云端视频按原始 ID 匹配', () {
    expect(cameraClock(3661000), '01:01:01');
    expect(cameraClock(8000), '00:08');
    const clip = CameraClip(
      {'total': null},
      {'id': 'uuid', 'source_video_id': 32, 'count_total': 0},
    );
    expect(clip.count, isNull);
    expect(clip.id, 32);
    expect(clip.timestamp, isEmpty);
  });
  test('验收端口与真实设备默认端口独立', () async {
    final board = CameraBoard(
      '192.168.1.10',
      port: 8081,
      client: MockClient((request) async {
        expect(request.url.port, 8081);
        return http.Response(jsonEncode(info), 200);
      }),
    );
    addTearDown(board.close);
    await board.identify(expected: 'SC-018');
    expect(() => CameraBoard('192.168.1.10', port: 0), throwsFormatException);
  });

  for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
    testWidgets('封面只加载一次，点击进入分段详情并返回操作，1.3 倍字号 ${locale.languageCode}', (
      tester,
    ) async {
      final strings = await RanchStrings.loadLocale(locale.languageCode);
      const clip = CameraClip(
        {'total': 27, 'session_id': 82, 'started_at_ms': 1797329012259},
        {
          'id': 12,
          'count_total': 7,
          'duration_ms': 8000,
          'file_size_bytes': 512,
        },
      );
      var loads = 0;
      ClipAction? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: moxtonTheme(),
          supportedLocales: ranchSupportedLocales,
          locale: locale,
          localizationsDelegates: ranchLocalizationsDelegates,
          builder: (ctx, child) => MediaQuery(
            data: MediaQuery.of(
              ctx,
            ).copyWith(textScaler: const TextScaler.linear(1.3)),
            child: child!,
          ),
          home: Scaffold(
            body: Builder(
              builder: (context) => Center(
                child: SizedBox(
                  width: 320,
                  child: StatefulBuilder(
                    builder: (ctx, rebuild) => Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CameraAlbumTile(
                          clip: clip,
                          cloud: false,
                          enabled: true,
                          busy: false,
                          load: () async {
                            loads++;
                            return const ClipMedia();
                          },
                          action: null,
                          open: (media) async {
                            selected = await Navigator.push<ClipAction>(
                              context,
                              MaterialPageRoute(
                                builder: (_) => CameraClipPage(
                                  clip: clip,
                                  media: media,
                                  sn: 'SC-018',
                                  actions: const [ClipAction.download],
                                ),
                              ),
                            );
                          },
                        ),
                        IconButton(
                          onPressed: () => rebuild(() {}),
                          icon: const Icon(Icons.refresh),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('00:08'), findsOneWidget);
      await tester.tap(find.byIcon(Icons.refresh));
      await tester.pumpAndSettle();
      expect(loads, 1);
      await tester.tap(find.byType(CameraAlbumTile));
      await tester.pumpAndSettle();
      expect(find.text(strings.text('cameraClipTotal')), findsOneWidget);
      expect(find.text(strings.text('cameraSessionTotal')), findsOneWidget);
      final button = find.text(strings.text('cameraDownload'));
      await tester.ensureVisible(button);
      await tester.pumpAndSettle();
      await tester.tap(button);
      await tester.pumpAndSettle();
      expect(selected, ClipAction.download);
      expect(tester.takeException(), isNull);
    });
    testWidgets('实时取景线可关闭，录制提示独立且支持 1.3 倍字号 ${locale.languageCode}', (
      tester,
    ) async {
      final s = await RanchStrings.loadLocale(locale.languageCode);
      Future<void> show(bool recording) async {
        await tester.pumpWidget(
          MaterialApp(
            theme: moxtonTheme(),
            locale: locale,
            supportedLocales: ranchSupportedLocales,
            localizationsDelegates: ranchLocalizationsDelegates,
            home: Scaffold(
              body: Center(
                child: MediaQuery(
                  data: const MediaQueryData(
                    textScaler: TextScaler.linear(1.3),
                  ),
                  child: SizedBox(
                    width: 320,
                    height: 180,
                    child: CameraViewfinder(recording: recording),
                  ),
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      await show(false);
      expect(find.byType(Divider), findsNWidgets(2));
      expect(find.text(s.text('cameraRecording')), findsNothing);
      await tester.tap(find.byTooltip(s.text('cameraHideGuides')));
      await tester.pumpAndSettle();
      await show(true);
      expect(find.byType(Divider), findsNothing);
      expect(find.text(s.text('cameraRecording')), findsOneWidget);
      expect(
        tester.getSize(find.byType(IconButton)).shortestSide,
        greaterThanOrEqualTo(48),
      );
      await tester.tap(find.byTooltip(s.text('cameraShowGuides')));
      await tester.pumpAndSettle();
      expect(find.byType(Divider), findsNWidgets(2));
      expect(tester.takeException(), isNull);
    });
  }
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
  test('云端历史合并本机待备份与已同步分段，按场次和原始视频号去重', () {
    final merged = CameraArchive.mergeCloudAndLocal(
      [
        {
          'id': 'cloud-session-1',
          'session_id': 100,
          'started_at_ms': 2000,
          'ended_at_ms': 9000,
          'total': 27,
          'videos': [
            {
              'id': 'cloud-vid-1',
              'source_video_id': 5,
              'duration_ms': 8000,
              'count_total': 15,
              'byte_size': 1024,
              'sha256': 'aaa',
            },
          ],
        },
      ],
      [
        {
          'session_id': 100,
          'started_at_ms': 2000,
          'ended_at_ms': 9000,
          'total': 27,
          'videos': [
            {
              'id': 5,
              'file_name': 'clip_5.mp4',
              'duration_ms': 8000,
              'count_total': 15,
              'byte_size': 1024,
              'sha256': 'aaa',
              'backed_up': true,
            },
            {
              'id': 6,
              'file_name': 'clip_6.mp4',
              'duration_ms': 4000,
              'count_total': 12,
              'byte_size': 512,
              'sha256': 'bbb',
            },
          ],
        },
        {
          'session_id': 200,
          'started_at_ms': 5000,
          'ended_at_ms': 8000,
          'total': 10,
          'videos': [
            {
              'id': 9,
              'duration_ms': 3000,
              'count_total': 10,
              'byte_size': 256,
              'sha256': 'ccc',
            },
          ],
        },
      ],
    );
    expect(merged, hasLength(2));
    // 按时间倒序，最新待备份场次排在前面。
    expect(merged[0]['session_id'], 200);
    expect(merged[0]['cloud_synced'], isFalse);
    expect((merged[0]['videos'] as List).single['backed_up'], isFalse);
    // 已在云端的场次去重 video 5、继承文件名，同时保留未上传的 video 6。
    expect(merged[1]['session_id'], 100);
    expect(merged[1]['cloud_synced'], isTrue);
    final videos = (merged[1]['videos'] as List).cast<CameraJson>();
    expect(videos, hasLength(2));
    expect(videos[0]['source_video_id'], 5);
    expect(videos[0]['backed_up'], isTrue);
    expect(videos[0]['file_name'], 'clip_5.mp4');
    expect(videos[1]['id'], 6);
    expect(videos[1]['backed_up'], isFalse);
  });

  testWidgets('全屏回放自动切换横屏与沉浸态，退出或销毁时恢复竖屏', (tester) async {
    final orientations = <List<Object?>>[];
    final uiModes = <Object?>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
          if (call.method == 'SystemChrome.setPreferredOrientations') {
            orientations.add((call.arguments as List).cast<Object?>());
          } else if (call.method == 'SystemChrome.setEnabledSystemUIMode') {
            uiModes.add(call.arguments);
          }
          return null;
        });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, null);
    });
    const clip = CameraClip(
      {'total': 27, 'session_id': 82, 'started_at_ms': 1797329012259},
      {'id': 12, 'count_total': 7, 'duration_ms': 8000, 'byte_size': 512},
    );
    await tester.pumpWidget(
      MaterialApp(
        theme: moxtonTheme(),
        supportedLocales: ranchSupportedLocales,
        locale: const Locale('zh', 'CN'),
        localizationsDelegates: ranchLocalizationsDelegates,
        home: const CameraClipPage(
          clip: clip,
          media: ClipMedia(path: '/tmp/sample.mp4'),
          sn: 'SC-018',
          actions: [],
        ),
      ),
    );
    await tester.pumpAndSettle();
    final state = tester.state(find.byType(CameraClipPage)) as dynamic;
    // 通过回调入口验证全屏横屏与恢复行为（平台播放器在非 Android 测试环境不渲染 AndroidView）。
    expect(orientations, isEmpty);
    state.setExpandedForTest(true);
    await tester.pump();
    expect(orientations.last, [
      'DeviceOrientation.landscapeLeft',
      'DeviceOrientation.landscapeRight',
    ]);
    expect(uiModes.last, 'SystemUiMode.immersiveSticky');
    state.setExpandedForTest(false);
    await tester.pump();
    expect(orientations.last, ['DeviceOrientation.portraitUp']);
    expect(uiModes.last, 'SystemUiMode.edgeToEdge');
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

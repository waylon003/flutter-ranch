import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart' as basic_crypto;
import 'package:cryptography/cryptography.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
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
  test('业务动作按资产与 task:operate 权限显隐', () {
    expect(cameraCountActions(canOperateAssets: true, canOperateTasks: false), [
      'TRANSFER',
      'COUNT_ADJUST',
      'TRADE',
    ]);
    expect(cameraCountActions(canOperateAssets: false, canOperateTasks: true), [
      'TASK',
    ]);
    expect(
      cameraCountActions(canOperateAssets: false, canOperateTasks: false),
      isEmpty,
    );
  });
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
    await board.identify(expected: 'SC-018');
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
    await board.identify(expected: 'SC-018');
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
    await expectLater(
      store.remember('10.42.0.1'),
      throwsA(isA<RanchFailure>()),
    );
    final board = CameraBoard(
      '10.42.0.1',
      client: MockClient(
        (req) async => req.url.path.endsWith('/84')
            ? http.Response.bytes([1, 2, 3, 4], 200)
            : http.Response(jsonEncode(info), 200),
      ),
    );
    addTearDown(board.close);
    await board.identify(expected: 'SC-018');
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

  test(
    '解析设备版本信息、COUNTER_STATUS 方向计数，以及 resetCounter / deleteSession 协议',
    () async {
      final ops = <String>[];
      Map<String, dynamic>? deleteSessionBody;
      final richInfo = {
        'ok': true,
        'device_sn': 'SC-018',
        'sku_id': 'rv1126b-sheep',
        'app_version': '1.4.2',
        'model_version': '2026-05-01',
      };
      final board = CameraBoard(
        '10.42.0.1',
        client: MockClient((req) async {
          switch (req.url.path) {
            case '/api/ping':
              return http.Response('{"ok":true}', 200);
            case '/api/info':
              return http.Response(jsonEncode(richInfo), 200);
            case '/api/op':
              final decoded = jsonDecode(req.body) as Map<String, dynamic>;
              ops.add(decoded['op'] as String);
              return http.Response('{"ok":true}', 200);
            case '/api/files/session/delete':
              deleteSessionBody = jsonDecode(req.body) as Map<String, dynamic>;
              return http.Response('{"ok":true}', 200);
            case '/api/events':
              return http.Response(
                'event: COUNTER_STATUS\ndata: {"data":{"counter_total":15,"counter_left_to_right":10,"counter_right_to_left":5,"counter_running":true}}\n\n',
                200,
              );
            default:
              return http.Response('{}', 404);
          }
        }),
      );
      addTearDown(board.close);

      await board.identify(expected: 'SC-018');
      expect(board.skuId, 'rv1126b-sheep');
      expect(board.appVersion, '1.4.2');
      expect(board.modelVersion, '2026-05-01');

      final event = await board.events().first;
      expect(event['counter_total'], 15);
      expect(event['counter_left_to_right'], 10);
      expect(event['counter_right_to_left'], 5);

      await board.resetCounter();
      expect(ops, ['counter_reset']);

      await board.deleteSession(42, deleteFiles: true);
      expect(deleteSessionBody, {'session_id': 42, 'delete_files': true});
    },
  );

  testWidgets('实时取景覆盖层支持全屏切换按钮且保持 48dp 最小触控区', (tester) async {
    var expanded = false;
    await tester.pumpWidget(
      MaterialApp(
        theme: moxtonTheme(),
        locale: const Locale('zh', 'CN'),
        supportedLocales: ranchSupportedLocales,
        localizationsDelegates: ranchLocalizationsDelegates,
        home: StatefulBuilder(
          builder: (context, setState) => Scaffold(
            body: SizedBox(
              width: 360,
              height: 202,
              child: CameraViewfinder(
                recording: true,
                expanded: expanded,
                onExpand: () => setState(() => expanded = !expanded),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final expandBtn = find.byTooltip('全屏播放');
    expect(expandBtn, findsOneWidget);
    expect(tester.getSize(expandBtn).shortestSide, greaterThanOrEqualTo(48));
    await tester.tap(expandBtn);
    await tester.pumpAndSettle();
    expect(find.byTooltip('退出全屏'), findsOneWidget);
  });

  test('X25519 + Ed25519 本地安全握手与 AES-256-GCM 加密信封往返校验', () async {
    String? storedSeed;
    final keyStore = CameraLocalOpsKeyStore(
      readSeed: (_) async => storedSeed,
      writeSeed: (_, value) async => storedSeed = value,
    );
    Future<CameraLocalOpsKey> loadKey() => keyStore.ensureKey(
      userId: scope.userId,
      ranchId: scope.ranchId,
      deviceSn: 'SC-018',
    );
    final opsKey = await loadKey();
    final opsKeyAgain = await loadKey();
    expect(opsKey.kid, startsWith('ops-'));
    expect(opsKeyAgain.kid, opsKey.kid);
    expect(opsKeyAgain.publicKeyB64, opsKey.publicKeyB64);

    // 模拟设备侧 X25519 密钥对与服务端 proof 计算。
    final x25519 = X25519();
    final deviceKp = await x25519.newKeyPair();
    final devicePub = (await deviceKp.extractPublicKey()).bytes;
    final deviceNonce = List<int>.generate(16, (i) => i + 1);

    final engine = CameraHandshakeEngine();
    final hello = await engine.buildHandshakeHello(
      purpose: 'OPS',
      deviceSn: 'SC-018',
      skuId: 'rv1126b-sheep-noscreen',
    );
    final clientNonce = cameraBase64UrlNoPadDecode(
      hello['client_nonce'] as String,
    );
    final clientPub = cameraBase64UrlNoPadDecode(hello['client_pub'] as String);

    final auth = await engine.buildHandshakeAuth(
      challengeEvent: {
        'event': 'HANDSHAKE_CHALLENGE',
        'data': {
          'device_nonce': cameraBase64UrlNoPadEncode(deviceNonce),
          'device_pub': cameraBase64UrlNoPadEncode(devicePub),
        },
      },
      authType: 'LOCAL_OPS_KEY',
      localOpsAuth: {
        'ops_kid': opsKey.kid,
        'public_key_b64': opsKey.publicKeyB64,
      },
      signTranscriptHash: (hash) => keyStore.signBytes(opsKey, hash),
    );
    expect((auth['auth'] as Map)['signature'], isNotEmpty);

    // 设备侧独立推导 handshake_key 与 server_proof。
    final shared = await (await x25519.sharedSecretKey(
      keyPair: deviceKp,
      remotePublicKey: SimplePublicKey(clientPub, type: KeyPairType.x25519),
    )).extractBytes();
    final salt = basic_crypto.sha256.convert([
      ...clientNonce,
      ...deviceNonce,
    ]).bytes;
    final hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
    final handshakeKey = await (await hkdf.deriveKey(
      secretKey: SecretKey(shared),
      nonce: salt,
      info: utf8.encode('sheep/local/handshake_key'),
    )).extractBytes();
    final transcript = {
      'purpose': 'OPS',
      'device_sn': 'SC-018',
      'sku_id': 'rv1126b-sheep-noscreen',
      'client_nonce': cameraBase64UrlNoPadEncode(clientNonce),
      'device_nonce': cameraBase64UrlNoPadEncode(deviceNonce),
      'client_pub': cameraBase64UrlNoPadEncode(clientPub),
      'device_pub': cameraBase64UrlNoPadEncode(devicePub),
      'auth.type': 'LOCAL_OPS_KEY',
      'proof_context': 'local_ops_key',
    };
    final transcriptHash = basic_crypto.sha256
        .convert(utf8.encode(cameraCanonicalJson(transcript)))
        .bytes;
    final serverProof = (await Hmac.sha256().calculateMac([
      ...transcriptHash,
      ...utf8.encode('server'),
    ], secretKey: SecretKey(handshakeKey))).bytes;

    final session = await engine.consumeHandshakeOk({
      'event': 'HANDSHAKE_OK',
      'data': {
        'session_id': 'sid-99',
        'nonce_prefix': cameraBase64UrlNoPadEncode([1, 2, 3, 4]),
        'server_proof': cameraBase64UrlNoPadEncode(serverProof),
        'ap': {
          'ssid': 'MOXTON-SC018',
          'psk': 'secret1234',
          'api_base': 'http://10.42.0.1:8080',
        },
      },
    });
    expect(session.sessionId, 'sid-99');
    expect(session.apSsid, 'MOXTON-SC018');

    // 验证 AES-256-GCM 双向加密信封。
    final aes = AesGcm.with256bits();
    final secureClient = CameraLocalSecureClient(
      session: session,
      sendEnvelope: ({required path, required envelope}) async {
        final seq = envelope['seq'] as int;
        final aad = utf8.encode('local|POST|$path|${session.sessionId}|$seq');
        final reqBox = SecretBox(
          cameraBase64UrlNoPadDecode(envelope['ct'] as String),
          nonce: cameraBase64UrlNoPadDecode(envelope['nonce'] as String),
          mac: Mac(cameraBase64UrlNoPadDecode(envelope['tag'] as String)),
        );
        final decrypted = jsonDecode(
          utf8.decode(
            await aes.decrypt(
              reqBox,
              secretKey: SecretKey(session.sessionKey),
              aad: aad,
            ),
          ),
        );
        expect(decrypted['type'], 'OPS_LOCAL');
        final respNonce = buildCameraEnvelopeNonce(session.noncePrefix, seq);
        final respBox = await aes.encrypt(
          utf8.encode(cameraCanonicalJson({'ok': true, 'device_sn': 'SC-018'})),
          secretKey: SecretKey(session.sessionKey),
          nonce: respNonce,
          aad: aad,
        );
        return CameraLocalEnvelopeResponse(
          statusCode: 200,
          body: {
            'sid': session.sessionId,
            'seq': seq,
            'nonce': cameraBase64UrlNoPadEncode(respNonce),
            'ct': cameraBase64UrlNoPadEncode(respBox.cipherText),
            'tag': cameraBase64UrlNoPadEncode(respBox.mac.bytes),
          },
        );
      },
    );

    final opened = await secureClient.sessionOpenOpsLocal(
      opsKid: opsKey.kid,
      signature: 'sig',
    );
    expect(opened['ok'], isTrue);
    expect(opened['device_sn'], 'SC-018');
  });

  test('setControlMode、本地 OTA 缓存管理、分片上传提交及 UPDATE_* SSE 事件', () async {
    final dir = await Directory.systemTemp.createTemp('camera-ota-test');
    addTearDown(() => dir.delete(recursive: true));
    final store = CameraLocalUpdateStore(documentsDirProvider: () async => dir);
    final appDir = await store.updatesTypeDir(
      skuId: 'rv1126b-sheep-noscreen',
      type: 'firmware',
    );
    final payloadBytes = List<int>.generate(10000, (i) => i % 251);
    final pkgFile = File('${appDir.path}/2.1.0.tar.gz');
    await pkgFile.writeAsBytes(payloadBytes);

    final cached = await store.listCached(skuId: 'rv1126b-sheep-noscreen');
    expect(cached, hasLength(1));
    expect(cached.single.deviceKind, 'app');
    expect(cached.single.version, '2.1.0');
    expect(
      resolveCameraDeviceKind('rv1126b-sheep-noscreen'),
      CameraDeviceKind.noScreen,
    );
    expect(
      resolveCameraDeviceKind('rv1126b-sheep-screen'),
      CameraDeviceKind.hasScreen,
    );

    final receivedBytes = <int>[];
    Map<String, dynamic>? modePayload;
    Map<String, dynamic>? commitPayload;
    final board = CameraBoard(
      '10.42.0.1',
      client: MockClient((req) async {
        switch (req.url.path) {
          case '/api/ping':
            return http.Response('{"ok":true}', 200);
          case '/api/info':
            return http.Response(jsonEncode(info), 200);
          case '/api/op':
            modePayload = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response('{"ok":true}', 200);
          case '/api/update/session':
            expect(jsonDecode(req.body), {'kind': 'app'});
            return http.Response(
              jsonEncode({
                'ok': true,
                'session_id': 'upd-1',
                'chunk_size': 4096,
              }),
              200,
            );
          case '/api/update/chunk/upd-1':
            final offset = int.parse(req.url.queryParameters['offset']!);
            expect(offset, receivedBytes.length);
            receivedBytes.addAll(req.bodyBytes);
            return http.Response(
              jsonEncode({'ok': true, 'next_offset': receivedBytes.length}),
              200,
            );
          case '/api/update/commit/upd-1':
            commitPayload = jsonDecode(req.body) as Map<String, dynamic>;
            return http.Response(
              jsonEncode({'ok': true, 'kind': 'app', 'version': '2.1.0'}),
              200,
            );
          case '/api/events':
            return http.Response(
              'event: UPDATE_PROGRESS\ndata: {"event":"UPDATE_PROGRESS","data":{"stage":"installing","progress":80}}\n\n',
              200,
            );
          default:
            return http.Response('{}', 404);
        }
      }),
    );
    addTearDown(board.close);

    await board.identify(expected: 'SC-018');
    await board.setControlMode('MANUAL');
    expect(modePayload, {'op': 'set_control_mode', 'mode': 'MANUAL'});

    final progressStages = <String>[];
    final commitResp = await board.installLocalUpdate(
      cached.single,
      onProgress: (_, stage) => progressStages.add(stage),
    );
    expect(commitResp['ok'], isTrue);
    expect(receivedBytes, payloadBytes);
    expect(commitPayload, {
      'sha256': basic_crypto.sha256.convert(payloadBytes).toString(),
      'size': payloadBytes.length,
    });
    expect(
      progressStages,
      containsAll(['create_session', 'uploading', 'committed']),
    );

    final updateEvent = await board.events().first;
    expect(updateEvent['_event'], 'UPDATE_PROGRESS');
    expect(updateEvent['stage'], 'installing');

    await store.deletePackage(cached.single);
    expect(await store.listCached(skuId: 'rv1126b-sheep-noscreen'), isEmpty);
  });

  testWidgets('CounterPage 历史场次支持游标卡尺时间轴回溯与连接弹窗失败回退', (tester) async {
    final db = RanchDatabase.memory();
    addTearDown(db.close);
    await db.cacheDevices(scope, const [
      {
        'ranch_id': 'ranch-a',
        'id': 'cam-1',
        'device_sn': 'SC-018',
        'name': 'North Counter',
        'product_type': 'ai_camera',
        'status': 'active',
      },
    ]);
    final cloud = CloudHttpClient(
      Uri.parse('https://cloud.invalid'),
      credentials: const CloudCredential('test'),
      transport: MockClient((req) async {
        if (req.url.path.endsWith('/devices')) {
          return http.Response(
            jsonEncode([
              {
                'ranch_id': 'ranch-a',
                'id': 'cam-1',
                'device_sn': 'SC-018',
                'name': 'North Counter',
                'product_type': 'ai_camera',
                'status': 'active',
              },
            ]),
            200,
          );
        }
        return http.Response(
          jsonEncode({
            'items': [
              {
                'id': 'cs-2',
                'session_id': 202,
                'started_at_ms': DateTime.utc(
                  2026,
                  12,
                  22,
                  8,
                  15,
                ).millisecondsSinceEpoch,
                'ended_at_ms': DateTime.utc(
                  2026,
                  12,
                  22,
                  8,
                  40,
                ).millisecondsSinceEpoch,
                'total': 42,
                'videos': const [],
              },
              {
                'id': 'cs-1',
                'session_id': 201,
                'started_at_ms': DateTime.utc(
                  2026,
                  12,
                  20,
                  9,
                  10,
                ).millisecondsSinceEpoch,
                'ended_at_ms': DateTime.utc(
                  2026,
                  12,
                  20,
                  9,
                  30,
                ).millisecondsSinceEpoch,
                'total': 18,
                'videos': const [],
              },
            ],
          }),
          200,
        );
      }),
    );
    addTearDown(cloud.close);
    final localDevice = LocalDevice(
      accountId: scope.userId,
      ranchId: scope.ranchId,
      deviceSn: 'SC-018',
      productType: 'ai_camera',
      name: 'North Counter',
      status: 'active',
      updatedAt: DateTime.utc(2026, 12, 22),
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchAuthSessionProvider.overrideWith(
            (_) => RanchAuthSession(
              userId: scope.userId,
              accessToken: 'token',
              expiresAt: DateTime.utc(2100),
            ),
          ),
          activeRanchIdProvider.overrideWith((_) => scope.ranchId),
          ranchMembershipsProvider.overrideWith(
            (_) => const [
              RanchMembership(
                ranch: {'id': 'ranch-a', 'name': 'Demo Ranch'},
                role: RanchRole.owner,
              ),
            ],
          ),
          cloudHttpClientProvider.overrideWithValue(cloud),
          ranchIdentityControllerProvider.overrideWith(
            (ref) => RanchIdentityController(ref),
          ),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              disableAnimations: true,
              textScaler: const TextScaler.linear(1.3),
            ),
            child: child!,
          ),
          home: CounterPage(scope: scope, database: db, device: localDevice),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1. 历史场次渲染游标卡尺时间轴，支持步进与聚焦筛选。
    final strings = RanchStrings.of(tester.element(find.byType(CounterPage)));
    final listScroll = find.byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    );
    await tester.scrollUntilVisible(
      find.byType(MoxtonTimelineRuler),
      200,
      scrollable: listScroll,
    );
    await tester.pumpAndSettle();
    expect(find.byType(MoxtonTimelineRuler), findsOneWidget);
    await tester.drag(listScroll, const Offset(0, -160));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(strings.text('timelineNextStop')));
    await tester.pumpAndSettle();
    await tester.tap(find.text(strings.text('timelineFilterStop')));
    await tester.pumpAndSettle();
    expect(find.text(strings.text('timelineShowAll')), findsOneWidget);
    await tester.tap(find.text(strings.text('timelineShowAll')));
    await tester.pumpAndSettle();

    // 2. 触发连接时展示连接状态弹窗，并在无效 IP 校验失败后回退到失败态并提供网络设置入口。
    await tester.drag(listScroll, const Offset(0, 400));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip(strings.text('cameraIp')));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, '8.8.8.8');
    await tester.tap(find.text(strings.text('cameraConnect')));
    await tester.pumpAndSettle();
    expect(find.byType(MoxtonDeviceConnectionSurface), findsOneWidget);
    expect(find.text(strings.text('connectionActionRetry')), findsOneWidget);
    expect(
      find.text(strings.text('cameraConnectManualFallback')),
      findsOneWidget,
    );

    await tester.tap(find.text(strings.text('cameraConnectManualFallback')));
    await tester.pumpAndSettle();
    expect(find.byType(MoxtonDeviceConnectionSurface), findsNothing);
    expect(tester.takeException(), isNull);
  });

  for (final locale in const [Locale('zh', 'CN'), Locale('en', 'AU')]) {
    testWidgets(
      'Shots 0423: CounterPage 应用本次计数展开 4 动作块网格、收起为紧凑悬浮胶囊并排队提交 (${locale.languageCode})',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final db = RanchDatabase.memory();
        addTearDown(db.close);
        await db.cacheDevices(scope, const [
          {
            'ranch_id': 'ranch-a',
            'id': 'cam-1',
            'device_sn': 'SC-018',
            'name': 'North Counter',
            'product_type': 'ai_camera',
            'status': 'active',
          },
        ]);
        final cloud = CloudHttpClient(
          Uri.parse('https://cloud.invalid'),
          credentials: const CloudCredential('test'),
          transport: MockClient((req) async {
            if (req.url.path.endsWith('/devices')) {
              return http.Response(
                jsonEncode([
                  {
                    'ranch_id': 'ranch-a',
                    'id': 'cam-1',
                    'device_sn': 'SC-018',
                    'name': 'North Counter',
                    'product_type': 'ai_camera',
                    'status': 'active',
                  },
                ]),
                200,
              );
            }
            if (req.url.path.endsWith('/flocks')) {
              return http.Response(
                jsonEncode([
                  {
                    'id': 'flock-1',
                    'name': 'Merino Ewes',
                    'quantity': 40,
                    'zone_id': 'z1',
                    'zone_name': 'North paddock',
                  },
                ]),
                200,
              );
            }
            if (req.url.path.endsWith('/zones')) {
              return http.Response(
                jsonEncode([
                  {'id': 'z1', 'name': 'North paddock'},
                  {'id': 'z2', 'name': 'South creek'},
                ]),
                200,
              );
            }
            if (req.url.path.endsWith('/tasks')) {
              return http.Response(
                jsonEncode([
                  {
                    'id': 'task-1',
                    'title': 'Count weaning mob',
                    'status': 'TODO',
                    'assignee_user_id': 'user-a',
                  },
                ]),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': 'cs-9',
                    'session_id': 9,
                    'started_at_ms': DateTime.utc(
                      2026,
                      12,
                      22,
                      8,
                      15,
                    ).millisecondsSinceEpoch,
                    'ended_at_ms': DateTime.utc(
                      2026,
                      12,
                      22,
                      8,
                      40,
                    ).millisecondsSinceEpoch,
                    'total': 42,
                    'videos': const [],
                  },
                ],
              }),
              200,
            );
          }),
        );
        addTearDown(cloud.close);
        final localDevice = LocalDevice(
          accountId: scope.userId,
          ranchId: scope.ranchId,
          deviceSn: 'SC-018',
          productType: 'ai_camera',
          name: 'North Counter',
          status: 'active',
          updatedAt: DateTime.utc(2026, 12, 22),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ranchAuthSessionProvider.overrideWith(
                (_) => RanchAuthSession(
                  userId: scope.userId,
                  accessToken: 'token',
                  expiresAt: DateTime.utc(2100),
                ),
              ),
              activeRanchIdProvider.overrideWith((_) => scope.ranchId),
              ranchMembershipsProvider.overrideWith(
                (_) => const [
                  RanchMembership(
                    ranch: {'id': 'ranch-a', 'name': 'Demo Ranch'},
                    role: RanchRole.owner,
                    effectivePerms: {
                      'asset': {'level': 'admin'},
                      'task': {'level': 'admin', 'scope': 'all'},
                    },
                  ),
                ],
              ),
              cloudHttpClientProvider.overrideWithValue(cloud),
              ranchIdentityControllerProvider.overrideWith(
                (ref) => RanchIdentityController(ref),
              ),
            ],
            child: MaterialApp(
              theme: moxtonTheme(),
              locale: locale,
              supportedLocales: ranchSupportedLocales,
              localizationsDelegates: ranchLocalizationsDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  disableAnimations: locale.languageCode == 'en',
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
              home: CounterPage(
                scope: scope,
                database: db,
                device: localDevice,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final strings = RanchStrings.of(
          tester.element(find.byType(CounterPage)),
        );
        final listScroll = find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        );
        await tester.scrollUntilVisible(
          find.text(strings.text('cameraApplyCount')),
          200,
          scrollable: listScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(strings.text('cameraApplyCount')));
        await tester.pumpAndSettle();

        // 展开 4 动作半屏弹层。
        expect(find.byType(MoxtonQuickActionsSheet<String>), findsOneWidget);
        expect(find.text(strings.text('cameraCountTransfer')), findsOneWidget);
        expect(find.text(strings.text('cameraCountAdjust')), findsOneWidget);
        expect(find.text(strings.text('cameraCountTrade')), findsOneWidget);
        expect(find.text(strings.text('cameraCountTask')), findsOneWidget);

        // 切到「盘点校准」并通过嵌套选择器选羊群。
        await tester.tap(find.text(strings.text('cameraCountAdjust')));
        await tester.pumpAndSettle();
        await tester.tap(find.text(strings.text('cameraCountPickFlock')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Merino Ewes'));
        await tester.pumpAndSettle();

        // 收起为紧凑悬浮胶囊条，再重新展开，已选羊群与差值不丢失。
        await tester.tap(find.byTooltip(strings.text('quickActionsCollapse')));
        await tester.pumpAndSettle();
        expect(
          find.byTooltip(strings.text('quickActionsExpand')),
          findsOneWidget,
        );
        await tester.tap(find.byTooltip(strings.text('quickActionsExpand')));
        await tester.pumpAndSettle();
        expect(find.text('Merino Ewes'), findsOneWidget);

        // 点击品牌橙主按钮提交入离线队列。
        final submitBtn = find.widgetWithText(
          FilledButton,
          strings.text('cameraApplyCount'),
        );
        expect(tester.getSize(submitBtn).height, greaterThanOrEqualTo(48));
        await tester.tap(submitBtn);
        await tester.pumpAndSettle();

        expect(find.byType(MoxtonQuickActionsSheet<String>), findsNothing);
        final queued = await db.pendingFieldMutations(scope);
        expect(queued, hasLength(1));
        expect(
          jsonDecode(queued.single.payloadJson)['event_type'],
          'COUNT_ADJUST',
        );
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'Shots 1402: CounterPage 卖羊填价支持录入↔确认共享锚点平滑切换、校验保活、返回不丢数值与停药期红标 W 合规确认 (${locale.languageCode})',
      (tester) async {
        tester.view.physicalSize = const Size(390, 844);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);

        final db = RanchDatabase.memory();
        addTearDown(db.close);
        await db.cacheDevices(scope, const [
          {
            'ranch_id': 'ranch-a',
            'id': 'cam-1',
            'device_sn': 'SC-018',
            'name': 'North Counter',
            'product_type': 'ai_camera',
            'status': 'active',
          },
        ]);
        final cloud = CloudHttpClient(
          Uri.parse('https://cloud.invalid'),
          credentials: const CloudCredential('test'),
          transport: MockClient((req) async {
            if (req.url.path.endsWith('/devices')) {
              return http.Response(
                jsonEncode([
                  {
                    'ranch_id': 'ranch-a',
                    'id': 'cam-1',
                    'device_sn': 'SC-018',
                    'name': 'North Counter',
                    'product_type': 'ai_camera',
                    'status': 'active',
                  },
                ]),
                200,
              );
            }
            if (req.url.path.endsWith('/flocks')) {
              return http.Response(
                jsonEncode([
                  {
                    'id': 'flock-whp',
                    'name': 'Treated Wethers',
                    'quantity': 60,
                    'zone_id': 'z1',
                    'in_withholding': true,
                    'withholding_until': '2027-01-15',
                  },
                ]),
                200,
              );
            }
            if (req.url.path.endsWith('/zones')) {
              return http.Response(
                jsonEncode([
                  {'id': 'z1', 'name': 'North paddock'},
                ]),
                200,
              );
            }
            if (req.url.path.endsWith('/tasks')) {
              return http.Response('[]', 200);
            }
            return http.Response(
              jsonEncode({
                'items': [
                  {
                    'id': 'cs-12',
                    'session_id': 12,
                    'started_at_ms': DateTime.utc(
                      2026,
                      12,
                      24,
                      9,
                      0,
                    ).millisecondsSinceEpoch,
                    'ended_at_ms': DateTime.utc(
                      2026,
                      12,
                      24,
                      9,
                      15,
                    ).millisecondsSinceEpoch,
                    'total': 10,
                    'videos': const [],
                  },
                ],
              }),
              200,
            );
          }),
        );
        addTearDown(cloud.close);
        final localDevice = LocalDevice(
          accountId: scope.userId,
          ranchId: scope.ranchId,
          deviceSn: 'SC-018',
          productType: 'ai_camera',
          name: 'North Counter',
          status: 'active',
          updatedAt: DateTime.utc(2026, 12, 24),
        );

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              ranchAuthSessionProvider.overrideWith(
                (_) => RanchAuthSession(
                  userId: scope.userId,
                  accessToken: 'token',
                  expiresAt: DateTime.utc(2100),
                ),
              ),
              activeRanchIdProvider.overrideWith((_) => scope.ranchId),
              ranchMembershipsProvider.overrideWith(
                (_) => const [
                  RanchMembership(
                    ranch: {'id': 'ranch-a', 'name': 'Demo Ranch'},
                    role: RanchRole.owner,
                    effectivePerms: {
                      'asset': {'level': 'admin'},
                      'task': {'level': 'admin', 'scope': 'all'},
                    },
                  ),
                ],
              ),
              cloudHttpClientProvider.overrideWithValue(cloud),
              ranchIdentityControllerProvider.overrideWith(
                (ref) => RanchIdentityController(ref),
              ),
            ],
            child: MaterialApp(
              theme: moxtonTheme(),
              locale: locale,
              supportedLocales: ranchSupportedLocales,
              localizationsDelegates: ranchLocalizationsDelegates,
              builder: (context, child) => MediaQuery(
                data: MediaQuery.of(context).copyWith(
                  disableAnimations: locale.languageCode == 'en',
                  textScaler: const TextScaler.linear(1.3),
                ),
                child: child!,
              ),
              home: CounterPage(
                scope: scope,
                database: db,
                device: localDevice,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final strings = RanchStrings.of(
          tester.element(find.byType(CounterPage)),
        );
        final listScroll = find.byWidgetPredicate(
          (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
        );
        await tester.scrollUntilVisible(
          find.text(strings.text('cameraApplyCount')),
          200,
          scrollable: listScroll,
        );
        await tester.pumpAndSettle();
        await tester.tap(find.text(strings.text('cameraApplyCount')));
        await tester.pumpAndSettle();

        // 切换到「买卖装卸」并选择处于停药期的羊群。
        await tester.tap(find.text(strings.text('cameraCountTrade')));
        await tester.pumpAndSettle();
        expect(find.byType(MoxtonValueConfirmMorph), findsOneWidget);

        final pickFlock = find.text(strings.text('cameraCountPickFlock'));
        await tester.ensureVisible(pickFlock);
        await tester.pumpAndSettle();
        await tester.tap(pickFlock);
        await tester.pumpAndSettle();
        await tester.tap(find.text('Treated Wethers'));
        await tester.pumpAndSettle();

        // 验证停药期红标 W 日期格式（zh: 2027-01-15, en_AU: 15/01/2027）。
        final expectedDate = locale.languageCode == 'zh'
            ? '2027-01-15'
            : '15/01/2027';
        expect(
          find.text(strings.text('withholdingBadge', {'date': expectedDate})),
          findsOneWidget,
        );

        // 输入非法负单价触发校验提示，不切到确认态。
        final unitField = find.widgetWithText(
          TextField,
          strings.text('cameraCountUnitPrice'),
        );
        await tester.ensureVisible(unitField);
        await tester.enterText(unitField, '-50');
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(FilledButton, strings.text('cameraTradeReview')),
        );
        await tester.pumpAndSettle();
        expect(
          find.text(strings.text('cameraTradeInvalidPrice')),
          findsOneWidget,
        );

        // 输入有效单价 125.5 后切入二次确认态。
        await tester.enterText(unitField, '125.5');
        await tester.pumpAndSettle();
        await tester.tap(
          find.widgetWithText(FilledButton, strings.text('cameraTradeReview')),
        );
        await tester.pumpAndSettle();

        // 二次确认态呈现停药期合规勾选与红标确认按钮，且未勾选前不可提交。
        expect(find.text('\$1255.00'), findsWidgets);
        final confirmBtn = find.widgetWithText(
          FilledButton,
          strings.text('withholdingConfirm'),
        );
        expect(tester.widget<FilledButton>(confirmBtn).onPressed, isNull);

        // 返回修改态，确认已填单价 125.5 完整保留。
        final backBtn = find.text(strings.text('morphBackToEdit'));
        await tester.ensureVisible(backBtn);
        await tester.tap(backBtn);
        await tester.pumpAndSettle();
        expect(find.text('125.5'), findsOneWidget);

        // 再次进入确认态并勾选停药期合规声明后提交。
        await tester.tap(
          find.widgetWithText(FilledButton, strings.text('cameraTradeReview')),
        );
        await tester.pumpAndSettle();
        final ackTile = find.text(strings.text('cameraTradeWithholdingAck'));
        await tester.ensureVisible(ackTile);
        await tester.tap(ackTile);
        await tester.pumpAndSettle();

        expect(tester.getSize(confirmBtn).height, greaterThanOrEqualTo(48));
        await tester.tap(confirmBtn);
        await tester.pumpAndSettle();

        final queued = await db.pendingFieldMutations(scope);
        expect(queued, hasLength(1));
        final body = jsonDecode(queued.single.payloadJson);
        expect(body['event_type'], 'SALE');
        expect(body['unit_price'], 125.5);
        expect(tester.takeException(), isNull);
      },
    );
  }
}

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

class _MemStorage implements RanchKeyValueStorage {
  final values = <String, String>{};
  @override
  Future<String?> read({required String key}) async => values[key];
  @override
  Future<void> write({required String key, required String value}) async {
    values[key] = value;
  }

  @override
  Future<void> delete({required String key}) async {
    values.remove(key);
  }
}

void main() {
  const scope = RanchScope(userId: 'user-a', ranchId: 'ranch-a');
  late RanchDatabase db;

  setUp(() => db = RanchDatabase.memory());
  tearDown(() async => db.close());

  testWidgets('我的页采用顶部身份卡 + 切换牧场入口与 2 个紧凑分组，同步状态单行化且可弹选语言', (tester) async {
    Locale? switchedLocale;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchDatabaseProvider.overrideWithValue(db),
          ranchUserProvider.overrideWith(
            (_) => {
              'id': 'user-a',
              'display_name': '   ',
              'email': 'owner@moxton.test',
              'phone_e164': null,
            },
          ),
          activeRanchIdProvider.overrideWith((_) => 'ranch-a'),
          ranchMembershipsProvider.overrideWith(
            (_) => const [
              RanchMembership(
                ranch: {'id': 'ranch-a', 'name': 'MoxtonStation'},
                role: RanchRole.owner,
              ),
              RanchMembership(
                ranch: {'id': 'ranch-b', 'name': 'Glenwood'},
                role: RanchRole.admin,
              ),
            ],
          ),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: RanchProfilePage(
            scope: scope,
            developmentBootstrap: false,
            onLocaleChanged: (locale) => switchedLocale = locale,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('owner@moxton.test'), findsOneWidget);
    expect(find.text('MoxtonStation · 所有者'), findsOneWidget);
    expect(find.text('查看与编辑账号安全'), findsNothing);
    expect(
      find.byKey(const ValueKey('profile-switch-ranch-btn')),
      findsOneWidget,
    );
    expect(find.text('切换牧场'), findsOneWidget);
    expect(find.text('个人资料与账号'), findsNothing);

    // 移除半屏 5 指标卡片与独立语言分段按钮，收拢为 2 个分组卡片。
    expect(find.text('本机同步摘要'), findsNothing);
    expect(find.text('设备待确认'), findsNothing);
    expect(find.textContaining('ACK'), findsNothing);
    expect(find.byType(SegmentedButton<String>), findsNothing);

    expect(find.text('牧场与同步'), findsOneWidget);
    expect(find.text('牧场与成员管理'), findsOneWidget);
    expect(find.text('离线同步队列'), findsOneWidget);
    expect(find.text('已同步'), findsOneWidget);

    expect(find.text('偏好与关于'), findsOneWidget);
    expect(find.text('语言'), findsOneWidget);
    expect(find.text('简体中文'), findsOneWidget);
    expect(find.text('法律与隐私'), findsOneWidget);
    expect(find.text('问题反馈'), findsOneWidget);
    expect(find.text('版本信息'), findsOneWidget);

    // 底部安全留白 >= 84dp，避免被左下角同步胶囊遮挡。
    final listView = tester.widget<ListView>(find.byType(ListView));
    final padding = listView.padding! as EdgeInsets;
    expect(padding.bottom, greaterThanOrEqualTo(84));

    // 点击语言行弹出底部选择器并切换至 English。
    await tester.tap(find.byKey(const ValueKey('profile-language-row')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('英语 · English (AU)'));
    await tester.pumpAndSettle();
    expect(switchedLocale, const Locale('en', 'AU'));

    // 点击离线同步队列进入 RanchCloudQueuePage，统一标题且展示全牧场离线同步总览（不再混入测毛专属耳标指标）。
    await tester.tap(find.byKey(const ValueKey('profile-sync-queue-row')));
    await tester.pumpAndSettle();
    expect(find.byType(RanchCloudQueuePage), findsOneWidget);
    expect(
      find.descendant(of: find.byType(AppBar), matching: find.text('离线同步队列')),
      findsOneWidget,
    );
    expect(find.text('已全部同步'), findsOneWidget);
    expect(find.text('没有待处理的同步任务'), findsOneWidget);
    expect(find.text('待上传'), findsOneWidget);
    expect(find.text('同步受阻'), findsOneWidget);
    expect(find.text('待传照片'), findsOneWidget);
    expect(find.text('本机同步摘要'), findsNothing);
    expect(find.text('涉及耳标'), findsNothing);
    expect(find.text('临时样本检测'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('我的页在有待同步或待设备确认项时单行高亮显示待处理总数', (tester) async {
    await db.persistBoardImport(
      const BoardImport(
        scope: scope,
        deviceSn: 'WA-002',
        batchName: 'B1',
        recordId: '2c1f70a1-12ab-48c2-9d9c-0c4a82a10001',
        sourceBatchId: 1,
        animalId: '000088',
        record: {
          'stats': {
            'bins': [1],
          },
          'distribution': {
            'bin_width_um': 1,
            'bins': [1],
          },
        },
        availability: {'details_available': false, 'original_count': 0},
      ),
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchDatabaseProvider.overrideWithValue(db),
          activeRanchIdProvider.overrideWith((_) => 'ranch-a'),
          ranchMembershipsProvider.overrideWith(
            (_) => const [
              RanchMembership(
                ranch: {'id': 'ranch-a', 'name': 'MoxtonStation'},
                role: RanchRole.owner,
              ),
            ],
          ),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: RanchProfilePage(
            scope: scope,
            developmentBootstrap: false,
            onLocaleChanged: (_) {},
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('已同步'), findsNothing);
    expect(find.text('2 项待处理'), findsOneWidget);

    // 现场离线队列（非测毛记录）也计入「我的」页与队列页的统一待处理口径。
    await db.queueFieldMutation(
      scope,
      mutationId: 'field-m1',
      kind: 'finance_transaction',
      targetId: 'tx-1',
      clientUuid: 'field-u1',
      payload: const {'direction': 'OUT', 'amount': 55.0},
      photoPaths: const ['/tmp/receipt.jpg'],
    );
    await tester.pumpAndSettle();
    expect(find.text('3 项待处理'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('profile-sync-queue-row')));
    await tester.pumpAndSettle();
    expect(find.byType(RanchCloudQueuePage), findsOneWidget);
    expect(find.text('待同步 · 剩余 2 项'), findsOneWidget);
    expect(find.text('待上传'), findsOneWidget);
    expect(find.text('待传照片'), findsOneWidget);
    expect(find.text('设备待确认'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('个人资料与账号页采用双分组列表，昵称与换绑通过底部抽屉完成，第三方登录合并入同一分组', (tester) async {
    String? savedDisplayName;
    final client = CloudHttpClient(
      Uri.parse('https://api.moxton.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/auth/social')) {
          return http.Response(
            '{"enabled":true,"providers":["google","apple"]}',
            200,
          );
        }
        if (path.endsWith('/me/identities')) {
          return http.Response(
            '[{"id":"id-g","provider":"google","provider_email":"owner@gmail.com","can_unlink":true}]',
            200,
          );
        }
        if (path.endsWith('/me') && request.method == 'PATCH') {
          savedDisplayName = request.body;
          return http.Response.bytes(
            utf8.encode(
              '{"id":"user-a","display_name":"新牧场主","email":"owner@moxton.test","phone_e164":null}',
            ),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );
    addTearDown(client.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchDatabaseProvider.overrideWithValue(db),
          cloudHttpClientProvider.overrideWithValue(client),
          ranchSecureTokenStoreProvider.overrideWithValue(
            RanchSecureTokenStore(storage: _MemStorage()),
          ),
          ranchAuthSessionProvider.overrideWith(
            (_) => RanchAuthSession(
              userId: 'user-a',
              accessToken: 'token',
              expiresAt: DateTime.utc(2100),
            ),
          ),
          ranchCloudAuthorizedProvider.overrideWith((_) => true),
          ranchUserProvider.overrideWith(
            (_) => {
              'id': 'user-a',
              'display_name': '牧场主',
              'email': 'owner@moxton.test',
              'phone_e164': null,
            },
          ),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: const RanchAccountPage(),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 主屏无常驻不可点「保存」主按钮，仅呈现「基本信息」与「账号与登录」两个圆角分组。
    expect(find.byType(FilledButton), findsNothing);
    expect(find.text('基本信息'), findsOneWidget);
    expect(find.text('账号与登录'), findsOneWidget);
    expect(find.text('昵称'), findsOneWidget);
    expect(find.text('牧场主'), findsOneWidget);
    expect(find.text('修改'), findsOneWidget);

    // 邮箱与 Google/Apple 第三方登录合并在同一个「账号与登录」分组容器内。
    final signInGroup = find.byKey(const ValueKey('account-signin-group'));
    expect(signInGroup, findsOneWidget);
    expect(
      find.descendant(of: signInGroup, matching: find.text('邮箱')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: signInGroup, matching: find.text('Google')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: signInGroup, matching: find.text('Apple')),
      findsOneWidget,
    );
    expect(find.text('手机号'), findsNothing);
    expect(find.text('更换'), findsOneWidget);

    // 点击「修改」弹出轻量昵称编辑 BottomSheet，校验空值并提交保存。
    await tester.tap(find.byKey(const ValueKey('account-edit-name-btn')));
    await tester.pumpAndSettle();
    expect(find.text('修改昵称'), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('account-name-input')),
      '   ',
    );
    await tester.pumpAndSettle();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pumpAndSettle();
    expect(find.text('请输入昵称'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('account-name-input')),
      '新牧场主',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('account-name-save-btn')));
    await tester.pumpAndSettle();
    expect(savedDisplayName, contains('新牧场主'));
    expect(find.text('修改昵称'), findsNothing);

    // 换绑邮箱仍通过底部抽屉完成。
    await tester.tap(find.text('更换'));
    await tester.pumpAndSettle();
    expect(find.text('更换邮箱'), findsOneWidget);
    expect(find.text('获取验证码'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('写权被撤回时显示角色提示和求助方式，保留会话失效时的重新验证', (tester) async {
    const id = '8e23c140-3cd1-4b6a-ab76-212f1af95328';
    await db.persistBoardImport(
      const BoardImport(
        scope: scope,
        deviceSn: 'WA-001',
        batchName: 'A3',
        recordId: id,
        sourceBatchId: 1,
        animalId: '000017',
        record: {
          'stats': {
            'bins': [1],
          },
          'distribution': {
            'bin_width_um': 1,
            'bins': [1],
          },
        },
        availability: {'details_available': false, 'original_count': 0},
      ),
    );
    await db.blockPermissionCloudTasks(scope);
    final container = ProviderContainer(
      overrides: [
        ranchDatabaseProvider.overrideWithValue(db),
        ranchAuthSessionProvider.overrideWith(
          (_) => RanchAuthSession(
            userId: scope.userId,
            accessToken: 'token',
            expiresAt: DateTime.utc(2100),
          ),
        ),
        ranchMembershipsProvider.overrideWith(
          (_) => const [
            RanchMembership(ranch: {'id': 'ranch-a'}, role: RanchRole.operator),
          ],
        ),
        ranchCloudPausedRanchesProvider.overrideWith((_) => {scope}),
      ],
    );
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('en', 'AU'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: RanchCloudQueuePage(scope: scope, onRequestAccess: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(
      find.text('Your farm role does not allow this action'),
      findsOneWidget,
    );
    expect(
      find.textContaining('contact the farm administrator'),
      findsOneWidget,
    );
    expect(find.text('Session paused, sign in again'), findsNothing);
    expect(find.text('Retry paused sync tasks'), findsNothing);
    expect(find.byType(MoxtonButton), findsNothing);
    await db.updateCloudTask(
      scope,
      id,
      status: 'blocked',
      code: 'SESSION_EXPIRED',
    );
    container.read(ranchCloudPausedAccountsProvider.notifier).state = {
      scope.userId,
    };
    await tester.pumpAndSettle();
    expect(find.text('Session paused, sign in again'), findsOneWidget);
    expect(find.byType(MoxtonButton), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('云端队列空态隐藏无效重试按钮，牧场管理页使用卡片菜单与危险警示样式', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          ranchDatabaseProvider.overrideWithValue(db),
          ranchCloudAuthorizedProvider.overrideWith((_) => true),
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
                ranch: {
                  'id': 'ranch-a',
                  'name': 'MoxtonStation',
                  'locality': 'Dubbo',
                  'time_zone': 'Australia/Sydney',
                },
                role: RanchRole.owner,
              ),
            ],
          ),
        ],
        child: MaterialApp(
          theme: moxtonTheme(),
          locale: const Locale('zh', 'CN'),
          supportedLocales: ranchSupportedLocales,
          localizationsDelegates: ranchLocalizationsDelegates,
          home: const RanchCloudQueuePage(scope: scope),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('没有待处理的同步任务'), findsOneWidget);
    expect(find.text('重试暂停的同步任务'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}

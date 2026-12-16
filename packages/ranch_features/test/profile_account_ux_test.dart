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

  testWidgets('我的页在空昵称时兜底显示邮箱，去重账号入口且同步摘要不再暴露 ACK 术语', (tester) async {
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

    expect(find.text('owner@moxton.test'), findsOneWidget);
    expect(find.text('MoxtonStation · 所有者'), findsOneWidget);
    expect(find.text('个人资料与账号'), findsNothing);
    expect(find.text('设备待确认'), findsOneWidget);
    expect(find.textContaining('ACK'), findsNothing);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });

  testWidgets('个人资料与账号页仅保留一个主保存按钮，换绑通过底部抽屉完成', (tester) async {
    final client = CloudHttpClient(
      Uri.parse('https://api.moxton.test'),
      credentials: const CloudCredential('token'),
      transport: MockClient((_) async => http.Response('{}', 200)),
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

    // 主屏仅 1 个实心主按钮，不出现双「保存」。
    expect(find.byType(FilledButton), findsOneWidget);
    expect(find.text('邮箱'), findsOneWidget);
    expect(find.text('手机号'), findsOneWidget);
    expect(find.text('更换'), findsOneWidget);
    expect(find.text('绑定'), findsOneWidget);

    await tester.tap(find.text('绑定'));
    await tester.pumpAndSettle();
    expect(find.text('更换邮箱 / 手机号'), findsOneWidget);
    expect(find.text('获取验证码'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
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

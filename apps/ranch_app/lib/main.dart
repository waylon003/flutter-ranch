import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'device_overview.dart';
import 'device_scanner.dart';
import 'home_products.dart';
import 'l10n/generated/app_localizations.dart';
import 'cloud_runtime.dart';

const allowDevRanchBootstrap =
    kDebugMode && bool.fromEnvironment('ALLOW_DEV_RANCH_BOOTSTRAP');

final appLocaleProvider = StateProvider<Locale?>((ref) => null);

final appCloudHttpClientProvider = Provider<CloudHttpClient>((ref) {
  final client = CloudHttpClient(
    Uri.parse(
      const String.fromEnvironment(
        'CLOUD_API_ORIGIN',
        defaultValue: 'https://api.moxton.invalid',
      ),
    ),
    allowDevHttp: const bool.fromEnvironment('ALLOW_DEV_CLOUD_HTTP'),
    session: () => ref.read(ranchAuthSessionProvider),
    onSessionRotation: (previous, session, json) => ref
        .read(ranchIdentityControllerProvider)
        .applySession(session, json, expectedSession: previous),
    onSessionInvalidated: (previous) => ref
        .read(ranchIdentityControllerProvider)
        .pauseAccount(previous.userId, expectedSession: previous),
    isPaused: (account) =>
        ref.read(ranchCloudPausedAccountsProvider).contains(account),
    onForbidden: (scope) {
      unawaited(
        ref
            .read(privatePhotoCacheProvider)
            .clear(scope.userId, ranchId: scope.ranchId),
      );
      ref.read(ranchCloudPausedRanchesProvider.notifier).state = {
        ...ref.read(ranchCloudPausedRanchesProvider),
        scope,
      };
    },
  );
  ref.onDispose(client.close);
  return client;
});

final appRanchDatabaseProvider = Provider<RanchDatabase>((ref) {
  final database = RanchDatabase();
  ref.onDispose(database.close);
  return database;
});

final appRanchScopeProvider = Provider<RanchScope>((ref) {
  final auth = ref.watch(ranchAuthSessionProvider);
  final ranchId = ref.watch(activeRanchIdProvider);
  if (ranchId == null) throw StateError('An active ranch is required.');
  if (auth == null && !allowDevRanchBootstrap) {
    throw StateError('An authenticated session is required.');
  }
  return RanchScope(
    userId: auth?.userId ?? 'development-local-account',
    ranchId: ranchId,
  );
});

final woolPluginProvider = Provider<WoolAnalyzerPlugin>(
  (ref) => WoolAnalyzerPlugin(database: ref.watch(appRanchDatabaseProvider)),
);

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _RouteRefresh();
  ref.listen(ranchAuthSessionProvider, (previous, next) => refresh.refresh());
  ref.listen(activeRanchIdProvider, (previous, next) => refresh.refresh());
  ref.listen(
    ranchIdentityStartupProvider,
    (previous, next) => refresh.refresh(),
  );
  ref.onDispose(refresh.dispose);

  return GoRouter(
    refreshListenable: refresh,
    initialLocation: '/splash',
    redirect: (context, state) {
      final authenticated = ref.read(ranchAuthSessionProvider) != null;
      final devBootstrap = allowDevRanchBootstrap;
      final hasRanch = ref.read(activeRanchIdProvider) != null;
      final location = state.matchedLocation;
      if (ref.read(ranchIdentityStartupProvider).isLoading) {
        return location == '/splash' ? null : '/splash';
      }
      if (!authenticated && !devBootstrap && location != '/sign-in') {
        return '/sign-in';
      }
      if ((authenticated || devBootstrap) &&
          !hasRanch &&
          location != '/select-ranch') {
        return '/select-ranch';
      }
      if ((authenticated || devBootstrap) &&
          hasRanch &&
          (location == '/' ||
              location == '/sign-in' ||
              location == '/select-ranch' ||
              location == '/splash')) {
        return '/pasture';
      }
      return null;
    },
    routes: [
      GoRoute(
        path: '/splash',
        builder: (context, state) => const RanchSplashPage(),
      ),
      GoRoute(
        path: '/sign-in',
        builder: (context, state) => const RanchSignInPage(),
      ),
      GoRoute(
        path: '/select-ranch',
        builder: (context, state) => const RanchSelectionPage(),
      ),
      GoRoute(
        path: '/scan',
        builder: (context, state) {
          final scope = ref.read(appRanchScopeProvider);
          if (ref.read(activeRanchRoleProvider)?.canImport != true) {
            return Scaffold(
              body: Center(
                child: Text(RanchStrings.of(context).text('permissionDenied')),
              ),
            );
          }
          return WoolScannerPage(
            scope: scope,
            database: ref.read(appRanchDatabaseProvider),
          );
        },
      ),
      GoRoute(
        path: '/device',
        builder: (context, state) {
          final session = ref.read(woolActiveSessionProvider);
          if (session == null) {
            return Scaffold(
              body: Center(
                child: Text(AppLocalizations.of(context)!.deviceReconnect),
              ),
            );
          }
          return ref.read(woolPluginProvider).buildDevicePage(session);
        },
      ),
      GoRoute(
        path: '/reports',
        builder: (context, state) => Consumer(
          builder: (context, ref, child) => ref
              .read(woolPluginProvider)
              .buildReportsPage(ref.watch(appRanchScopeProvider)),
        ),
      ),
      GoRoute(
        path: '/tasks',
        redirect: (context, state) => '/work?segment=tasks',
      ),
      GoRoute(
        path: '/calendar',
        redirect: (context, state) => '/work?segment=calendar',
      ),
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => _TabShell(shell: shell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/pasture',
                builder: (context, state) => Consumer(
                  builder: (context, ref, child) => RanchHomePage(
                    key: ValueKey(ref.watch(appRanchScopeProvider)),
                    scope: ref.watch(appRanchScopeProvider),
                    products: homeProducts(
                      ref.watch(appRanchScopeProvider),
                      (device) => _openAnalyzer(context, ref, device),
                      quickConnectAnalyzer: (device) => _openAnalyzer(
                        context,
                        ref,
                        device,
                        autoConnect: true,
                      ),
                    ),
                    onSelectRanch: () => showRanchSwitcherSheet(context),
                    onAddInZone: (zoneId) async {
                      final scope = ref.read(appRanchScopeProvider);
                      await Navigator.of(
                        context,
                        rootNavigator: true,
                      ).push<Map<String, dynamic>>(
                        MaterialPageRoute(
                          builder: (_) => AddDeviceHubPage(
                            scope: scope,
                            initialZoneId: zoneId,
                            onOpenBoundDevice: (ctx, device) =>
                                _openBoundDevice(ctx, ref, scope, device),
                          ),
                        ),
                      );
                      if (context.mounted &&
                          scope == ref.read(activeRanchScopeProvider)) {
                        ref.invalidate(ranchLocalSummaryProvider(scope));
                      }
                    },
                    onScan: () => _quickScan(context, ref),
                  ),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/assets',
                builder: (context, state) => Consumer(
                  builder: (context, ref, child) {
                    final scope = ref.watch(appRanchScopeProvider);
                    return FixedAssetsPage(
                      key: ValueKey(scope),
                      scope: scope,
                      onOpenReports: () => context.push('/reports'),
                    );
                  },
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/work',
                builder: (context, state) => Consumer(
                  builder: (context, ref, child) {
                    final scope = ref.watch(appRanchScopeProvider);
                    final segment =
                        state.uri.queryParameters['segment'] == 'calendar'
                        ? RanchOperationsSegment.calendar
                        : RanchOperationsSegment.tasks;
                    return RanchOperationsPage(
                      key: ValueKey(scope),
                      scope: scope,
                      initialSegment: segment,
                    );
                  },
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/finance',
                builder: (context, state) => Consumer(
                  builder: (context, ref, child) {
                    final scope = ref.watch(appRanchScopeProvider);
                    return FinancePage(key: ValueKey(scope), scope: scope);
                  },
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/profile',
                builder: (context, state) => Consumer(
                  builder: (context, ref, child) => RanchProfilePage(
                    scope: ref.watch(appRanchScopeProvider),
                    developmentBootstrap: allowDevRanchBootstrap,
                    onLocaleChanged: (locale) =>
                        ref.read(appLocaleProvider.notifier).state = locale,
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});

Future<void> _quickScan(BuildContext context, WidgetRef ref) async {
  final scope = ref.read(appRanchScopeProvider);
  final result = await Navigator.of(context, rootNavigator: true)
      .push<QuickScanResult>(
        MaterialPageRoute(builder: (_) => const QuickScanPage()),
      );
  if (!context.mounted ||
      result == null ||
      scope != ref.read(activeRanchScopeProvider)) {
    return;
  }
  switch (result) {
    case QuickScanManualEntry():
      await Navigator.of(
        context,
        rootNavigator: true,
      ).push<Map<String, dynamic>>(
        MaterialPageRoute(
          builder: (_) => AddDevicePage(
            scope: scope,
            onOpenBoundDevice: (ctx, device) =>
                _openBoundDevice(ctx, ref, scope, device),
          ),
        ),
      );
      if (context.mounted && scope == ref.read(activeRanchScopeProvider)) {
        ref.invalidate(ranchLocalSummaryProvider(scope));
      }
    case QuickScanWoolSync(:final rawCode):
      if (ref.read(activeRanchRoleProvider)?.canImport != true) {
        showMoxtonToast(
          context,
          RanchStrings.of(context).text('permissionDenied'),
          type: MoxtonToastType.error,
        );
        return;
      }
      final session = await Navigator.of(context, rootNavigator: true)
          .push<DeviceSession>(
            MaterialPageRoute(
              builder: (_) => WoolScannerPage(
                scope: scope,
                database: ref.read(appRanchDatabaseProvider),
                initialRawCode: rawCode,
              ),
            ),
          );
      if (!context.mounted || scope != ref.read(activeRanchScopeProvider)) {
        return;
      }
      ref.invalidate(ranchLocalSummaryProvider(scope));
      if (session != null && context.mounted) await context.push('/device');
    case QuickScanProduct(:final parsed):
      final db = ref.read(appRanchDatabaseProvider);
      final existing = await findLocalDeviceBySn(
        database: db,
        scope: scope,
        sn: parsed.sn,
      );
      if (!context.mounted || scope != ref.read(activeRanchScopeProvider)) {
        return;
      }
      if (existing != null) {
        final strings = RanchStrings.of(context);
        showMoxtonToast(
          context,
          strings.text('scanDeviceFound'),
          type: MoxtonToastType.success,
        );
        if (existing.productType == DeviceProductType.aiCamera.wireValue) {
          await openCounter(context, ref, scope, existing);
        } else if (existing.productType ==
            DeviceProductType.woolAnalyzer.wireValue) {
          await _openAnalyzer(context, ref, existing);
        } else if (existing.productType ==
            DeviceProductType.rfidPrinter.wireValue) {
          final zoneName =
              await findLocalZoneName(
                database: db,
                scope: scope,
                zoneId: existing.zoneId,
              ) ??
              strings.text('noZone');
          if (context.mounted) {
            await openPrinterOverview(context, existing, zoneName);
          }
        }
        return;
      }
      await Navigator.of(
        context,
        rootNavigator: true,
      ).push<Map<String, dynamic>>(
        MaterialPageRoute(
          builder: (_) => AddDevicePage(
            scope: scope,
            initialSn: parsed.sn,
            initialProductType: parsed.productType,
            onOpenBoundDevice: (ctx, device) =>
                _openBoundDevice(ctx, ref, scope, device),
          ),
        ),
      );
      if (context.mounted && scope == ref.read(activeRanchScopeProvider)) {
        ref.invalidate(ranchLocalSummaryProvider(scope));
      }
  }
}

Future<void> _openBoundDevice(
  BuildContext context,
  WidgetRef ref,
  RanchScope scope,
  Map<String, dynamic> device,
) async {
  final sn = (device['device_sn'] as String?)?.trim() ?? '';
  if (sn.isEmpty) return;
  final db = ref.read(appRanchDatabaseProvider);
  final local = await findLocalDeviceBySn(database: db, scope: scope, sn: sn);
  if (!context.mounted || local == null) return;
  if (local.productType == DeviceProductType.aiCamera.wireValue) {
    await openCounter(context, ref, scope, local);
  } else if (local.productType == DeviceProductType.woolAnalyzer.wireValue) {
    await _openAnalyzer(context, ref, local);
  } else if (local.productType == DeviceProductType.rfidPrinter.wireValue) {
    final fallbackZone = RanchStrings.of(context).text('noZone');
    final zoneName =
        await findLocalZoneName(
          database: db,
          scope: scope,
          zoneId: local.zoneId,
        ) ??
        fallbackZone;
    if (context.mounted) {
      await openPrinterOverview(context, local, zoneName);
    }
  }
}

Future<void> _openAnalyzer(
  BuildContext context,
  WidgetRef ref,
  LocalDevice device, {
  bool autoConnect = false,
}) async {
  final scope = ref.read(appRanchScopeProvider);
  final active = ref.read(woolActiveSessionProvider);
  final matching =
      active != null &&
          !active.isCancelled &&
          active.scope == scope &&
          active.identity.deviceSn == device.deviceSn
      ? active
      : null;
  await Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute(
      builder: (_) => WoolDevicePage(
        scope: scope,
        device: device,
        session: matching,
        autoConnect: autoConnect,
        onConnectScan: (pageContext) =>
            _connectOrScanAnalyzer(pageContext, ref, scope, device),
      ),
    ),
  );
  if (context.mounted && scope == ref.read(activeRanchScopeProvider)) {
    ref.invalidate(ranchLocalSummaryProvider(scope));
  }
}

Future<DeviceSession?> _connectOrScanAnalyzer(
  BuildContext context,
  WidgetRef ref,
  RanchScope scope,
  LocalDevice device,
) async {
  if (ref.read(activeRanchRoleProvider)?.canImport != true) return null;
  final strings = RanchStrings.of(context);
  final service = ref.read(woolConnectionServiceProvider);
  final previous = await service.readLastDeviceTarget(scope.userId);
  if (!context.mounted || ref.read(activeRanchScopeProvider) != scope) {
    return null;
  }
  if (previous != null && previous.deviceSn == device.deviceSn) {
    showMoxtonToast(
      context,
      strings.text('homeDeviceConnecting'),
      type: MoxtonToastType.info,
    );
    try {
      final resumed = await service.resume(
        scope: scope,
        origin: previous.origin,
        deviceSn: previous.deviceSn,
      );
      if (context.mounted && ref.read(activeRanchScopeProvider) == scope) {
        return resumed;
      }
      await resumed.close();
      return null;
    } on RanchFailure {
      // 恢复连接失败时回退到扫码连接。
    }
  }
  if (!context.mounted) return null;
  return Navigator.of(context, rootNavigator: true).push<DeviceSession>(
    MaterialPageRoute(
      builder: (_) => WoolScannerPage(
        scope: scope,
        database: ref.read(appRanchDatabaseProvider),
      ),
    ),
  );
}

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: MoxtonColors.surface,
      systemNavigationBarIconBrightness: Brightness.light,
      systemNavigationBarDividerColor: MoxtonColors.surface,
    ),
  );
  runApp(
    ProviderScope(
      overrides: [
        cloudHttpClientProvider.overrideWith(
          (ref) => ref.watch(appCloudHttpClientProvider),
        ),
        ranchAccountDepartureGuardProvider.overrideWith(
          (ref) => (account) async {
            final pending = await ref
                .read(appRanchDatabaseProvider)
                .pendingAccountBackup(account);
            if (pending.records > 0 || pending.originals > 0) {
              throw const RanchFailure(
                FailureKind.conflict,
                code: 'LOCAL_BACKUP_REQUIRED',
              );
            }
          },
        ),
        ranchAccountDepartureLeaseProvider.overrideWith(
          (ref) =>
              (account) => ref
                  .read(appRanchDatabaseProvider)
                  .beginAccountDeparture(account),
        ),
        if (allowDevRanchBootstrap) ...[
          ranchAuthSessionProvider.overrideWith(
            (ref) => RanchAuthSession(
              userId: 'development-local-account',
              accessToken: '',
              expiresAt: DateTime.fromMillisecondsSinceEpoch(0),
            ),
          ),
          activeRanchIdProvider.overrideWith((ref) => 'development-ranch'),
          ranchMembershipsProvider.overrideWith(
            (ref) => [
              RanchMembership(
                ranch: const {
                  'id': 'development-ranch',
                  'name': 'Development ranch',
                },
                role: RanchRole.owner,
                effectivePerms: defaultRanchPermissions(RanchRole.owner),
              ),
            ],
          ),
        ],
        ranchDatabaseProvider.overrideWith(
          (ref) => ref.watch(appRanchDatabaseProvider),
        ),
        woolDatabaseProvider.overrideWith(
          (ref) => ref.watch(appRanchDatabaseProvider),
        ),
        woolCloudReportsProvider.overrideWith(
          (ref) => CloudReportRepository(
            ref.watch(appRanchDatabaseProvider),
            ref.watch(cloudHttpClientProvider),
            isAuthorized: (scope) => woolScopeReadable(ref, scope),
          ),
        ),
      ],
      child: const MainApp(),
    ),
  );
}

class MainApp extends ConsumerWidget {
  const MainApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    debugShowCheckedModeBanner: false,
    onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
    locale: ref.watch(appLocaleProvider),
    localizationsDelegates: const [
      RanchStrings.delegate,
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    theme: moxtonTheme(),
    builder: (context, child) =>
        RanchCloudRuntime(child: RanchVersionGuard(child: child!)),
    routerConfig: ref.watch(routerProvider),
  );
}

class _RouteRefresh extends ChangeNotifier {
  void refresh() => notifyListeners();
}

class _TabShell extends ConsumerWidget {
  const _TabShell({required this.shell});
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l10n = AppLocalizations.of(context)!;
    final strings = RanchStrings.of(context);
    final membership = ref.watch(activeRanchMembershipProvider);
    final assetLevel = (membership?.effectivePerms['asset'] as Map?)?['level'];
    final showAssets = const {'read', 'operate', 'admin'}.contains(assetLevel);
    final financeLevel =
        (membership?.effectivePerms['finance'] as Map?)?['level'];
    final showFinance = const {
      'read',
      'operate',
      'admin',
    }.contains(financeLevel);
    // 严格收口为 3–5 Tab：牧场(0) / [资产(1)] / 作业(2) / [财务(3)] / 我的(4)
    final visibleBranches = <int>[
      0,
      if (showAssets) 1,
      2,
      if (showFinance) 3,
      4,
    ];
    final selectedTab = visibleBranches.indexOf(shell.currentIndex);
    if (selectedTab < 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (context.mounted) {
          shell.goBranch(0);
        }
      });
    }
    final editingDevices =
        shell.currentIndex == 0 && ref.watch(ranchHomeEditingDevicesProvider);
    final activeScope = ref.watch(activeRanchScopeProvider);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final syncPillMaxWidth = shell.currentIndex == 3
        ? math.min(200.0, (screenWidth - 176.0).clamp(132.0, 200.0))
        : math.min(
            248.0,
            math.max(160.0, screenWidth - MoxtonSpacing.page * 2),
          );
    return Scaffold(
      body: Stack(
        children: [
          shell,
          if (!editingDevices && activeScope != null)
            PositionedDirectional(
              start: MoxtonSpacing.page,
              bottom: MoxtonSpacing.tight,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: syncPillMaxWidth),
                child: RanchSyncQueuePill(
                  scope: activeScope,
                  alignment: AlignmentDirectional.centerStart,
                  padding: EdgeInsets.zero,
                ),
              ),
            ),
        ],
      ),
      bottomNavigationBar: editingDevices
          ? null
          : NavigationBar(
              selectedIndex: selectedTab < 0 ? 0 : selectedTab,
              onDestinationSelected: (index) {
                final branch = visibleBranches[index];
                if (branch != shell.currentIndex) MoxtonHaptics.selection();
                if (branch != 0 && ref.read(ranchHomeEditingDevicesProvider)) {
                  ref.read(ranchHomeEditingDevicesProvider.notifier).state =
                      false;
                }
                shell.goBranch(
                  branch,
                  initialLocation: branch == shell.currentIndex,
                );
              },
              destinations: [
                NavigationDestination(
                  icon: const Icon(Icons.home_outlined),
                  selectedIcon: const Icon(Icons.home),
                  label: l10n.pasture,
                ),
                if (showAssets)
                  NavigationDestination(
                    icon: const Icon(Icons.inventory_2_outlined),
                    selectedIcon: const Icon(Icons.inventory_2),
                    label: strings.text('assetsTabTitle'),
                  ),
                NavigationDestination(
                  icon: const Icon(Icons.assignment_outlined),
                  selectedIcon: const Icon(Icons.assignment),
                  label: strings.text('operationsTabTitle'),
                ),
                if (showFinance)
                  NavigationDestination(
                    icon: const Icon(Icons.account_balance_outlined),
                    selectedIcon: const Icon(Icons.account_balance),
                    label: strings.text('financeTitle'),
                  ),
                NavigationDestination(
                  icon: const Icon(Icons.person_outline),
                  selectedIcon: const Icon(Icons.person),
                  label: l10n.profile,
                ),
              ],
            ),
    );
  }
}

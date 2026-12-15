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
    onForbidden: (scope) =>
        ref.read(ranchCloudPausedRanchesProvider.notifier).state = {
          ...ref.read(ranchCloudPausedRanchesProvider),
          scope,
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
                    ),
                    onSelectRanch: () => showRanchSwitcherSheet(context),
                    onAdd: () async {
                      final scope = ref.read(appRanchScopeProvider);
                      final type =
                          await Navigator.of(
                            context,
                            rootNavigator: true,
                          ).push<DeviceProductType>(
                            MaterialPageRoute(
                              builder: (_) => const AddDevicePage(),
                            ),
                          );
                      if (!context.mounted ||
                          scope != ref.read(activeRanchScopeProvider) ||
                          ref.read(activeRanchRoleProvider)?.canImport !=
                              true) {
                        return;
                      }
                      if (type == DeviceProductType.aiCamera) {
                        await openCounter(context, ref, scope);
                      }
                      if (type == DeviceProductType.woolAnalyzer &&
                          context.mounted) {
                        await _scanWool(context, ref);
                      }
                    },
                    onScan: () => _scanWool(context, ref),
                  ),
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/reports',
                builder: (context, state) => Consumer(
                  builder: (context, ref, child) => ref
                      .read(woolPluginProvider)
                      .buildReportsPage(ref.watch(appRanchScopeProvider)),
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

Future<void> _scanWool(BuildContext context, WidgetRef ref) async {
  final scope = ref.read(appRanchScopeProvider);
  final session = await context.push<DeviceSession>('/scan');
  if (!context.mounted || scope != ref.read(activeRanchScopeProvider)) return;
  ref.invalidate(ranchLocalSummaryProvider(scope));
  if (session != null && context.mounted) await context.push('/device');
}

Future<void> _openAnalyzer(
  BuildContext context,
  WidgetRef ref,
  LocalDevice device,
) async {
  final scope = ref.read(appRanchScopeProvider),
      strings = RanchStrings.of(context);
  if (ref.read(activeRanchRoleProvider)?.canImport != true) {
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(strings.text('homeDeviceViewOnly'))));
    return;
  }
  var session = ref.read(woolActiveSessionProvider);
  if (session == null ||
      session.isCancelled ||
      session.scope != scope ||
      session.identity.deviceSn != device.deviceSn) {
    final service = ref.read(woolConnectionServiceProvider);
    final previous = await service.readLastDeviceTarget(scope.userId);
    if (!context.mounted || ref.read(activeRanchScopeProvider) != scope) return;
    if (previous == null || previous.deviceSn != device.deviceSn) {
      final connected = await context.push<DeviceSession>('/scan');
      if (connected != null && context.mounted) await context.push('/device');
      return;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(strings.text('homeDeviceConnecting'))),
    );
    try {
      session = await service.resume(
        scope: scope,
        origin: previous.origin,
        deviceSn: previous.deviceSn,
      );
    } on RanchFailure {
      if (context.mounted) {
        final connected = await context.push<DeviceSession>('/scan');
        if (connected != null && context.mounted) await context.push('/device');
      }
      return;
    }
  }
  if (!context.mounted ||
      ref.read(activeRanchScopeProvider) != scope ||
      ref.read(activeRanchRoleProvider)?.canImport != true) {
    await session.close();
    return;
  }
  ref.read(woolActiveSessionProvider.notifier).state = session;
  await context.push('/device');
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
              const RanchMembership(
                ranch: {'id': 'development-ranch', 'name': 'Development ranch'},
                role: RanchRole.owner,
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

class _TabShell extends StatelessWidget {
  const _TabShell({required this.shell});
  final StatefulNavigationShell shell;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    return Scaffold(
      body: shell,
      bottomNavigationBar: NavigationBar(
        selectedIndex: shell.currentIndex,
        onDestinationSelected: (index) =>
            shell.goBranch(index, initialLocation: index == shell.currentIndex),
        destinations: [
          NavigationDestination(
            icon: const Icon(Icons.home_outlined),
            selectedIcon: const Icon(Icons.home),
            label: l10n.pasture,
          ),
          NavigationDestination(
            icon: const Icon(Icons.bar_chart_outlined),
            selectedIcon: const Icon(Icons.bar_chart),
            label: l10n.reports,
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

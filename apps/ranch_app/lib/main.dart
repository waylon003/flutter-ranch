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

import 'l10n/generated/app_localizations.dart';

const allowDevRanchBootstrap =
    kDebugMode && bool.fromEnvironment('ALLOW_DEV_RANCH_BOOTSTRAP');

final activeRanchIdProvider = StateProvider<String?>(
  (ref) => allowDevRanchBootstrap ? 'development-ranch' : null,
);

final appLocaleProvider = StateProvider<Locale?>((ref) => null);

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
  ref.onDispose(refresh.dispose);

  return GoRouter(
    refreshListenable: refresh,
    initialLocation: '/pasture',
    redirect: (context, state) {
      final authenticated = ref.read(ranchAuthSessionProvider) != null;
      final devBootstrap = allowDevRanchBootstrap;
      final hasRanch = ref.read(activeRanchIdProvider) != null;
      final location = state.matchedLocation;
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
              location == '/select-ranch')) {
        return '/pasture';
      }
      return null;
    },
    routes: [
      GoRoute(
        path: '/sign-in',
        builder: (context, state) =>
            _AccessGate(label: (l10n) => l10n.signInRequired),
      ),
      GoRoute(
        path: '/select-ranch',
        builder: (context, state) =>
            _AccessGate(label: (l10n) => l10n.ranchRequired),
      ),
      GoRoute(
        path: '/scan',
        builder: (context, state) {
          final scope = ref.read(appRanchScopeProvider);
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
                builder: (context, state) => RanchHomePage(
                  scope: ref.read(appRanchScopeProvider),
                  onScan: () async {
                    final session = await context.push<DeviceSession>('/scan');
                    ref.invalidate(
                      ranchLocalSummaryProvider(
                        ref.read(appRanchScopeProvider),
                      ),
                    );
                    if (session != null && context.mounted) {
                      await context.push('/device');
                    }
                  },
                ),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/reports',
                builder: (context, state) => ref
                    .read(woolPluginProvider)
                    .buildReportsPage(ref.read(appRanchScopeProvider)),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/profile',
                builder: (context, state) => RanchProfilePage(
                  scope: ref.read(appRanchScopeProvider),
                  developmentBootstrap: allowDevRanchBootstrap,
                  onLocaleChanged: (locale) =>
                      ref.read(appLocaleProvider.notifier).state = locale,
                ),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});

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
        ranchDatabaseProvider.overrideWith(
          (ref) => ref.watch(appRanchDatabaseProvider),
        ),
        woolDatabaseProvider.overrideWith(
          (ref) => ref.watch(appRanchDatabaseProvider),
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
      AppLocalizations.delegate,
      GlobalMaterialLocalizations.delegate,
      GlobalCupertinoLocalizations.delegate,
      GlobalWidgetsLocalizations.delegate,
    ],
    supportedLocales: AppLocalizations.supportedLocales,
    theme: moxtonTheme(),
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

class _AccessGate extends StatelessWidget {
  const _AccessGate({required this.label});
  final String Function(AppLocalizations) label;

  @override
  Widget build(BuildContext context) =>
      Scaffold(body: Center(child: Text(label(AppLocalizations.of(context)!))));
}

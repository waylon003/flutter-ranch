import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_ui/ranch_ui.dart';
import 'l10n/generated/app_localizations.dart';

final activeRanchIdProvider = StateProvider<String?>((ref) => null);

final routerProvider = Provider<GoRouter>((ref) {
  final refresh = _RouteRefresh();
  ref.listen(ranchAuthSessionProvider, (previous, next) => refresh.refresh());
  ref.listen(activeRanchIdProvider, (previous, next) => refresh.refresh());
  ref.onDispose(refresh.dispose);

  return GoRouter(
    refreshListenable: refresh,
    redirect: (context, state) {
      final authenticated = ref.read(ranchAuthSessionProvider) != null;
      final hasRanch = ref.read(activeRanchIdProvider) != null;
      final location = state.matchedLocation;
      if (!authenticated && location != '/sign-in') return '/sign-in';
      if (authenticated && !hasRanch && location != '/select-ranch') {
        return '/select-ranch';
      }
      if (authenticated &&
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
      StatefulShellRoute.indexedStack(
        builder: (context, state, shell) => _TabShell(shell: shell),
        branches: [
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/pasture',
                builder: (context, state) =>
                    _TabPage(title: (l10n) => l10n.pastureHome),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/reports',
                builder: (context, state) =>
                    _TabPage(title: (l10n) => l10n.reportHome),
              ),
            ],
          ),
          StatefulShellBranch(
            routes: [
              GoRoute(
                path: '/profile',
                builder: (context, state) =>
                    _TabPage(title: (l10n) => l10n.profileHome),
              ),
            ],
          ),
        ],
      ),
    ],
  );
});

void main() => runApp(const ProviderScope(child: MainApp()));

class MainApp extends ConsumerWidget {
  const MainApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => MaterialApp.router(
    onGenerateTitle: (context) => AppLocalizations.of(context)!.appTitle,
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
            icon: const Icon(Icons.agriculture_outlined),
            label: l10n.pasture,
          ),
          NavigationDestination(
            icon: const Icon(Icons.bar_chart_outlined),
            label: l10n.reports,
          ),
          NavigationDestination(
            icon: const Icon(Icons.person_outline),
            label: l10n.profile,
          ),
        ],
      ),
    );
  }
}

class _TabPage extends StatelessWidget {
  const _TabPage({required this.title});
  final String Function(AppLocalizations) title;

  @override
  Widget build(BuildContext context) =>
      Scaffold(body: Center(child: Text(title(AppLocalizations.of(context)!))));
}

class _AccessGate extends StatelessWidget {
  const _AccessGate({required this.label});
  final String Function(AppLocalizations) label;

  @override
  Widget build(BuildContext context) =>
      Scaffold(body: Center(child: Text(label(AppLocalizations.of(context)!))));
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

final _cloudWorkProvider = StreamProvider.family<LocalSyncSummary, RanchScope>(
  (ref, scope) => ref.watch(woolDatabaseProvider).watchSyncSummary(scope),
);

/// 页面退出不终止持久化队列；前台恢复、导入事务和定时探测均可继续推进。
class RanchCloudRuntime extends ConsumerStatefulWidget {
  const RanchCloudRuntime({required this.child, super.key});
  final Widget child;
  @override
  ConsumerState<RanchCloudRuntime> createState() => _CloudRuntimeState();
}

class _CloudRuntimeState extends ConsumerState<RanchCloudRuntime>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _running = false;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(const Duration(seconds: 20), (_) => _tick());
    Future.microtask(_tick);
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) _tick();
  }

  Future<void> _tick() async {
    if (!mounted || _running || !ref.read(ranchCloudAuthorizedProvider)) return;
    _running = true;
    try {
      final user = ref.read(ranchAuthSessionProvider)?.userId;
      if (user == null) return;
      final memberships = ref.read(ranchMembershipsProvider);
      for (final membership in memberships) {
        if (!mounted ||
            ref.read(ranchAuthSessionProvider)?.userId != user ||
            !ref.read(ranchCloudAuthorizedProvider)) {
          break;
        }
        final scope = RanchScope(userId: user, ranchId: membership.id);
        if (ref.read(ranchCloudPausedRanchesProvider).contains(scope)) continue;
        try {
          if (membership.role.canImport) {
            await ref.read(woolDatabaseProvider).resumeCloudTasks(scope);
            await ref.read(woolCloudSyncProvider).run(scope);
          }
          await ref.read(woolCloudReportsProvider)?.refresh(scope);
        } on RanchFailure {
          // 模块保留现有内容与队列；下次网络/会话恢复后再继续。
        }
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _resumePermissionsAfterRefresh(
    List<RanchMembership> current,
  ) async {
    final user = ref.read(ranchAuthSessionProvider)?.userId;
    if (user == null) return;
    for (final membership in current) {
      if (membership.role.canImport) {
        await ref
            .read(woolDatabaseProvider)
            .resumePermissionBlockedCloudTasks(
              RanchScope(userId: user, ranchId: membership.id),
            );
      }
    }
    if (mounted) Future.microtask(_tick);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(ranchCloudAuthorizedProvider, (_, next) {
      if (next) Future.microtask(_tick);
    });
    ref.listen(ranchMembershipsProvider, (_, next) {
      unawaited(_resumePermissionsAfterRefresh(next));
    });
    ref.listen(ranchAuthSessionProvider, (previous, next) {
      if (previous?.userId != next?.userId) {
        final session = ref.read(woolActiveSessionProvider);
        if (session != null && session.scope.userId != next?.userId) {
          unawaited(session.close());
          ref.read(woolActiveSessionProvider.notifier).state = null;
          ref.read(woolLastDeviceProvider.notifier).state = null;
        }
      }
    });
    final scope = ref.watch(activeRanchScopeProvider);
    if (scope != null) {
      ref.listen(_cloudWorkProvider(scope), (previous, next) {
        if (next.valueOrNull?.pendingCloudCount !=
            previous?.valueOrNull?.pendingCloudCount) {
          Future.microtask(_tick);
        }
      });
    }
    return widget.child;
  }
}

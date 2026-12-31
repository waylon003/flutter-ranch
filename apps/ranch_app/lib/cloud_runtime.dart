import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';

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
  Future<void> _permissionUpdates = Future.value();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _timer = Timer.periodic(
      const Duration(seconds: 20),
      (_) => _tick(refreshPermissions: true),
    );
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
    if (state == AppLifecycleState.resumed) _tick(refreshPermissions: true);
  }

  Future<void> _tick({bool refreshPermissions = false}) async {
    if (!mounted || _running || !ref.read(ranchCloudAuthorizedProvider)) return;
    if (!ref.read(ranchIdentityStartupProvider).hasValue) return;
    _running = true;
    try {
      final user = ref.read(ranchAuthSessionProvider)?.userId;
      if (user == null) return;
      if (refreshPermissions) {
        try {
          await ref.read(ranchIdentityControllerProvider).refreshMemberships();
        } on RanchFailure {
          // 无法核实角色时保留暂停状态，下一轮继续检查。
          return;
        }
      }
      await _permissionUpdates;
      if (!mounted || ref.read(ranchAuthSessionProvider)?.userId != user) {
        return;
      }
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
          final assetLevel =
              (membership.effectivePerms['asset'] as Map?)?['level'];
          final financeLevel =
              (membership.effectivePerms['finance'] as Map?)?['level'];
          if (membership.canOperateTasks) {
            await ref
                .read(ranchFieldMutationSyncProvider)
                .syncTasks(scope, membership);
          }
          // 三个模块共用同一现场队列。每轮只处理一次 pending，业务失败由用户核对后手动重试。
          if (membership.canOperateTasks ||
              const {'operate', 'admin'}.contains(assetLevel) ||
              const {'operate', 'admin'}.contains(financeLevel)) {
            if (!mounted ||
                ref.read(ranchAuthSessionProvider)?.userId != user) {
              return;
            }
            await ref.read(ranchFieldMutationSyncProvider).sync(scope);
            if (!mounted ||
                ref.read(ranchAuthSessionProvider)?.userId != user) {
              return;
            }
          }
          if (membership.role.canImport) {
            await ref.read(woolDatabaseProvider).resumeCloudTasks(scope);
            if (!mounted) return;
            await ref.read(woolCloudSyncProvider).run(scope);
          }
          if (!mounted) return;
          await ref.read(woolCloudReportsProvider)?.refresh(scope);
        } on RanchFailure {
          // 模块保留现有内容与队列；下次网络/会话恢复后再继续。
        }
      }
    } finally {
      _running = false;
    }
  }

  Future<void> _applyPermissions(
    List<RanchMembership> previous,
    List<RanchMembership> current,
  ) async {
    final user = ref.read(ranchAuthSessionProvider)?.userId;
    if (user == null || !ref.read(ranchCloudAuthorizedProvider)) return;
    final db = ref.read(woolDatabaseProvider);
    final writable = {
      for (final m in current)
        if (m.role.canImport) m.id,
    };
    for (final id in {
      for (final m in [...previous, ...current]) m.id,
    }) {
      if (!mounted ||
          ref.read(ranchAuthSessionProvider)?.userId != user ||
          !identical(ref.read(ranchMembershipsProvider), current)) {
        return;
      }
      final scope = RanchScope(userId: user, ranchId: id);
      if (ref.read(ranchCloudPausedRanchesProvider).contains(scope)) continue;
      if (previous.any((m) => m.id == id && m.canReadTasks) &&
          !current.any((m) => m.id == id)) {
        await db.revokeTaskAccess(scope);
      }
      if (writable.contains(id)) {
        await db.resumePermissionBlockedCloudTasks(scope);
      } else {
        await db.blockPermissionCloudTasks(scope);
      }
    }
    if (mounted) Future.microtask(_tick);
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(privatePhotoLifecycleProvider);
    ref.listen(ranchIdentityStartupProvider, (_, next) {
      if (next.hasValue) Future.microtask(_tick);
    });
    ref.listen(ranchCloudAuthorizedProvider, (_, next) {
      if (next) Future.microtask(_tick);
    });
    ref.listen(ranchMembershipsProvider, (previous, next) {
      _permissionUpdates = _applyPermissions(previous ?? const [], next);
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
      ref.listen(ranchInternetProvider, (previous, next) {
        if (previous?.valueOrNull == false && next.asData?.value == true) {
          Future.microtask(() => _tick(refreshPermissions: true));
        }
      });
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

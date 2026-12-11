import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../auth/ranch_auth_session.dart';
import '../errors/ranch_failure.dart';

enum SyncLane { ack, cloud, photoDownload, photoUpload }

enum SyncState { complete, pending, blocked }

class SyncResult {
  const SyncResult(
    this.lane,
    this.scope,
    this.state, {
    this.retryAt,
    this.failure,
  });
  final SyncLane lane;
  final RanchScope scope;
  final SyncState state;
  final DateTime? retryAt;
  final RanchFailure? failure;
}

class SyncScheduler {
  final Set<String> _running = {};
  Future<SyncResult?> run(
    SyncLane lane,
    RanchScope scope,
    Future<void> Function() action, {
    DateTime? now,
  }) async {
    final key = '${scope.userId}:${scope.ranchId}:${lane.name}';
    if (!_running.add(key)) return null;
    try {
      await action();
      return SyncResult(lane, scope, SyncState.complete);
    } on RanchFailure catch (failure) {
      if (failure.kind == FailureKind.unauthorized ||
          failure.kind == FailureKind.forbidden ||
          failure.kind == FailureKind.validation ||
          failure.kind == FailureKind.conflict) {
        return SyncResult(lane, scope, SyncState.blocked, failure: failure);
      }
      final delay = failure.retryAfter ?? const Duration(seconds: 30);
      return SyncResult(
        lane,
        scope,
        SyncState.pending,
        retryAt: (now ?? DateTime.now()).add(delay),
        failure: failure,
      );
    } finally {
      _running.remove(key);
    }
  }
}

final ranchErrorMapperProvider = Provider<RanchErrorMapper>(
  (ref) => const RanchErrorMapper(),
);
final syncSchedulerProvider = Provider<SyncScheduler>((ref) => SyncScheduler());

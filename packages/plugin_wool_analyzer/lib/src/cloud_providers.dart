import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

import 'cloud_photo_service.dart';
import 'providers.dart';

final woolCanImportProvider = Provider.family<bool, RanchScope>(
  (ref, scope) =>
      !ref.watch(ranchAccountsLeavingProvider).contains(scope.userId) &&
      ref.watch(ranchAuthSessionProvider)?.userId == scope.userId &&
      ref
          .watch(ranchMembershipsProvider)
          .any((r) => r.id == scope.ranchId && r.role.canImport),
);

bool woolScopeAuthorized(Ref ref, RanchScope scope) =>
    !ref.read(ranchCloudPausedRanchesProvider).contains(scope) &&
    ref.read(ranchCloudAuthorizedProvider) &&
    ref.read(ranchAuthSessionProvider)?.userId == scope.userId &&
    ref
        .read(ranchMembershipsProvider)
        .any((r) => r.id == scope.ranchId && r.role.canImport);

bool woolScopeReadable(Ref ref, RanchScope scope) =>
    !ref.read(ranchCloudPausedRanchesProvider).contains(scope) &&
    ref.read(ranchCloudAuthorizedProvider) &&
    ref.read(ranchAuthSessionProvider)?.userId == scope.userId &&
    ref.read(ranchMembershipsProvider).any((r) => r.id == scope.ranchId);

final woolCloudSyncProvider = Provider<CloudWoolSyncEngine>(
  (ref) => CloudWoolSyncEngine(
    database: ref.watch(woolDatabaseProvider),
    client: ref.watch(cloudHttpClientProvider),
    isAuthorized: (scope) => woolScopeAuthorized(ref, scope),
    onPermissionRevoked: (scope) {
      ref.read(ranchCloudPausedRanchesProvider.notifier).state = {
        ...ref.read(ranchCloudPausedRanchesProvider),
        scope,
      };
    },
  ),
);

final woolCloudReportsProvider = Provider<CloudReportRepository?>(
  (ref) => null,
);

final woolCloudPhotoProvider = Provider<CloudWoolPhotoService>((ref) {
  final service = CloudWoolPhotoService(
    database: ref.watch(woolDatabaseProvider),
    client: ref.watch(cloudHttpClientProvider),
    isAuthorized: (scope) => woolScopeAuthorized(ref, scope),
    isReadable: (scope) => woolScopeReadable(ref, scope),
  );
  ref.onDispose(service.objects.close);
  return service;
});

import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';

import 'ranch_database_provider.dart';
import 'zone_repository.dart';

final privatePhotoCacheProvider = Provider<PrivatePhotoCache>((ref) {
  final cache = PrivatePhotoCache(
    directory: () async => Directory(
      '${(await getApplicationSupportDirectory()).path}/private-photos',
    ),
    media: SignedMediaTransport(
      allowInsecureLocal: true,
      maxDownloadBytes: 20 << 20,
    ),
    onEvict: (file) async {
      final image = FileImage(file);
      await image.evict();
      await ResizeImage(image, width: 168).evict();
    },
  );
  ref.onDispose(cache.dispose);
  return cache;
});

/// 在宿主生命周期内保持监听，即使当前没有打开资产页也要清理。
final privatePhotoLifecycleProvider = Provider<void>((ref) {
  final cache = ref.watch(privatePhotoCacheProvider);
  void clear(String userId, {String? ranchId}) {
    unawaited(cache.clear(userId, ranchId: ranchId));
    unawaited(
      ref.read(ranchDatabaseProvider).clearAssets(userId, ranchId: ranchId),
    );
  }

  ref.listen(ranchAuthSessionProvider, (previous, next) {
    if (previous != null && previous.userId != next?.userId) {
      clear(previous.userId);
    }
  });
  ref.listen(ranchMembershipsProvider, (previous, next) {
    final user = ref.read(ranchAuthSessionProvider)?.userId;
    if (user == null || previous == null) return;
    bool readable(RanchMembership m) => const {
      'read',
      'operate',
      'admin',
    }.contains((m.effectivePerms['asset'] as Map?)?['level']);
    for (final old in previous) {
      final current = next.where((m) => m.id == old.id).firstOrNull;
      if (current == null || (readable(old) && !readable(current))) {
        clear(user, ranchId: old.id);
      }
    }
  });
});

typedef _PhotoRequest = ({
  RanchScope scope,
  String key,
  PhotoVariant variant,
  String? transactionId,
  bool online,
});

final _fileProvider = StreamProvider.autoDispose.family<File?, _PhotoRequest>((
  ref,
  request,
) {
  final cache = ref.watch(privatePhotoCacheProvider);
  final controller = StreamController<File?>();
  var cancelled = false;
  final subscription = cache.cleared.listen((event) {
    if (event.userId == request.scope.userId &&
        (event.ranchId == null || event.ranchId == request.scope.ranchId)) {
      cancelled = true;
      controller.add(null);
    }
  });
  ref.onDispose(() {
    cancelled = true;
    subscription.cancel();
    controller.close();
  });
  cache
      .resolve(
        scope: request.scope,
        objectKey: request.key,
        variant: request.variant,
        transactionId: request.transactionId,
        client: ref.watch(cloudHttpClientProvider),
        online: request.online,
      )
      .then((file) {
        if (!cancelled) controller.add(file);
      });
  return controller.stream;
});

class PrivatePhoto extends ConsumerWidget {
  const PrivatePhoto({
    required this.scope,
    required this.objectKey,
    required this.variant,
    required this.placeholder,
    this.transactionId,
    this.allowNetwork = true,
    this.fit = BoxFit.cover,
    super.key,
  });

  final RanchScope scope;
  final String objectKey;
  final PhotoVariant variant;
  final String? transactionId;
  final Widget placeholder;
  final bool allowNetwork;
  final BoxFit fit;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (ref.watch(activeRanchScopeProvider) != scope) return placeholder;
    final online =
        allowNetwork && ref.watch(ranchInternetProvider).valueOrNull != false;
    final file = ref
        .watch(
          _fileProvider((
            scope: scope,
            key: objectKey,
            variant: variant,
            transactionId: transactionId,
            online: online,
          )),
        )
        .valueOrNull;
    if (file == null) return placeholder;
    return Image.file(
      file,
      fit: fit,
      cacheWidth: variant == PhotoVariant.thumb ? 168 : null,
      errorBuilder: (_, _, _) => placeholder,
    );
  }
}

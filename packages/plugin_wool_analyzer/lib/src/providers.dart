import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_device_api/ranch_device_api.dart';

import 'photo_service.dart';
import 'sync_service.dart';

final woolDatabaseProvider = Provider<RanchDatabase>(
  (ref) => throw StateError('Override woolDatabaseProvider in the host app.'),
);

final woolConnectionServiceProvider = Provider<WoolAnalyzerConnectionService>(
  (ref) => WoolAnalyzerConnectionService(),
);

final woolActiveSessionProvider = StateProvider<DeviceSession?>((ref) => null);

class WoolLastDevice {
  const WoolLastDevice({
    required this.origin,
    required this.deviceSn,
    required this.mode,
  });

  final Uri origin;
  final String deviceSn;
  final DeviceConnectionMode mode;
}

final woolLastDeviceProvider = StateProvider<WoolLastDevice?>((ref) => null);

final woolSyncServiceProvider = Provider<WoolAnalyzerSyncService>(
  (ref) => WoolAnalyzerSyncService(ref.watch(woolDatabaseProvider)),
);

final woolPhotoServiceProvider = Provider<WoolPhotoService>(
  (ref) => WoolPhotoService(ref.watch(woolDatabaseProvider)),
);

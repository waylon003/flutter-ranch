import 'package:flutter/widgets.dart';
import 'device_session.dart';

class DeviceDescriptor {
  const DeviceDescriptor({
    required this.nameKey,
    required this.iconCodePoint,
    this.capabilities = const {},
  });
  final String nameKey;
  final int iconCodePoint;
  final Set<String> capabilities;
}

class DeviceRecordReference {
  const DeviceRecordReference(this.ranchId, this.recordId);
  final String ranchId;
  final String recordId;
}

abstract interface class RanchDevicePlugin {
  DeviceProductType get productType;
  DeviceDescriptor get descriptor;
  DeviceConnectionTarget? parseConnectionCode(String raw);
  Future<DeviceSession> connect(
    DeviceConnectionTarget target,
    DeviceConnectContext context,
  );
  Widget buildDevicePage(DeviceSession session);
  Widget buildReportPage(
    DeviceRecordReference recordRef,
    DeviceConnectContext context,
  );
  Future<void> disconnect(DeviceSession session);
}

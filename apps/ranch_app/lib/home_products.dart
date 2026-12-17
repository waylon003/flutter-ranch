import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:plugin_ai_camera/plugin_ai_camera.dart';
import 'package:ranch_ui/ranch_ui.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';

import 'device_overview.dart';
import 'device_scanner.dart';

/// 设备卡片按类型选择独立工作台。
Map<String, HomeProduct> homeProducts(
  RanchScope scope,
  ValueChanged<LocalDevice> openAnalyzer, {
  ValueChanged<LocalDevice>? quickConnectAnalyzer,
}) => {
  DeviceProductType.rfidPrinter.wireValue: readOnlyProduct(
    labelKey: 'earTagPrinter',
    icon: Icons.print_outlined,
    supportsManagement: true,
    metrics: const ['printerDone', 'printerQueued', 'printerSupply'],
    content: const PrinterJobs(),
  ),
  DeviceProductType.woolAnalyzer.wireValue: HomeProduct(
    labelKey: 'woolAnalyzer',
    icon: Icons.sensors_outlined,
    supportsManagement: true,
    buildCard: (device, zone, large, options) => WoolHomeCard(
      scope: scope,
      device: device,
      zone: zone,
      large: large,
      onOpen: () => openAnalyzer(device),
      onQuickConnect: quickConnectAnalyzer == null
          ? null
          : () => quickConnectAnalyzer(device),
      onOptions: options,
    ),
  ),
  DeviceProductType.aiCamera.wireValue: HomeProduct(
    labelKey: 'sheepCounter',
    icon: Icons.filter_center_focus_outlined,
    supportsManagement: true,
    buildCard: (device, zone, large, options) => Consumer(
      builder: (context, ref, _) {
        final strings = RanchStrings.of(context);
        final canControl =
            ref.watch(cameraControlScopeProvider) == scope &&
            device.accountId == scope.userId &&
            device.ranchId == scope.ranchId &&
            device.status == 'active';
        return MoxtonDeviceCard(
          name: device.name,
          serial: device.deviceSn,
          zone: zone,
          icon: Icons.filter_center_focus_outlined,
          onOptions: options,
          onOpen: () => openCounter(context, ref, scope, device),
          quickAction: canControl
              ? MoxtonCardQuickAction(
                  icon: Icons.videocam_outlined,
                  tooltip: strings.text('homeQuickConnectDevice', {
                    'name': device.name,
                  }),
                  label: large ? strings.text('homeQuickConnectShort') : null,
                  onPressed: () => openCounter(
                    context,
                    ref,
                    scope,
                    device,
                    autoConnect: true,
                  ),
                )
              : null,
          status: Text(
            strings.text(
              device.status == 'inactive' ? 'homeDisabled' : 'homeDisconnected',
            ),
            style: Theme.of(context).textTheme.labelMedium,
          ),
          details: large ? Text(strings.text('cameraGuide')) : null,
        );
      },
    ),
  ),
};

Future<void> openCounter(
  BuildContext context,
  WidgetRef ref,
  RanchScope scope,
  LocalDevice? device, {
  bool autoConnect = false,
}) {
  final database = ref.read(ranchDatabaseProvider);
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      builder: (_) => CounterPage(
        scope: scope,
        database: database,
        device: device,
        autoConnect: autoConnect,
      ),
    ),
  );
}

class AddDeviceHubPage extends ConsumerStatefulWidget {
  const AddDeviceHubPage({
    required this.scope,
    this.initialZoneId,
    this.onOpenBoundDevice,
    super.key,
  });

  final RanchScope scope;
  final String? initialZoneId;
  final Future<void> Function(
    BuildContext context,
    Map<String, dynamic> device,
  )?
  onOpenBoundDevice;

  @override
  ConsumerState<AddDeviceHubPage> createState() => _AddDeviceHubPageState();
}

class _AddDeviceHubPageState extends ConsumerState<AddDeviceHubPage> {
  late final _CameraNearbyBleScanner _scanner = _CameraNearbyBleScanner(
    ref.read(cameraBleControllerProvider),
  );

  @override
  void dispose() {
    _scanner.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RanchAddDeviceHubPage(
    scope: widget.scope,
    initialZoneId: widget.initialZoneId,
    nearbyScanner: _scanner,
    onOpenBoundDevice: widget.onOpenBoundDevice,
    onScanProductCode: (scanContext) async {
      final result = await Navigator.of(scanContext, rootNavigator: true)
          .push<QuickScanResult>(
            MaterialPageRoute(
              builder: (_) => const QuickScanPage(snOnly: true),
            ),
          );
      return result is QuickScanProduct ? result.parsed : null;
    },
  );
}

class _CameraNearbyBleScanner extends RanchNearbyScanner {
  _CameraNearbyBleScanner(this._ble) {
    _ble.addListener(notifyListeners);
  }

  final CameraBleController _ble;

  @override
  NearbyScanSnapshot get snapshot {
    final report = _ble.lastScanStartReport;
    final issue = switch (report?.blockReason) {
      CameraBleScanBlockReason.adapterOff => NearbyScanIssue.adapterOff,
      CameraBleScanBlockReason.permissionDenied =>
        report?.permissions?.shouldOpenSettings == true
            ? NearbyScanIssue.permanentlyDenied
            : NearbyScanIssue.permissionDenied,
      CameraBleScanBlockReason.bleUnsupported => NearbyScanIssue.unsupported,
      CameraBleScanBlockReason.startFailed => NearbyScanIssue.error,
      null => NearbyScanIssue.none,
    };
    final devices = _ble.targetResults
        .map(
          (r) => NearbyDiscoveredDevice(
            id: r.device.remoteId.str,
            name: _ble.displayName(r),
            rssi: r.rssi,
            productType: DeviceProductType.aiCamera,
          ),
        )
        .toList();
    return NearbyScanSnapshot(
      scanning: _ble.isScanning,
      issue: issue,
      devices: devices,
      message: report?.message ?? '',
    );
  }

  @override
  Future<void> startScan({
    Duration timeout = const Duration(seconds: 12),
  }) async {
    await _ble.startScan(timeout: timeout);
  }

  @override
  Future<void> stopScan() => _ble.stopScan();

  @override
  Future<bool> turnOnBluetooth() => _ble.turnOnBluetooth();

  @override
  Future<bool> openSettings() => _ble.openSystemSettings();

  @override
  Future<({String? sn, DeviceProductType? productType})?> inspectDevice(
    NearbyDiscoveredDevice device,
  ) async {
    final match = _ble.targetResults
        .where((r) => r.device.remoteId.str == device.id)
        .firstOrNull;
    if (match == null) return null;
    // 添加前尚无归属证明，只读广播，不建立 GATT 连接。
    final sn = advertisedCameraSerial(match);
    return (
      sn: (sn != null && sn.isNotEmpty) ? sn : null,
      productType: DeviceProductType.aiCamera,
    );
  }

  @override
  void dispose() {
    _ble.removeListener(notifyListeners);
    super.dispose();
  }
}

class AddDevicePage extends StatelessWidget {
  const AddDevicePage({
    required this.scope,
    this.initialSn,
    this.initialProductType,
    this.initialZoneId,
    this.onOpenBoundDevice,
    super.key,
  });

  final RanchScope scope;
  final String? initialSn;
  final DeviceProductType? initialProductType;
  final String? initialZoneId;
  final Future<void> Function(
    BuildContext context,
    Map<String, dynamic> device,
  )?
  onOpenBoundDevice;

  @override
  Widget build(BuildContext context) => RanchAddDevicePage(
    scope: scope,
    initialSn: initialSn,
    initialProductType: initialProductType,
    initialZoneId: initialZoneId,
    onOpenBoundDevice: onOpenBoundDevice,
    onScanProductCode: (scanContext) async {
      final result = await Navigator.of(scanContext, rootNavigator: true)
          .push<QuickScanResult>(
            MaterialPageRoute(
              builder: (_) => const QuickScanPage(snOnly: true),
            ),
          );
      return result is QuickScanProduct ? result.parsed : null;
    },
  );
}

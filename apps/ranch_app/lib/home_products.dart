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
  ValueChanged<LocalDevice> openAnalyzer,
) => {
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
        return MoxtonDeviceCard(
          name: device.name,
          serial: device.deviceSn,
          zone: zone,
          icon: Icons.filter_center_focus_outlined,
          onOptions: options,
          onOpen: () => openCounter(context, ref, scope, device),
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
  RanchScope scope, [
  LocalDevice? device,
]) {
  final database = ref.read(ranchDatabaseProvider);
  return Navigator.of(context, rootNavigator: true).push(
    MaterialPageRoute<void>(
      builder: (_) =>
          CounterPage(scope: scope, database: database, device: device),
    ),
  );
}

class AddDevicePage extends StatelessWidget {
  const AddDevicePage({
    required this.scope,
    this.initialSn,
    this.initialProductType,
    this.initialZoneId,
    super.key,
  });

  final RanchScope scope;
  final String? initialSn;
  final DeviceProductType? initialProductType;
  final String? initialZoneId;

  @override
  Widget build(BuildContext context) => RanchAddDevicePage(
    scope: scope,
    initialSn: initialSn,
    initialProductType: initialProductType,
    initialZoneId: initialZoneId,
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

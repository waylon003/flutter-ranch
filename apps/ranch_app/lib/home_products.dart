import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:plugin_ai_camera/plugin_ai_camera.dart';
import 'package:ranch_ui/ranch_ui.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';

import 'device_overview.dart';

/// 设备卡片按类型选择独立工作台。
Map<String, HomeProduct> homeProducts(
  RanchScope scope,
  ValueChanged<LocalDevice> openAnalyzer,
) => {
  DeviceProductType.rfidPrinter.wireValue: readOnlyProduct(
    labelKey: 'earTagPrinter',
    icon: Icons.print_outlined,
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
  const AddDevicePage({super.key});
  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(strings.text('addDevice'))),
      body: ListView(
        padding: MoxtonSpacing.pageInsets(context),
        children: [
          for (final (type, icon, name, hint) in const [
            (
              DeviceProductType.aiCamera,
              Icons.filter_center_focus_outlined,
              'sheepCounter',
              'cameraSetup',
            ),
            (
              DeviceProductType.woolAnalyzer,
              Icons.sensors_outlined,
              'woolAnalyzer',
              'woolSetup',
            ),
            (
              DeviceProductType.rfidPrinter,
              Icons.print_outlined,
              'earTagPrinter',
              'printerSetup',
            ),
          ]) ...[
            MoxtonCard(
              onTap: type == DeviceProductType.rfidPrinter
                  ? null
                  : () => Navigator.pop(context, type),
              child: Row(
                children: [
                  Icon(
                    icon,
                    size: MoxtonIconSize.prominent,
                    color: type == DeviceProductType.rfidPrinter
                        ? MoxtonColors.textMuted
                        : MoxtonColors.accentBright,
                  ),
                  const SizedBox(width: MoxtonSpacing.regular),
                  Expanded(
                    child: MoxtonSectionTitle(
                      title: strings.text(name),
                      subtitle: strings.text(hint),
                    ),
                  ),
                  if (type != DeviceProductType.rfidPrinter)
                    const Icon(Icons.chevron_right),
                ],
              ),
            ),
            const SizedBox(height: MoxtonSpacing.regular),
          ],
        ],
      ),
    );
  }
}

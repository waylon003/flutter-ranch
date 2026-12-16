import 'package:flutter/material.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

/// 只显示已登记设备的资料。尚未接入的遥测值不能显示成 0。
HomeProduct readOnlyProduct({
  required String labelKey,
  required IconData icon,
  required List<String> metrics,
  required Widget content,
  bool supportsManagement = false,
}) => HomeProduct(
  labelKey: labelKey,
  icon: icon,
  supportsManagement: supportsManagement,
  buildCard: (device, zone, large, options) => Builder(
    builder: (context) {
      final strings = RanchStrings.of(context);
      return MoxtonDeviceCard(
        icon: icon,
        name: device.name,
        serial: device.deviceSn,
        zone: zone,
        status: Text(
          strings.text(
            device.status == 'inactive' ? 'homeDisabled' : 'homeDisconnected',
          ),
          style: Theme.of(context).textTheme.labelMedium,
        ),
        onOptions: options,
        onOpen: () => Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute<void>(
            builder: (context) => _Overview(
              device: device,
              labelKey: labelKey,
              zone: zone,
              metrics: metrics,
              content: content,
            ),
          ),
        ),
        details: large ? _Readings(metrics) : null,
      );
    },
  ),
);

class _Readings extends StatelessWidget {
  const _Readings(this.labels);
  final List<String> labels;

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    return Wrap(
      spacing: MoxtonSpacing.section,
      runSpacing: MoxtonSpacing.tight,
      children: [
        for (final label in labels)
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                strings.text(label),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              const SizedBox(height: MoxtonSpacing.inline),
              MoxtonMeasurement(strings.text('deviceUnknownValue')),
            ],
          ),
      ],
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview({
    required this.device,
    required this.labelKey,
    required this.zone,
    required this.metrics,
    required this.content,
  });
  final LocalDevice device;
  final String labelKey;
  final String zone;
  final List<String> metrics;
  final Widget content;

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    return Scaffold(
      appBar: AppBar(title: Text(strings.text(labelKey))),
      body: ListView(
        padding: MoxtonSpacing.pageInsets(context),
        children: [
          if (device.name != strings.text(labelKey) &&
              device.name != device.deviceSn)
            Text(device.name, style: Theme.of(context).textTheme.titleMedium),
          Text(
            '$zone · ${device.deviceSn}',
            style: Theme.of(context).textTheme.bodyMedium,
          ),
          const SizedBox(height: MoxtonSpacing.tight),
          Text(
            strings.text('previewUnavailable'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: MoxtonSpacing.regular),
          MoxtonCard(child: _Readings(metrics)),
          const SizedBox(height: MoxtonSpacing.regular),
          content,
        ],
      ),
    );
  }
}

Future<void> openPrinterOverview(
  BuildContext context,
  LocalDevice device,
  String zone,
) => Navigator.of(context, rootNavigator: true).push(
  MaterialPageRoute<void>(
    builder: (context) => _Overview(
      device: device,
      labelKey: 'earTagPrinter',
      zone: zone,
      metrics: const ['printerDone', 'printerQueued', 'printerSupply'],
      content: const PrinterJobs(),
    ),
  ),
);

class PrinterJobs extends StatelessWidget {
  const PrinterJobs({super.key});
  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    return MoxtonCard(
      child: Column(
        children: [
          MoxtonSectionTitle(title: strings.text('homePrintJob')),
          RanchEmptyState(
            title: strings.text('homePrintEmpty'),
            icon: Icons.print_outlined,
          ),
        ],
      ),
    );
  }
}

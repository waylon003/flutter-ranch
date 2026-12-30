import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_device_api/ranch_device_api.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'providers.dart';
import 'report_widgets.dart';

typedef _Summary = ({LocalWoolRecord latest, int pending});

// 仅展开大卡时订阅。一个牧场的所有大卡共享一次读取，按设备归组。
final _summaries = StreamProvider.autoDispose
    .family<Map<String, _Summary>, RanchScope>((ref, scope) {
      final db = ref.watch(woolDatabaseProvider);
      return db
          .customSelect('SELECT 1', readsFrom: {db.woolRecords, db.cloudQueue})
          .watch()
          .asyncMap((_) async {
            final pending = {
              for (final task in await db.cloudTasks(scope))
                if (task.status != 'synced') task.recordId,
            };
            final result = <String, _Summary>{};
            for (final record in await db.listRecords(scope)) {
              if (record.isArchived) continue;
              final old = result[record.deviceSn];
              // 同一台仪器的板端时间可直接排序，不把入云顺序当成测量顺序。
              final latest =
                  old == null ||
                      '${record.record['time']}'.compareTo(
                            '${old.latest.record['time']}',
                          ) >
                          0
                  ? record
                  : old.latest;
              result[record.deviceSn] = (
                latest: latest,
                pending:
                    (old?.pending ?? 0) +
                    (pending.contains(record.recordId) ? 1 : 0),
              );
            }
            return result;
          });
    });

class WoolHomeCard extends ConsumerWidget {
  const WoolHomeCard({
    required this.scope,
    required this.device,
    required this.zone,
    required this.large,
    required this.onOpen,
    required this.onOptions,
    this.onQuickConnect,
    super.key,
  });
  final RanchScope scope;
  final LocalDevice device;
  final String zone;
  final bool large;
  final VoidCallback onOpen;
  final VoidCallback onOptions;
  final VoidCallback? onQuickConnect;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = RanchStrings.of(context);
    final active = ref.watch(woolActiveSessionProvider);
    final canImport = ref.watch(activeRanchRoleProvider)?.canImport == true;
    final session =
        active != null &&
            active.scope == scope &&
            active.identity.deviceSn == device.deviceSn &&
            active.identity.productType == DeviceProductType.woolAnalyzer
        ? active
        : null;
    final showQuickConnect =
        onQuickConnect != null &&
        canImport &&
        device.status != 'inactive' &&
        session == null;
    return MoxtonDeviceCard(
      name: device.name,
      serial: device.deviceSn,
      zone: zone,
      icon: Icons.sensors_outlined,
      onOpen: onOpen,
      onOptions: onOptions,
      quickAction: showQuickConnect
          ? MoxtonCardQuickAction(
              icon: Icons.qr_code_scanner,
              tooltip: strings.text('homeQuickConnectDevice', {
                'name': device.name,
              }),
              label: large ? strings.text('homeQuickConnectShort') : null,
              onPressed: onQuickConnect!,
            )
          : null,
      status: StreamBuilder<DeviceConnectionState>(
        key: ObjectKey(session),
        stream: session?.states,
        initialData: session?.state,
        builder: (context, snapshot) {
          final (key, color) = device.status == 'inactive'
              ? ('homeDisabled', MoxtonColors.textMuted)
              : switch (snapshot.data) {
                  DeviceConnectionState.ready => (
                    'homeConnected',
                    MoxtonColors.success,
                  ),
                  DeviceConnectionState.connecting => (
                    'homeConnecting',
                    MoxtonColors.info,
                  ),
                  DeviceConnectionState.interrupted ||
                  DeviceConnectionState.failed => (
                    'uiConnectionInterrupted07f817',
                    MoxtonColors.warning,
                  ),
                  _ => ('homeDisconnected', MoxtonColors.textSecondary),
                };
          return Text(
            strings.text(key),
            style: Theme.of(
              context,
            ).textTheme.labelMedium?.copyWith(color: color),
          );
        },
      ),
      details: !large
          ? null
          : ref
                .watch(_summaries(scope))
                .when(
                  loading: () => const MoxtonSkeletonBox(),
                  error: (_, _) => Text(strings.text('homeLocalSummaryError')),
                  data: (data) {
                    final summary = data[device.deviceSn];
                    if (summary == null) {
                      return Text(strings.text('homeNoReading'));
                    }
                    final record = summary.latest;
                    final stats = record.record['stats'] as Map;
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: Text(
                                strings.text('homeRecentReading', {
                                  'time': '${record.record['time']}',
                                }),
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                            IconButton(
                              tooltip: strings.text('homeViewTest'),
                              onPressed: () =>
                                  Navigator.of(
                                    context,
                                    rootNavigator: true,
                                  ).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => WoolRecordPage(
                                        recordId: record.recordId,
                                        scope: scope,
                                      ),
                                    ),
                                  ),
                              icon: const Icon(
                                Icons.insert_chart_outlined_rounded,
                              ),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: MoxtonSpacing.section,
                          runSpacing: MoxtonSpacing.tight,
                          crossAxisAlignment: WrapCrossAlignment.end,
                          children: [
                            _metric(
                              context,
                              strings.text('uiMeanDiameterbeb931'),
                              '${stats['mean']}',
                              strings.text('metricMicrons'),
                            ),
                            _metric(
                              context,
                              strings.text('metricCV'),
                              '${stats['cv']}',
                              strings.text('metricPercent'),
                            ),
                            if (summary.pending > 0)
                              _metric(
                                context,
                                strings.text('homePending'),
                                '${summary.pending}',
                                null,
                                highlight: true,
                              ),
                          ],
                        ),
                      ],
                    );
                  },
                ),
    );
  }

  Widget _metric(
    BuildContext context,
    String label,
    String value,
    String? unit, {
    bool highlight = false,
  }) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        label,
        style: Theme.of(context).textTheme.bodySmall?.copyWith(
          color: highlight ? MoxtonColors.accentBright : null,
        ),
      ),
      const SizedBox(height: MoxtonSpacing.inline),
      FittedBox(
        alignment: AlignmentDirectional.centerStart,
        fit: BoxFit.scaleDown,
        child: Text.rich(
          TextSpan(
            text: value,
            children: [
              if (unit != null)
                TextSpan(text: ' $unit', style: MoxtonType.unit),
            ],
          ),
          maxLines: 1,
          style: MoxtonType.count.copyWith(
            fontSize: 22,
            fontWeight: FontWeight.w700,
            color: highlight
                ? MoxtonColors.accentBright
                : MoxtonColors.textPrimary,
          ),
        ),
      ),
    ],
  );
}

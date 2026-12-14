import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

final ranchDatabaseProvider = Provider<RanchDatabase>(
  (ref) => throw StateError('Override ranchDatabaseProvider in the host app.'),
);

final ranchLocalSummaryProvider = StreamProvider.autoDispose
    .family<LocalSyncSummary, RanchScope>(
      (ref, scope) => ref.watch(ranchDatabaseProvider).watchSyncSummary(scope),
    );

String _text(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

class RanchHomePage extends ConsumerWidget {
  const RanchHomePage({required this.scope, required this.onScan, super.key});
  final RanchScope scope;
  final VoidCallback onScan;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(22, 28, 22, 24),
        children: [
          Text(
            _text(context, '我的牧场', 'My ranch'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 4),
          Text(_text(context, '本机检测摘要', 'Local inspection summary')),
          const SizedBox(height: 24),
          ref
              .watch(ranchLocalSummaryProvider(scope))
              .when(
                loading: () => const LinearProgressIndicator(),
                error: (error, stack) => RanchStateView(
                  state: RanchViewState.error,
                  title: _text(
                    context,
                    '无法读取本地摘要',
                    'Could not read local summary',
                  ),
                ),
                data: (summary) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: _metric(
                              context,
                              _text(context, '检测记录', 'Tests'),
                              summary.recordCount,
                            ),
                          ),
                          Expanded(
                            child: _metric(
                              context,
                              _text(context, '不同耳标', 'Unique tags'),
                              summary.uniqueAnimalCount,
                            ),
                          ),
                          Expanded(
                            child: _metric(
                              context,
                              _text(context, '设备', 'Devices'),
                              summary.deviceCount,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 18),
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 13),
                        decoration: const BoxDecoration(
                          border: Border.symmetric(
                            horizontal: BorderSide(color: MoxtonColors.border),
                          ),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              Icons.sync,
                              color: summary.pendingAckCount > 0
                                  ? MoxtonColors.pasture
                                  : MoxtonColors.muted,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                _text(context, '本机状态', 'On this device'),
                              ),
                            ),
                            Text(
                              _text(
                                context,
                                '${summary.pendingAckCount} 条待确认',
                                '${summary.pendingAckCount} awaiting device ACK',
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (summary.failedAckCount > 0 ||
                          summary.pendingCloudCount > 0)
                        Padding(
                          padding: const EdgeInsets.only(top: 8),
                          child: Text(
                            _text(
                              context,
                              '待 ACK ${summary.failedAckCount} 条失败  ·  待云备份 ${summary.pendingCloudCount} 条',
                              '${summary.failedAckCount} ACK failures  ·  ${summary.pendingCloudCount} waiting for cloud backup',
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
          const SizedBox(height: 28),
          FilledButton.icon(
            onPressed: onScan,
            icon: const Icon(Icons.qr_code_scanner),
            label: Text(_text(context, '同步测毛仪', 'Sync wool analyzer')),
          ),
          const SizedBox(height: 22),
          Text(
            _text(context, '最近检测', 'Recent tests'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          StreamBuilder<List<LocalWoolRecord>>(
            stream: ref.watch(ranchDatabaseProvider).watchRecords(scope),
            builder: (context, snapshot) {
              if (snapshot.hasError) {
                return Text(
                  _text(context, '本机数据暂时无法读取', 'Local records are unavailable'),
                );
              }
              if (!snapshot.hasData) return const LinearProgressIndicator();
              if (snapshot.data!.isEmpty) {
                return Text(
                  _text(
                    context,
                    '同步测毛仪后，检测记录会保存在本机。',
                    'Synced wool tests are saved on this device.',
                  ),
                );
              }
              return Column(
                children: [
                  for (final record in snapshot.data!.take(5))
                    ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(record.animalId),
                      subtitle: Text(
                        '${record.batchName} · ${record.record['time']}',
                      ),
                      trailing: Text('${record.record['stats']['mean']} μm'),
                    ),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );

  Widget _metric(BuildContext context, String title, int value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(title, style: Theme.of(context).textTheme.bodyMedium),
      const SizedBox(height: 4),
      Text('$value', style: Theme.of(context).textTheme.titleLarge),
    ],
  );
}

class RanchProfilePage extends ConsumerWidget {
  const RanchProfilePage({
    required this.scope,
    required this.onLocaleChanged,
    required this.developmentBootstrap,
    super.key,
  });

  final RanchScope scope;
  final ValueChanged<Locale> onLocaleChanged;
  final bool developmentBootstrap;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(22),
        children: [
          Text(
            _text(context, '我的', 'Profile'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          if (developmentBootstrap) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.symmetric(vertical: 12),
              decoration: const BoxDecoration(
                border: Border.symmetric(
                  horizontal: BorderSide(color: MoxtonColors.border),
                ),
              ),
              child: Text(
                _text(
                  context,
                  '开发本地牧场 · 云端登录未启用',
                  'Development ranch · cloud sign-in is not active',
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          Text(
            _text(context, '语言', 'Language'),
            style: Theme.of(context).textTheme.titleMedium,
          ),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: [
              ButtonSegment(value: 'zh', label: const Text('简体中文')),
              ButtonSegment(value: 'en', label: const Text('English')),
            ],
            selected: {Localizations.localeOf(context).languageCode},
            onSelectionChanged: (selection) => onLocaleChanged(
              selection.first == 'zh'
                  ? const Locale('zh', 'CN')
                  : const Locale('en', 'AU'),
            ),
          ),
          const SizedBox(height: 20),
          ref
              .watch(ranchLocalSummaryProvider(scope))
              .when(
                loading: () => const LinearProgressIndicator(),
                error: (error, stack) => RanchStateView(
                  state: RanchViewState.error,
                  title: _text(
                    context,
                    '无法读取本机状态',
                    'Could not read local status',
                  ),
                ),
                data: (value) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _text(context, '本机数据', 'Local data'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _text(
                          context,
                          '记录 ${value.recordCount} 条，耳标 ${value.uniqueAnimalCount} 个',
                          '${value.recordCount} records, ${value.uniqueAnimalCount} unique tags',
                        ),
                      ),
                      Text(
                        _text(
                          context,
                          '待设备 ACK ${value.pendingAckCount} 条 · 待上云 ${value.pendingCloudCount} 条',
                          '${value.pendingAckCount} awaiting device ACK · ${value.pendingCloudCount} awaiting cloud sync',
                        ),
                      ),
                    ],
                  );
                },
              ),
        ],
      ),
    ),
  );
}

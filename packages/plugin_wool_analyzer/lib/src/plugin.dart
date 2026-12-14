import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_device_api/ranch_device_api.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'connection_code.dart';
import 'providers.dart';
import 'report_widgets.dart';
import 'sync_service.dart';

String _deviceText(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

class WoolAnalyzerPlugin implements RanchDevicePlugin {
  WoolAnalyzerPlugin({this.database});

  final RanchDatabase? database;

  @override
  DeviceProductType get productType => DeviceProductType.woolAnalyzer;

  @override
  DeviceDescriptor get descriptor => const DeviceDescriptor(
    nameKey: 'woolAnalyzer',
    iconCodePoint: 0xe6d1,
    capabilities: {'sync', 'histogram', 'offline_export', 'photos'},
  );

  @override
  DeviceConnectionTarget? parseConnectionCode(String raw) =>
      parseWoolConnectionCode(raw);

  @override
  Future<DeviceSession> connect(
    DeviceConnectionTarget target,
    DeviceConnectContext context,
  ) => WoolAnalyzerConnectionService().connect(target, context);

  Future<WoolSyncResult> synchronize(
    DeviceSession session, {
    bool includeDelivered = false,
  }) {
    final localDatabase = database;
    if (localDatabase == null) {
      throw StateError('Provide the app-local RanchDatabase before syncing.');
    }
    return WoolAnalyzerSyncService(
      localDatabase,
    ).synchronize(session, includeDelivered: includeDelivered);
  }

  @override
  Widget buildDevicePage(DeviceSession session) =>
      WoolDevicePage(session: session);

  @override
  Widget buildReportPage(
    DeviceRecordReference recordRef,
    DeviceConnectContext context,
  ) => WoolRecordPage(recordId: recordRef.recordId, scope: context.scope);

  Widget buildReportsPage(RanchScope scope) => WoolReportsPage(scope: scope);

  @override
  Future<void> disconnect(DeviceSession session) async =>
      WoolAnalyzerConnectionService().disconnect(session);
}

class WoolDevicePage extends ConsumerStatefulWidget {
  const WoolDevicePage({required this.session, super.key});

  final DeviceSession session;

  @override
  ConsumerState<WoolDevicePage> createState() => _WoolDevicePageState();
}

class _WoolDevicePageState extends ConsumerState<WoolDevicePage> {
  var _state = RanchViewState.ready;
  var _imported = 0;
  var _duplicates = 0;
  bool _includeDelivered = false;
  bool _openingSettings = false;
  RanchFailure? _failure;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(_lifecycle);
    Future.microtask(() {
      if (!mounted) return;
      ref.read(woolActiveSessionProvider.notifier).state = widget.session;
      ref.read(woolLastDeviceProvider.notifier).state = WoolLastDevice(
        origin: widget.session.transport.origin,
        deviceSn: widget.session.identity.deviceSn,
        mode: DeviceConnectionMode.manual,
      );
    });
  }

  late final WidgetsBindingObserver _lifecycle = _WoolLifecycle(() {
    if (mounted) setState(() {});
  });

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(_lifecycle);
    super.dispose();
  }

  Future<void> _sync({bool confirm = false}) async {
    if (confirm && _includeDelivered) {
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            _deviceText(context, '重新导入已传记录？', 'Re-import delivered records?'),
          ),
          content: Text(
            _deviceText(
              context,
              '已保存的记录将按 UUID 去重；耳标和批次不会重复创建。',
              'Saved records are deduplicated by UUID; ear tags and batches are not duplicated.',
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(_deviceText(context, '取消', 'Cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(_deviceText(context, '继续', 'Continue')),
            ),
          ],
        ),
      );
      if (approved != true || !mounted) return;
    }
    setState(() {
      _state = RanchViewState.loading;
      _failure = null;
    });
    try {
      final result = await ref
          .read(woolSyncServiceProvider)
          .synchronize(widget.session, includeDelivered: _includeDelivered);
      if (!mounted) return;
      ref.read(woolActiveSessionProvider.notifier).state = widget.session;
      final current = ref.read(woolLastDeviceProvider);
      if (current == null ||
          current.deviceSn != widget.session.identity.deviceSn) {
        ref.read(woolLastDeviceProvider.notifier).state = WoolLastDevice(
          origin: widget.session.transport.origin,
          deviceSn: widget.session.identity.deviceSn,
          mode: DeviceConnectionMode.manual,
        );
      }
      setState(() {
        _imported += result.imported;
        _duplicates += result.duplicates;
        _state = result.imported == 0 && result.duplicates == 0
            ? RanchViewState.empty
            : RanchViewState.ready;
      });
    } on RanchFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _state = failure.kind == FailureKind.network
            ? RanchViewState.offline
            : RanchViewState.error;
        _failure = failure;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _state = RanchViewState.error;
        _failure = const RanchFailure(FailureKind.unknown);
      });
    }
  }

  Future<void> _openSettings() async {
    setState(() => _openingSettings = true);
    final opened = await openDeviceWifiSettings();
    if (!mounted) return;
    await Future<void>.delayed(const Duration(milliseconds: 700));
    setState(() => _openingSettings = false);
    if (mounted &&
        opened &&
        await showDialog<bool>(
              context: context,
              builder: (context) => AlertDialog(
                title: Text(
                  _deviceText(context, '已返回 App？', 'Back in the app?'),
                ),
                content: Text(
                  _deviceText(
                    context,
                    '请确认已连接到 ${widget.session.identity.deviceSn} 的设备热点。',
                    'Confirm connection to the ${widget.session.identity.deviceSn} device hotspot.',
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: Text(_deviceText(context, '稍后', 'Later')),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(_deviceText(context, '继续同步', 'Resume sync')),
                  ),
                ],
              ),
            ) ==
            true) {
      await _sync();
    }
  }

  Future<void> _retryFailedAcks() async {
    await ref
        .read(woolDatabaseProvider)
        .retryFailedAcks(
          widget.session.scope,
          widget.session.identity.deviceSn,
        );
    if (mounted) await _sync();
  }

  Future<void> _confirmAbort() async {
    if (_state != RanchViewState.loading) return;
    final abort = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(_deviceText(context, '中止本次同步？', 'Stop this sync?')),
        content: Text(
          _deviceText(
            context,
            '已保存的记录会保留，尚未确认的 ACK 和分页会在下次连接时续办。',
            'Saved records stay on this phone. Pending ACKs and pages resume next time.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(_deviceText(context, '继续同步', 'Keep syncing')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(_deviceText(context, '中止同步', 'Stop sync')),
          ),
        ],
      ),
    );
    if (abort == true && mounted) {
      await widget.session.close();
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: _state != RanchViewState.loading,
    onPopInvokedWithResult: (didPop, result) {
      if (!didPop && _state == RanchViewState.loading) {
        _confirmAbort();
      }
    },
    child: Scaffold(
      appBar: AppBar(title: Text(widget.session.identity.deviceSn)),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
        children: [
          MoxtonCard(
            padding: const EdgeInsets.all(16),
            child: MoxtonAdaptiveHeader(
              title: Row(
                children: [
                  SizedBox(
                    width: 48,
                    height: 48,
                    child: Icon(
                      Icons.sensors_outlined,
                      color: widget.session.state == DeviceConnectionState.ready
                          ? MoxtonColors.accentBright
                          : MoxtonColors.textSecondary,
                      size: MoxtonIconSize.prominent,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _deviceText(context, '测毛仪工作台', 'Analyzer workspace'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          widget.session.identity.deviceSn,
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              status: MoxtonStatusBadge(
                label: widget.session.state == DeviceConnectionState.ready
                    ? _deviceText(context, '设备已连接', 'Device ready')
                    : _deviceText(context, '连接中断', 'Connection interrupted'),
                color: widget.session.state == DeviceConnectionState.ready
                    ? MoxtonColors.success
                    : MoxtonColors.warning,
                icon: widget.session.state == DeviceConnectionState.ready
                    ? Icons.link
                    : Icons.link_off,
              ),
            ),
          ),
          if (widget.session.state == DeviceConnectionState.interrupted ||
              _openingSettings) ...[
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: _openingSettings ? null : _openSettings,
              icon: const Icon(Icons.settings_outlined),
              label: Text(
                _deviceText(
                  context,
                  '去系统设置连接设备热点',
                  'Open system settings to join the device hotspot',
                ),
              ),
            ),
            if (_openingSettings) const LinearProgressIndicator(),
          ],
          const SizedBox(height: 16),
          MoxtonSectionTitle(
            title: _deviceText(context, '同步操作', 'Sync actions'),
            subtitle: _deviceText(
              context,
              '结构化记录先入本机，再确认设备 ACK',
              'Structured records save locally before device ACK',
            ),
          ),
          const SizedBox(height: 10),
          MoxtonCard(
            padding: EdgeInsets.zero,
            child: SwitchListTile.adaptive(
              value: _includeDelivered,
              onChanged: (value) => setState(() => _includeDelivered = value),
              activeThumbColor: MoxtonColors.accentBright,
              title: Text(
                _deviceText(context, '重导已传记录', 'Re-import delivered records'),
              ),
              subtitle: Text(
                _deviceText(
                  context,
                  '在保留期内重新读取已 ACK 的记录',
                  'Read acknowledged records again while they are retained',
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: _state == RanchViewState.loading
                  ? null
                  : () => _sync(confirm: true),
              icon: const Icon(Icons.sync),
              label: Text(_deviceText(context, '同步检测记录', 'Sync test records')),
            ),
          ),
          const SizedBox(height: 4),
          TextButton.icon(
            onPressed: _state == RanchViewState.loading
                ? null
                : _retryFailedAcks,
            icon: const Icon(Icons.refresh),
            label: Text(
              _deviceText(context, '重试失败的设备确认', 'Retry failed device ACKs'),
            ),
          ),
          const SizedBox(height: 16),
          MoxtonSectionTitle(
            title: _deviceText(context, '本机同步进度', 'On-device sync progress'),
            subtitle: _deviceText(
              context,
              '设备确认与云端备份分别跟踪',
              'Device ACK and cloud backup are tracked separately',
            ),
          ),
          const SizedBox(height: 10),
          MoxtonCard(
            child: RanchStateView(
              state: _state,
              title: switch (_state) {
                RanchViewState.empty => _deviceText(
                  context,
                  '设备中没有新的检测记录',
                  'No new test records on the device',
                ),
                RanchViewState.offline => _deviceText(
                  context,
                  '设备连接中断，已导入的记录已保存在本机',
                  'Device connection lost; imported records are safe on this phone',
                ),
                RanchViewState.error =>
                  _failure?.code ??
                      _deviceText(
                        context,
                        '同步失败，可重试',
                        'Sync failed; you can retry',
                      ),
                RanchViewState.loading => _deviceText(
                  context,
                  '正在导入并保存记录…',
                  'Importing and saving records…',
                ),
                RanchViewState.ready => _deviceText(
                  context,
                  '最近同步结果',
                  'Latest sync',
                ),
              },
              description:
                  _state == RanchViewState.error ||
                      _state == RanchViewState.offline
                  ? _deviceText(
                      context,
                      '已保存的检测不会删除。恢复设备连接后可从已保存游标继续。',
                      'Saved tests are kept. Reconnect to continue from the saved cursor.',
                    )
                  : null,
              actionLabel:
                  _state == RanchViewState.error ||
                      _state == RanchViewState.offline
                  ? _deviceText(context, '重试', 'Retry')
                  : null,
              onAction: () => _sync(confirm: true),
              content: Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Text(
                  _deviceText(
                    context,
                    '新增 $_imported 条 · 重复 $_duplicates 条',
                    'Imported $_imported · Duplicates $_duplicates',
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _WoolLifecycle extends WidgetsBindingObserver {
  _WoolLifecycle(this.onResume);
  final VoidCallback onResume;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onResume();
  }
}

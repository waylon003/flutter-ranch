import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_device_api/ranch_device_api.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'cloud_photo_actions.dart';
import 'batch_attribution.dart';
import 'cloud_providers.dart';
import 'connection_code.dart';
import 'providers.dart';
import 'report_widgets.dart';
import 'sync_service.dart';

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

  Widget buildReportsPage(RanchScope scope) =>
      WoolReportsPage(key: ValueKey(scope), scope: scope);

  @override
  Future<void> disconnect(DeviceSession session) async =>
      WoolAnalyzerConnectionService().disconnect(session);
}

enum _WoolMenuAction { toggleReimport, retryAcks, disconnect }

/// 测毛仪统一设备页：离线时可直接查阅本机检测历史，按需扫码连接同步；
/// 已连接时突出单一主同步入口，将低频排查选项收口至右上角菜单。
class WoolDevicePage extends ConsumerStatefulWidget {
  const WoolDevicePage({
    this.session,
    this.scope,
    this.device,
    this.onConnectScan,
    this.autoConnect = false,
    super.key,
  }) : assert(
         session != null || (scope != null && device != null),
         'Provide either an active session or scope + device.',
       );

  final DeviceSession? session;
  final RanchScope? scope;
  final LocalDevice? device;
  final Future<DeviceSession?> Function(BuildContext context)? onConnectScan;
  final bool autoConnect;

  @override
  ConsumerState<WoolDevicePage> createState() => _WoolDevicePageState();
}

class _WoolDevicePageState extends ConsumerState<WoolDevicePage> {
  DeviceSession? _session;
  var _state = RanchViewState.ready;
  var _imported = 0;
  var _duplicates = 0;
  var _hasSynced = false;
  bool _includeDelivered = false;
  bool _openingSettings = false;
  bool _connecting = false;
  bool _cloudBusy = false;
  int _historyTimelineIndex = 0;
  RanchFailure? _failure;

  RanchScope get _scope => _session?.scope ?? widget.scope!;
  String get _deviceSn =>
      _session?.identity.deviceSn ?? widget.device!.deviceSn;
  String get _deviceName => widget.device?.name ?? _deviceSn;

  @override
  void initState() {
    super.initState();
    _session = widget.session;
    WidgetsBinding.instance.addObserver(_lifecycle);
    final active = _session;
    if (active != null) {
      Future.microtask(() {
        if (!mounted) return;
        ref.read(woolActiveSessionProvider.notifier).state = active;
        ref.read(woolLastDeviceProvider.notifier).state = WoolLastDevice(
          origin: active.transport.origin,
          deviceSn: active.identity.deviceSn,
          mode: DeviceConnectionMode.manual,
        );
      });
    } else if (widget.autoConnect && widget.onConnectScan != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _session == null && !_connecting) {
          unawaited(_connect());
        }
      });
    }
  }

  late final WidgetsBindingObserver _lifecycle = _WoolLifecycle(() {
    if (mounted) setState(() {});
  });

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(_lifecycle);
    super.dispose();
  }

  Future<void> _connect() async {
    final connect = widget.onConnectScan;
    if (connect == null || _connecting) return;
    setState(() {
      _connecting = true;
      _failure = null;
    });
    try {
      final next = await connect(context);
      if (!mounted || next == null) return;
      ref.read(woolActiveSessionProvider.notifier).state = next;
      ref.read(woolLastDeviceProvider.notifier).state = WoolLastDevice(
        origin: next.transport.origin,
        deviceSn: next.identity.deviceSn,
        mode: DeviceConnectionMode.manual,
      );
      setState(() {
        _session = next;
        _state = RanchViewState.ready;
        _failure = null;
      });
    } finally {
      if (mounted) setState(() => _connecting = false);
    }
  }

  Future<void> _disconnect() async {
    final session = _session;
    if (session == null) return;
    await WoolAnalyzerConnectionService().disconnect(session);
    if (!mounted) return;
    if (ref.read(woolActiveSessionProvider) == session) {
      ref.read(woolActiveSessionProvider.notifier).state = null;
    }
    if (widget.device == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _session = null;
        _state = RanchViewState.ready;
        _failure = null;
      });
    }
  }

  Future<void> _sync({bool confirm = false}) async {
    final session = _session;
    if (session == null) return;
    if (!ref.read(woolCanImportProvider(session.scope))) return;
    final writeEpoch = ref
        .read(woolDatabaseProvider)
        .accountWriteEpoch(session.scope.userId);
    if (confirm && _includeDelivered) {
      final approved = await showMoxtonConfirmDialog(
        context,
        title: RanchStrings.of(
          context,
        ).text('uiReImportDeliveredRecords0905b9'),
        message: RanchStrings.of(
          context,
        ).text('uiSavedRecordsAreDeduplicatedByUUIDEarc59b6e'),
        confirmLabel: RanchStrings.of(context).text('reimportRecords'),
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
          .synchronize(
            session,
            includeDelivered: _includeDelivered,
            expectedWriteEpoch: writeEpoch,
          );
      if (!mounted) return;
      ref.read(woolActiveSessionProvider.notifier).state = session;
      final current = ref.read(woolLastDeviceProvider);
      if (current == null || current.deviceSn != session.identity.deviceSn) {
        ref.read(woolLastDeviceProvider.notifier).state = WoolLastDevice(
          origin: session.transport.origin,
          deviceSn: session.identity.deviceSn,
          mode: DeviceConnectionMode.manual,
        );
      }
      setState(() {
        _hasSynced = true;
        _imported += result.imported;
        _duplicates += result.duplicates;
        _state = result.imported == 0 && result.duplicates == 0
            ? RanchViewState.empty
            : RanchViewState.ready;
      });
    } on RanchFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _hasSynced = true;
        _state = failure.kind == FailureKind.network
            ? RanchViewState.offline
            : RanchViewState.error;
        _failure = failure;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _hasSynced = true;
        _state = RanchViewState.error;
        _failure = const RanchFailure(FailureKind.unknown);
      });
    }
  }

  Future<void> _cloudSync({bool photos = false}) async {
    if (_cloudBusy || !ref.read(woolCanImportProvider(_scope))) {
      return;
    }
    setState(() => _cloudBusy = true);
    try {
      final progress = await ref.read(woolCloudSyncProvider).run(_scope);
      if (!mounted) return;
      if (progress.awaitingChoice > 0) {
        showMoxtonToast(
          context,
          RanchStrings.of(context).text('batchNeedsChoice'),
          type: MoxtonToastType.warning,
        );
        return;
      }
      var completed = true;
      if (photos) {
        completed = await backUpWoolPhotos(
          context,
          ref.read(woolCloudPhotoProvider),
          _scope,
        );
      }
      if (mounted && completed) {
        showMoxtonToast(
          context,
          RanchStrings.of(
            context,
          ).text(photos ? 'backupDone' : 'cloudSyncDone'),
          type: MoxtonToastType.success,
        );
      }
    } on RanchFailure catch (failure) {
      if (mounted) setState(() => _failure = failure);
    } finally {
      if (mounted) setState(() => _cloudBusy = false);
    }
  }

  Future<void> _openSettings() async {
    final session = _session;
    if (session == null) return;
    setState(() => _openingSettings = true);
    final opened = await openDeviceWifiSettings();
    if (!mounted) return;
    await Future<void>.delayed(const Duration(milliseconds: 700));
    setState(() => _openingSettings = false);
    if (mounted &&
        opened &&
        await showMoxtonConfirmDialog(
          context,
          title: RanchStrings.of(context).text('uiBackInTheApp3e188e'),
          message: RanchStrings.of(context).text(
            'uiConfirmConnectionToTheDeviceHotspot194c13',
            {'p0': session.identity.deviceSn},
          ),
          confirmLabel: RanchStrings.of(context).text('uiResumeSync8ce4c1'),
          cancelLabel: RanchStrings.of(context).text('uiLater783600'),
        )) {
      await _sync();
    }
  }

  Future<void> _retryFailedAcks() async {
    final session = _session;
    if (session == null) return;
    await ref
        .read(woolDatabaseProvider)
        .retryFailedAcks(session.scope, session.identity.deviceSn);
    if (mounted) await _sync();
  }

  Future<void> _confirmAbort() async {
    if (_state != RanchViewState.loading) return;
    final abort = await showMoxtonConfirmDialog(
      context,
      title: RanchStrings.of(context).text('uiStopThisSync5b352b'),
      message: RanchStrings.of(
        context,
      ).text('uiSavedRecordsStayOnThisPhonePending1341d4'),
      confirmLabel: RanchStrings.of(context).text('uiStopSync534973'),
      cancelLabel: RanchStrings.of(context).text('uiKeepSyncingc80bb7'),
      destructive: true,
    );
    if (abort == true && mounted) {
      await _session?.close();
      if (mounted) Navigator.of(context).pop();
    }
  }

  String _formatTime(Object? raw) {
    if (raw is! String || raw.trim().isEmpty) return '';
    final parsed = DateTime.tryParse(raw.trim())?.toLocal();
    if (parsed == null) return raw.trim();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${parsed.year}-${two(parsed.month)}-${two(parsed.day)} '
        '${two(parsed.hour)}:${two(parsed.minute)}';
  }

  String _compactTickTime(Object? raw, {required int fallbackIndex}) {
    if (raw is String && raw.trim().isNotEmpty) {
      final parsed = DateTime.tryParse(raw.trim())?.toLocal();
      if (parsed != null) {
        String two(int n) => n.toString().padLeft(2, '0');
        return '${two(parsed.month)}/${two(parsed.day)}';
      }
    }
    return '#$fallbackIndex';
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    final canImport = ref.watch(woolCanImportProvider(_scope));
    final database = ref.watch(woolDatabaseProvider);
    final session = _session;
    final isConnected = session != null && !session.isCancelled;
    final isReady = isConnected && session.state == DeviceConnectionState.ready;
    final isInterrupted =
        isConnected && session.state == DeviceConnectionState.interrupted;
    final badgeLabel = isReady
        ? strings.text('homeConnected')
        : isInterrupted
        ? strings.text('uiConnectionInterrupted07f817')
        : strings.text('homeDisconnected');
    final badgeColor = isReady
        ? MoxtonColors.success
        : isInterrupted
        ? MoxtonColors.warning
        : MoxtonColors.textSecondary;
    final badgeIcon = isReady
        ? Icons.link
        : isInterrupted
        ? Icons.link_off
        : Icons.sensors_off_outlined;

    return PopScope(
      canPop: _state != RanchViewState.loading,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _state == RanchViewState.loading) {
          _confirmAbort();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_deviceName),
          actions: [
            if (isConnected && canImport)
              PopupMenuButton<_WoolMenuAction>(
                tooltip: strings.text('woolAdvancedOptions'),
                enabled: _state != RanchViewState.loading,
                useRootNavigator: true,
                position: PopupMenuPosition.under,
                onSelected: (action) {
                  switch (action) {
                    case _WoolMenuAction.toggleReimport:
                      setState(() => _includeDelivered = !_includeDelivered);
                    case _WoolMenuAction.retryAcks:
                      _retryFailedAcks();
                    case _WoolMenuAction.disconnect:
                      _disconnect();
                  }
                },
                itemBuilder: (_) => [
                  PopupMenuItem(
                    value: _WoolMenuAction.toggleReimport,
                    child: MoxtonMenuItem(
                      Icons.history_outlined,
                      strings.text('uiReImportDeliveredRecordsee67b9'),
                      selected: _includeDelivered,
                    ),
                  ),
                  PopupMenuItem(
                    value: _WoolMenuAction.retryAcks,
                    child: MoxtonMenuItem(
                      Icons.refresh,
                      strings.text('uiRetryFailedDeviceACKs1322cb'),
                    ),
                  ),
                  const PopupMenuDivider(),
                  PopupMenuItem(
                    value: _WoolMenuAction.disconnect,
                    child: MoxtonMenuItem(
                      Icons.link_off,
                      strings.text('woolDisconnectAction'),
                    ),
                  ),
                ],
              ),
          ],
        ),
        body: ListView(
          padding: MoxtonSpacing.pageInsets(context),
          children: [
            MoxtonCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MoxtonAdaptiveHeader(
                    title: Row(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: isReady
                                ? MoxtonColors.surfaceSelected
                                : MoxtonColors.surfaceRaised,
                            borderRadius: BorderRadius.circular(
                              MoxtonRadius.control,
                            ),
                          ),
                          child: Icon(
                            Icons.sensors_outlined,
                            color: isReady
                                ? MoxtonColors.accentBright
                                : MoxtonColors.textSecondary,
                            size: MoxtonIconSize.prominent,
                          ),
                        ),
                        const SizedBox(width: MoxtonSpacing.tight),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _deviceName,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                              const SizedBox(height: MoxtonSpacing.inline),
                              Text(
                                _deviceSn == _deviceName
                                    ? strings.text('woolAnalyzer')
                                    : _deviceSn,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    status: MoxtonStatusBadge(
                      label: badgeLabel,
                      color: badgeColor,
                      icon: badgeIcon,
                    ),
                  ),
                  const SizedBox(height: MoxtonSpacing.regular),
                  if (!isConnected) ...[
                    Text(
                      canImport
                          ? strings.text('woolConnectHint')
                          : strings.text('homeDeviceViewOnly'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    if (canImport && widget.onConnectScan != null) ...[
                      const SizedBox(height: MoxtonSpacing.regular),
                      MoxtonButton(
                        loading: _connecting,
                        onPressed: _connect,
                        icon: Icons.qr_code_scanner,
                        label: strings.text('woolConnectScanAction'),
                      ),
                    ],
                  ] else ...[
                    if (_includeDelivered) ...[
                      Padding(
                        padding: const EdgeInsets.only(
                          bottom: MoxtonSpacing.tight,
                        ),
                        child: Row(
                          children: [
                            const Icon(
                              Icons.history_outlined,
                              size: MoxtonIconSize.small,
                              color: MoxtonColors.warning,
                            ),
                            const SizedBox(width: MoxtonSpacing.iconGap),
                            Expanded(
                              child: Text(
                                strings.text('woolReimportActive'),
                                style: Theme.of(context).textTheme.bodySmall
                                    ?.copyWith(color: MoxtonColors.warning),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                    MoxtonButton(
                      loading: _state == RanchViewState.loading,
                      onPressed: !canImport || _state == RanchViewState.loading
                          ? null
                          : () => _sync(confirm: true),
                      icon: Icons.sync,
                      label: strings.text('uiSyncTestRecords3fe1aa'),
                    ),
                    if (isInterrupted || _openingSettings) ...[
                      const SizedBox(height: MoxtonSpacing.tight),
                      MoxtonButton(
                        variant: MoxtonButtonVariant.secondary,
                        loading: _openingSettings,
                        onPressed: _openSettings,
                        icon: Icons.settings_outlined,
                        label: strings.text(
                          'uiOpenSystemSettingsToJoinTheDeviced57e3f',
                        ),
                      ),
                    ],
                  ],
                  if (_hasSynced ||
                      _state == RanchViewState.loading ||
                      _failure != null) ...[
                    const SizedBox(height: MoxtonSpacing.regular),
                    const Divider(),
                    const SizedBox(height: MoxtonSpacing.tight),
                    RanchStateView(
                      state: _state,
                      title: switch (_state) {
                        RanchViewState.empty => strings.text(
                          'uiNoNewTestRecordsOnTheDevice90cfca',
                        ),
                        RanchViewState.offline => strings.text(
                          'uiDeviceConnectionLostImportedRecordsAreSafea02e25',
                        ),
                        RanchViewState.error => strings.text(
                          'uiSyncFailedYouCanRetryadce68',
                        ),
                        RanchViewState.loading => strings.text(
                          'uiImportingAndSavingRecordsd8c879',
                        ),
                        RanchViewState.ready => strings.text(
                          'uiLatestSync526715',
                        ),
                      },
                      description:
                          _state == RanchViewState.error ||
                              _state == RanchViewState.offline
                          ? strings.text(
                              'uiSavedTestsAreKeptReconnectToContinueb9a93a',
                            )
                          : null,
                      actionLabel:
                          (_state == RanchViewState.error ||
                                  _state == RanchViewState.offline) &&
                              isConnected
                          ? strings.text('uiRetry376108')
                          : null,
                      onAction: isConnected ? () => _sync(confirm: true) : null,
                      content: Text(
                        strings.text('uiImportedDuplicatesd256ea', {
                          'p0': '$_imported',
                          'p1': '$_duplicates',
                        }),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            if (canImport) ...[
              StreamBuilder<List<LocalWoolRecord>>(
                key: ValueKey((_scope, _deviceSn)),
                stream:
                    ref.watch(woolCloudReportsProvider)?.watch(_scope) ??
                    database.watchRecords(_scope),
                builder: (context, snapshot) {
                  final pending = <int, LocalWoolRecord>{};
                  for (final record
                      in snapshot.data ?? const <LocalWoolRecord>[]) {
                    if (!record.isArchived &&
                        record.deviceSn == _deviceSn &&
                        record.cloudStatus != 'synced' &&
                        record.cloudBatchId == null) {
                      pending[record.batchId] = record;
                    }
                  }
                  return Column(
                    children: [
                      for (final record in pending.values)
                        Padding(
                          padding: const EdgeInsets.only(
                            top: MoxtonSpacing.tight,
                          ),
                          child: MoxtonCard(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                MoxtonSectionTitle(title: record.batchName),
                                WoolBatchAttribution(_scope, record),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
              const SizedBox(height: MoxtonSpacing.regular),
              MoxtonCard(
                child: MoxtonTopProgressBar(
                  visible: _cloudBusy,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MoxtonSectionTitle(
                        title: strings.text('woolCloudBackupTitle'),
                        subtitle: strings.text(
                          'uiDeviceACKAndCloudBackupAreTrackedfaaba2',
                        ),
                      ),
                      const SizedBox(height: MoxtonSpacing.tight),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final stack =
                              constraints.maxWidth < 340 ||
                              MediaQuery.textScalerOf(context).scale(16) > 19;
                          final syncButton = OutlinedButton.icon(
                            onPressed: _cloudBusy ? null : () => _cloudSync(),
                            icon: const Icon(Icons.cloud_sync_outlined),
                            label: Text(strings.text('cloudSyncNow')),
                          );
                          final photoButton = OutlinedButton.icon(
                            onPressed: _cloudBusy
                                ? null
                                : () => _cloudSync(photos: true),
                            icon: const Icon(Icons.cloud_upload_outlined),
                            label: Text(strings.text('backupPhotos')),
                          );
                          if (stack) {
                            return Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                syncButton,
                                const SizedBox(height: MoxtonSpacing.tight),
                                photoButton,
                              ],
                            );
                          }
                          return Row(
                            children: [
                              Expanded(child: syncButton),
                              const SizedBox(width: MoxtonSpacing.tight),
                              Expanded(child: photoButton),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: MoxtonSpacing.section),
            MoxtonSectionTitle(title: strings.text('woolDeviceHistoryTitle')),
            const SizedBox(height: MoxtonSpacing.tight),
            StreamBuilder<List<LocalWoolRecord>>(
              stream: database.watchRecords(_scope),
              builder: (context, snapshot) {
                final records =
                    (snapshot.data ?? const <LocalWoolRecord>[])
                        .where((r) => !r.isArchived && r.deviceSn == _deviceSn)
                        .toList()
                      ..sort(
                        (a, b) => '${b.record['time']}'.compareTo(
                          '${a.record['time']}',
                        ),
                      );
                if (records.isEmpty) {
                  return MoxtonCard(
                    child: RanchEmptyState(
                      title: strings.text('woolDeviceHistoryEmpty'),
                      icon: Icons.science_outlined,
                    ),
                  );
                }
                final clampedTimeline = _historyTimelineIndex.clamp(
                  0,
                  records.length - 1,
                );
                final focusedRecord = records[clampedTimeline];
                final maxPoints = records.fold<double>(1, (best, item) {
                  final pts =
                      ((item.record['stats'] as Map?)?['points'] as num?)
                          ?.toDouble() ??
                      1.0;
                  return pts > best ? pts : best;
                });
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (records.length >= 2) ...[
                      MoxtonTimelineRuler(
                        title: strings.text('timelineTitleWool'),
                        selectedIndex: clampedTimeline,
                        onSelected: (index) =>
                            setState(() => _historyTimelineIndex = index),
                        trailingAction: TextButton(
                          onPressed: () =>
                              Navigator.of(context, rootNavigator: true).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => WoolRecordPage(
                                    recordId: focusedRecord.recordId,
                                    scope: _scope,
                                  ),
                                ),
                              ),
                          child: Text(strings.text('timelineOpenRecord')),
                        ),
                        stops: [
                          for (final (i, item) in records.indexed)
                            MoxtonTimelineStop(
                              id: item.recordId,
                              tickLabel: _compactTickTime(
                                item.record['time'],
                                fallbackIndex: i + 1,
                              ),
                              headerLabel: _formatTime(item.record['time']),
                              primaryValue:
                                  '${(item.record['stats'] as Map)['mean']}',
                              primaryUnit: strings.text('metricMicrons'),
                              detailText:
                                  '${item.animalId} · ${item.batchName}',
                              activityLevel:
                                  ((((item.record['stats'] as Map?)?['points']
                                                      as num?)
                                                  ?.toDouble() ??
                                              1.0) /
                                          maxPoints)
                                      .clamp(0.18, 1.0),
                            ),
                        ],
                      ),
                      const SizedBox(height: MoxtonSpacing.tight),
                    ],
                    MoxtonCard(
                      padding: EdgeInsets.zero,
                      child: Column(
                        children: [
                          for (final (index, record) in records.indexed) ...[
                            if (index > 0)
                              const Divider(
                                indent: MoxtonSpacing.card,
                                endIndent: MoxtonSpacing.card,
                              ),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color:
                                    records.length >= 2 &&
                                        index == clampedTimeline
                                    ? MoxtonColors.surfaceSelected
                                    : Colors.transparent,
                              ),
                              child: ListTile(
                                title: Text(
                                  record.animalId,
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                ),
                                subtitle: Text(
                                  '${_formatTime(record.record['time'])}  ·  ${record.batchName}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    MoxtonMeasurement(
                                      '${(record.record['stats'] as Map)['mean']}',
                                      unit: strings.text('metricMicrons'),
                                    ),
                                    const SizedBox(width: MoxtonSpacing.inline),
                                    const Icon(
                                      Icons.chevron_right,
                                      color: MoxtonColors.textMuted,
                                    ),
                                  ],
                                ),
                                onTap: () =>
                                    Navigator.of(
                                      context,
                                      rootNavigator: true,
                                    ).push(
                                      MaterialPageRoute<void>(
                                        builder: (_) => WoolRecordPage(
                                          recordId: record.recordId,
                                          scope: _scope,
                                        ),
                                      ),
                                    ),
                              ),
                            ),
                          ],
                        ],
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
}

class _WoolLifecycle extends WidgetsBindingObserver {
  _WoolLifecycle(this.onResume);
  final VoidCallback onResume;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) onResume();
  }
}

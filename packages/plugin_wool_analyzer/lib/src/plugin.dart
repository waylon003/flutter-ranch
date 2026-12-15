import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_device_api/ranch_device_api.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'connection_code.dart';
import 'cloud_providers.dart';
import 'cloud_photo_actions.dart';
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
  bool _cloudBusy = false;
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
    if (!ref.read(woolCanImportProvider(widget.session.scope))) return;
    final writeEpoch = ref
        .read(woolDatabaseProvider)
        .accountWriteEpoch(widget.session.scope.userId);
    if (confirm && _includeDelivered) {
      final approved = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(
            RanchStrings.of(context).text('uiReImportDeliveredRecords0905b9'),
          ),
          content: Text(
            RanchStrings.of(
              context,
            ).text('uiSavedRecordsAreDeduplicatedByUUIDEarc59b6e'),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(RanchStrings.of(context).text('uiCancel0fbf79')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(RanchStrings.of(context).text('uiContinueb0049c')),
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
          .synchronize(
            widget.session,
            includeDelivered: _includeDelivered,
            expectedWriteEpoch: writeEpoch,
          );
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

  Future<void> _cloudSync({bool photos = false}) async {
    if (_cloudBusy || !ref.read(woolCanImportProvider(widget.session.scope))) {
      return;
    }
    setState(() => _cloudBusy = true);
    try {
      await ref.read(woolCloudSyncProvider).run(widget.session.scope);
      var completed = true;
      if (photos) {
        completed = await ref
            .read(woolCloudPhotoProvider)
            .uploadCached(
              widget.session.scope,
              confirmCellular: (bytes) => confirmWoolPhotoData(context, bytes),
            );
      }
      if (mounted && completed) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              RanchStrings.of(
                context,
              ).text(photos ? 'backupDone' : 'cloudSyncDone'),
            ),
          ),
        );
      }
    } on RanchFailure catch (failure) {
      if (mounted) setState(() => _failure = failure);
    } finally {
      if (mounted) setState(() => _cloudBusy = false);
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
                  RanchStrings.of(context).text('uiBackInTheApp3e188e'),
                ),
                content: Text(
                  RanchStrings.of(context).text(
                    'uiConfirmConnectionToTheDeviceHotspot194c13',
                    {'p0': widget.session.identity.deviceSn},
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(context, false),
                    child: Text(RanchStrings.of(context).text('uiLater783600')),
                  ),
                  FilledButton(
                    onPressed: () => Navigator.pop(context, true),
                    child: Text(
                      RanchStrings.of(context).text('uiResumeSync8ce4c1'),
                    ),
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
        title: Text(RanchStrings.of(context).text('uiStopThisSync5b352b')),
        content: Text(
          RanchStrings.of(
            context,
          ).text('uiSavedRecordsStayOnThisPhonePending1341d4'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(RanchStrings.of(context).text('uiKeepSyncingc80bb7')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            style: FilledButton.styleFrom(backgroundColor: MoxtonColors.error),
            child: Text(RanchStrings.of(context).text('uiStopSync534973')),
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
        padding: MoxtonSpacing.pageInsets(context),
        children: [
          MoxtonCard(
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
                  const SizedBox(width: MoxtonSpacing.tight),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          RanchStrings.of(
                            context,
                          ).text('uiAnalyzerWorkspacef938fb'),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: MoxtonSpacing.inline),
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
                    ? RanchStrings.of(context).text('uiDeviceReady754a92')
                    : RanchStrings.of(
                        context,
                      ).text('uiConnectionInterrupted07f817'),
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
            const SizedBox(height: MoxtonSpacing.tight),
            OutlinedButton.icon(
              onPressed: _openingSettings ? null : _openSettings,
              icon: const Icon(Icons.settings_outlined),
              label: Text(
                RanchStrings.of(
                  context,
                ).text('uiOpenSystemSettingsToJoinTheDeviced57e3f'),
              ),
            ),
            if (_openingSettings) const LinearProgressIndicator(),
          ],
          const SizedBox(height: MoxtonSpacing.section),
          MoxtonSectionTitle(
            title: RanchStrings.of(context).text('uiSyncActions9c4033'),
            subtitle: RanchStrings.of(
              context,
            ).text('uiStructuredRecordsSaveLocallyBeforeDeviceACKd020bf'),
          ),
          const SizedBox(height: MoxtonSpacing.tight),
          MoxtonCard(
            child: SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _includeDelivered,
              onChanged: (value) => setState(() => _includeDelivered = value),
              activeThumbColor: MoxtonColors.accentBright,
              title: Text(
                RanchStrings.of(
                  context,
                ).text('uiReImportDeliveredRecordsee67b9'),
              ),
              subtitle: Text(
                RanchStrings.of(
                  context,
                ).text('uiReadAcknowledgedRecordsAgainWhileTheyArebef131'),
              ),
            ),
          ),
          const SizedBox(height: MoxtonSpacing.tight),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed:
                  !ref.watch(woolCanImportProvider(widget.session.scope)) ||
                      _state == RanchViewState.loading
                  ? null
                  : () => _sync(confirm: true),
              icon: const Icon(Icons.sync),
              label: Text(
                RanchStrings.of(context).text('uiSyncTestRecords3fe1aa'),
              ),
            ),
          ),
          const SizedBox(height: MoxtonSpacing.tight),
          TextButton.icon(
            onPressed:
                !ref.watch(woolCanImportProvider(widget.session.scope)) ||
                    _state == RanchViewState.loading
                ? null
                : _retryFailedAcks,
            icon: const Icon(Icons.refresh),
            label: Text(
              RanchStrings.of(context).text('uiRetryFailedDeviceACKs1322cb'),
            ),
          ),
          const SizedBox(height: MoxtonSpacing.section),
          MoxtonSectionTitle(
            title: RanchStrings.of(
              context,
            ).text('uiOnDeviceSyncProgress6027b7'),
            subtitle: RanchStrings.of(
              context,
            ).text('uiDeviceACKAndCloudBackupAreTrackedfaaba2'),
          ),
          if (ref.watch(woolCanImportProvider(widget.session.scope))) ...[
            const SizedBox(height: MoxtonSpacing.tight),
            OutlinedButton.icon(
              onPressed: _cloudBusy ? null : () => _cloudSync(),
              icon: const Icon(Icons.cloud_sync_outlined),
              label: Text(RanchStrings.of(context).text('cloudSyncNow')),
            ),
            const SizedBox(height: MoxtonSpacing.tight),
            OutlinedButton.icon(
              onPressed: _cloudBusy ? null : () => _cloudSync(photos: true),
              icon: const Icon(Icons.cloud_upload_outlined),
              label: Text(RanchStrings.of(context).text('backupPhotos')),
            ),
            if (_cloudBusy) const LinearProgressIndicator(),
          ],
          const SizedBox(height: MoxtonSpacing.tight),
          MoxtonCard(
            child: RanchStateView(
              state: _state,
              title: switch (_state) {
                RanchViewState.empty => RanchStrings.of(
                  context,
                ).text('uiNoNewTestRecordsOnTheDevice90cfca'),
                RanchViewState.offline => RanchStrings.of(
                  context,
                ).text('uiDeviceConnectionLostImportedRecordsAreSafea02e25'),
                RanchViewState.error =>
                  _failure?.code ??
                      RanchStrings.of(
                        context,
                      ).text('uiSyncFailedYouCanRetryadce68'),
                RanchViewState.loading => RanchStrings.of(
                  context,
                ).text('uiImportingAndSavingRecordsd8c879'),
                RanchViewState.ready => RanchStrings.of(
                  context,
                ).text('uiLatestSync526715'),
              },
              description:
                  _state == RanchViewState.error ||
                      _state == RanchViewState.offline
                  ? RanchStrings.of(
                      context,
                    ).text('uiSavedTestsAreKeptReconnectToContinueb9a93a')
                  : null,
              actionLabel:
                  _state == RanchViewState.error ||
                      _state == RanchViewState.offline
                  ? RanchStrings.of(context).text('uiRetry376108')
                  : null,
              onAction: () => _sync(confirm: true),
              content: Text(
                RanchStrings.of(context).text('uiImportedDuplicatesd256ea', {
                  'p0': '$_imported',
                  'p1': '$_duplicates',
                }),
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

import 'package:ranch_ui/ranch_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_device_api/ranch_device_api.dart';

import 'connection_code.dart';
import 'providers.dart';
import 'cloud_providers.dart';
import 'sync_service.dart';

class WoolScannerPage extends StatefulWidget {
  const WoolScannerPage({
    required this.scope,
    required this.database,
    this.initialRawCode,
    super.key,
  });

  final RanchScope scope;
  final RanchDatabase database;
  final String? initialRawCode;

  @override
  State<WoolScannerPage> createState() => _WoolScannerPageState();
}

class _WoolScannerPageState extends State<WoolScannerPage> {
  late final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
    autoStart: widget.initialRawCode == null,
  );
  bool _busy = false;
  MoxtonConnectionPhase _phase = MoxtonConnectionPhase.scanning;
  DeviceConnectionTarget? _target;
  double? _progress;
  String? _stageKey;
  RanchFailure? _failure;
  DeviceSession? _pendingSession;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialRawCode;
    if (initial != null && initial.trim().isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _processRawCode(initial);
      });
    }
  }

  Future<void> _scan(BarcodeCapture capture) async {
    if (_busy) return;
    final values = capture.barcodes
        .map((barcode) => barcode.rawValue)
        .whereType<String>()
        .toList(growable: false);
    if (values.isEmpty) return;
    await _processRawCode(values.first);
  }

  Future<void> _processRawCode(String raw) async {
    if (_busy) return;
    final container = ProviderScope.containerOf(context, listen: false);
    if (!container.read(woolCanImportProvider(widget.scope))) return;
    final writeEpoch = widget.database.accountWriteEpoch(widget.scope.userId);
    final target = parseWoolConnectionCode(raw);
    if (target == null) {
      if (mounted) {
        setState(() {
          _phase = MoxtonConnectionPhase.failed;
          _target = null;
          _progress = null;
          _stageKey = null;
          _failure = const RanchFailure(
            FailureKind.validation,
            code: 'INVALID_DEVICE_CODE',
          );
        });
      }
      return;
    }
    MoxtonHaptics.light();
    setState(() {
      _busy = true;
      _target = target;
      _phase = MoxtonConnectionPhase.connecting;
      _progress = target.mode == DeviceConnectionMode.ap ? 0.25 : 0.4;
      _stageKey = target.mode == DeviceConnectionMode.ap
          ? 'woolConnectStageHotspot'
          : 'woolConnectStageValidating';
      _failure = null;
    });
    await _controller.stop();
    if (!mounted) return;
    try {
      if (target.mode == DeviceConnectionMode.ap) {
        final continueToSettings = await showMoxtonConfirmDialog(
          context,
          title: RanchStrings.of(
            context,
          ).text('uiJoinTheAnalyzerHotspot214f8b'),
          message: RanchStrings.of(context)
              .text('uiJoinInSystemNetworkSettingsDeviceValidation848d6c', {
                'p0':
                    target.hotspot?.ssid ??
                    RanchStrings.of(context).text('hotspotNameFallback'),
              }),
          confirmLabel: RanchStrings.of(
            context,
          ).text('uiOpenNetworkSettings492166'),
          barrierDismissible: false,
        );
        if (continueToSettings != true) {
          if (mounted) {
            setState(() {
              _busy = false;
              _phase = MoxtonConnectionPhase.scanning;
              _target = null;
              _progress = null;
              _stageKey = null;
            });
            await _controller.start();
          }
          return;
        }
        if (!mounted) return;
        final opened = await openDeviceWifiSettings();
        if (!opened) {
          throw const RanchFailure(
            FailureKind.network,
            code: 'OPEN_WIFI_SETTINGS_FAILED',
          );
        }
        if (!mounted) return;
      }
      setState(() {
        _progress = 0.62;
        _stageKey = 'woolConnectStageValidating';
      });
      final session = await WoolAnalyzerConnectionService().connect(
        target,
        DeviceConnectContext(scope: widget.scope, role: 'operator'),
      );
      if (!mounted) {
        await session.close();
        return;
      }
      _pendingSession = session;
      widget.database.checkAccountWriteEpoch(widget.scope.userId, writeEpoch);
      if (!container.read(woolCanImportProvider(widget.scope))) {
        await session.close();
        return;
      }
      container.read(woolActiveSessionProvider.notifier).state = session;
      container.read(woolLastDeviceProvider.notifier).state = WoolLastDevice(
        origin: target.localBaseUri,
        deviceSn: session.identity.deviceSn,
        mode: target.mode,
      );
      setState(() {
        _progress = 0.84;
        _stageKey = 'uiQRReadValidatingAndSyncing34f269';
      });
      final result = await WoolAnalyzerSyncService(
        widget.database,
      ).synchronize(session, expectedWriteEpoch: writeEpoch);
      if (!mounted) {
        await session.close();
        return;
      }
      setState(() {
        _phase = MoxtonConnectionPhase.connected;
        _progress = 1.0;
        _stageKey = 'woolConnectStageReady';
      });
      showMoxtonToast(
        context,
        RanchStrings.of(context).text('uiImportedDuplicates7734e8', {
          'p0': result.imported,
          'p1': result.duplicates,
        }),
        type: MoxtonToastType.success,
      );
      Navigator.of(context).pop<DeviceSession>(session);
    } on RanchFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _failure = failure;
        _phase = MoxtonConnectionPhase.failed;
        _progress = null;
        _stageKey = null;
        _busy = false;
      });
      await _controller.start();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _failure = const RanchFailure(FailureKind.network);
        _phase = MoxtonConnectionPhase.failed;
        _progress = null;
        _stageKey = null;
        _busy = false;
      });
      await _controller.start();
    }
  }

  Future<void> _resetToScanning() async {
    setState(() {
      _failure = null;
      _target = null;
      _progress = null;
      _stageKey = null;
      _phase = MoxtonConnectionPhase.scanning;
      _busy = false;
    });
    await _controller.start();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(RanchStrings.of(context).text('uiScanWoolAnalyzera9a2ce')),
    ),
    body: SafeArea(
      top: false,
      child: Stack(
        fit: StackFit.expand,
        children: [
          MobileScanner(
            controller: _controller,
            onDetect: _scan,
            errorBuilder: (context, error) => Center(
              child: Padding(
                padding: MoxtonSpacing.pageSides,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      RanchStrings.of(context).text(
                        error.errorCode ==
                                MobileScannerErrorCode.permissionDenied
                            ? 'cameraDenied'
                            : 'cameraStartFailed',
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: MoxtonSpacing.tight),
                    OutlinedButton(
                      onPressed: () async {
                        try {
                          await _controller.start();
                        } on MobileScannerException catch (failure) {
                          if (mounted) {
                            setState(
                              () => _failure = RanchFailure(
                                FailureKind.forbidden,
                                code: failure.errorCode.name,
                              ),
                            );
                          }
                        }
                      },
                      child: Text(
                        RanchStrings.of(context).text('uiRetryScan5c3f7c'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Builder(
              builder: (context) {
                final strings = RanchStrings.of(context);
                final target = _target;
                final deviceCard = target == null
                    ? const <MoxtonConnectionDevice>[]
                    : [
                        MoxtonConnectionDevice(
                          id: target.localBaseUri.toString(),
                          name:
                              target.hotspot?.ssid ??
                              strings.text('woolAnalyzer'),
                          subtitle: target.localBaseUri.host,
                          icon: Icons.sensors_outlined,
                          transportLabel: strings.text(
                            target.mode == DeviceConnectionMode.ap
                                ? 'connectionTransportQrWifi'
                                : 'connectionTransportWifi',
                          ),
                        ),
                      ];
                final failureMessage = _failure == null
                    ? null
                    : switch (_failure!.code) {
                        'INVALID_DEVICE_CODE' => strings.text(
                          'uiInvalidQRCodeScanAWoolAnalyzerd0939e',
                        ),
                        'PHOTO_GONE' => strings.text(
                          'uiTheDeviceRemovedThisImageTheTestce6dae',
                        ),
                        _ => strings.text(
                          'uiDeviceConnectionInterruptedSavedRecordsAreSafe233624',
                        ),
                      };
                final canContinue = _pendingSession != null && _failure != null;
                return MoxtonDeviceConnectionSurface(
                  elevatedContainer: true,
                  compact: true,
                  radarIcon: Icons.qr_code_scanner,
                  state: MoxtonConnectionSheetState(
                    phase: _phase,
                    title: strings.text('woolConnectSheetTitle'),
                    statusText: _stageKey != null
                        ? strings.text(_stageKey!)
                        : (_busy
                              ? strings.text(
                                  'uiQRReadValidatingAndSyncing34f269',
                                )
                              : null),
                    helperText: strings.text(
                      'uiScanTheDeviceCodeToSyncThrough3251eb',
                    ),
                    errorMessage: failureMessage,
                    devices: deviceCard,
                    selectedDeviceId: deviceCard.firstOrNull?.id,
                    progress: _progress,
                    primaryActionLabel: _phase == MoxtonConnectionPhase.failed
                        ? (canContinue
                              ? strings.text(
                                  'uiContinuePreviousDeviceSync7bf36c',
                                )
                              : strings.text('connectionActionRescan'))
                        : null,
                    secondaryActionLabel: canContinue
                        ? strings.text('connectionActionRescan')
                        : null,
                  ),
                  onPrimaryAction: _phase == MoxtonConnectionPhase.failed
                      ? () {
                          if (canContinue) {
                            Navigator.of(context).pop(_pendingSession);
                          } else {
                            _resetToScanning();
                          }
                        }
                      : null,
                  onSecondaryAction: canContinue ? _resetToScanning : null,
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
}

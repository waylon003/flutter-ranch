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
        setState(
          () => _failure = const RanchFailure(
            FailureKind.validation,
            code: 'INVALID_DEVICE_CODE',
          ),
        );
      }
      return;
    }
    setState(() {
      _busy = true;
      _failure = null;
    });
    await _controller.stop();
    if (!mounted) return;
    try {
      if (target.mode == DeviceConnectionMode.ap) {
        final continueToSettings = await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (context) => AlertDialog(
            title: Text(
              RanchStrings.of(context).text('uiJoinTheAnalyzerHotspot214f8b'),
            ),
            content: Text(
              RanchStrings.of(
                context,
              ).text('uiJoinInSystemNetworkSettingsDeviceValidation848d6c', {
                'p0':
                    target.hotspot?.ssid ??
                    RanchStrings.of(context).text('hotspotNameFallback'),
              }),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(RanchStrings.of(context).text('uiCancel0fbf79')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(
                  RanchStrings.of(context).text('uiOpenNetworkSettings492166'),
                ),
              ),
            ],
          ),
        );
        if (continueToSettings != true) {
          if (mounted) {
            setState(() => _busy = false);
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
      final result = await WoolAnalyzerSyncService(
        widget.database,
      ).synchronize(session, expectedWriteEpoch: writeEpoch);
      if (!mounted) {
        await session.close();
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            RanchStrings.of(context).text('uiImportedDuplicates7734e8', {
              'p0': '${result.imported}',
              'p1': '${result.duplicates}',
            }),
          ),
        ),
      );
      Navigator.of(context).pop<DeviceSession>(session);
    } on RanchFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _failure = failure;
        _busy = false;
      });
      await _controller.start();
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _failure = const RanchFailure(FailureKind.network);
        _busy = false;
      });
      await _controller.start();
    }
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
            child: Material(
              color: MoxtonColors.overlay,
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: MoxtonSpacing.page,
                  vertical: MoxtonSpacing.regular,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _busy
                          ? RanchStrings.of(
                              context,
                            ).text('uiQRReadValidatingAndSyncing34f269')
                          : RanchStrings.of(
                              context,
                            ).text('uiScanTheDeviceCodeToSyncThrough3251eb'),
                      style: Theme.of(context).textTheme.bodyLarge,
                      textAlign: TextAlign.center,
                    ),
                    if (_failure != null) ...[
                      const SizedBox(height: MoxtonSpacing.tight),
                      Text(
                        switch (_failure!.code) {
                          'INVALID_DEVICE_CODE' => RanchStrings.of(
                            context,
                          ).text('uiInvalidQRCodeScanAWoolAnalyzerd0939e'),
                          'PHOTO_GONE' => RanchStrings.of(
                            context,
                          ).text('uiTheDeviceRemovedThisImageTheTestce6dae'),
                          _ => RanchStrings.of(context).text(
                            'uiDeviceConnectionInterruptedSavedRecordsAreSafe233624',
                          ),
                        },
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: MoxtonColors.error,
                        ),
                        textAlign: TextAlign.center,
                      ),
                    ],
                    if (_pendingSession != null && _failure != null)
                      FilledButton.icon(
                        onPressed: () =>
                            Navigator.of(context).pop(_pendingSession),
                        icon: const Icon(Icons.sync),
                        label: Text(
                          RanchStrings.of(
                            context,
                          ).text('uiContinuePreviousDeviceSync7bf36c'),
                        ),
                      ),
                    if (_busy) const LinearProgressIndicator(),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

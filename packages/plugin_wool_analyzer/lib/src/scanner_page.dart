import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_device_api/ranch_device_api.dart';

import 'connection_code.dart';
import 'providers.dart';
import 'sync_service.dart';

String _scannerText(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

class WoolScannerPage extends StatefulWidget {
  const WoolScannerPage({
    required this.scope,
    required this.database,
    super.key,
  });

  final RanchScope scope;
  final RanchDatabase database;

  @override
  State<WoolScannerPage> createState() => _WoolScannerPageState();
}

class _WoolScannerPageState extends State<WoolScannerPage> {
  final _controller = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
    detectionSpeed: DetectionSpeed.noDuplicates,
  );
  bool _busy = false;
  RanchFailure? _failure;
  DeviceSession? _pendingSession;

  Future<void> _scan(BarcodeCapture capture) async {
    if (_busy) return;
    final values = capture.barcodes
        .map((barcode) => barcode.rawValue)
        .whereType<String>()
        .toList(growable: false);
    if (values.isEmpty) return;
    final raw = values.first;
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
              _scannerText(context, '连接测毛仪热点', 'Join the analyzer hotspot'),
            ),
            content: Text(
              _scannerText(
                context,
                '请在系统网络设置中连接 ${target.hotspot?.ssid ?? '设备码页上显示的热点'}。返回 App 后会继续验证设备并同步。',
                'Join ${target.hotspot?.ssid ?? 'the hotspot shown on the device'} in system network settings. Device validation and sync resume when you return.',
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(_scannerText(context, '取消', 'Cancel')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(
                  _scannerText(context, '打开 Wi-Fi 设置', 'Open network settings'),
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
      final container = ProviderScope.containerOf(context);
      container.read(woolActiveSessionProvider.notifier).state = session;
      container.read(woolLastDeviceProvider.notifier).state = WoolLastDevice(
        origin: target.localBaseUri,
        deviceSn: session.identity.deviceSn,
        mode: target.mode,
      );
      final result = await WoolAnalyzerSyncService(
        widget.database,
      ).synchronize(session);
      if (!mounted) {
        await session.close();
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            _scannerText(
              context,
              '已导入 ${result.imported} 条，重复 ${result.duplicates} 条',
              'Imported ${result.imported} · Duplicates ${result.duplicates}',
            ),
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
      title: Text(_scannerText(context, '扫描测毛仪', 'Scan wool analyzer')),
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
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _scannerText(
                        context,
                        error.errorCode ==
                                MobileScannerErrorCode.permissionDenied
                            ? '请在系统设置中允许相机权限后重试。'
                            : '扫码暂时无法启动，请检查相机后重试。',
                        error.errorCode ==
                                MobileScannerErrorCode.permissionDenied
                            ? 'Allow camera access in system settings, then retry.'
                            : 'The scanner could not start. Check the camera and retry.',
                      ),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 12),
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
                      child: Text(_scannerText(context, '重试扫码', 'Retry scan')),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 28),
              color: Colors.black.withValues(alpha: .72),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _busy
                        ? _scannerText(
                            context,
                            '已读取二维码，正在验证并同步数据…',
                            'QR read; validating and syncing…',
                          )
                        : _scannerText(
                            context,
                            '扫描设备码后将通过独立的板端会话读取检测记录',
                            'Scan the device code to sync through its isolated local session',
                          ),
                    style: const TextStyle(color: Colors.white, fontSize: 16),
                    textAlign: TextAlign.center,
                  ),
                  if (_failure != null) ...[
                    const SizedBox(height: 10),
                    Text(
                      switch (_failure!.code) {
                        'INVALID_DEVICE_CODE' => _scannerText(
                          context,
                          '二维码地址或令牌无效，请扫描测毛仪同步码',
                          'Invalid QR code. Scan a wool analyzer sync code.',
                        ),
                        'PHOTO_GONE' => _scannerText(
                          context,
                          '图片已被设备清理；结构化记录保持安全',
                          'The device removed this image; the test record remains safe.',
                        ),
                        _ => _scannerText(
                          context,
                          '设备连接中断。已保存的记录不会丢失，请检查网络后重试。',
                          'Device connection interrupted. Saved records are safe; check the connection and retry.',
                        ),
                      },
                      style: const TextStyle(color: Colors.white),
                      textAlign: TextAlign.center,
                    ),
                  ],
                  if (_pendingSession != null && _failure != null)
                    FilledButton.icon(
                      onPressed: () =>
                          Navigator.of(context).pop(_pendingSession),
                      icon: const Icon(Icons.sync),
                      label: Text(
                        _scannerText(
                          context,
                          '继续上次设备同步',
                          'Continue previous device sync',
                        ),
                      ),
                    ),
                  if (_busy) const LinearProgressIndicator(),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';
import 'package:ranch_features/ranch_features.dart';
import 'package:ranch_ui/ranch_ui.dart';

/// 通用扫一扫结果：区分测毛仪局域网／热点同步码、产品机身 SN 码，以及降级手动录入。
sealed class QuickScanResult {
  const QuickScanResult();
}

final class QuickScanWoolSync extends QuickScanResult {
  const QuickScanWoolSync(this.rawCode);
  final String rawCode;
}

final class QuickScanProduct extends QuickScanResult {
  const QuickScanProduct(this.parsed);
  final ParsedProductCode parsed;
}

final class QuickScanManualEntry extends QuickScanResult {
  const QuickScanManualEntry();
}

/// 解析扫描到的原始字符串：
/// - `snOnly == false`：优先识别测毛仪同步二维码，其次按产品机身码解析 SN；
/// - `snOnly == true`：只提取 SN 与机型，测毛仪同步码也会抽取其 `sn`。
QuickScanResult? classifyScannedCode(String raw, {bool snOnly = false}) {
  final woolTarget = parseWoolConnectionCode(raw);
  if (woolTarget != null) {
    if (!snOnly) return QuickScanWoolSync(raw);
    final sn = woolTarget.expectedDeviceSn?.trim() ?? '';
    if (isValidDeviceSn(sn)) {
      return QuickScanProduct(
        ParsedProductCode(sn: sn, productType: DeviceProductType.woolAnalyzer),
      );
    }
    return null;
  }
  final parsed = parseProductQrCode(raw);
  if (parsed != null) return QuickScanProduct(parsed);
  return null;
}

/// 首页「扫一扫」及添加设备页「扫码填入 SN」共用的扫码页。
class QuickScanPage extends StatefulWidget {
  const QuickScanPage({this.snOnly = false, this.scannerBuilder, super.key});

  final bool snOnly;

  /// 测试与无相机环境注入的扫描视图构造器；默认使用 `MobileScanner`。
  final Widget Function(BuildContext context, ValueChanged<String> onRawCode)?
  scannerBuilder;

  @override
  State<QuickScanPage> createState() => _QuickScanPageState();
}

class _QuickScanPageState extends State<QuickScanPage> {
  late final MobileScannerController? _controller =
      widget.scannerBuilder == null
      ? MobileScannerController(
          formats: const [
            BarcodeFormat.qrCode,
            BarcodeFormat.code128,
            BarcodeFormat.code39,
          ],
          detectionSpeed: DetectionSpeed.noDuplicates,
        )
      : null;
  bool _handled = false;
  bool _torchOn = false;
  String? _errorKey;

  @override
  void dispose() {
    _controller?.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_handled) return;
    final values = capture.barcodes
        .map((barcode) => barcode.rawValue)
        .whereType<String>()
        .toList(growable: false);
    if (values.isEmpty) return;
    _handleRawCode(values.first);
  }

  void _handleRawCode(String raw) {
    if (_handled || !mounted) return;
    final result = classifyScannedCode(raw, snOnly: widget.snOnly);
    if (result == null) {
      setState(() => _errorKey = 'scanInvalidCode');
      return;
    }
    _handled = true;
    Navigator.of(context).pop<QuickScanResult>(result);
  }

  Future<void> _toggleTorch() async {
    final controller = _controller;
    if (controller == null) return;
    try {
      await controller.toggleTorch();
      if (mounted) setState(() => _torchOn = !_torchOn);
    } catch (_) {
      // 无闪光灯设备忽略切换失败。
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(
          strings.text(widget.snOnly ? 'addDeviceScanFill' : 'quickScan'),
        ),
        actions: [
          if (_controller != null)
            IconButton(
              onPressed: _toggleTorch,
              icon: Icon(
                _torchOn ? Icons.flash_on : Icons.flash_off,
                color: _torchOn
                    ? MoxtonColors.accentBright
                    : MoxtonColors.textPrimary,
              ),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (widget.scannerBuilder != null)
              widget.scannerBuilder!(context, _handleRawCode)
            else
              MobileScanner(
                controller: _controller,
                onDetect: _onDetect,
                errorBuilder: (context, error) => Center(
                  child: Padding(
                    padding: MoxtonSpacing.pageSides,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.videocam_off_outlined,
                          size: MoxtonIconSize.empty,
                          color: MoxtonColors.textMuted,
                        ),
                        const SizedBox(height: MoxtonSpacing.tight),
                        Text(
                          strings.text(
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
                              await _controller?.start();
                            } catch (_) {
                              if (mounted) {
                                setState(() => _errorKey = 'cameraStartFailed');
                              }
                            }
                          },
                          child: Text(strings.text('uiRetryScan5c3f7c')),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            const IgnorePointer(child: Center(child: _ScanReticle())),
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
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        strings.text(
                          widget.snOnly ? 'scanSnOnlyHint' : 'scanQuickHint',
                        ),
                        style: Theme.of(context).textTheme.bodyLarge,
                        textAlign: TextAlign.center,
                      ),
                      if (_errorKey != null) ...[
                        const SizedBox(height: MoxtonSpacing.tight),
                        Semantics(
                          liveRegion: true,
                          child: Text(
                            strings.text(_errorKey!),
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(color: MoxtonColors.error),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                      if (!widget.snOnly) ...[
                        const SizedBox(height: MoxtonSpacing.regular),
                        OutlinedButton.icon(
                          onPressed: () {
                            if (_handled) return;
                            _handled = true;
                            Navigator.of(context).pop<QuickScanResult>(
                              const QuickScanManualEntry(),
                            );
                          },
                          icon: const Icon(Icons.keyboard_outlined),
                          label: Text(strings.text('addDeviceManualAction')),
                        ),
                      ],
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
}

class _ScanReticle extends StatelessWidget {
  const _ScanReticle();

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 112),
    child: SizedBox.square(
      dimension: 224,
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(MoxtonRadius.card),
          border: Border.all(
            color: MoxtonColors.accentBright.withValues(alpha: 0.72),
            width: 2,
          ),
        ),
      ),
    ),
  );
}

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_device_api/ranch_device_api.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'device_binding.dart';

/// 复刻旧版 moxton-Ranch 添加设备中心的手机雷达波纹扫描动画：
/// 顶部居中橙色发射点 + 4 层交错扩散的橙色雷达波纹 + 深炭灰矢量手机轮廓。
class MoxtonPhoneRadar extends StatefulWidget {
  const MoxtonPhoneRadar({required this.scanning, this.size = 148, super.key});

  final bool scanning;
  final double size;

  @override
  State<MoxtonPhoneRadar> createState() => _MoxtonPhoneRadarState();
}

class _MoxtonPhoneRadarState extends State<MoxtonPhoneRadar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2000),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncAnimation();
  }

  @override
  void didUpdateWidget(covariant MoxtonPhoneRadar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scanning != widget.scanning) {
      _syncAnimation();
    }
  }

  void _syncAnimation() {
    final reduced =
        mounted && MediaQuery.maybeDisableAnimationsOf(context) == true;
    if (widget.scanning && !reduced) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else {
      if (_controller.isAnimating) {
        _controller.stop();
      }
      _controller.value = 0.28;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => SizedBox(
    width: widget.size,
    height: widget.size,
    child: AnimatedBuilder(
      animation: _controller,
      builder: (context, _) => CustomPaint(
        painter: _PhoneRadarPainter(
          progress: _controller.value,
          scanning: widget.scanning,
        ),
      ),
    ),
  );
}

class _PhoneRadarPainter extends CustomPainter {
  const _PhoneRadarPainter({required this.progress, required this.scanning});

  final double progress;
  final bool scanning;

  // 对应原版 addDevice.vue 中 2s 周期下的 0s / 0.33s / 0.66s / 1.0s 四个错峰波纹。
  static const _phases = [0.0, 0.165, 0.33, 0.50];

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final phoneW = size.width * 0.27;
    final phoneH = phoneW * (134 / 70);
    final phoneTop = size.height * 0.38;
    final phoneRect = Rect.fromLTWH(cx - phoneW / 2, phoneTop, phoneW, phoneH);
    final emitter = Offset(cx, phoneTop - 4);

    // 1. 绘制 4 层交错扩散的橙色雷达波纹（位于手机图层下方，波心位于手机正上方边缘）。
    final minRadius = size.width * 0.11;
    final maxRadius = size.width * 0.44;
    if (scanning) {
      for (final offset in _phases) {
        final t = (progress + offset) % 1.0;
        final eased = Curves.easeOut.transform(t);
        final radius = minRadius + (maxRadius - minRadius) * eased;
        final fade = math.pow(1.0 - t, 1.15).toDouble();
        canvas.drawCircle(
          emitter,
          radius,
          Paint()
            ..color = MoxtonColors.accent.withValues(alpha: 0.24 * fade)
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(
          emitter,
          radius,
          Paint()
            ..color = MoxtonColors.accentBright.withValues(alpha: 0.46 * fade)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }
    } else {
      for (final frac in const [0.35, 0.68]) {
        final radius = minRadius + (maxRadius - minRadius) * frac;
        canvas.drawCircle(
          emitter,
          radius,
          Paint()
            ..color = MoxtonColors.border.withValues(alpha: 0.55)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1,
        );
      }
    }

    // 2. 绘制手机右侧物理音量键与电源键（还原 phone.png 细节）。
    final btnPaint = Paint()..color = const Color(0xFF7D818B);
    final btnX = phoneRect.right + 0.5;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(btnX, phoneTop + phoneH * 0.18, 2.2, phoneH * 0.17),
        const Radius.circular(1.2),
      ),
      btnPaint,
    );
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(btnX, phoneTop + phoneH * 0.40, 2.2, phoneH * 0.10),
        const Radius.circular(1.2),
      ),
      btnPaint,
    );

    // 3. 绘制深炭灰矢量手机机身、金属边框与顶部听筒。
    final bodyRRect = RRect.fromRectAndRadius(
      phoneRect,
      Radius.circular(phoneW * 0.21),
    );
    canvas.drawRRect(
      bodyRRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF282A30), Color(0xFF17181C)],
        ).createShader(phoneRect),
    );
    canvas.drawRRect(
      bodyRRect,
      Paint()
        ..color = const Color(0xFF6E737D)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    final earpieceW = phoneW * 0.28;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: Offset(cx, phoneTop + phoneH * 0.08),
          width: earpieceW,
          height: 2.5,
        ),
        const Radius.circular(1.5),
      ),
      Paint()..color = const Color(0xFFA0A5B0),
    );

    // 4. 顶部橙色雷达发射中心点（带微弱光晕，最顶层）。
    if (scanning) {
      canvas.drawCircle(
        emitter,
        9,
        Paint()..color = MoxtonColors.accentBright.withValues(alpha: 0.28),
      );
    }
    canvas.drawCircle(
      emitter,
      5,
      Paint()
        ..color = scanning ? MoxtonColors.accentBright : MoxtonColors.textMuted,
    );
  }

  @override
  bool shouldRepaint(_PhoneRadarPainter old) =>
      old.progress != progress || old.scanning != scanning;
}

const bool _defaultHubAllowDevMock =
    kDebugMode && bool.fromEnvironment('ALLOW_DEV_CLOUD_HTTP');

enum NearbyScanIssue {
  none,
  adapterOff,
  permissionDenied,
  permanentlyDenied,
  unsupported,
  error,
}

class NearbyDiscoveredDevice {
  const NearbyDiscoveredDevice({
    required this.id,
    required this.name,
    required this.rssi,
    this.productType = DeviceProductType.aiCamera,
    this.sn,
  });

  final String id;
  final String name;
  final int rssi;
  final DeviceProductType productType;
  final String? sn;
}

class NearbyScanSnapshot {
  const NearbyScanSnapshot({
    this.scanning = false,
    this.issue = NearbyScanIssue.none,
    this.devices = const <NearbyDiscoveredDevice>[],
    this.message = '',
  });

  final bool scanning;
  final NearbyScanIssue issue;
  final List<NearbyDiscoveredDevice> devices;
  final String message;
}

/// 面向添加设备中心的解耦附近设备扫描接口（由宿主接入真实 BLE 控制器）。
abstract class RanchNearbyScanner extends ChangeNotifier {
  NearbyScanSnapshot get snapshot;
  Future<void> startScan({Duration timeout = const Duration(seconds: 12)});
  Future<void> stopScan();
  Future<bool> turnOnBluetooth();
  Future<bool> openSettings();
  Future<({String? sn, DeviceProductType? productType})?> inspectDevice(
    NearbyDiscoveredDevice device,
  );
}

/// 米家风格统一「添加设备中心」：
/// 顶部复刻旧版手机雷达搜索卡片（接入真实 BLE 附近发现），中部提供「扫码添加 / 手动输入 SN」，底部按真实已接入机型快速进入绑定闭环。
class RanchAddDeviceHubPage extends ConsumerStatefulWidget {
  const RanchAddDeviceHubPage({
    required this.scope,
    this.initialZoneId,
    this.onScanProductCode,
    this.onOpenBoundDevice,
    this.nearbyScanner,
    this.scanDuration = const Duration(seconds: 12),
    this.allowDevMock = _defaultHubAllowDevMock,
    super.key,
  });

  final RanchScope scope;
  final String? initialZoneId;
  final Future<ParsedProductCode?> Function(BuildContext context)?
  onScanProductCode;
  final Future<void> Function(
    BuildContext context,
    Map<String, dynamic> device,
  )?
  onOpenBoundDevice;
  final RanchNearbyScanner? nearbyScanner;
  final Duration scanDuration;
  final bool allowDevMock;

  @override
  ConsumerState<RanchAddDeviceHubPage> createState() =>
      _RanchAddDeviceHubPageState();
}

class _RanchAddDeviceHubPageState extends ConsumerState<RanchAddDeviceHubPage> {
  bool _scanning = false;
  bool _inspectingNearby = false;
  Timer? _scanTimer;

  bool get _allowed =>
      ref.read(ranchAuthSessionProvider)?.userId == widget.scope.userId &&
      ref
          .read(ranchMembershipsProvider)
          .any((m) => m.id == widget.scope.ranchId && m.role.canManageDevices);

  NearbyScanSnapshot get _nearby =>
      widget.nearbyScanner?.snapshot ?? NearbyScanSnapshot(scanning: _scanning);

  @override
  void initState() {
    super.initState();
    widget.nearbyScanner?.addListener(_onNearbyChanged);
    _startRadarScan();
  }

  @override
  void didUpdateWidget(covariant RanchAddDeviceHubPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.nearbyScanner != widget.nearbyScanner) {
      oldWidget.nearbyScanner?.removeListener(_onNearbyChanged);
      widget.nearbyScanner?.addListener(_onNearbyChanged);
    }
  }

  @override
  void dispose() {
    _scanTimer?.cancel();
    widget.nearbyScanner?.removeListener(_onNearbyChanged);
    final scanner = widget.nearbyScanner;
    if (scanner != null) {
      unawaited(scanner.stopScan());
    }
    super.dispose();
  }

  void _onNearbyChanged() {
    if (mounted) setState(() {});
  }

  void _startRadarScan() {
    final scanner = widget.nearbyScanner;
    if (scanner != null) {
      if (widget.scanDuration <= Duration.zero) return;
      unawaited(scanner.startScan(timeout: widget.scanDuration));
      return;
    }
    _scanTimer?.cancel();
    if (widget.scanDuration <= Duration.zero) {
      if (mounted) setState(() => _scanning = false);
      return;
    }
    setState(() => _scanning = true);
    _scanTimer = Timer(widget.scanDuration, () {
      if (mounted) setState(() => _scanning = false);
    });
  }

  Future<void> _onTapNearbyDevice(NearbyDiscoveredDevice device) async {
    if (!_allowed || _inspectingNearby) return;
    final scanner = widget.nearbyScanner;
    if (scanner == null) {
      await _openBindForm(
        initialSn: device.sn,
        initialProductType: device.productType,
      );
      return;
    }
    final strings = RanchStrings.of(context);
    final connDevice = MoxtonConnectionDevice(
      id: device.id,
      name: device.name,
      subtitle: device.sn ?? device.id,
      icon: device.productType == DeviceProductType.woolAnalyzer
          ? Icons.sensors_outlined
          : Icons.filter_center_focus_outlined,
      rssi: device.rssi,
      transportLabel: strings.text('connectionTransportBle'),
    );

    MoxtonConnectionSheetState connectingState() => MoxtonConnectionSheetState(
      phase: MoxtonConnectionPhase.connecting,
      title: strings.text('connectionSheetTitleBleWifi'),
      statusText: strings.text('addHubBleReadingSn'),
      devices: [connDevice],
      selectedDeviceId: connDevice.id,
      canDismiss: false,
    );

    final sheetState = ValueNotifier<MoxtonConnectionSheetState>(
      connectingState(),
    );
    var sheetActive = true;
    ({String? sn, DeviceProductType? productType})? resolved;
    var manualFallback = false;

    Future<void> runInspect() async {
      if (!mounted || !sheetActive) return;
      setState(() => _inspectingNearby = true);
      sheetState.value = connectingState();
      try {
        final info = await scanner.inspectDevice(device);
        if (!mounted || !sheetActive) return;
        setState(() => _inspectingNearby = false);
        if (info != null && (info.sn?.trim().isNotEmpty ?? false)) {
          resolved = (
            sn: info.sn!.trim(),
            productType: info.productType ?? device.productType,
          );
          sheetState.value = sheetState.value.copyWith(
            phase: MoxtonConnectionPhase.connected,
            progress: 1.0,
            statusText: strings.text('connectionPhaseConnected'),
            canDismiss: true,
          );
          final reduced = MediaQuery.disableAnimationsOf(context);
          if (!reduced) {
            await Future<void>.delayed(const Duration(milliseconds: 240));
          }
          if (mounted && sheetActive) {
            Navigator.of(context, rootNavigator: true).pop();
          }
        } else {
          sheetState.value = sheetState.value.copyWith(
            phase: MoxtonConnectionPhase.failed,
            clearProgress: true,
            errorMessage: strings.text('addHubBleReadFailed'),
            primaryActionLabel: strings.text('connectionActionRetry'),
            secondaryActionLabel: strings.text('connectionActionManualSetup'),
            canDismiss: true,
          );
        }
      } catch (_) {
        if (!mounted || !sheetActive) return;
        setState(() => _inspectingNearby = false);
        sheetState.value = sheetState.value.copyWith(
          phase: MoxtonConnectionPhase.failed,
          clearProgress: true,
          errorMessage: strings.text('addHubBleReadFailed'),
          primaryActionLabel: strings.text('connectionActionRetry'),
          secondaryActionLabel: strings.text('connectionActionManualSetup'),
          canDismiss: true,
        );
      }
    }

    unawaited(runInspect());
    try {
      await showMoxtonConnectionSheet<void>(
        context,
        stateListenable: sheetState,
        radarIcon: connDevice.icon,
        onPrimaryAction: () => unawaited(runInspect()),
        onSecondaryAction: () {
          manualFallback = true;
          Navigator.of(context, rootNavigator: true).pop();
        },
      );
    } finally {
      sheetActive = false;
      sheetState.dispose();
      if (mounted && _inspectingNearby) {
        setState(() => _inspectingNearby = false);
      }
    }

    if (!mounted) return;
    if (resolved != null) {
      await _openBindForm(
        initialSn: resolved!.sn,
        initialProductType: resolved!.productType,
      );
    } else if (manualFallback) {
      await _openBindForm(initialProductType: device.productType);
    }
  }

  Future<void> _openBindForm({
    String? initialSn,
    DeviceProductType? initialProductType,
  }) async {
    final created = await Navigator.of(context).push<Map<String, dynamic>>(
      MaterialPageRoute(
        builder: (_) => RanchAddDevicePage(
          scope: widget.scope,
          initialSn: initialSn,
          initialProductType: initialProductType,
          initialZoneId: widget.initialZoneId,
          onScanProductCode: widget.onScanProductCode,
          onOpenBoundDevice: widget.onOpenBoundDevice,
          allowDevMock: widget.allowDevMock,
        ),
      ),
    );
    if (mounted && created != null) {
      Navigator.of(context).pop(created);
    }
  }

  Future<void> _scanToAdd() async {
    final scan = widget.onScanProductCode;
    if (scan == null) {
      await _openBindForm();
      return;
    }
    final parsed = await scan(context);
    if (!mounted || parsed == null) return;
    await _openBindForm(
      initialSn: parsed.sn,
      initialProductType: parsed.productType,
    );
  }

  Future<void> _showTroubleshootingSheet() =>
      showMoxtonSheet<void>(context, (sheetContext) {
        final strings = RanchStrings.of(sheetContext);
        final bodyStyle = Theme.of(sheetContext).textTheme.bodyMedium;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MoxtonSheetTitle(strings.text('addHubHelpTitle')),
            const SizedBox(height: MoxtonSpacing.regular),
            Text(strings.text('addHubHelpTip1'), style: bodyStyle),
            const SizedBox(height: MoxtonSpacing.tight),
            Text(strings.text('addHubHelpTip2'), style: bodyStyle),
            const SizedBox(height: MoxtonSpacing.tight),
            Text(strings.text('addHubHelpTip3'), style: bodyStyle),
            const SizedBox(height: MoxtonSpacing.section),
            FilledButton(
              onPressed: () => Navigator.pop(sheetContext),
              child: Text(strings.text('confirm')),
            ),
          ],
        );
      });

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    final allowed = _allowed;
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(strings.text('addDevice')),
        actions: [
          if (widget.onScanProductCode != null)
            IconButton(
              tooltip: strings.text('addHubScanAction'),
              onPressed: allowed ? _scanToAdd : null,
              icon: const Icon(Icons.qr_code_scanner),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: ListView(
          padding: MoxtonSpacing.pageInsets(context),
          children: [
            if (!allowed) ...[
              MoxtonCard(
                backgroundColor: MoxtonColors.surfaceRaised,
                child: Text(
                  strings.text('addDeviceNoPermission'),
                  style: text.bodyMedium?.copyWith(color: MoxtonColors.warning),
                ),
              ),
              const SizedBox(height: MoxtonSpacing.regular),
            ],
            // 卡片 1：复刻旧版 moxton-Ranch 手机雷达波纹扫描卡 + 真实 BLE 附近设备发现
            Builder(
              builder: (context) {
                final nearby = _nearby;
                final isScanning = nearby.scanning;
                return MoxtonCard(
                  borderRadius: MoxtonRadius.large,
                  padding: const EdgeInsets.fromLTRB(
                    MoxtonSpacing.card,
                    MoxtonSpacing.card,
                    MoxtonSpacing.card,
                    MoxtonSpacing.regular,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  strings.text('addHubNearbyTitle'),
                                  style: text.titleMedium,
                                ),
                                const SizedBox(height: 2),
                                Row(
                                  children: [
                                    if (isScanning) ...[
                                      Container(
                                        width: 7,
                                        height: 7,
                                        decoration: const BoxDecoration(
                                          color: MoxtonColors.accentBright,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                    Flexible(
                                      child: Text(
                                        nearby.devices.isNotEmpty
                                            ? strings.text(
                                                'addHubBleFoundCount',
                                                {
                                                  'count':
                                                      nearby.devices.length,
                                                },
                                              )
                                            : strings.text(
                                                isScanning
                                                    ? 'addHubSearching'
                                                    : 'addHubScanComplete',
                                              ),
                                        style: text.bodySmall,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                          if (!isScanning && !_inspectingNearby)
                            TextButton.icon(
                              onPressed: _startRadarScan,
                              icon: const Icon(Icons.refresh, size: 18),
                              label: Text(strings.text('addHubRescan')),
                            ),
                        ],
                      ),
                      const SizedBox(height: MoxtonSpacing.tight),
                      Builder(
                        builder: (context) {
                          final reduced = MediaQuery.disableAnimationsOf(
                            context,
                          );
                          final duration = moxtonDuration(context);
                          final hasDevices = nearby.devices.isNotEmpty;
                          final stage = hasDevices
                              ? Column(
                                  key: ValueKey(
                                    'nearby-found-${nearby.devices.length}',
                                  ),
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    if (isScanning) ...[
                                      const MoxtonPulseProgressRail(
                                        active: true,
                                      ),
                                      const SizedBox(
                                        height: MoxtonSpacing.tight,
                                      ),
                                    ],
                                    for (final found in nearby.devices)
                                      Padding(
                                        padding: const EdgeInsets.only(
                                          bottom: MoxtonSpacing.iconGap,
                                        ),
                                        child: _NearbyDeviceRow(
                                          device: found,
                                          subtitle: strings.text(
                                            'addHubBleConnectRead',
                                          ),
                                          enabled:
                                              allowed && !_inspectingNearby,
                                          onTap: () =>
                                              _onTapNearbyDevice(found),
                                        ),
                                      ),
                                  ],
                                )
                              : Column(
                                  key: const ValueKey('nearby-radar'),
                                  crossAxisAlignment:
                                      CrossAxisAlignment.stretch,
                                  children: [
                                    Center(
                                      child: MoxtonPhoneRadar(
                                        scanning: isScanning,
                                      ),
                                    ),
                                    const SizedBox(height: MoxtonSpacing.tight),
                                    Text(
                                      strings.text('addHubDistanceTip'),
                                      textAlign: TextAlign.center,
                                      style: text.bodyMedium?.copyWith(
                                        color: MoxtonColors.textPrimary,
                                      ),
                                    ),
                                    if (!isScanning) ...[
                                      const SizedBox(
                                        height: MoxtonSpacing.inline,
                                      ),
                                      Text(
                                        strings.text('addHubNotFoundHint'),
                                        textAlign: TextAlign.center,
                                        style: text.bodySmall?.copyWith(
                                          color: MoxtonColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ],
                                );
                          if (reduced) return stage;
                          return AnimatedSize(
                            duration: duration,
                            curve: Curves.easeOutCubic,
                            alignment: Alignment.topCenter,
                            child: AnimatedSwitcher(
                              duration: duration,
                              switchInCurve: Curves.easeOutCubic,
                              switchOutCurve: Curves.easeInCubic,
                              transitionBuilder: (child, animation) {
                                final scale = Tween<double>(
                                  begin: 0.94,
                                  end: 1.0,
                                ).animate(animation);
                                return FadeTransition(
                                  opacity: animation,
                                  child: ScaleTransition(
                                    scale: scale,
                                    child: child,
                                  ),
                                );
                              },
                              layoutBuilder: (current, previous) => Stack(
                                alignment: Alignment.topCenter,
                                children: [
                                  for (final old in previous)
                                    IgnorePointer(
                                      child: ExcludeSemantics(child: old),
                                    ),
                                  ?current,
                                ],
                              ),
                              child: stage,
                            ),
                          );
                        },
                      ),
                      if (nearby.issue == NearbyScanIssue.adapterOff) ...[
                        const SizedBox(height: MoxtonSpacing.tight),
                        _NearbyIssueBanner(
                          icon: Icons.bluetooth_disabled_outlined,
                          text: strings.text('addHubBleOffBanner'),
                          actionLabel: strings.text('addHubBleTurnOn'),
                          onAction: () async {
                            final scanner = widget.nearbyScanner;
                            if (scanner == null) return;
                            await scanner.turnOnBluetooth();
                            await Future<void>.delayed(
                              const Duration(milliseconds: 500),
                            );
                            if (mounted) _startRadarScan();
                          },
                        ),
                      ] else if (nearby.issue ==
                              NearbyScanIssue.permissionDenied ||
                          nearby.issue ==
                              NearbyScanIssue.permanentlyDenied) ...[
                        const SizedBox(height: MoxtonSpacing.tight),
                        _NearbyIssueBanner(
                          icon: Icons.bluetooth_searching_outlined,
                          text: strings.text('addHubBlePermissionBanner'),
                          actionLabel: strings.text(
                            nearby.issue == NearbyScanIssue.permanentlyDenied
                                ? 'addHubBleOpenSettings'
                                : 'addHubBleGrant',
                          ),
                          onAction: () async {
                            final scanner = widget.nearbyScanner;
                            if (scanner == null) return;
                            if (nearby.issue ==
                                NearbyScanIssue.permanentlyDenied) {
                              await scanner.openSettings();
                            } else {
                              _startRadarScan();
                            }
                          },
                        ),
                      ] else if (nearby.issue ==
                          NearbyScanIssue.unsupported) ...[
                        const SizedBox(height: MoxtonSpacing.tight),
                        Text(
                          strings.text('addHubBleUnsupported'),
                          textAlign: TextAlign.center,
                          style: text.bodySmall,
                        ),
                      ],
                      Center(
                        child: TextButton(
                          onPressed: _showTroubleshootingSheet,
                          child: Text(
                            strings.text('addHubHelpLink'),
                            style: text.bodySmall?.copyWith(
                              color: MoxtonColors.info,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: MoxtonSpacing.regular),
            // 卡片 2：米家风格双快捷入口（扫码添加 / 手动输入 SN）
            MoxtonCard(
              borderRadius: MoxtonRadius.large,
              padding: const EdgeInsets.symmetric(
                horizontal: MoxtonSpacing.tight,
                vertical: MoxtonSpacing.tight,
              ),
              child: IntrinsicHeight(
                child: Row(
                  children: [
                    Expanded(
                      child: _HubQuickAction(
                        icon: Icons.qr_code_scanner,
                        accent: true,
                        title: strings.text('addHubScanAction'),
                        subtitle: strings.text('addHubScanDesc'),
                        enabled: allowed,
                        onTap: _scanToAdd,
                      ),
                    ),
                    const VerticalDivider(width: 1, indent: 12, endIndent: 12),
                    Expanded(
                      child: _HubQuickAction(
                        icon: Icons.keyboard_alt_outlined,
                        accent: false,
                        title: strings.text('addHubManualAction'),
                        subtitle: strings.text('addHubManualDesc'),
                        enabled: allowed,
                        onTap: () => _openBindForm(),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: MoxtonSpacing.regular),
            // 卡片 3：按真实已闭环型号添加
            MoxtonCard(
              borderRadius: MoxtonRadius.large,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    strings.text('addHubManualSection'),
                    style: text.titleMedium,
                  ),
                  const SizedBox(height: MoxtonSpacing.inline),
                  Text(
                    strings.text('addHubHardwareGroup'),
                    style: text.bodySmall,
                  ),
                  const SizedBox(height: MoxtonSpacing.regular),
                  LayoutBuilder(
                    builder: (context, constraints) {
                      final singleColumn =
                          constraints.maxWidth < 300 ||
                          MediaQuery.textScalerOf(context).scale(14) > 19;
                      final products = [
                        (
                          type: DeviceProductType.woolAnalyzer,
                          icon: Icons.sensors_outlined,
                          title: strings.text('woolAnalyzer'),
                          mode: strings.text('addHubModeScanSn'),
                        ),
                        (
                          type: DeviceProductType.aiCamera,
                          icon: Icons.filter_center_focus_outlined,
                          title: strings.text('sheepCounter'),
                          mode: strings.text('addHubModeCounter'),
                        ),
                        (
                          type: DeviceProductType.rfidPrinter,
                          icon: Icons.print_outlined,
                          title: strings.text('earTagPrinter'),
                          mode: strings.text('addHubModeScanSn'),
                        ),
                      ];
                      if (singleColumn) {
                        return Column(
                          spacing: MoxtonSpacing.tight,
                          children: [
                            for (final item in products)
                              _HubProductTile(
                                icon: item.icon,
                                title: item.title,
                                mode: item.mode,
                                enabled: allowed,
                                onTap: () => _openBindForm(
                                  initialProductType: item.type,
                                ),
                              ),
                          ],
                        );
                      }
                      final tileWidth =
                          (constraints.maxWidth - MoxtonSpacing.tight) / 2;
                      return Wrap(
                        spacing: MoxtonSpacing.tight,
                        runSpacing: MoxtonSpacing.tight,
                        children: [
                          for (final item in products)
                            SizedBox(
                              width: tileWidth,
                              child: _HubProductTile(
                                icon: item.icon,
                                title: item.title,
                                mode: item.mode,
                                enabled: allowed,
                                onTap: () => _openBindForm(
                                  initialProductType: item.type,
                                ),
                              ),
                            ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HubQuickAction extends StatelessWidget {
  const _HubQuickAction({
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final bool accent;
  final String title;
  final String subtitle;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return InkWell(
      borderRadius: BorderRadius.circular(MoxtonRadius.control),
      onTap: enabled ? onTap : null,
      child: Opacity(
        opacity: enabled ? 1 : 0.48,
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: MoxtonSpacing.iconGap,
            vertical: MoxtonSpacing.tight,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  color: accent
                      ? MoxtonColors.surfaceSelected
                      : MoxtonColors.surfaceRaised,
                  shape: BoxShape.circle,
                  border: Border.all(
                    color: accent ? MoxtonColors.accent : MoxtonColors.border,
                  ),
                ),
                child: Icon(
                  icon,
                  size: MoxtonIconSize.prominent,
                  color: accent
                      ? MoxtonColors.accentBright
                      : MoxtonColors.textPrimary,
                ),
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: text.titleSmall,
              ),
              const SizedBox(height: 2),
              Text(
                subtitle,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: text.labelSmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _HubProductTile extends StatelessWidget {
  const _HubProductTile({
    required this.icon,
    required this.title,
    required this.mode,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String mode;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: MoxtonColors.surfaceRaised,
      borderRadius: BorderRadius.circular(MoxtonRadius.control),
      child: InkWell(
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        onTap: enabled ? onTap : null,
        child: Opacity(
          opacity: enabled ? 1 : 0.48,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 62),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: MoxtonSpacing.tight,
                vertical: MoxtonSpacing.tight,
              ),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: MoxtonColors.surface,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: MoxtonColors.border),
                    ),
                    child: Icon(
                      icon,
                      size: MoxtonIconSize.regular,
                      color: MoxtonColors.accentBright,
                    ),
                  ),
                  const SizedBox(width: MoxtonSpacing.iconGap),
                  Expanded(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.titleSmall,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          mode,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: text.labelSmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NearbyIssueBanner extends StatelessWidget {
  const _NearbyIssueBanner({
    required this.icon,
    required this.text,
    required this.actionLabel,
    required this.onAction,
  });

  final IconData icon;
  final String text;
  final String actionLabel;
  final VoidCallback onAction;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: MoxtonSpacing.tight,
        vertical: MoxtonSpacing.iconGap,
      ),
      decoration: BoxDecoration(
        color: MoxtonColors.surfaceRaised,
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        border: Border.all(color: MoxtonColors.border),
      ),
      child: Row(
        children: [
          Icon(icon, size: MoxtonIconSize.regular, color: MoxtonColors.warning),
          const SizedBox(width: MoxtonSpacing.iconGap),
          Expanded(
            child: Text(
              text,
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: MoxtonColors.textPrimary),
            ),
          ),
          const SizedBox(width: MoxtonSpacing.inline),
          FilledButton.tonal(
            onPressed: onAction,
            style: FilledButton.styleFrom(visualDensity: VisualDensity.compact),
            child: Text(actionLabel),
          ),
        ],
      ),
    );
  }
}

class _NearbyDeviceRow extends StatelessWidget {
  const _NearbyDeviceRow({
    required this.device,
    required this.subtitle,
    required this.enabled,
    required this.onTap,
  });

  final NearbyDiscoveredDevice device;
  final String subtitle;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Material(
      color: MoxtonColors.surfaceRaised,
      borderRadius: BorderRadius.circular(MoxtonRadius.control),
      child: InkWell(
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        onTap: enabled ? onTap : null,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: MoxtonSpacing.tight,
              vertical: MoxtonSpacing.iconGap,
            ),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(MoxtonRadius.control),
              border: Border.all(color: MoxtonColors.border),
            ),
            child: Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: MoxtonColors.accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(MoxtonRadius.control),
                  ),
                  child: Icon(
                    device.productType == DeviceProductType.woolAnalyzer
                        ? Icons.sensors_outlined
                        : Icons.filter_center_focus_outlined,
                    size: MoxtonIconSize.regular,
                    color: MoxtonColors.accentBright,
                  ),
                ),
                const SizedBox(width: MoxtonSpacing.tight),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        device.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.titleSmall,
                      ),
                      Text(
                        '$subtitle · ${device.rssi} dBm',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: text.labelSmall?.copyWith(
                          fontFeatures: MoxtonType.figures,
                        ),
                      ),
                    ],
                  ),
                ),
                const Icon(
                  Icons.chevron_right,
                  color: MoxtonColors.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

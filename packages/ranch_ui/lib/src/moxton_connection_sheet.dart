import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'moxton_components.dart';
import 'moxton_feedback.dart';
import 'moxton_haptics.dart';
import 'moxton_loading.dart';
import 'moxton_theme.dart';
import 'moxton_transitions.dart';
import 'ranch_strings.dart';

/// BLE + Wi-Fi 设备连接弹窗的状态机阶段（借鉴 OpenUI Shots 0910 状态骨架）。
enum MoxtonConnectionPhase {
  scanning,
  discovered,
  connecting,
  connected,
  failed,
}

/// 连接弹窗中展示的单个设备锚点信息。
class MoxtonConnectionDevice {
  const MoxtonConnectionDevice({
    required this.id,
    required this.name,
    required this.icon,
    this.subtitle,
    this.rssi,
    this.transportLabel,
  });

  final String id;
  final String name;
  final IconData icon;
  final String? subtitle;
  final int? rssi;
  final String? transportLabel;
}

/// 驱动 `MoxtonDeviceConnectionSurface` 与 `showMoxtonConnectionSheet` 的不可变状态快照。
class MoxtonConnectionSheetState {
  const MoxtonConnectionSheetState({
    required this.phase,
    required this.title,
    this.statusText,
    this.helperText,
    this.errorMessage,
    this.devices = const <MoxtonConnectionDevice>[],
    this.selectedDeviceId,
    this.progress,
    this.primaryActionLabel,
    this.secondaryActionLabel,
    this.canDismiss = true,
  });

  final MoxtonConnectionPhase phase;
  final String title;
  final String? statusText;
  final String? helperText;
  final String? errorMessage;
  final List<MoxtonConnectionDevice> devices;
  final String? selectedDeviceId;
  final double? progress;
  final String? primaryActionLabel;
  final String? secondaryActionLabel;
  final bool canDismiss;

  MoxtonConnectionDevice? get activeDevice {
    if (devices.isEmpty) return null;
    if (selectedDeviceId != null) {
      for (final item in devices) {
        if (item.id == selectedDeviceId) return item;
      }
    }
    return devices.first;
  }

  MoxtonConnectionSheetState copyWith({
    MoxtonConnectionPhase? phase,
    String? title,
    String? statusText,
    bool clearStatusText = false,
    String? helperText,
    bool clearHelperText = false,
    String? errorMessage,
    bool clearErrorMessage = false,
    List<MoxtonConnectionDevice>? devices,
    String? selectedDeviceId,
    double? progress,
    bool clearProgress = false,
    String? primaryActionLabel,
    bool clearPrimaryActionLabel = false,
    String? secondaryActionLabel,
    bool clearSecondaryActionLabel = false,
    bool? canDismiss,
  }) => MoxtonConnectionSheetState(
    phase: phase ?? this.phase,
    title: title ?? this.title,
    statusText: clearStatusText ? null : (statusText ?? this.statusText),
    helperText: clearHelperText ? null : (helperText ?? this.helperText),
    errorMessage: clearErrorMessage
        ? null
        : (errorMessage ?? this.errorMessage),
    devices: devices ?? this.devices,
    selectedDeviceId: selectedDeviceId ?? this.selectedDeviceId,
    progress: clearProgress ? null : (progress ?? this.progress),
    primaryActionLabel: clearPrimaryActionLabel
        ? null
        : (primaryActionLabel ?? this.primaryActionLabel),
    secondaryActionLabel: clearSecondaryActionLabel
        ? null
        : (secondaryActionLabel ?? this.secondaryActionLabel),
    canDismiss: canDismiss ?? this.canDismiss,
  );
}

/// 炭黑底 + 克制品牌橙脉冲雷达，用于连接弹窗扫描态；减弱动画下退化为静态同心环。
class MoxtonPulseRadar extends StatefulWidget {
  const MoxtonPulseRadar({
    required this.active,
    this.centerIcon = Icons.sensors_outlined,
    this.size = 124,
    super.key,
  });

  final bool active;
  final IconData centerIcon;
  final double size;

  @override
  State<MoxtonPulseRadar> createState() => _MoxtonPulseRadarState();
}

class _MoxtonPulseRadarState extends State<MoxtonPulseRadar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant MoxtonPulseRadar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active) {
      _sync();
    }
  }

  void _sync() {
    final reduced =
        mounted && MediaQuery.maybeDisableAnimationsOf(context) == true;
    if (widget.active && !reduced) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else {
      if (_controller.isAnimating) {
        _controller.stop();
      }
      _controller.value = 0.34;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    return SizedBox.square(
      dimension: widget.size,
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _controller,
          builder: (context, child) => CustomPaint(
            painter: _PulseRadarPainter(
              progress: _controller.value,
              active: widget.active && !reduced,
            ),
            child: child,
          ),
          child: Center(
            child: Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(
                color: widget.active
                    ? MoxtonColors.surfaceSelected
                    : MoxtonColors.surface,
                shape: BoxShape.circle,
                border: Border.all(
                  color: widget.active
                      ? MoxtonColors.accentBright
                      : MoxtonColors.border,
                  width: 1.5,
                ),
              ),
              child: Icon(
                widget.centerIcon,
                size: MoxtonIconSize.prominent,
                color: widget.active
                    ? MoxtonColors.accentBright
                    : MoxtonColors.textSecondary,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _PulseRadarPainter extends CustomPainter {
  const _PulseRadarPainter({required this.progress, required this.active});

  final double progress;
  final bool active;

  static const _phases = <double>[0.0, 0.33, 0.66];

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final minRadius = size.shortestSide * 0.24;
    final maxRadius = size.shortestSide * 0.48;
    if (active) {
      for (final offset in _phases) {
        final t = (progress + offset) % 1.0;
        final eased = Curves.easeOut.transform(t);
        final radius = minRadius + (maxRadius - minRadius) * eased;
        final fade = math.pow(1.0 - t, 1.25).toDouble();
        canvas.drawCircle(
          center,
          radius,
          Paint()
            ..color = MoxtonColors.accent.withValues(alpha: 0.16 * fade)
            ..style = PaintingStyle.fill,
        );
        canvas.drawCircle(
          center,
          radius,
          Paint()
            ..color = MoxtonColors.accentBright.withValues(alpha: 0.42 * fade)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.2,
        );
      }
      return;
    }

    for (final frac in const [0.35, 0.72, 1.0]) {
      final radius = minRadius + (maxRadius - minRadius) * frac;
      canvas.drawCircle(
        center,
        radius,
        Paint()
          ..color = MoxtonColors.border.withValues(alpha: 0.65)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
    }
  }

  @override
  bool shouldRepaint(_PulseRadarPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.active != active;
}

/// 品牌橙脉冲连接进度条：支持确定百分比进度与平滑脉冲不定进度，减弱动画下静止显示。
class MoxtonPulseProgressRail extends StatefulWidget {
  const MoxtonPulseProgressRail({this.progress, this.active = true, super.key});

  final double? progress;
  final bool active;

  @override
  State<MoxtonPulseProgressRail> createState() =>
      _MoxtonPulseProgressRailState();
}

class _MoxtonPulseProgressRailState extends State<MoxtonPulseProgressRail>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1250),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant MoxtonPulseProgressRail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.active != widget.active ||
        oldWidget.progress != widget.progress) {
      _sync();
    }
  }

  void _sync() {
    final reduced =
        mounted && MediaQuery.maybeDisableAnimationsOf(context) == true;
    if (widget.active && !reduced) {
      if (!_controller.isAnimating) {
        _controller.repeat();
      }
    } else {
      if (_controller.isAnimating) {
        _controller.stop();
      }
      _controller.value = 0.5;
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduced = MediaQuery.disableAnimationsOf(context);
    final value = widget.progress?.clamp(0.0, 1.0);
    final semanticsValue = value == null ? null : '${(value * 100).round()}%';
    return Semantics(
      value: semanticsValue,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(MoxtonRadius.pill),
        child: SizedBox(
          height: 6,
          child: AnimatedBuilder(
            animation: _controller,
            builder: (context, _) => CustomPaint(
              painter: _OrangePulseRailPainter(
                progress: value,
                pulse: _controller.value,
                reduced: reduced || !widget.active,
              ),
              size: const Size(double.infinity, 6),
            ),
          ),
        ),
      ),
    );
  }
}

class _OrangePulseRailPainter extends CustomPainter {
  const _OrangePulseRailPainter({
    required this.progress,
    required this.pulse,
    required this.reduced,
  });

  final double? progress;
  final double pulse;
  final bool reduced;

  @override
  void paint(Canvas canvas, Size size) {
    final trackRRect = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(MoxtonRadius.pill),
    );
    canvas.drawRRect(trackRRect, Paint()..color = MoxtonColors.surface);

    if (progress != null) {
      final fillWidth = math.max(size.height, size.width * progress!);
      final fillRect = Rect.fromLTWH(0, 0, fillWidth, size.height);
      final fillRRect = RRect.fromRectAndRadius(
        fillRect,
        const Radius.circular(MoxtonRadius.pill),
      );
      canvas.drawRRect(fillRRect, Paint()..color = MoxtonColors.accent);
      if (!reduced && fillWidth > 16) {
        final highlightWidth = math.min(48.0, fillWidth * 0.45);
        final travel = fillWidth + highlightWidth;
        final left = -highlightWidth + travel * pulse;
        canvas.save();
        canvas.clipRRect(fillRRect);
        canvas.drawRect(
          Rect.fromLTWH(left, 0, highlightWidth, size.height),
          Paint()..color = MoxtonColors.accentBright.withValues(alpha: 0.72),
        );
        canvas.restore();
      }
      return;
    }

    if (reduced) {
      final staticRect = Rect.fromLTWH(
        size.width * 0.25,
        0,
        size.width * 0.5,
        size.height,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          staticRect,
          const Radius.circular(MoxtonRadius.pill),
        ),
        Paint()..color = MoxtonColors.accentBright,
      );
      return;
    }

    final barWidth = size.width * 0.34;
    final eased = Curves.easeInOutCubic.transform(pulse);
    final left = -barWidth + (size.width + barWidth) * eased;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(left, 0, barWidth, size.height),
        const Radius.circular(MoxtonRadius.pill),
      ),
      Paint()..color = MoxtonColors.accentBright,
    );
  }

  @override
  bool shouldRepaint(_OrangePulseRailPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.pulse != pulse ||
      oldDelegate.reduced != reduced;
}

/// 测毛仪 / 数羊仪通用的 BLE+Wi-Fi 连接状态面板骨架：
/// 扫描雷达 → 发现设备平滑切设备卡 → 底部品牌橙脉冲进度 → 连接成功或失败回退状态机。
class MoxtonDeviceConnectionSurface extends StatelessWidget {
  const MoxtonDeviceConnectionSurface({
    required this.state,
    this.onSelectDevice,
    this.onPrimaryAction,
    this.onSecondaryAction,
    this.radarIcon = Icons.sensors_outlined,
    this.compact = false,
    this.elevatedContainer = false,
    super.key,
  });

  final MoxtonConnectionSheetState state;
  final ValueChanged<MoxtonConnectionDevice>? onSelectDevice;
  final VoidCallback? onPrimaryAction;
  final VoidCallback? onSecondaryAction;
  final IconData radarIcon;
  final bool compact;
  final bool elevatedContainer;

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    final text = Theme.of(context).textTheme;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final duration = moxtonDuration(context);
    final activeDevice = state.activeDevice;

    final (phaseKey, phaseColor, phaseIcon) = switch (state.phase) {
      MoxtonConnectionPhase.scanning => (
        'connectionPhaseScanning',
        MoxtonColors.accentBright,
        Icons.radar_outlined,
      ),
      MoxtonConnectionPhase.discovered => (
        'connectionPhaseDiscovered',
        MoxtonColors.accentBright,
        Icons.devices_other_outlined,
      ),
      MoxtonConnectionPhase.connecting => (
        'connectionPhaseConnecting',
        MoxtonColors.accentBright,
        Icons.sync_rounded,
      ),
      MoxtonConnectionPhase.connected => (
        'connectionPhaseConnected',
        MoxtonColors.success,
        Icons.check_circle_outline,
      ),
      MoxtonConnectionPhase.failed => (
        'connectionPhaseFailed',
        MoxtonColors.error,
        Icons.error_outline,
      ),
    };

    final body = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MoxtonAdaptiveHeader(
          title: Text(
            state.title,
            style: compact ? text.titleMedium : text.titleLarge,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          status: MoxtonStatusBadge(
            label: strings.text(phaseKey),
            color: phaseColor,
            icon: phaseIcon,
          ),
        ),
        SizedBox(height: compact ? MoxtonSpacing.tight : MoxtonSpacing.regular),
        Builder(
          builder: (context) {
            final stageChild = _buildStageVisual(
              context,
              strings: strings,
              activeDevice: activeDevice,
            );
            if (reduced) return stageChild;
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
                    child: ScaleTransition(scale: scale, child: child),
                  );
                },
                layoutBuilder: (currentChild, previousChildren) => Stack(
                  alignment: Alignment.topCenter,
                  children: [
                    for (final previous in previousChildren)
                      IgnorePointer(child: ExcludeSemantics(child: previous)),
                    ?currentChild,
                  ],
                ),
                child: stageChild,
              ),
            );
          },
        ),
        SizedBox(height: compact ? MoxtonSpacing.tight : MoxtonSpacing.regular),
        _buildBottomZone(context, strings: strings),
      ],
    );

    if (!elevatedContainer) return body;
    return Material(
      color: MoxtonColors.surfaceRaised,
      shape: const RoundedRectangleBorder(
        side: BorderSide(color: MoxtonColors.border),
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(MoxtonRadius.large),
        ),
      ),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          MoxtonSpacing.page,
          compact ? MoxtonSpacing.tight : MoxtonSpacing.regular,
          MoxtonSpacing.page,
          compact ? MoxtonSpacing.tight : MoxtonSpacing.regular,
        ),
        child: body,
      ),
    );
  }

  Widget _buildStageVisual(
    BuildContext context, {
    required RanchStrings strings,
    required MoxtonConnectionDevice? activeDevice,
  }) {
    final text = Theme.of(context).textTheme;
    final showRadar =
        state.phase == MoxtonConnectionPhase.scanning && activeDevice == null;
    if (showRadar) {
      return Column(
        key: const ValueKey('stage-radar'),
        mainAxisSize: MainAxisSize.min,
        children: [
          Center(
            child: MoxtonPulseRadar(
              active: true,
              centerIcon: radarIcon,
              size: compact ? 88 : 124,
            ),
          ),
          if (state.helperText != null && state.helperText!.isNotEmpty) ...[
            const SizedBox(height: MoxtonSpacing.tight),
            Text(
              state.helperText!,
              textAlign: TextAlign.center,
              style: text.bodyMedium,
            ),
          ],
        ],
      );
    }

    if (state.phase == MoxtonConnectionPhase.discovered &&
        state.devices.length > 1) {
      return Column(
        key: ValueKey('stage-list-${state.devices.length}'),
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final device in state.devices)
            Padding(
              padding: const EdgeInsets.only(bottom: MoxtonSpacing.iconGap),
              child: _ConnectionDeviceCard(
                device: device,
                selected: device.id == activeDevice?.id,
                phase: state.phase,
                strings: strings,
                onTap: onSelectDevice == null
                    ? null
                    : () {
                        MoxtonHaptics.selection();
                        onSelectDevice!(device);
                      },
              ),
            ),
        ],
      );
    }

    if (activeDevice != null) {
      return _ConnectionDeviceCard(
        key: ValueKey('stage-card-${activeDevice.id}'),
        device: activeDevice,
        selected:
            state.phase == MoxtonConnectionPhase.connecting ||
            state.phase == MoxtonConnectionPhase.connected,
        phase: state.phase,
        strings: strings,
        onTap:
            state.phase == MoxtonConnectionPhase.discovered &&
                onSelectDevice != null
            ? () {
                MoxtonHaptics.selection();
                onSelectDevice!(activeDevice);
              }
            : null,
      );
    }

    return MoxtonCard(
      key: const ValueKey('stage-fallback'),
      backgroundColor: MoxtonColors.surface,
      borderColor: state.phase == MoxtonConnectionPhase.failed
          ? MoxtonColors.error.withValues(alpha: 0.45)
          : MoxtonColors.border,
      child: Row(
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              color: state.phase == MoxtonConnectionPhase.failed
                  ? MoxtonColors.error.withValues(alpha: 0.14)
                  : MoxtonColors.surfaceRaised,
              borderRadius: BorderRadius.circular(MoxtonRadius.control),
            ),
            child: Icon(
              state.phase == MoxtonConnectionPhase.failed
                  ? Icons.link_off_rounded
                  : radarIcon,
              color: state.phase == MoxtonConnectionPhase.failed
                  ? MoxtonColors.error
                  : MoxtonColors.textSecondary,
              size: MoxtonIconSize.prominent,
            ),
          ),
          const SizedBox(width: MoxtonSpacing.tight),
          Expanded(
            child: Text(
              state.helperText ??
                  state.statusText ??
                  strings.text('connectionPhaseFailed'),
              style: text.bodyMedium?.copyWith(color: MoxtonColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBottomZone(
    BuildContext context, {
    required RanchStrings strings,
  }) {
    final text = Theme.of(context).textTheme;
    switch (state.phase) {
      case MoxtonConnectionPhase.scanning:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const MoxtonPulseProgressRail(active: true),
            if (state.statusText != null && state.statusText!.isNotEmpty) ...[
              const SizedBox(height: MoxtonSpacing.iconGap),
              Semantics(
                liveRegion: true,
                child: Text(
                  state.statusText!,
                  textAlign: TextAlign.center,
                  style: text.bodySmall?.copyWith(
                    color: MoxtonColors.accentBright,
                  ),
                ),
              ),
            ],
            if (state.secondaryActionLabel != null &&
                onSecondaryAction != null) ...[
              const SizedBox(height: MoxtonSpacing.tight),
              OutlinedButton(
                onPressed: onSecondaryAction,
                child: Text(state.secondaryActionLabel!),
              ),
            ],
          ],
        );

      case MoxtonConnectionPhase.discovered:
        return _AdaptiveActionPair(
          primaryLabel:
              state.primaryActionLabel ??
              strings.text('connectionActionConnect'),
          onPrimary: onPrimaryAction,
          secondaryLabel: state.secondaryActionLabel,
          onSecondary: onSecondaryAction,
        );

      case MoxtonConnectionPhase.connecting:
        final percent = state.progress == null
            ? null
            : (state.progress!.clamp(0.0, 1.0) * 100).round();
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MoxtonPulseProgressRail(progress: state.progress, active: true),
            const SizedBox(height: MoxtonSpacing.iconGap),
            Row(
              children: [
                const MoxtonSpinner(size: 16),
                const SizedBox(width: MoxtonSpacing.iconGap),
                Expanded(
                  child: Semantics(
                    liveRegion: true,
                    child: Text(
                      state.statusText ??
                          strings.text('connectionPhaseConnecting'),
                      style: text.bodySmall?.copyWith(
                        color: MoxtonColors.textPrimary,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                if (percent != null) ...[
                  const SizedBox(width: MoxtonSpacing.iconGap),
                  Text(
                    strings.text('progressPercent', {'percent': percent}),
                    style: text.labelMedium?.copyWith(
                      color: MoxtonColors.accentBright,
                      fontFeatures: MoxtonType.figures,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ],
              ],
            ),
            if (state.secondaryActionLabel != null &&
                onSecondaryAction != null) ...[
              const SizedBox(height: MoxtonSpacing.tight),
              OutlinedButton(
                onPressed: onSecondaryAction,
                child: Text(state.secondaryActionLabel!),
              ),
            ],
          ],
        );

      case MoxtonConnectionPhase.connected:
        return Semantics(
          liveRegion: true,
          child: Container(
            padding: const EdgeInsets.symmetric(
              horizontal: MoxtonSpacing.tight,
              vertical: MoxtonSpacing.tight,
            ),
            decoration: BoxDecoration(
              color: MoxtonColors.success.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(MoxtonRadius.control),
              border: Border.all(
                color: MoxtonColors.success.withValues(alpha: 0.36),
              ),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.check_circle_outline,
                  color: MoxtonColors.success,
                  size: MoxtonIconSize.regular,
                ),
                const SizedBox(width: MoxtonSpacing.iconGap),
                Expanded(
                  child: Text(
                    state.statusText ??
                        strings.text('connectionPhaseConnected'),
                    style: text.bodyMedium?.copyWith(
                      color: MoxtonColors.textPrimary,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
          ),
        );

      case MoxtonConnectionPhase.failed:
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MoxtonInlineAlert(
              type: MoxtonAlertType.error,
              message:
                  state.errorMessage ?? strings.text('connectionPhaseFailed'),
            ),
            if (onPrimaryAction != null || onSecondaryAction != null) ...[
              const SizedBox(height: MoxtonSpacing.tight),
              _AdaptiveActionPair(
                primaryLabel:
                    state.primaryActionLabel ??
                    strings.text('connectionActionRetry'),
                onPrimary: onPrimaryAction,
                secondaryLabel: state.secondaryActionLabel,
                onSecondary: onSecondaryAction,
              ),
            ],
          ],
        );
    }
  }
}

class _ConnectionDeviceCard extends StatelessWidget {
  const _ConnectionDeviceCard({
    required this.device,
    required this.selected,
    required this.phase,
    required this.strings,
    this.onTap,
    super.key,
  });

  final MoxtonConnectionDevice device;
  final bool selected;
  final MoxtonConnectionPhase phase;
  final RanchStrings strings;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    final borderColor = switch (phase) {
      MoxtonConnectionPhase.failed => MoxtonColors.error.withValues(alpha: 0.5),
      MoxtonConnectionPhase.connected => MoxtonColors.success.withValues(
        alpha: 0.65,
      ),
      _ when selected => MoxtonColors.accent,
      _ => MoxtonColors.border,
    };
    return MoxtonCard(
      backgroundColor: selected
          ? MoxtonColors.surfaceSelected
          : MoxtonColors.surface,
      borderColor: borderColor,
      borderRadius: MoxtonRadius.card,
      padding: MoxtonSpacing.cardPadding,
      onTap: onTap,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        child: Row(
          children: [
            Container(
              width: 48,
              height: 48,
              decoration: BoxDecoration(
                color: selected
                    ? MoxtonColors.accent.withValues(alpha: 0.16)
                    : MoxtonColors.surfaceRaised,
                borderRadius: BorderRadius.circular(MoxtonRadius.control),
                border: Border.all(
                  color: selected ? MoxtonColors.accent : MoxtonColors.border,
                ),
              ),
              child: Icon(
                device.icon,
                color: selected
                    ? MoxtonColors.accentBright
                    : MoxtonColors.textPrimary,
                size: MoxtonIconSize.prominent,
              ),
            ),
            const SizedBox(width: MoxtonSpacing.tight),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    device.name,
                    style: text.titleMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  if (device.subtitle != null &&
                      device.subtitle!.isNotEmpty) ...[
                    const SizedBox(height: MoxtonSpacing.inline),
                    Text(
                      device.subtitle!,
                      style: text.bodySmall?.copyWith(
                        fontFeatures: MoxtonType.figures,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                  if (device.transportLabel != null || device.rssi != null) ...[
                    const SizedBox(height: MoxtonSpacing.iconGap),
                    Wrap(
                      spacing: MoxtonSpacing.iconGap,
                      runSpacing: MoxtonSpacing.inline,
                      children: [
                        if (device.transportLabel != null)
                          _MetaPill(label: device.transportLabel!),
                        if (device.rssi != null)
                          _MetaPill(
                            label: strings.text('connectionSignalDbm', {
                              'rssi': device.rssi!,
                            }),
                          ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            if (onTap != null) ...[
              const SizedBox(width: MoxtonSpacing.inline),
              const Icon(
                Icons.chevron_right,
                color: MoxtonColors.textSecondary,
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _MetaPill extends StatelessWidget {
  const _MetaPill({required this.label});

  final String label;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(
      horizontal: MoxtonSpacing.iconGap,
      vertical: 2,
    ),
    decoration: BoxDecoration(
      color: MoxtonColors.surfaceRaised,
      borderRadius: BorderRadius.circular(MoxtonRadius.pill),
      border: Border.all(color: MoxtonColors.border),
    ),
    child: Text(
      label,
      style: Theme.of(
        context,
      ).textTheme.labelSmall?.copyWith(fontFeatures: MoxtonType.figures),
    ),
  );
}

class _AdaptiveActionPair extends StatelessWidget {
  const _AdaptiveActionPair({
    required this.primaryLabel,
    required this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
  });

  final String primaryLabel;
  final VoidCallback? onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;

  @override
  Widget build(BuildContext context) {
    final hasPrimary = onPrimary != null;
    final hasSecondary =
        secondaryLabel != null &&
        secondaryLabel!.isNotEmpty &&
        onSecondary != null;
    if (!hasPrimary && !hasSecondary) return const SizedBox.shrink();
    if (hasPrimary && !hasSecondary) {
      return FilledButton(onPressed: onPrimary, child: Text(primaryLabel));
    }
    if (!hasPrimary && hasSecondary) {
      return OutlinedButton(
        onPressed: onSecondary,
        child: Text(secondaryLabel!),
      );
    }
    return LayoutBuilder(
      builder: (context, constraints) {
        final stack =
            constraints.maxWidth < 320 ||
            MediaQuery.textScalerOf(context).scale(15) > 18.5;
        final secondaryBtn = OutlinedButton(
          onPressed: onSecondary,
          child: Text(
            secondaryLabel!,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
        final primaryBtn = FilledButton(
          onPressed: onPrimary,
          child: Text(
            primaryLabel,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        );
        if (stack) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              primaryBtn,
              const SizedBox(height: MoxtonSpacing.iconGap),
              secondaryBtn,
            ],
          );
        }
        return Row(
          children: [
            Expanded(child: secondaryBtn),
            const SizedBox(width: MoxtonSpacing.tight),
            Expanded(child: primaryBtn),
          ],
        );
      },
    );
  }
}

/// 以根导航底部弹层呈现连接状态机（保留键盘可见、焦点约束与关闭后焦点恢复）。
Future<T?> showMoxtonConnectionSheet<T>(
  BuildContext context, {
  required ValueListenable<MoxtonConnectionSheetState> stateListenable,
  ValueChanged<MoxtonConnectionDevice>? onSelectDevice,
  VoidCallback? onPrimaryAction,
  VoidCallback? onSecondaryAction,
  IconData radarIcon = Icons.sensors_outlined,
  bool isDismissible = true,
}) => showModalBottomSheet<T>(
  context: context,
  useRootNavigator: true,
  isScrollControlled: true,
  useSafeArea: true,
  isDismissible: isDismissible,
  enableDrag: isDismissible,
  showDragHandle: true,
  barrierColor: MoxtonColors.sheetBarrier,
  sheetAnimationStyle: AnimationStyle(
    duration: moxtonDuration(context),
    reverseDuration: moxtonDuration(context),
  ),
  shape: const RoundedRectangleBorder(
    side: BorderSide(color: MoxtonColors.border),
    borderRadius: BorderRadius.vertical(
      top: Radius.circular(MoxtonRadius.large),
    ),
  ),
  constraints: BoxConstraints(
    maxHeight: MediaQuery.sizeOf(context).height * 0.84,
    maxWidth: 640,
  ),
  builder: (sheetContext) => ValueListenableBuilder<MoxtonConnectionSheetState>(
    valueListenable: stateListenable,
    builder: (context, state, _) => PopScope(
      canPop: state.canDismiss,
      child: Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: SafeArea(
          top: false,
          minimum: const EdgeInsets.only(bottom: MoxtonSpacing.regular),
          child: SingleChildScrollView(
            padding: MoxtonSpacing.pageSides,
            child: MoxtonDeviceConnectionSurface(
              state: state,
              radarIcon: radarIcon,
              onSelectDevice: onSelectDevice,
              onPrimaryAction: onPrimaryAction,
              onSecondaryAction: onSecondaryAction,
            ),
          ),
        ),
      ),
    ),
  ),
);

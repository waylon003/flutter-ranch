import 'dart:async';
import 'package:flutter/material.dart';
import 'moxton_components.dart';
import 'moxton_theme.dart';
import 'moxton_transitions.dart';
import 'ranch_strings.dart';

enum MoxtonButtonVariant { primary, secondary, destructive, ghost }

class MoxtonSpinner extends StatelessWidget {
  const MoxtonSpinner({
    super.key,
    this.size = 18,
    this.color = MoxtonColors.accentBright,
    this.value,
  });
  final double size;
  final Color color;
  final double? value;
  @override
  Widget build(BuildContext context) => SizedBox.square(
    dimension: size,
    child: CircularProgressIndicator(
      strokeWidth: 2,
      color: color,
      value: value ?? (MediaQuery.disableAnimationsOf(context) ? .75 : null),
    ),
  );
}

class MoxtonButton extends StatelessWidget {
  const MoxtonButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.variant = MoxtonButtonVariant.primary,
    this.icon,
    this.loading = false,
    this.loadingLabel,
  });
  final String label;
  final String? loadingLabel;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool loading;
  final MoxtonButtonVariant variant;

  @override
  Widget build(BuildContext context) {
    final color = switch (variant) {
      MoxtonButtonVariant.secondary => MoxtonColors.textPrimary,
      MoxtonButtonVariant.ghost => MoxtonColors.accentBright,
      _ => MoxtonColors.accentOn,
    };
    final action = loading ? null : onPressed;
    // 两种文案一起参与测量，切换时保持完全相同的宽高。
    Widget face(bool busy, {bool measure = false}) {
      final text = busy ? loadingLabel : label;
      final hasIcon = busy || icon != null;
      return Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (hasIcon)
            busy
                ? (measure
                      ? const SizedBox.square(dimension: 18)
                      : MoxtonSpinner(color: color))
                : Icon(icon, size: 18),
          if (hasIcon && text != null)
            const SizedBox(width: MoxtonSpacing.iconGap),
          if (text != null)
            Flexible(
              child: measure
                  ? RichText(
                      textAlign: TextAlign.center,
                      textScaler: MediaQuery.textScalerOf(context),
                      text: TextSpan(
                        text: text,
                        style: DefaultTextStyle.of(context).style,
                      ),
                    )
                  : Text(text, textAlign: TextAlign.center),
            ),
        ],
      );
    }

    final child = Stack(
      alignment: Alignment.center,
      children: [
        ExcludeSemantics(
          child: Opacity(
            opacity: 0,
            child: Stack(
              children: [face(false, measure: true), face(true, measure: true)],
            ),
          ),
        ),
        AnimatedSwitcher(
          duration: moxtonDuration(context),
          switchInCurve: Curves.easeOutCubic,
          child: KeyedSubtree(
            key: ValueKey(loading),
            child: loading
                ? Semantics(
                    liveRegion: true,
                    label: loadingLabel ?? label,
                    excludeSemantics: true,
                    child: face(true),
                  )
                : face(false),
          ),
        ),
      ],
    );
    if (variant == MoxtonButtonVariant.secondary) {
      return OutlinedButton(onPressed: action, child: child);
    }
    if (variant == MoxtonButtonVariant.ghost) {
      return TextButton(onPressed: action, child: child);
    }
    final fill = variant == MoxtonButtonVariant.destructive
        ? MoxtonColors.error
        : MoxtonColors.accentBright;
    return FilledButton(
      onPressed: action,
      style: FilledButton.styleFrom(
        foregroundColor: color,
        backgroundColor: fill,
        disabledBackgroundColor: loading ? fill : null,
        disabledForegroundColor: loading ? color : null,
      ),
      child: child,
    );
  }
}

class MoxtonSkeletonBox extends StatefulWidget {
  const MoxtonSkeletonBox({
    super.key,
    this.width = double.infinity,
    this.height = 16,
    this.radius = MoxtonRadius.label,
  });
  final double width, height, radius;
  @override
  State<MoxtonSkeletonBox> createState() => _SkeletonState();
}

class _SkeletonState extends State<MoxtonSkeletonBox>
    with SingleTickerProviderStateMixin {
  late final _sweep = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1400),
  );
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _sweep.stop();
    } else if (!_sweep.isAnimating) {
      _sweep.repeat();
    }
  }

  @override
  void dispose() {
    _sweep.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: AnimatedBuilder(
      animation: _sweep,
      builder: (context, _) {
        final x = _sweep.value * 4 - 2;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.radius),
            color: MoxtonColors.surfaceRaised,
            gradient: MediaQuery.disableAnimationsOf(context)
                ? null
                : LinearGradient(
                    begin: Alignment(x - 1, -.2),
                    end: Alignment(x + 1, .2),
                    colors: const [
                      MoxtonColors.surface,
                      MoxtonColors.surfaceRaised,
                      MoxtonColors.shimmer,
                      MoxtonColors.surfaceRaised,
                      MoxtonColors.surface,
                    ],
                  ),
          ),
        );
      },
    ),
  );
}

class MoxtonSkeletonCard extends StatelessWidget {
  const MoxtonSkeletonCard({super.key});
  @override
  Widget build(BuildContext context) => const MoxtonCard(
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MoxtonSkeletonBox(width: 140, height: 20),
        SizedBox(height: 16),
        MoxtonSkeletonBox(),
        SizedBox(height: 12),
        FractionallySizedBox(widthFactor: .65, child: MoxtonSkeletonBox()),
      ],
    ),
  );
}

class MoxtonSkeletonList extends StatelessWidget {
  const MoxtonSkeletonList({super.key, this.count = 3});
  final int count;
  @override
  Widget build(BuildContext context) => SingleChildScrollView(
    physics: const NeverScrollableScrollPhysics(),
    child: Column(
      children: [
        for (var i = 0; i < count; i++)
          const Padding(
            padding: EdgeInsets.only(bottom: MoxtonSpacing.tight),
            child: MoxtonSkeletonCard(),
          ),
      ],
    ),
  );
}

/// 始终保留内容子树，进度条只覆盖顶部 2dp。
class MoxtonTopProgressBar extends StatelessWidget {
  const MoxtonTopProgressBar({
    super.key,
    required this.visible,
    this.child,
    this.value,
  });
  final bool visible;
  final Widget? child;
  final double? value;
  @override
  Widget build(BuildContext context) {
    final line = IgnorePointer(
      child: AnimatedOpacity(
        duration: moxtonDuration(context),
        curve: Curves.easeOutCubic,
        opacity: visible ? 1 : 0,
        child: SizedBox(
          height: 2,
          child: visible
              ? LinearProgressIndicator(
                  minHeight: 2,
                  color: MoxtonColors.accentBright,
                  value:
                      value ??
                      (MediaQuery.disableAnimationsOf(context) ? 0.5 : null),
                )
              : null,
        ),
      ),
    );
    if (child == null) return line;
    return Stack(
      fit: StackFit.passthrough,
      children: [
        child!,
        Positioned(top: 0, left: 0, right: 0, child: line),
      ],
    );
  }
}

class MoxtonLoadingOverlay extends StatelessWidget {
  const MoxtonLoadingOverlay({
    super.key,
    required this.message,
    this.progress,
    this.onCancel,
  });
  final String message;
  final double? progress;
  final VoidCallback? onCancel;
  @override
  Widget build(BuildContext context) => PopScope(
    canPop: false,
    child: Material(
      color: MoxtonColors.taskBarrier,
      child: Center(
        child: SingleChildScrollView(
          padding: MoxtonSpacing.pageSides,
          child: MoxtonCard(
            backgroundColor: MoxtonColors.surfaceRaised,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                MoxtonSpinner(size: 32, value: progress),
                const SizedBox(height: MoxtonSpacing.regular),
                Semantics(
                  liveRegion: true,
                  child: Text(
                    message,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                if (progress != null)
                  Text(
                    RanchStrings.of(context).text('progressPercent', {
                      'percent': (progress! * 100).round(),
                    }),
                  ),
                if (onCancel != null)
                  TextButton(
                    onPressed: onCancel,
                    child: Text(RanchStrings.of(context).text('cancel')),
                  ),
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

Future<T> runWithMoxtonLoading<T>(
  BuildContext context,
  String message,
  Future<T> Function() task, {
  VoidCallback? onCancel,
  ValueNotifier<double?>? progress,
}) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = RawDialogRoute<void>(
    barrierDismissible: false,
    barrierColor: Colors.transparent,
    transitionDuration: moxtonDuration(context),
    pageBuilder: (_, _, _) {
      Widget overlay(double? value) => MoxtonLoadingOverlay(
        message: message,
        progress: value,
        onCancel: onCancel,
      );
      return progress == null
          ? overlay(null)
          : ValueListenableBuilder<double?>(
              valueListenable: progress,
              builder: (_, value, _) => overlay(value),
            );
    },
  );
  unawaited(navigator.push(route));
  try {
    return await task();
  } finally {
    if (navigator.mounted && route.isActive) navigator.removeRoute(route);
  }
}

/// 容量、备份比例等确定数值，不参与页面忙碌态的布局。
class MoxtonMeter extends StatelessWidget {
  const MoxtonMeter({super.key, required this.value, required this.color});
  final double value;
  final Color color;
  @override
  Widget build(BuildContext context) => LinearProgressIndicator(
    value: value.clamp(0, 1),
    color: color,
    borderRadius: BorderRadius.circular(MoxtonRadius.pill),
  );
}

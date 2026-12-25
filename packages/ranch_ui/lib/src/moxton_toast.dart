import 'dart:async';

import 'package:flutter/material.dart';
import 'moxton_theme.dart';
import 'moxton_transitions.dart';

enum MoxtonToastType {
  info(MoxtonColors.info, Icons.info_outline),
  success(MoxtonColors.success, Icons.check_circle_outline),
  warning(MoxtonColors.warning, Icons.warning_amber_rounded),
  error(MoxtonColors.error, Icons.error_outline);

  const MoxtonToastType(this.color, this.icon);
  final Color color;
  final IconData icon;
}

class _TopToastEntry {
  const _TopToastEntry({
    required this.id,
    required this.message,
    required this.type,
  });

  final int id;
  final String message;
  final MoxtonToastType type;
}

/// 顶部胶囊轻提示控制器：随宿主生命周期自动释放定时器，避免测试或退页残留悬空 Timer。
class MoxtonTopToastController extends ChangeNotifier {
  _TopToastEntry? _current;
  Timer? _timer;
  int _seq = 0;

  String? get message => _current?.message;
  MoxtonToastType get type => _current?.type ?? MoxtonToastType.info;
  bool get visible => _current != null;

  void show(
    String message, {
    MoxtonToastType type = MoxtonToastType.success,
    Duration duration = const Duration(seconds: 2),
  }) {
    _timer?.cancel();
    _seq++;
    _current = _TopToastEntry(id: _seq, message: message, type: type);
    notifyListeners();
    if (duration > Duration.zero) {
      _timer = Timer(duration, dismiss);
    }
  }

  void dismiss() {
    _timer?.cancel();
    _timer = null;
    if (_current == null) return;
    _current = null;
    notifyListeners();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    super.dispose();
  }
}

/// 页面顶部轻提示浮层（用于 Shots 0381 任务快速右滑打卡完工反馈，支持减弱动画直接切换）。
class MoxtonTopToastHost extends StatelessWidget {
  const MoxtonTopToastHost({
    required this.controller,
    required this.child,
    super.key,
  });

  final MoxtonTopToastController controller;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        child,
        Positioned(
          top: MoxtonSpacing.tight,
          left: MoxtonSpacing.page,
          right: MoxtonSpacing.page,
          child: AnimatedBuilder(
            animation: controller,
            builder: (context, _) {
              final reduced = MediaQuery.disableAnimationsOf(context);
              final duration = reduced
                  ? Duration.zero
                  : const Duration(milliseconds: 180);
              final entry = controller._current;
              return IgnorePointer(
                ignoring: entry == null,
                child: AnimatedSwitcher(
                  duration: duration,
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeOutCubic,
                  transitionBuilder: (child, animation) {
                    if (reduced) return child;
                    return FadeTransition(
                      opacity: animation,
                      child: SlideTransition(
                        position: Tween<Offset>(
                          begin: const Offset(0, -0.2),
                          end: Offset.zero,
                        ).animate(animation),
                        child: child,
                      ),
                    );
                  },
                  child: entry == null
                      ? const SizedBox.shrink(key: ValueKey('top-toast-empty'))
                      : Align(
                          key: ValueKey(entry.id),
                          alignment: Alignment.topCenter,
                          child: Semantics(
                            liveRegion: true,
                            child: Material(
                              color: MoxtonColors.surfaceRaised,
                              elevation: 0,
                              shape: StadiumBorder(
                                side: BorderSide(
                                  color: entry.type.color.withValues(
                                    alpha: 0.55,
                                  ),
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: MoxtonSpacing.regular,
                                  vertical: MoxtonSpacing.tight,
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      entry.type.icon,
                                      size: MoxtonIconSize.small,
                                      color: entry.type.color,
                                    ),
                                    const SizedBox(
                                      width: MoxtonSpacing.iconGap,
                                    ),
                                    Flexible(
                                      child: Text(
                                        entry.message,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(context)
                                            .textTheme
                                            .bodyMedium
                                            ?.copyWith(
                                              color: MoxtonColors.textPrimary,
                                              fontWeight: FontWeight.w500,
                                            ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

void showMoxtonToast(
  BuildContext context,
  String message, {
  MoxtonToastType type = MoxtonToastType.info,
  String? actionLabel,
  VoidCallback? onAction,
  Duration duration = const Duration(seconds: 3),
}) {
  final messenger = ScaffoldMessenger.of(context);
  final time = moxtonDuration(context);
  messenger.clearSnackBars();
  messenger.removeCurrentSnackBar();
  messenger.showSnackBar(
    SnackBar(
      duration: duration,
      behavior: SnackBarBehavior.floating,
      margin: const EdgeInsets.all(MoxtonSpacing.regular),
      backgroundColor: MoxtonColors.surfaceRaised,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        side: BorderSide(color: type.color.withValues(alpha: .36)),
      ),
      content: Row(
        children: [
          Icon(type.icon, size: 18, color: type.color),
          const SizedBox(width: MoxtonSpacing.iconGap),
          Expanded(
            child: Text(
              message,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: MoxtonColors.textPrimary),
            ),
          ),
        ],
      ),
      action: actionLabel != null && onAction != null
          ? SnackBarAction(label: actionLabel, onPressed: onAction)
          : null,
    ),
    snackBarAnimationStyle: AnimationStyle(
      duration: time,
      reverseDuration: time,
    ),
  );
}

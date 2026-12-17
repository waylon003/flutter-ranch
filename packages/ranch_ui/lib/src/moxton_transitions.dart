import 'package:flutter/material.dart';

Duration moxtonDuration(BuildContext context) =>
    MediaQuery.disableAnimationsOf(context)
    ? Duration.zero
    : const Duration(milliseconds: 200);

class MoxtonPageRoute<T> extends MaterialPageRoute<T> {
  MoxtonPageRoute({
    required super.builder,
    super.settings,
    super.fullscreenDialog,
  });
}

class MoxtonTransitions extends PageTransitionsBuilder {
  const MoxtonTransitions();
  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);
  @override
  Duration get reverseTransitionDuration => transitionDuration;

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    final eased = animation.drive(CurveTween(curve: Curves.easeOutCubic));
    return FadeTransition(
      opacity: eased,
      child: SlideTransition(
        position: Tween(
          begin: const Offset(.06, 0),
          end: Offset.zero,
        ).animate(eased),
        child: child,
      ),
    );
  }
}

import 'package:flutter/material.dart';

import 'moxton_theme.dart';

/// 第三方登录品牌矢量 Logo（Google 标准四色 G / Apple 标准矢量苹果图标）。
class MoxtonSocialLogo extends StatelessWidget {
  const MoxtonSocialLogo({
    required this.provider,
    this.size = 19,
    this.appleColor = MoxtonColors.textPrimary,
    super.key,
  });

  final String provider;
  final double size;
  final Color appleColor;

  @override
  Widget build(BuildContext context) {
    if (provider == 'apple') {
      return MoxtonAppleLogo(size: size, color: appleColor);
    }
    return MoxtonGoogleLogo(size: size);
  }
}

/// Google 官方标准四色 G 矢量图标（24x24 精确贝塞尔路径）。
class MoxtonGoogleLogo extends StatelessWidget {
  const MoxtonGoogleLogo({this.size = 19, super.key});

  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    excludeSemantics: true,
    child: SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _GoogleLogoPainter()),
    ),
  );
}

class _GoogleLogoPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 24.0;
    final sy = size.height / 24.0;

    Path scaled(
      Path Function(double Function(double) x, double Function(double) y) build,
    ) => build((v) => v * sx, (v) => v * sy);

    final blue = scaled(
      (x, y) => Path()
        ..moveTo(x(22.56), y(12.25))
        ..cubicTo(x(22.56), y(11.47), x(22.49), y(10.72), x(22.36), y(10.0))
        ..lineTo(x(12.0), y(10.0))
        ..lineTo(x(12.0), y(14.26))
        ..lineTo(x(17.92), y(14.26))
        ..cubicTo(x(17.66), y(15.63), x(16.88), y(16.79), x(15.71), y(17.57))
        ..lineTo(x(15.71), y(20.34))
        ..lineTo(x(19.28), y(20.34))
        ..cubicTo(x(21.36), y(18.42), x(22.56), y(15.60), x(22.56), y(12.25))
        ..close(),
    );

    final green = scaled(
      (x, y) => Path()
        ..moveTo(x(12.0), y(23.0))
        ..cubicTo(x(14.97), y(23.0), x(17.46), y(22.02), x(19.28), y(20.34))
        ..lineTo(x(15.71), y(17.57))
        ..cubicTo(x(14.73), y(18.23), x(13.48), y(18.63), x(12.0), y(18.63))
        ..cubicTo(x(9.14), y(18.63), x(6.71), y(16.70), x(5.84), y(14.10))
        ..lineTo(x(2.18), y(14.10))
        ..lineTo(x(2.18), y(16.94))
        ..cubicTo(x(3.99), y(20.53), x(7.70), y(23.0), x(12.0), y(23.0))
        ..close(),
    );

    final yellow = scaled(
      (x, y) => Path()
        ..moveTo(x(5.84), y(14.09))
        ..cubicTo(x(5.62), y(13.43), x(5.49), y(12.73), x(5.49), y(12.0))
        ..cubicTo(x(5.49), y(11.27), x(5.62), y(10.57), x(5.84), y(9.91))
        ..lineTo(x(5.84), y(7.07))
        ..lineTo(x(2.18), y(7.07))
        ..cubicTo(x(1.43), y(8.55), x(1.0), y(10.22), x(1.0), y(12.0))
        ..cubicTo(x(1.0), y(13.78), x(1.43), y(15.45), x(2.18), y(16.93))
        ..lineTo(x(5.03), y(14.71))
        ..lineTo(x(5.84), y(14.09))
        ..close(),
    );

    final red = scaled(
      (x, y) => Path()
        ..moveTo(x(12.0), y(5.38))
        ..cubicTo(x(13.62), y(5.38), x(15.06), y(5.94), x(16.21), y(7.02))
        ..lineTo(x(19.36), y(3.87))
        ..cubicTo(x(17.45), y(2.09), x(14.97), y(1.0), x(12.0), y(1.0))
        ..cubicTo(x(7.70), y(1.0), x(3.99), y(3.47), x(2.18), y(7.07))
        ..lineTo(x(5.84), y(9.91))
        ..cubicTo(x(6.71), y(7.31), x(9.14), y(5.38), x(12.0), y(5.38))
        ..close(),
    );

    canvas.drawPath(blue, Paint()..color = const Color(0xFF4285F4));
    canvas.drawPath(green, Paint()..color = const Color(0xFF34A853));
    canvas.drawPath(yellow, Paint()..color = const Color(0xFFFBBC05));
    canvas.drawPath(red, Paint()..color = const Color(0xFFEA4335));
  }

  @override
  bool shouldRepaint(covariant _GoogleLogoPainter oldDelegate) => false;
}

/// Apple 标准矢量图标（24x24 精确贝塞尔路径）。
class MoxtonAppleLogo extends StatelessWidget {
  const MoxtonAppleLogo({
    this.size = 19,
    this.color = MoxtonColors.textPrimary,
    super.key,
  });

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) => Semantics(
    excludeSemantics: true,
    child: SizedBox.square(
      dimension: size,
      child: CustomPaint(painter: _AppleLogoPainter(color)),
    ),
  );
}

class _AppleLogoPainter extends CustomPainter {
  const _AppleLogoPainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final sx = size.width / 24.0;
    final sy = size.height / 24.0;
    double x(double v) => v * sx;
    double y(double v) => v * sy;

    final body = Path()
      ..moveTo(x(17.05), y(20.28))
      ..cubicTo(x(16.07), y(21.23), x(15.00), y(21.08), x(13.97), y(20.63))
      ..cubicTo(x(12.88), y(20.17), x(11.88), y(20.15), x(10.73), y(20.63))
      ..cubicTo(x(9.29), y(21.25), x(8.53), y(21.07), x(7.67), y(20.28))
      ..cubicTo(x(2.79), y(15.25), x(3.51), y(7.59), x(9.05), y(7.31))
      ..cubicTo(x(10.40), y(7.38), x(11.34), y(8.05), x(12.13), y(8.11))
      ..cubicTo(x(13.31), y(7.87), x(14.44), y(7.18), x(15.70), y(7.27))
      ..cubicTo(x(17.21), y(7.39), x(18.35), y(7.99), x(19.10), y(9.07))
      ..cubicTo(x(15.98), y(10.94), x(16.72), y(15.05), x(19.58), y(16.20))
      ..cubicTo(x(19.01), y(17.70), x(18.27), y(19.19), x(17.05), y(20.28))
      ..close();

    final leaf = Path()
      ..moveTo(x(12.03), y(7.25))
      ..cubicTo(x(11.88), y(5.02), x(13.69), y(3.18), x(15.77), y(3.00))
      ..cubicTo(x(16.06), y(5.58), x(13.43), y(7.50), x(12.03), y(7.25))
      ..close();

    final paint = Paint()..color = color;
    canvas.drawPath(body, paint);
    canvas.drawPath(leaf, paint);
  }

  @override
  bool shouldRepaint(covariant _AppleLogoPainter oldDelegate) =>
      oldDelegate.color != color;
}

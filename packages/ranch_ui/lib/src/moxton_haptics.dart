import 'package:flutter/services.dart';

abstract final class MoxtonHaptics {
  static Future<void> _send(Future<void> Function() vibrate) async {
    try {
      await vibrate();
    } on Exception {
      // 桌面或无触觉反馈的设备不影响业务操作。
    }
  }

  static Future<void> selection() => _send(HapticFeedback.selectionClick);
  static Future<void> light() => _send(HapticFeedback.lightImpact);
  static Future<void> medium() => _send(HapticFeedback.mediumImpact);
  static Future<void> warning() => _send(HapticFeedback.heavyImpact);
}

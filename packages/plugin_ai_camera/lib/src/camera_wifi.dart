import 'package:flutter/services.dart';

/// 封装 Android 10+ SoftAP 应用内直连与断开通道（对应原生 `CameraWifi.kt`）。
class CameraWifiChannel {
  const CameraWifiChannel({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel('moxton.counter/wifi');

  final MethodChannel _channel;

  Future<void> connectHotspot({
    required String ssid,
    required String psk,
    int timeoutSec = 25,
    String? expectedHost,
    int? expectedPort,
  }) async {
    await _channel.invokeMethod<dynamic>('connectHotspot', <String, dynamic>{
      'ssid': ssid,
      'psk': psk,
      'timeoutSec': timeoutSec,
      'expectedHost': expectedHost,
      'expectedPort': expectedPort,
    });
  }

  Future<void> disconnectHotspot() async {
    await _channel.invokeMethod<dynamic>('disconnectHotspot');
  }
}

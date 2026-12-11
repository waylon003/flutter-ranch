import 'dart:async';
import 'package:ranch_core/ranch_core.dart';

enum DeviceProductType {
  woolAnalyzer('wool_analyzer'),
  aiCamera('ai_camera'),
  rfidPrinter('rfid_printer');

  const DeviceProductType(this.wireValue);
  final String wireValue;
  static DeviceProductType? fromWire(String value) {
    for (final type in values) {
      if (type.wireValue == value) return type;
    }
    return null;
  }
}

enum DeviceConnectionMode { lan, ap, manual }

enum DeviceConnectionState {
  disconnected,
  connecting,
  ready,
  interrupted,
  failed,
}

class DeviceHotspot {
  const DeviceHotspot({required this.ssid, this.securityHint});
  final String ssid;
  final String? securityHint;
}

class DeviceConnectionTarget {
  const DeviceConnectionTarget({
    required this.productType,
    required this.localBaseUri,
    required this.mode,
    this.expectedDeviceSn,
    this.shortLivedToken,
    this.hotspot,
  });
  final DeviceProductType productType;
  final String? expectedDeviceSn;
  final Uri localBaseUri;
  final DeviceConnectionMode mode;
  final String? shortLivedToken;
  final DeviceHotspot? hotspot;
}

class DeviceIdentity {
  const DeviceIdentity({required this.productType, required this.deviceSn});
  final DeviceProductType productType;
  final String deviceSn;
}

class DeviceConnectContext {
  const DeviceConnectContext({required this.scope, required this.role});
  final RanchScope scope;
  final String role;
}

class DeviceSession {
  DeviceSession({
    required this.id,
    required this.scope,
    required this.identity,
    required this.transport,
    DeviceConnectionState initialState = DeviceConnectionState.ready,
  }) : _state = initialState;
  final String id;
  final RanchScope scope;
  final DeviceIdentity identity;
  final DeviceLocalHttpClient transport;
  final Completer<void> _cancelled = Completer<void>();
  final StreamController<DeviceConnectionState> _states =
      StreamController.broadcast();
  DeviceConnectionState _state;
  DeviceConnectionState get state => _state;
  Stream<DeviceConnectionState> get states => _states.stream;
  Future<void> get cancelled => _cancelled.future;
  bool get isCancelled => _cancelled.isCompleted;
  void updateState(DeviceConnectionState next) {
    if (isCancelled || next == _state) return;
    _state = next;
    _states.add(next);
  }

  Future<void> close() async {
    if (isCancelled) return;
    _cancelled.complete();
    _state = DeviceConnectionState.disconnected;
    _states.add(_state);
    await _states.close();
    transport.close();
  }
}

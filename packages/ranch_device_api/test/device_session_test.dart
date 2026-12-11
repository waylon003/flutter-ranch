import 'package:flutter_test/flutter_test.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_device_api/ranch_device_api.dart';

void main() {
  test(
    'session transitions and cancellation are explicit and idempotent',
    () async {
      final origin = Uri.parse('http://10.42.0.1:8080');
      final target = DeviceConnectionTarget(
        productType: DeviceProductType.woolAnalyzer,
        localBaseUri: origin,
        mode: DeviceConnectionMode.ap,
        expectedDeviceSn: 'WA-007',
        hotspot: const DeviceHotspot(ssid: 'Moxton-007'),
      );
      expect(target.localBaseUri, origin);
      expect(DeviceProductType.fromWire('wool_analyzer'), target.productType);
      expect(DeviceProductType.fromWire('future_device'), isNull);
      final session = DeviceSession(
        id: 'session',
        scope: const RanchScope(userId: 'account', ranchId: 'ranch'),
        identity: const DeviceIdentity(
          productType: DeviceProductType.woolAnalyzer,
          deviceSn: 'WA-007',
        ),
        transport: DeviceLocalHttpClient(origin),
      );
      expect(session.state, DeviceConnectionState.ready);
      final states = session.states.toList();
      session.updateState(DeviceConnectionState.interrupted);
      await session.close();
      await session.close();
      expect(session.isCancelled, isTrue);
      expect(await states, [
        DeviceConnectionState.interrupted,
        DeviceConnectionState.disconnected,
      ]);
    },
  );
}

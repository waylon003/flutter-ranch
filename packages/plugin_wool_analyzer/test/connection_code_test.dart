import 'package:flutter_test/flutter_test.dart';
import 'package:plugin_wool_analyzer/plugin_wool_analyzer.dart';

void main() {
  test('hotspot codes without SSID allow the system settings fallback', () {
    final target = parseWoolConnectionCode(
      'http://10.42.0.1:8080/?mode=sync&sn=WA-007&token=${'x' * 32}&net=ap',
    );
    expect(target?.mode, DeviceConnectionMode.ap);
    expect(target?.hotspot, isNull);
  });

  test('parses LAN and hotspot QR codes without exposing their token', () {
    final lan = parseWoolConnectionCode(
      'http://192.168.1.40:8080/?mode=sync&sn=WA-007&token=${'x' * 32}',
    );
    expect(lan?.expectedDeviceSn, 'WA-007');
    expect(lan?.localBaseUri.toString(), 'http://192.168.1.40:8080');
    expect(lan?.mode, DeviceConnectionMode.lan);
    expect(lan.toString(), isNot(contains('x' * 32)));

    final hotspot = parseWoolConnectionCode(
      'http://10.42.0.1:8080/?mode=sync&sn=WA-007&token=${'y' * 32}&net=ap&ssid=Moxton-007',
    );
    expect(hotspot?.mode, DeviceConnectionMode.ap);
    expect(hotspot?.hotspot?.ssid, 'Moxton-007');
  });

  test(
    'rejects unsafe hosts, ports, paths and unauthenticated legacy QR codes',
    () {
      for (final code in [
        'http://8.8.8.8:8080/?mode=sync&sn=WA-007&token=${'x' * 32}',
        'http://127.0.0.1:8080/?mode=sync&sn=WA-007&token=${'x' * 32}',
        'http://192.168.1.40:80/?mode=sync&sn=WA-007&token=${'x' * 32}',
        'http://user@192.168.1.40:8080/?mode=sync&sn=WA-007&token=${'x' * 32}',
        'http://192.168.1.40:8080/private?mode=sync&sn=WA-007&token=${'x' * 32}',
        'http://192.168.1.40:8080/?mode=sync&sn=WA-007',
        'http://192.168.1.40:8080/?mode=sync&sn=WA-007&token=${'x' * 32}&net=ap',
      ]) {
        expect(parseWoolConnectionCode(code), isNull, reason: code);
      }
    },
  );
}

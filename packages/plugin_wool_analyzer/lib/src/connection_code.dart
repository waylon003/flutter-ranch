import 'dart:convert';
import 'dart:io';

import 'package:ranch_device_api/ranch_device_api.dart';

DeviceConnectionTarget? parseWoolConnectionCode(String raw) {
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      uri.scheme != 'http' ||
      !uri.hasAuthority ||
      uri.userInfo.isNotEmpty ||
      uri.port != 8080 ||
      uri.path.isNotEmpty && uri.path != '/' ||
      uri.fragment.isNotEmpty) {
    return null;
  }
  final address = InternetAddress.tryParse(uri.host);
  if (address?.type != InternetAddressType.IPv4 || !_isPrivateIpv4(uri.host)) {
    return null;
  }
  final values = uri.queryParametersAll;
  const allowed = {'mode', 'sn', 'token', 'net', 'ssid'};
  if (values.keys.any((key) => !allowed.contains(key)) ||
      values.values.any((value) => value.length != 1)) {
    return null;
  }
  String? value(String key) => values[key]?.single;

  final modeValue = value('mode');
  final deviceSn = value('sn');
  final token = value('token');
  final network = value('net');
  final ssid = value('ssid');
  if (modeValue == null && values.isEmpty) {
    return DeviceConnectionTarget(
      productType: DeviceProductType.woolAnalyzer,
      localBaseUri: Uri(scheme: 'http', host: uri.host, port: 8080),
      mode: DeviceConnectionMode.manual,
    );
  }
  if (modeValue != 'sync' ||
      deviceSn == null ||
      deviceSn.isEmpty ||
      deviceSn.length > 128 ||
      token == null ||
      token.length < 32 ||
      token.length > 512 ||
      network != null && network != 'lan' && network != 'ap') {
    return null;
  }
  if (network == 'ap' &&
      (uri.host != '10.42.0.1' ||
          ssid != null && (ssid.isEmpty || utf8.encode(ssid).length > 32))) {
    return null;
  }
  if (network != 'ap' && ssid != null) return null;

  return DeviceConnectionTarget(
    productType: DeviceProductType.woolAnalyzer,
    expectedDeviceSn: deviceSn,
    localBaseUri: Uri(scheme: 'http', host: uri.host, port: 8080),
    mode: network == 'ap' ? DeviceConnectionMode.ap : DeviceConnectionMode.lan,
    shortLivedToken: token,
    hotspot: ssid == null ? null : DeviceHotspot(ssid: ssid),
  );
}

bool _isPrivateIpv4(String host) {
  final parts = host.split('.').map(int.tryParse).toList(growable: false);
  if (parts.length != 4 ||
      parts.any((part) => part == null || part < 0 || part > 255)) {
    return false;
  }
  return parts[0] == 10 ||
      parts[0] == 192 && parts[1] == 168 ||
      parts[0] == 172 && parts[1]! >= 16 && parts[1]! <= 31;
}

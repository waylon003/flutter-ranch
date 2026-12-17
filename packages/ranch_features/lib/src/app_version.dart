import 'package:flutter/services.dart';

/// 版本服务只约定 x.y.z 与 x.y.z+build。缺少可信版本时不能阻断本地工作。
bool requiresRanchUpdate({
  required String installed,
  required String latest,
  required bool forceUpdate,
}) {
  if (!forceUpdate) return false;
  final pattern = RegExp(r'^(\d+)\.(\d+)\.(\d+)(?:\+(\d+))?$');
  final current = pattern.firstMatch(installed.trim()),
      target = pattern.firstMatch(latest.trim());
  if (current == null || target == null) return false;
  for (var i = 1; i <= 4; i++) {
    final a = int.tryParse(current[i] ?? '0'),
        b = int.tryParse(target[i] ?? '0');
    if (a == null || b == null) return false;
    if (a != b) return a < b;
  }
  return false;
}

Future<String?> readInstalledVersion() async {
  const channel = MethodChannel('moxton.ranch/network_settings');
  try {
    final info = await channel.invokeMapMethod<String, String>(
      'installedVersion',
    );
    final version = info?['version'], build = info?['build'];
    if (version == null || version.isEmpty) return null;
    if (version.contains('+') || build == null || build.isEmpty) return version;
    return '$version+$build';
  } on Exception {
    return null;
  }
}

Future<Map<String, dynamic>> checkedRanchVersion(
  Map<String, dynamic> response,
) async {
  final latest = response['latest_version'];
  if (latest is! String || latest.isEmpty) throw const FormatException();
  final force = response['force_update'] == true;
  final installed = force ? await readInstalledVersion() : null;
  return {
    ...response,
    'force_update':
        installed != null &&
        requiresRanchUpdate(
          installed: installed,
          latest: latest,
          forceUpdate: force,
        ),
  };
}

import 'package:flutter/foundation.dart';
import 'package:ranch_core/ranch_core.dart';

const memberModules = ['iot', 'asset', 'task', 'finance'];
const memberLevels = ['none', 'read', 'operate', 'admin'];
typedef ModulePermissions = Map<String, dynamic>;

List<String> availableMemberLevels(ModulePermissions limit, String module) {
  final index = memberLevels.indexOf(
    limit[module]?['level'] as String? ?? 'none',
  );
  return memberLevels.take(index < 0 ? 1 : index + 1).toList();
}

ModulePermissions boundedPermissions(
  ModulePermissions requested,
  ModulePermissions limit,
) {
  final result = <String, dynamic>{};
  for (final key in memberModules) {
    final levels = availableMemberLevels(limit, key);
    final value = requested[key]?['level'] as String? ?? 'none';
    final level = levels.contains(value) ? value : levels.last;
    result[key] = <String, dynamic>{
      'level': level,
      if (key == 'task')
        'scope':
            limit[key]?['scope'] == 'all' && requested[key]?['scope'] == 'all'
            ? 'all'
            : 'assigned_only',
      if (key == 'finance')
        'sensitive':
            level != 'none' &&
            limit[key]?['sensitive'] == true &&
            requested[key]?['sensitive'] == true,
    };
  }
  return result;
}

ModulePermissions? permissionOverrides(
  RanchRole role,
  ModulePermissions perms,
) {
  final preset = defaultRanchPermissions(role);
  final changed = {
    for (final key in memberModules)
      if (!mapEquals(perms[key] as Map, preset[key] as Map)) key: perms[key],
  };
  return changed.isEmpty ? null : changed;
}

enum MemberStatus { joined, pending, expired }

MemberStatus memberStatus(Map<String, dynamic> member, DateTime now) {
  if (member['status'] == 'active') return MemberStatus.joined;
  final expiry = DateTime.tryParse(
    member['invitation_expires_at'] as String? ?? '',
  );
  return expiry != null && expiry.isAfter(now)
      ? MemberStatus.pending
      : MemberStatus.expired;
}

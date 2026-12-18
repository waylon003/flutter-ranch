import 'dart:convert';

import 'package:drift/drift.dart' show BooleanExpressionOperators, Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_device_api/ranch_device_api.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'identity_pages.dart';
import 'ranch_pages.dart';
import 'zone_repository.dart';

final _validSnPattern = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]{0,127}$');

/// 校验设备 SN 格式：1~128 位字母/数字及 `-` `_` `.`，拒绝空白与控制字符。
bool isValidDeviceSn(String value) => _validSnPattern.hasMatch(value);

/// 按常见机型前缀推断产品类型；未知前缀返回 null，由用户确认或默认测毛仪。
DeviceProductType? inferDeviceProductType(String sn) {
  final upper = sn.trim().toUpperCase();
  if (upper.startsWith('SC-') ||
      upper.startsWith('SC_') ||
      upper.startsWith('CAM-') ||
      upper.startsWith('CAM_') ||
      upper.startsWith('COUNTER')) {
    return DeviceProductType.aiCamera;
  }
  if (upper.startsWith('WA-') ||
      upper.startsWith('WA_') ||
      upper.startsWith('WOOL') ||
      upper.startsWith('MC-') ||
      upper.startsWith('MC_')) {
    return DeviceProductType.woolAnalyzer;
  }
  if (upper.startsWith('EP-') ||
      upper.startsWith('EP_') ||
      upper.startsWith('PR-') ||
      upper.startsWith('PR_') ||
      upper.startsWith('RFID') ||
      upper.startsWith('PRINT')) {
    return DeviceProductType.rfidPrinter;
  }
  return null;
}

DeviceProductType? _parseProductTypeValue(Object? raw) {
  if (raw is! String) return null;
  final value = raw.trim().toLowerCase();
  if (value.isEmpty) return null;
  if (value == 'wool_analyzer' ||
      value == 'wool' ||
      value == 'micrometer' ||
      value.contains('wool')) {
    return DeviceProductType.woolAnalyzer;
  }
  if (value == 'ai_camera' ||
      value == 'camera' ||
      value == 'sheep_counter' ||
      value == 'rv1126b-sheep' ||
      value == 'rv1126b-datacollector' ||
      value.contains('sheep')) {
    return DeviceProductType.aiCamera;
  }
  if (value == 'rfid_printer' ||
      value == 'printer' ||
      value == 'rfid' ||
      value.contains('print')) {
    return DeviceProductType.rfidPrinter;
  }
  return null;
}

class ParsedProductCode {
  const ParsedProductCode({
    required this.sn,
    this.productType,
    this.inferredType = false,
  });

  final String sn;
  final DeviceProductType? productType;
  final bool inferredType;
}

/// 兼容未来量产机身二维码／条码的多种承载格式：
/// 1) JSON（`{"sn":"WA-001","product_type":"wool_analyzer"}`）；
/// 2) URL / Scheme（`https://...?sn=WA-001&type=wool_analyzer`）；
/// 3) 前缀键值（`SN:WA-001`、`SN=SC-018;TYPE=ai_camera`）；
/// 4) 纯 SN 文本（`WA-001`、`SC-018`）。
ParsedProductCode? parseProductQrCode(String raw) {
  final text = raw.trim();
  if (text.isEmpty) return null;

  // 1. JSON 格式
  if (text.startsWith('{') && text.endsWith('}')) {
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map<String, dynamic>) {
        final snValue =
            decoded['device_sn'] ??
            decoded['sn'] ??
            decoded['serial'] ??
            decoded['serial_number'];
        if (snValue is String) {
          final sn = snValue.trim();
          if (isValidDeviceSn(sn)) {
            final explicit = _parseProductTypeValue(
              decoded['product_type'] ??
                  decoded['type'] ??
                  decoded['product'] ??
                  decoded['sku_id'] ??
                  decoded['sku'],
            );
            return ParsedProductCode(
              sn: sn,
              productType: explicit ?? inferDeviceProductType(sn),
              inferredType: explicit == null,
            );
          }
        }
      }
    } catch (_) {
      return null;
    }
    return null;
  }

  // 2. URL / Deep Link 格式
  if (text.contains('://')) {
    final uri = Uri.tryParse(text);
    if (uri == null) return null;
    final params = <String, String>{
      for (final entry in uri.queryParameters.entries)
        entry.key.toLowerCase(): entry.value.trim(),
    };
    final sn = params['device_sn'] ?? params['sn'] ?? params['serial'] ?? '';
    if (!isValidDeviceSn(sn)) return null;
    final explicit = _parseProductTypeValue(
      params['product_type'] ??
          params['type'] ??
          params['product'] ??
          params['sku_id'] ??
          params['sku'],
    );
    return ParsedProductCode(
      sn: sn,
      productType: explicit ?? inferDeviceProductType(sn),
      inferredType: explicit == null,
    );
  }

  // 3. 前缀键值格式（如 SN:WA-001 或 SN=WA-001;TYPE=wool_analyzer）
  final kvMatch = RegExp(
    r'(?:^|[;,\s&])(?:device_sn|sn|serial)\s*[:=]\s*([^\s;,&]+)',
    caseSensitive: false,
  ).firstMatch(text);
  if (kvMatch != null) {
    final sn = kvMatch.group(1)!.trim();
    if (!isValidDeviceSn(sn)) return null;
    final typeMatch = RegExp(
      r'(?:^|[;,\s&])(?:product_type|type|product|sku_id|sku)\s*[:=]\s*([^\s;,&]+)',
      caseSensitive: false,
    ).firstMatch(text);
    final explicit = _parseProductTypeValue(typeMatch?.group(1));
    return ParsedProductCode(
      sn: sn,
      productType: explicit ?? inferDeviceProductType(sn),
      inferredType: explicit == null,
    );
  }

  // 4. 纯 SN 字符串
  if (isValidDeviceSn(text)) {
    return ParsedProductCode(
      sn: text,
      productType: inferDeviceProductType(text),
      inferredType: true,
    );
  }
  return null;
}

const bool _defaultAllowDevDeviceMock =
    kDebugMode && bool.fromEnvironment('ALLOW_DEV_CLOUD_HTTP');

bool isMockDeviceId(String? id) =>
    kDebugMode && id != null && id.startsWith('mock-');

const _devMockDevicesCacheKey = 'dev:mock_devices';

/// 查找当前牧场已缓存的设备云端记录（debug 模式下兜底读取本地模拟设备）。
Future<Map<String, dynamic>?> findCachedDeviceRecord({
  required RanchDatabase database,
  required RanchScope scope,
  required String sn,
  String? productType,
}) async {
  bool matches(Map<String, dynamic> item) =>
      item['device_sn'] == sn &&
      (productType == null ||
          item['product_type'] == null ||
          item['product_type'] == productType);

  final cached = await database.readCloudCache(scope, 'cloud:devices');
  if (cached is List) {
    final hit = cached
        .whereType<Map<String, dynamic>>()
        .where(matches)
        .firstOrNull;
    if (hit != null) return hit;
  }
  if (kDebugMode) {
    final mocked = await database.readCloudCache(
      scope,
      _devMockDevicesCacheKey,
    );
    if (mocked is List) {
      return mocked
          .whereType<Map<String, dynamic>>()
          .where(matches)
          .firstOrNull;
    }
  }
  return null;
}

/// 按 SN 查询当前牧场本地缓存中的设备记录（忽略大小写差异前先做精确匹配）。
Future<LocalDevice?> findLocalDeviceBySn({
  required RanchDatabase database,
  required RanchScope scope,
  required String sn,
}) =>
    (database.select(database.localDevices)..where(
          (t) =>
              t.accountId.equals(scope.userId) &
              t.ranchId.equals(scope.ranchId) &
              t.status.isNotValue('unbound') &
              t.deviceSn.equals(sn),
        ))
        .getSingleOrNull();

/// 查询分区名称，无分区或未命中时返回 null。
Future<String?> findLocalZoneName({
  required RanchDatabase database,
  required RanchScope scope,
  required String? zoneId,
}) async {
  if (zoneId == null) return null;
  final row =
      await (database.select(database.localZones)..where(
            (z) =>
                z.accountId.equals(scope.userId) &
                z.ranchId.equals(scope.ranchId) &
                z.zoneId.equals(zoneId),
          ))
          .getSingleOrNull();
  return row?.name;
}

class DeviceBindResult {
  const DeviceBindResult({
    required this.device,
    required this.alreadyExisted,
    this.mocked = false,
  });

  final Map<String, dynamic> device;
  final bool alreadyExisted;
  final bool mocked;
}

/// 通过 SN 码直接将设备绑定到当前牧场云端并刷新本地设备缓存。
/// 在调试联调环境且后端尚未升级 SN 直绑接口（返回 400/422 缺少 claim_proof）时，
/// 仅在 debug 模式自动降级为本地模拟绑定，待 Codex 完成后端接口后自动走真实云端。
Future<DeviceBindResult> bindDeviceBySn({
  required RanchDatabase database,
  required CloudHttpClient client,
  required RanchScope scope,
  required String sn,
  required DeviceProductType productType,
  required String name,
  required String? zoneId,
  required bool isAuthorized,
  bool allowDevMock = _defaultAllowDevDeviceMock,
}) async {
  try {
    final response = await client.request(
      'POST',
      '/ranches/${scope.ranchId}/devices',
      scope: scope,
      body: {
        'device_sn': sn,
        'product_type': productType.wireValue,
        'name': name,
        'zone_id': zoneId,
      },
    );
    final device =
        jsonDecode(utf8.decode(response.bodyBytes)) as Map<String, dynamic>;
    final engine = CloudWoolSyncEngine(
      database: database,
      client: client,
      isAuthorized: (_) => isAuthorized,
    );
    await engine.refreshDevices(scope);
    await database.resumeCloudTasks(scope);
    return DeviceBindResult(
      device: device,
      alreadyExisted: response.statusCode == 200,
    );
  } on RanchFailure catch (e) {
    // 数羊仪可以控制实体设备，后端未确认归属时不能模拟绑定成功。
    if (productType == DeviceProductType.aiCamera ||
        !allowDevMock ||
        e.kind != FailureKind.validation) {
      rethrow;
    }
    return _bindMockDeviceLocally(
      database: database,
      scope: scope,
      sn: sn,
      productType: productType,
      name: name,
      zoneId: zoneId,
    );
  }
}

Future<DeviceBindResult> _bindMockDeviceLocally({
  required RanchDatabase database,
  required RanchScope scope,
  required String sn,
  required DeviceProductType productType,
  required String name,
  required String? zoneId,
}) async {
  final existing = await findCachedDeviceRecord(
    database: database,
    scope: scope,
    sn: sn,
  );
  if (existing != null) {
    if (existing['product_type'] != productType.wireValue) {
      throw const RanchFailure(
        FailureKind.conflict,
        code: 'DEVICE_CLAIM_CONFLICT',
      );
    }
    return DeviceBindResult(
      device: existing,
      alreadyExisted: true,
      mocked: isMockDeviceId(existing['id'] as String?),
    );
  }
  final cached = await database.readCloudCache(scope, 'cloud:devices');
  final devices = cached is List
      ? cached.whereType<Map<String, dynamic>>().toList()
      : <Map<String, dynamic>>[];
  final mockCached = await database.readCloudCache(
    scope,
    _devMockDevicesCacheKey,
  );
  final mockDevices = mockCached is List
      ? mockCached.whereType<Map<String, dynamic>>().toList()
      : <Map<String, dynamic>>[];
  final device = <String, dynamic>{
    'id': 'mock-${scope.ranchId}-${sn.toLowerCase()}',
    'ranch_id': scope.ranchId,
    'device_sn': sn,
    'product_type': productType.wireValue,
    'name': name,
    'zone_id': zoneId,
    'status': 'active',
  };
  await database.putCloudCache(scope, _devMockDevicesCacheKey, [
    ...mockDevices,
    device,
  ]);
  await database.cacheDevices(scope, [...devices, device]);
  return DeviceBindResult(device: device, alreadyExisted: false, mocked: true);
}

/// 调试模拟模式更新本地模拟设备的名称、分区或状态。
Future<void> updateMockDeviceLocally({
  required RanchDatabase database,
  required RanchScope scope,
  required String sn,
  String? name,
  Object? zoneId = _keepZone,
  String? status,
}) async {
  List<Map<String, dynamic>> patchList(Object? raw) {
    final items = raw is List
        ? raw.whereType<Map<String, dynamic>>().toList()
        : <Map<String, dynamic>>[];
    return [
      for (final d in items)
        if (d['device_sn'] == sn)
          {
            ...d,
            'name': ?name,
            if (zoneId != _keepZone) 'zone_id': zoneId as String?,
            'status': ?status,
          }
        else
          d,
    ];
  }

  final cached = await database.readCloudCache(scope, 'cloud:devices');
  await database.putCloudCache(scope, 'cloud:devices', patchList(cached));
  final mockCached = await database.readCloudCache(
    scope,
    _devMockDevicesCacheKey,
  );
  await database.putCloudCache(
    scope,
    _devMockDevicesCacheKey,
    patchList(mockCached),
  );
  await (database.update(database.localDevices)..where(
        (t) =>
            t.accountId.equals(scope.userId) &
            t.ranchId.equals(scope.ranchId) &
            t.deviceSn.equals(sn),
      ))
      .write(
        LocalDevicesCompanion(
          name: name == null ? const Value.absent() : Value(name),
          zoneId: zoneId == _keepZone
              ? const Value.absent()
              : Value(zoneId as String?),
          status: status == null ? const Value.absent() : Value(status),
          updatedAt: Value(DateTime.now().toUtc()),
        ),
      );
}

const Object _keepZone = Object();

/// 手动输入 SN 码（或由扫码回填）新增并关联设备到牧场分区。
class RanchAddDevicePage extends ConsumerStatefulWidget {
  const RanchAddDevicePage({
    required this.scope,
    this.initialSn,
    this.initialProductType,
    this.initialZoneId,
    this.onScanProductCode,
    this.onOpenBoundDevice,
    this.allowDevMock = _defaultAllowDevDeviceMock,
    super.key,
  });

  final RanchScope scope;
  final String? initialSn;
  final DeviceProductType? initialProductType;
  final String? initialZoneId;
  final Future<ParsedProductCode?> Function(BuildContext context)?
  onScanProductCode;
  final Future<void> Function(
    BuildContext context,
    Map<String, dynamic> device,
  )?
  onOpenBoundDevice;
  final bool allowDevMock;

  @override
  ConsumerState<RanchAddDevicePage> createState() => _RanchAddDevicePageState();
}

class _RanchAddDevicePageState extends ConsumerState<RanchAddDevicePage> {
  final _sn = TextEditingController();
  final _name = TextEditingController();
  late DeviceProductType _productType;
  bool _manualTypePicked = false;
  String? _zoneId;
  MoxtonFailureNotice? _error;
  bool _busy = false;
  List<LocalZone> _zones = [];

  bool get _allowed =>
      ref.read(ranchAuthSessionProvider)?.userId == widget.scope.userId &&
      ref
          .read(ranchMembershipsProvider)
          .any((m) => m.id == widget.scope.ranchId && m.role.canManageDevices);

  @override
  void initState() {
    super.initState();
    final initialSn = widget.initialSn?.trim() ?? '';
    _sn.text = initialSn;
    _productType =
        widget.initialProductType ??
        inferDeviceProductType(initialSn) ??
        DeviceProductType.woolAnalyzer;
    _manualTypePicked = widget.initialProductType != null;
    _zoneId = widget.initialZoneId;
    _loadZones();
  }

  @override
  void dispose() {
    _sn.dispose();
    _name.dispose();
    super.dispose();
  }

  Future<void> _loadZones() async {
    final db = ref.read(ranchDatabaseProvider);
    final rows =
        await (db.select(db.localZones)..where(
              (r) =>
                  r.accountId.equals(widget.scope.userId) &
                  r.ranchId.equals(widget.scope.ranchId),
            ))
            .get();
    final order = ref.read(ranchZoneOrderProvider(widget.scope));
    final ordered = orderLocalZones(rows, order);
    if (!mounted) return;
    setState(() {
      _zones = ordered;
      if (_zoneId != null && !_zones.any((z) => z.zoneId == _zoneId)) {
        _zoneId = null;
      }
    });
  }

  void _onSnChanged(String value) {
    if (_error != null) setState(() => _error = null);
    if (!_manualTypePicked) {
      final inferred = inferDeviceProductType(value);
      if (inferred != null && inferred != _productType) {
        setState(() => _productType = inferred);
      }
    }
  }

  Future<void> _scanToFill() async {
    final scan = widget.onScanProductCode;
    if (scan == null || _busy) return;
    final parsed = await scan(context);
    if (!mounted || parsed == null) return;
    setState(() {
      _sn.text = parsed.sn;
      _error = null;
      if (parsed.productType != null) {
        _productType = parsed.productType!;
        _manualTypePicked = !parsed.inferredType;
      }
    });
  }

  Future<void> _submit() async {
    final strings = RanchStrings.of(context);
    if (!_allowed) {
      setState(
        () =>
            _error = MoxtonFailureNotice(strings.text('addDeviceNoPermission')),
      );
      return;
    }
    final sn = _sn.text.trim();
    if (!isValidDeviceSn(sn)) {
      setState(
        () => _error = MoxtonFailureNotice(strings.text('addDeviceSnInvalid')),
      );
      return;
    }
    final name = _name.text.trim().isEmpty ? sn : _name.text.trim();
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final result = await bindDeviceBySn(
        database: ref.read(ranchDatabaseProvider),
        client: ref.read(cloudHttpClientProvider),
        scope: widget.scope,
        sn: sn,
        productType: _productType,
        name: name,
        zoneId: _zoneId,
        isAuthorized: _allowed && ref.read(ranchCloudAuthorizedProvider),
        allowDevMock: widget.allowDevMock,
      );
      if (!mounted) return;
      final openBound = widget.onOpenBoundDevice;
      if (openBound != null) {
        setState(() => _busy = false);
        final zoneName =
            _zones.where((z) => z.zoneId == _zoneId).firstOrNull?.name ??
            strings.text('noZone');
        final zoneColor = _zoneId != null
            ? MoxtonColors.zoneColor(_zoneId!, _zones.map((z) => z.zoneId))
            : null;
        final openNow = await showMoxtonSheet<bool>(context, (sheetContext) {
          final sheetStrings = RanchStrings.of(sheetContext);
          final text = Theme.of(sheetContext).textTheme;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: MoxtonColors.success.withValues(alpha: 0.16),
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.check_circle_outline,
                      color: MoxtonColors.success,
                      size: 26,
                    ),
                  ),
                  const SizedBox(width: MoxtonSpacing.tight),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          sheetStrings.text('addDeviceSuccessTitle'),
                          style: text.titleLarge,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          sheetStrings.text(
                            result.alreadyExisted
                                ? 'addDeviceAlreadyExists'
                                : result.mocked
                                ? 'addDeviceSuccessMock'
                                : 'addDeviceSuccess',
                          ),
                          style: text.bodySmall,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: MoxtonSpacing.regular),
              MoxtonCard(
                backgroundColor: MoxtonColors.surfaceRaised,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(name, style: text.titleMedium),
                    const SizedBox(height: MoxtonSpacing.inline),
                    Text(
                      sn,
                      style: text.bodySmall?.copyWith(
                        fontFeatures: MoxtonType.figures,
                      ),
                    ),
                    const SizedBox(height: MoxtonSpacing.iconGap),
                    Row(
                      children: [
                        if (zoneColor != null) ...[
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: zoneColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                        ],
                        Expanded(
                          child: Text(
                            zoneName,
                            style: text.labelSmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: MoxtonSpacing.regular),
              FilledButton(
                onPressed: () => Navigator.pop(sheetContext, true),
                child: Text(sheetStrings.text('addDeviceOpenNow')),
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              OutlinedButton(
                onPressed: () => Navigator.pop(sheetContext, false),
                child: Text(sheetStrings.text('addDeviceBackHome')),
              ),
            ],
          );
        });
        if (!mounted) return;
        if (openNow == true) {
          await openBound(context, result.device);
        }
        if (mounted) Navigator.of(context).pop(result.device);
        return;
      }
      showMoxtonToast(
        context,
        strings.text(
          result.alreadyExisted
              ? 'addDeviceAlreadyExists'
              : result.mocked
              ? 'addDeviceSuccessMock'
              : 'addDeviceSuccess',
        ),
        type: MoxtonToastType.success,
      );
      Navigator.of(context).pop(result.device);
    } on RanchFailure catch (e) {
      if (!mounted) return;
      setState(
        () => _error = e.code == 'DEVICE_CLAIM_CONFLICT'
            ? MoxtonFailureNotice(strings.text('addDeviceConflict'))
            : identityFailure(context, e),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _error = identityFailure(context, e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    final allowed = _allowed;
    return Scaffold(
      appBar: AppBar(
        title: Text(strings.text('addDevice')),
        actions: [
          if (widget.onScanProductCode != null)
            IconButton(
              tooltip: strings.text('addDeviceScanFill'),
              onPressed: _busy ? null : _scanToFill,
              icon: const Icon(Icons.qr_code_scanner),
            ),
        ],
      ),
      body: SafeArea(
        top: false,
        child: MoxtonTopProgressBar(
          visible: _busy,
          child: ListView(
            padding: MoxtonSpacing.pageInsets(context),
            children: [
              if (!allowed) ...[
                MoxtonCard(
                  backgroundColor: MoxtonColors.surfaceRaised,
                  child: Text(
                    strings.text('addDeviceNoPermission'),
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: MoxtonColors.warning,
                    ),
                  ),
                ),
                const SizedBox(height: MoxtonSpacing.regular),
              ],
              Text(
                strings.text('addDeviceType'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              for (final (type, icon, labelKey) in const [
                (
                  DeviceProductType.woolAnalyzer,
                  Icons.sensors_outlined,
                  'woolAnalyzer',
                ),
                (
                  DeviceProductType.aiCamera,
                  Icons.filter_center_focus_outlined,
                  'sheepCounter',
                ),
                (
                  DeviceProductType.rfidPrinter,
                  Icons.print_outlined,
                  'earTagPrinter',
                ),
              ]) ...[
                _ProductOptionCard(
                  icon: icon,
                  label: strings.text(labelKey),
                  selected: _productType == type,
                  enabled: allowed && !_busy,
                  onTap: () => setState(() {
                    _productType = type;
                    _manualTypePicked = true;
                    _error = null;
                  }),
                ),
                const SizedBox(height: MoxtonSpacing.iconGap),
              ],
              const SizedBox(height: MoxtonSpacing.tight),
              TextField(
                controller: _sn,
                enabled: allowed && !_busy,
                maxLength: 128,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                textInputAction: TextInputAction.next,
                onChanged: _onSnChanged,
                decoration: InputDecoration(
                  labelText: strings.text('addDeviceSn'),
                  hintText: strings.text('addDeviceSnHint'),
                  prefixIcon: const Icon(Icons.tag),
                  counterText: '',
                ),
              ),
              const SizedBox(height: MoxtonSpacing.regular),
              TextField(
                controller: _name,
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
                enabled: allowed && !_busy,
                maxLength: 100,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  labelText: strings.text('deviceName'),
                  hintText: strings.text('addDeviceNameHint'),
                  prefixIcon: const Icon(Icons.edit_outlined),
                  counterText: '',
                ),
              ),
              const SizedBox(height: MoxtonSpacing.regular),
              DropdownButtonFormField<String?>(
                key: ValueKey(
                  '${_zones.length}:${_zones.any((z) => z.zoneId == _zoneId) ? _zoneId : null}',
                ),
                isExpanded: true,
                initialValue: _zones.any((z) => z.zoneId == _zoneId)
                    ? _zoneId
                    : null,
                decoration: InputDecoration(
                  labelText: strings.text('deviceZone'),
                  prefixIcon: const Icon(Icons.map_outlined),
                ),
                items: [
                  DropdownMenuItem<String?>(
                    value: null,
                    child: Text(strings.text('noZone')),
                  ),
                  for (final z in _zones)
                    DropdownMenuItem<String?>(
                      value: z.zoneId,
                      child: Row(
                        children: [
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color: MoxtonColors.zoneColor(
                                z.zoneId,
                                _zones.map((e) => e.zoneId),
                              ),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              z.name,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
                onChanged: allowed && !_busy
                    ? (v) => setState(() {
                        _zoneId = v;
                        _error = null;
                      })
                    : null,
              ),
              MoxtonErrorBanner(
                notice: _error,
                onDismiss: () => setState(() => _error = null),
              ),
              const SizedBox(height: MoxtonSpacing.section),
              MoxtonButton(
                loading: _busy,
                onPressed: allowed && !_busy ? _submit : null,
                label: strings.text('addDeviceConfirm'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ProductOptionCard extends StatelessWidget {
  const _ProductOptionCard({
    required this.icon,
    required this.label,
    required this.selected,
    required this.enabled,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => MoxtonCard(
    onTap: enabled ? onTap : null,
    borderRadius: MoxtonRadius.control,
    backgroundColor: selected
        ? MoxtonColors.surfaceSelected
        : MoxtonColors.surface,
    borderColor: selected ? MoxtonColors.accent : MoxtonColors.border,
    padding: const EdgeInsets.symmetric(
      horizontal: MoxtonSpacing.card,
      vertical: MoxtonSpacing.iconGap,
    ),
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 32),
      child: Row(
        children: [
          Icon(
            icon,
            size: MoxtonIconSize.prominent,
            color: selected
                ? MoxtonColors.accentBright
                : MoxtonColors.textSecondary,
          ),
          const SizedBox(width: MoxtonSpacing.tight),
          Expanded(
            child: Text(
              label,
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                color: selected
                    ? MoxtonColors.accentBright
                    : MoxtonColors.textPrimary,
              ),
            ),
          ),
          if (selected)
            const Icon(
              Icons.check_circle,
              size: MoxtonIconSize.regular,
              color: MoxtonColors.accentBright,
            ),
        ],
      ),
    ),
  );
}

import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_device_api/ranch_device_api.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'device_binding.dart';
import 'device_management.dart';
import 'identity_pages.dart';
import 'ranch_pages.dart';

class HomeProduct {
  const HomeProduct({
    required this.labelKey,
    required this.icon,
    this.supportsManagement = false,
    required this.buildCard,
  });
  final String labelKey;
  final IconData icon;
  final bool supportsManagement;
  final Widget Function(
    LocalDevice device,
    String zone,
    bool large,
    VoidCallback options,
  )
  buildCard;
}

enum _Action { small, large, reorder, move, manage }

class HomeDeviceCards extends ConsumerStatefulWidget {
  const HomeDeviceCards({
    required this.scope,
    required this.devices,
    required this.products,
    required this.zones,
    required this.selectedZone,
    required this.canManage,
    this.selectedZones,
    this.zoneColors = const {},
    this.selectedSns = const {},
    this.onLongPressDevice,
    this.onToggleSelect,
    super.key,
  });
  final RanchScope scope;
  final List<LocalDevice> devices;
  final Map<String, HomeProduct> products;
  final List<LocalZone> zones;
  final String? selectedZone;
  final Set<String>? selectedZones;
  final bool canManage;
  final Map<String, Color> zoneColors;
  final Set<String> selectedSns;
  final ValueChanged<String>? onLongPressDevice;
  final ValueChanged<String>? onToggleSelect;

  @override
  ConsumerState<HomeDeviceCards> createState() => HomeDeviceCardsState();
}

class HomeDeviceCardsState extends ConsumerState<HomeDeviceCards> {
  List<String> _order = [];
  Set<String> _large = {};
  bool _saving = false;
  late Future<bool> _ready;

  String get _cacheKey => 'home.cards.v1.${widget.scope.ranchId}';

  @override
  void initState() {
    super.initState();
    _ready = _restore();
  }

  @override
  void didUpdateWidget(covariant HomeDeviceCards oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope) {
      _order = [];
      _large = {};
      _ready = _restore();
    }
  }

  Future<bool> _restore() async {
    final target = widget.scope;
    try {
      final data = await ref
          .read(ranchSecureTokenStoreProvider)
          .readCachedJson(target.userId, 'home.cards.v1.${target.ranchId}');
      if (mounted && target == widget.scope && data is Map) {
        final order = data['order'], large = data['large'];
        setState(() {
          if (order is List) {
            _order = order.whereType<String>().toSet().toList();
          }
          if (large is List) _large = large.whereType<String>().toSet();
        });
      }
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _save(List<String> order, Set<String> large) async {
    _saving = true;
    try {
      await ref.read(ranchSecureTokenStoreProvider).cacheJson(
        widget.scope.userId,
        _cacheKey,
        {'order': order, 'large': large.toList()},
      );
      if (mounted) {
        setState(() {
          _order = order;
          _large = large;
        });
      }
    } catch (_) {
      if (mounted) _message('homeLayoutError');
    } finally {
      _saving = false;
    }
  }

  void _message(String key, [Map<String, Object> args = const {}]) {
    showMoxtonToast(
      context,
      RanchStrings.of(context).text(key, args),
      type: key.endsWith('Error')
          ? MoxtonToastType.error
          : MoxtonToastType.info,
    );
  }

  Future<bool> _ensureLayoutReady() async {
    if (_saving) return false;
    final loaded = await _ready;
    if (!mounted) return false;
    if (!loaded) {
      _message('homeLayoutReadError');
      _ready = _restore();
      return false;
    }
    return true;
  }

  Future<void> toggleSizeFor(Set<String> sns) async {
    if (sns.isEmpty || !await _ensureLayoutReady()) return;
    final allLarge = sns.every(_large.contains);
    final next = {..._large};
    if (allLarge) {
      next.removeAll(sns);
    } else {
      next.addAll(sns);
    }
    await _save(_order, next);
  }

  Future<void> toggleSingleSize(String sn) => toggleSizeFor({sn});

  Future<void> pinToTop(Set<String> sns) async {
    if (sns.isEmpty || !await _ensureLayoutReady()) return;
    final ordered = _sorted.map((d) => d.deviceSn).toList();
    final pinned = [
      for (final sn in ordered)
        if (sns.contains(sn)) sn,
    ];
    final rest = [
      for (final sn in ordered)
        if (!sns.contains(sn)) sn,
    ];
    await _save([...pinned, ...rest], _large);
    if (mounted) _message('homePinnedTop');
  }

  Future<void> openSortPage() async {
    if (widget.devices.length <= 1 || !await _ensureLayoutReady() || !mounted) {
      return;
    }
    final order = await Navigator.of(context, rootNavigator: true)
        .push<List<String>>(
          MaterialPageRoute(
            builder: (_) =>
                _SortDevices(devices: _sorted, products: widget.products),
          ),
        );
    if (mounted && order != null) await _save(order, _large);
  }

  Future<void> openSettings(String sn) async {
    final device = widget.devices.where((d) => d.deviceSn == sn).firstOrNull;
    if (device == null || !widget.canManage) return;
    final product = widget.products[device.productType];
    if (product?.supportsManagement != true) return;
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<bool>(
        builder: (_) => RanchDeviceManagementPage(
          scope: widget.scope,
          sn: sn,
          camera: device.productType == 'ai_camera',
          productType: _productTypeOf(device.productType),
        ),
      ),
    );
  }

  Future<bool> moveZones(Set<String> sns) async {
    final targets = widget.devices
        .where((d) => sns.contains(d.deviceSn))
        .toList();
    if (targets.isEmpty) return false;
    if (targets.length == 1) {
      return _moveZone(targets.single);
    }
    if (!widget.canManage) {
      _message('permissionDenied');
      return false;
    }
    final db = ref.read(ranchDatabaseProvider);
    final cloudIds = <String, String>{};
    for (final device in targets) {
      final raw = await findCachedDeviceRecord(
        database: db,
        scope: widget.scope,
        sn: device.deviceSn,
        productType: device.productType,
      );
      if (raw?['id'] case final String id) {
        cloudIds[device.deviceSn] = id;
      }
    }
    if (!mounted) return false;
    if (cloudIds.isEmpty) {
      _message('zoneMoveClaimFirst');
      return false;
    }

    var busy = false;
    MoxtonFailureNotice? error;
    final movedCount = await showMoxtonSheet<int>(
      context,
      (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) {
          final strings = RanchStrings.of(context);
          Future<void> select(String? targetZoneId) async {
            if (busy) return;
            if (!ref.read(ranchCloudAuthorizedProvider)) {
              setSheet(
                () =>
                    error = MoxtonFailureNotice(strings.text('sessionPaused')),
              );
              return;
            }
            setSheet(() {
              busy = true;
              error = null;
            });
            try {
              final client = ref.read(cloudHttpClientProvider);
              var moved = 0;
              var touchedCloud = false;
              for (final device in targets) {
                final cloudId = cloudIds[device.deviceSn];
                if (cloudId == null) continue;
                if (device.zoneId == targetZoneId) {
                  moved++;
                  continue;
                }
                if (isMockDeviceId(cloudId)) {
                  await updateMockDeviceLocally(
                    database: db,
                    scope: widget.scope,
                    sn: device.deviceSn,
                    zoneId: targetZoneId,
                  );
                } else {
                  await client.request(
                    'PATCH',
                    '/ranches/${widget.scope.ranchId}/devices/$cloudId',
                    scope: widget.scope,
                    body: {'zone_id': targetZoneId},
                  );
                  touchedCloud = true;
                }
                moved++;
              }
              if (touchedCloud) {
                await CloudWoolSyncEngine(
                  database: db,
                  client: client,
                  isAuthorized: (_) =>
                      widget.canManage &&
                      ref.read(ranchCloudAuthorizedProvider),
                ).refreshDevices(widget.scope);
              }
              if (sheetContext.mounted) Navigator.pop(sheetContext, moved);
            } on Object catch (failure) {
              if (sheetContext.mounted) {
                setSheet(() {
                  busy = false;
                  error = identityFailure(sheetContext, failure);
                });
              }
            }
          }

          return PopScope(
            canPop: !busy,
            child: MoxtonTopProgressBar(
              visible: busy,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MoxtonErrorBanner(
                    notice: error,
                    onDismiss: () => setSheet(() => error = null),
                  ),
                  const SizedBox(height: MoxtonSpacing.tight),
                  MoxtonPickerTile(
                    label: strings.text('noZone'),
                    selected: false,
                    icon: Icons.layers_clear_outlined,
                    onTap: busy ? null : () => select(null),
                  ),
                  for (final zone in widget.zones)
                    Padding(
                      padding: const EdgeInsets.only(
                        top: MoxtonSpacing.iconGap,
                      ),
                      child: MoxtonPickerTile(
                        label: zone.name,
                        selected: false,
                        leading: _ZoneDotLeading(
                          color: widget.zoneColors[zone.zoneId],
                        ),
                        onTap: busy ? null : () => select(zone.zoneId),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
      title: RanchStrings.of(context).text('homeMoveZone'),
      subtitle: RanchStrings.of(
        context,
      ).text('homeSelectedCount', {'count': targets.length}),
    );
    if (movedCount == null || !mounted) return false;
    if (movedCount < targets.length) {
      _message('homeMoveZonePartial', {
        'moved': movedCount,
        'total': targets.length,
      });
    } else {
      _message('homeDevicesMoved', {'count': movedCount});
    }
    return movedCount > 0;
  }

  List<LocalDevice> get _sorted {
    final remaining = {
      for (final device in widget.devices) device.deviceSn: device,
    };
    return [
      for (final sn in _order) ?remaining.remove(sn),
      ...remaining.values,
    ];
  }

  Future<void> _options(LocalDevice device, BuildContext anchorContext) async {
    if (_saving) return;
    final loaded = await _ready;
    if (!mounted) return;
    if (!loaded) {
      _message('homeLayoutReadError');
      _ready = _restore();
      return;
    }
    final sn = device.deviceSn;
    final product = widget.products[device.productType];
    final manage = widget.canManage && product?.supportsManagement == true;
    final s = RanchStrings.of(context);
    final overlay =
        Navigator.of(
              context,
              rootNavigator: true,
            ).overlay!.context.findRenderObject()!
            as RenderBox;
    final box = anchorContext.mounted
        ? anchorContext.findRenderObject() as RenderBox?
        : null;
    final position = box == null || !box.attached
        ? RelativeRect.fromLTRB(
            overlay.size.width / 2,
            overlay.size.height / 2,
            overlay.size.width / 2,
            overlay.size.height / 2,
          )
        : RelativeRect.fromRect(
            Rect.fromLTWH(
              box
                  .localToGlobal(
                    Offset(box.size.width - kMinInteractiveDimension, 0),
                    ancestor: overlay,
                  )
                  .dx,
              box
                  .localToGlobal(
                    const Offset(0, kMinInteractiveDimension),
                    ancestor: overlay,
                  )
                  .dy,
              kMinInteractiveDimension,
              0,
            ),
            Offset.zero & overlay.size,
          );
    final subtitle = [
      if (product != null && s.text(product.labelKey) != device.name)
        s.text(product.labelKey),
      if (device.name != sn) sn,
    ].join(' · ');
    final action = await showMenu<_Action>(
      context: context,
      useRootNavigator: true,
      position: position,
      items: [
        PopupMenuItem<_Action>(
          enabled: false,
          height: subtitle.isEmpty ? 44 : 56,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                device.name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.titleSmall,
              ),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: MoxtonSpacing.inline),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ],
            ],
          ),
        ),
        const PopupMenuDivider(),
        PopupMenuItem(
          value: _Action.small,
          child: MoxtonMenuItem(
            Icons.grid_view_outlined,
            s.text('homeSmallCard'),
            selected: !_large.contains(sn),
          ),
        ),
        PopupMenuItem(
          value: _Action.large,
          child: MoxtonMenuItem(
            Icons.crop_landscape_outlined,
            s.text('homeLargeCard'),
            selected: _large.contains(sn),
          ),
        ),
        if (widget.devices.length > 1)
          PopupMenuItem(
            value: _Action.reorder,
            child: MoxtonMenuItem(
              Icons.swap_vert_rounded,
              s.text('homeSortCards'),
            ),
          ),
        if (manage) ...[
          const PopupMenuDivider(),
          PopupMenuItem(
            value: _Action.move,
            child: MoxtonMenuItem(
              Icons.drive_file_move_outline,
              s.text('homeMoveZone'),
            ),
          ),
          PopupMenuItem(
            value: _Action.manage,
            child: MoxtonMenuItem(
              Icons.settings_outlined,
              s.text('homeSettings'),
            ),
          ),
        ],
      ],
    );
    if (!mounted ||
        action == null ||
        !widget.devices.any((d) => d.deviceSn == sn)) {
      return;
    }
    switch (action) {
      case _Action.small:
      case _Action.large:
        final next = {..._large};
        if (action == _Action.large) {
          next.add(sn);
        } else {
          next.remove(sn);
        }
        await _save(_order, next);
      case _Action.reorder:
        final order = await Navigator.of(context, rootNavigator: true)
            .push<List<String>>(
              MaterialPageRoute(
                builder: (_) =>
                    _SortDevices(devices: _sorted, products: widget.products),
              ),
            );
        if (mounted && order != null) await _save(order, _large);
      case _Action.move:
        if (widget.canManage && manage) await _moveZone(device);
      case _Action.manage:
        if (widget.canManage && manage) {
          await Navigator.of(context, rootNavigator: true).push(
            MaterialPageRoute<bool>(
              builder: (_) => RanchDeviceManagementPage(
                scope: widget.scope,
                sn: sn,
                camera: device.productType == 'ai_camera',
                productType: _productTypeOf(device.productType),
              ),
            ),
          );
        }
    }
  }

  Future<bool> _moveZone(LocalDevice device) async {
    if (!widget.canManage) {
      _message('permissionDenied');
      return false;
    }
    final db = ref.read(ranchDatabaseProvider);
    final raw = await findCachedDeviceRecord(
      database: db,
      scope: widget.scope,
      sn: device.deviceSn,
      productType: device.productType,
    );
    final cloudId = raw?['id'];
    if (!mounted) return false;
    if (cloudId is! String) {
      final claim = await showMoxtonSheet<bool>(context, (sheetContext) {
        final strings = RanchStrings.of(sheetContext);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MoxtonSheetTitle(
              strings.text('homeMoveZone'),
              subtitle: device.name,
            ),
            const SizedBox(height: MoxtonSpacing.regular),
            Text(
              strings.text('zoneMoveClaimFirst'),
              style: Theme.of(sheetContext).textTheme.bodyMedium,
            ),
            const SizedBox(height: MoxtonSpacing.regular),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(sheetContext, false),
                    child: Text(strings.text('cancel')),
                  ),
                ),
                const SizedBox(width: MoxtonSpacing.tight),
                Expanded(
                  child: FilledButton(
                    onPressed: () => Navigator.pop(sheetContext, true),
                    child: Text(strings.text('deviceClaim')),
                  ),
                ),
              ],
            ),
          ],
        );
      });
      if (claim == true && mounted) {
        final claimed = await Navigator.of(context, rootNavigator: true).push(
          MaterialPageRoute<bool>(
            builder: (_) => RanchDeviceManagementPage(
              scope: widget.scope,
              sn: device.deviceSn,
              moveZone: true,
              camera: device.productType == 'ai_camera',
              productType: _productTypeOf(device.productType),
            ),
          ),
        );
        return claimed == true;
      }
      return false;
    }

    var busy = false;
    MoxtonFailureNotice? error;
    final moved = await showMoxtonSheet<bool>(
      context,
      (sheetContext) => StatefulBuilder(
        builder: (context, setSheet) {
          final strings = RanchStrings.of(context);
          Future<void> select(String? targetZoneId) async {
            if (busy) return;
            if (targetZoneId == device.zoneId) {
              Navigator.pop(sheetContext, false);
              return;
            }
            if (!ref.read(ranchCloudAuthorizedProvider)) {
              setSheet(
                () =>
                    error = MoxtonFailureNotice(strings.text('sessionPaused')),
              );
              return;
            }
            setSheet(() {
              busy = true;
              error = null;
            });
            try {
              if (isMockDeviceId(cloudId)) {
                await updateMockDeviceLocally(
                  database: db,
                  scope: widget.scope,
                  sn: device.deviceSn,
                  zoneId: targetZoneId,
                );
              } else {
                final client = ref.read(cloudHttpClientProvider);
                // 仅提交 zone_id，避免覆盖云端同时修改过的设备名称或启停状态。
                await client.request(
                  'PATCH',
                  '/ranches/${widget.scope.ranchId}/devices/$cloudId',
                  scope: widget.scope,
                  body: {'zone_id': targetZoneId},
                );
                await CloudWoolSyncEngine(
                  database: db,
                  client: client,
                  isAuthorized: (_) =>
                      widget.canManage &&
                      ref.read(ranchCloudAuthorizedProvider),
                ).refreshDevices(widget.scope);
              }
              if (sheetContext.mounted) Navigator.pop(sheetContext, true);
            } on Object catch (failure) {
              if (sheetContext.mounted) {
                setSheet(() {
                  busy = false;
                  error = identityFailure(sheetContext, failure);
                });
              }
            }
          }

          return PopScope(
            canPop: !busy,
            child: MoxtonTopProgressBar(
              visible: busy,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  MoxtonErrorBanner(
                    notice: error,
                    onDismiss: () => setSheet(() => error = null),
                  ),
                  const SizedBox(height: MoxtonSpacing.tight),
                  MoxtonPickerTile(
                    label: strings.text('noZone'),
                    selected: device.zoneId == null,
                    icon: Icons.layers_clear_outlined,
                    onTap: busy ? null : () => select(null),
                  ),
                  for (final zone in widget.zones)
                    Padding(
                      padding: const EdgeInsets.only(
                        top: MoxtonSpacing.iconGap,
                      ),
                      child: MoxtonPickerTile(
                        label: zone.name,
                        selected: device.zoneId == zone.zoneId,
                        leading: _ZoneDotLeading(
                          color: widget.zoneColors[zone.zoneId],
                        ),
                        onTap: busy ? null : () => select(zone.zoneId),
                      ),
                    ),
                ],
              ),
            ),
          );
        },
      ),
      title: RanchStrings.of(context).text('homeMoveZone'),
      subtitle: device.name,
    );
    if (moved == true && mounted) {
      _message('deviceMoved');
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final zones = {for (final zone in widget.zones) zone.zoneId: zone.name};
    final activeZones =
        widget.selectedZones ??
        (widget.selectedZone == null
            ? const <String>{}
            : {widget.selectedZone!});
    final sortedZonesKey = (activeZones.toList()..sort()).join(',');
    final twoColumns =
        MediaQuery.sizeOf(context).width >= 350 &&
        MediaQuery.textScalerOf(context).scale(14) < 20;
    final rows = <List<LocalDevice>>[];
    for (final device in _sorted) {
      if (activeZones.isNotEmpty && !activeZones.contains(device.zoneId)) {
        continue;
      }
      if (twoColumns &&
          !_large.contains(device.deviceSn) &&
          rows.isNotEmpty &&
          rows.last.length == 1 &&
          !_large.contains(rows.last.single.deviceSn)) {
        rows.last.add(device);
      } else {
        rows.add([device]);
      }
    }
    return ListView.separated(
      physics: const AlwaysScrollableScrollPhysics(),
      key: PageStorageKey((widget.scope, sortedZonesKey)),
      padding: const EdgeInsets.fromLTRB(
        MoxtonSpacing.page,
        0,
        MoxtonSpacing.page,
        MoxtonSpacing.regular,
      ),
      itemCount: rows.length,
      separatorBuilder: (_, _) => const SizedBox(height: MoxtonSpacing.tight),
      itemBuilder: (context, index) {
        final row = rows[index];
        if (!twoColumns || _large.contains(row.first.deviceSn)) {
          return _card(row.first, zones);
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: _card(row.first, zones)),
              const SizedBox(width: MoxtonSpacing.tight),
              Expanded(
                child: row.length == 2
                    ? _card(row.last, zones)
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _card(LocalDevice device, Map<String, String> zones) {
    final strings = RanchStrings.of(context);
    final product = widget.products[device.productType];
    final zone = zones[device.zoneId] ?? strings.text('noZone');
    final large = _large.contains(device.deviceSn);
    final editing = widget.selectedSns.isNotEmpty;
    final selected = widget.selectedSns.contains(device.deviceSn);
    return KeyedSubtree(
      key: ValueKey(device.deviceSn),
      child: Builder(
        builder: (cardContext) {
          void options() => _options(device, cardContext);
          final card =
              product?.buildCard(device, zone, large, options) ??
              MoxtonDeviceCard(
                name: device.name,
                serial: device.deviceSn,
                zone: zone,
                icon: product?.icon ?? Icons.devices_other_outlined,
                onOptions: options,
                onOpen: options,
                status: Text(
                  strings.text('homeReadOnlyDevice'),
                  style: Theme.of(context).textTheme.labelMedium,
                ),
                details: large ? Text(device.productType) : null,
              );
          return MoxtonDeviceCardSelectionScope(
            editing: editing,
            selected: selected,
            isLarge: large,
            zoneColor: device.zoneId != null
                ? widget.zoneColors[device.zoneId]
                : null,
            onLongPress: widget.onLongPressDevice != null
                ? () => widget.onLongPressDevice!(device.deviceSn)
                : options,
            onToggleSelect: () => widget.onToggleSelect?.call(device.deviceSn),
            onQuickResize: () => unawaited(toggleSingleSize(device.deviceSn)),
            child: card,
          );
        },
      ),
    );
  }
}

class _ZoneDotLeading extends StatelessWidget {
  const _ZoneDotLeading({this.color});
  final Color? color;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: 24,
    height: 24,
    child: Center(
      child: Container(
        width: 12,
        height: 12,
        decoration: BoxDecoration(
          color: color ?? MoxtonColors.accentBright,
          shape: BoxShape.circle,
        ),
      ),
    ),
  );
}

DeviceProductType? _productTypeOf(String wire) => switch (wire) {
  'wool_analyzer' => DeviceProductType.woolAnalyzer,
  'ai_camera' => DeviceProductType.aiCamera,
  'rfid_printer' => DeviceProductType.rfidPrinter,
  _ => null,
};

class _SortDevices extends StatefulWidget {
  const _SortDevices({required this.devices, required this.products});
  final List<LocalDevice> devices;
  final Map<String, HomeProduct> products;
  @override
  State<_SortDevices> createState() => _SortDevicesState();
}

class _SortDevicesState extends State<_SortDevices> {
  late final _devices = [...widget.devices];
  @override
  Widget build(BuildContext context) {
    final s = RanchStrings.of(context);
    return Scaffold(
      appBar: AppBar(
        title: Text(s.text('homeSortCards')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(
              context,
              _devices.map((d) => d.deviceSn).toList(),
            ),
            child: Text(s.text('save')),
          ),
        ],
      ),
      body: ReorderableListView.builder(
        padding: MoxtonSpacing.pageInsets(context),
        buildDefaultDragHandles: false,
        header: Padding(
          padding: const EdgeInsets.only(bottom: MoxtonSpacing.regular),
          child: Text(
            s.text('homeSortAllScope'),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ),
        itemCount: _devices.length,
        onReorder: (from, to) => setState(() {
          final moved = _devices.removeAt(from);
          _devices.insert(to > from ? to - 1 : to, moved);
        }),
        itemBuilder: (context, index) {
          final d = _devices[index];
          final product = widget.products[d.productType];
          return Padding(
            key: ValueKey(d.deviceSn),
            padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
            child: MoxtonCard(
              child: Row(
                children: [
                  Icon(product?.icon ?? Icons.devices_other_outlined),
                  const SizedBox(width: MoxtonSpacing.tight),
                  Expanded(
                    child: MoxtonSectionTitle(
                      title: d.name,
                      subtitle: d.deviceSn == d.name ? null : d.deviceSn,
                    ),
                  ),
                  ReorderableDragStartListener(
                    index: index,
                    child: Semantics(
                      label: s.text('homeDragDevice', {'name': d.name}),
                      child: const SizedBox.square(
                        dimension: kMinInteractiveDimension,
                        child: Icon(Icons.drag_handle),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

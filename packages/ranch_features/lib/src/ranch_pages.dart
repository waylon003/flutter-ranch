import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';
import 'external_data_widgets.dart';
import 'identity_pages.dart';
import 'system_pages.dart';
import 'home_device_cards.dart';
import 'ranch_maps.dart';
import 'zone_repository.dart';
import 'cloud_queue_page.dart';
import 'ranch_database_provider.dart';

export 'ranch_database_provider.dart';

/// 首页是否处于长按设备卡片多选编辑态；宿主壳据此隐藏主底栏让位给上下文操作栏。
final ranchHomeEditingDevicesProvider = StateProvider<bool>((ref) => false);

enum _HomeAddAction { add, scan }

/// 小屏上天气和位置提示可能同时出现。为标题、设备数量及首行设备留出空间。
class _HomeMapSection extends StatelessWidget {
  const _HomeMapSection({
    required this.availableHeight,
    required this.children,
    required this.filters,
  });
  final Widget filters;
  final double availableHeight;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    const reserved = 3 * kMinInteractiveDimension + MoxtonSpacing.section;
    return ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: math.max(
          kMinInteractiveDimension,
          availableHeight - reserved,
        ),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Flexible(
            child: SingleChildScrollView(
              primary: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: children,
              ),
            ),
          ),
          filters,
        ],
      ),
    );
  }
}

class RanchHomePage extends ConsumerStatefulWidget {
  const RanchHomePage({
    required this.scope,
    required this.onScan,
    this.onSelectRanch,
    this.onAdd,
    this.onAddInZone,
    this.products = const {},
    super.key,
  });
  final RanchScope scope;
  final VoidCallback onScan;
  final VoidCallback? onSelectRanch;
  final VoidCallback? onAdd;
  final ValueChanged<String?>? onAddInZone;
  final Map<String, HomeProduct> products;

  @override
  ConsumerState<RanchHomePage> createState() => _RanchHomePageState();
}

class _RanchHomePageState extends ConsumerState<RanchHomePage>
    with WidgetsBindingObserver {
  final _cardsKey = GlobalKey<HomeDeviceCardsState>();
  Set<String> _selectedZoneIds = {};
  bool _mapCollapsed = false;
  double _panelExpansion = 0.5;
  double _panelDragStart = 0.5;
  bool _draggingPanel = false;
  int _fitAllTrigger = 0;
  Set<String> _selectedDeviceSns = {};
  int _mapPreferenceGeneration = 0;
  Future<void> _mapPreferenceWrite = Future<void>.value();
  RanchScope get scope => widget.scope;

  void _toggleZoneFilter(String zoneId) {
    setState(() {
      if (_selectedZoneIds.length == 1 && _selectedZoneIds.contains(zoneId)) {
        _selectedZoneIds = {};
        _fitAllTrigger++;
      } else {
        _selectedZoneIds = {zoneId};
      }
    });
  }

  void _clearZoneFilters() {
    setState(() {
      _selectedZoneIds = {};
      _fitAllTrigger++;
    });
  }

  void _cyclePanelExpansion() {
    if (_panelExpansion >= 0.75) {
      unawaited(_setMapCollapsed(true));
      return;
    }
    setState(() {
      _draggingPanel = false;
      _panelExpansion = 1.0;
    });
  }

  void _setSelectedDevices(Set<String> next) {
    setState(() => _selectedDeviceSns = next);
    ref.read(ranchHomeEditingDevicesProvider.notifier).state = next.isNotEmpty;
  }

  void _enterDeviceEdit(String sn) {
    _setSelectedDevices({..._selectedDeviceSns, sn});
  }

  void _toggleDeviceSelection(String sn) {
    final next = {..._selectedDeviceSns};
    if (!next.remove(sn)) next.add(sn);
    _setSelectedDevices(next);
  }

  VoidCallback? get onScan =>
      ref.read(activeRanchRoleProvider)?.canImport == true
      ? widget.onScan
      : null;
  bool get _hasAddAction => widget.onAddInZone != null || widget.onAdd != null;
  VoidCallback? _resolveAdd(String? zoneId) {
    if (ref.read(activeRanchRoleProvider)?.canImport != true) return null;
    if (widget.onAddInZone != null) return () => widget.onAddInZone!(zoneId);
    return widget.onAdd;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_restoreMapPreference(scope));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(ranchInternetProvider);
      ref.invalidate(ranchWeatherProvider(scope));
    }
  }

  Future<void> _restoreMapPreference(RanchScope target) async {
    final generation = ++_mapPreferenceGeneration;
    try {
      final value = await ref
          .read(ranchSecureTokenStoreProvider)
          .readCachedJson(target.userId, 'home.map.v1.${target.ranchId}');
      if (!mounted ||
          generation != _mapPreferenceGeneration ||
          scope != target) {
        return;
      }
      final collapsed = value is Map && value['collapsed'] == true;
      if (_mapCollapsed != collapsed) {
        setState(() => _mapCollapsed = collapsed);
      }
    } on Object {
      // 首次进入或测试环境无安全存储时默认展开地图。
    }
  }

  Future<void> _setMapCollapsed(
    bool collapsed, {
    double? nextPanelExpansion,
  }) async {
    final target = scope;
    _mapPreferenceGeneration++;
    setState(() {
      _draggingPanel = false;
      _mapCollapsed = collapsed;
      if (nextPanelExpansion != null) {
        _panelExpansion = nextPanelExpansion;
      }
    });
    final write = _mapPreferenceWrite.catchError((Object _) {}).then((_) async {
      if (!mounted || target != scope) return;
      await ref.read(ranchSecureTokenStoreProvider).cacheJson(
        target.userId,
        'home.map.v1.${target.ranchId}',
        {'collapsed': collapsed},
      );
    });
    _mapPreferenceWrite = write;
    try {
      await write;
    } on Object {
      if (mounted && target == scope) {
        showMoxtonToast(
          context,
          RanchStrings.of(context).text('homeLayoutError'),
          type: MoxtonToastType.error,
        );
      }
    }
  }

  Future<void> _openFullscreenMap(String? selectedZoneId) async {
    final target = scope;
    final returned = await Navigator.of(context, rootNavigator: true)
        .push<String>(
          MaterialPageRoute(
            builder: (_) => RanchMapWorkspacePage(
              scope: target,
              selectedZoneId: selectedZoneId,
            ),
          ),
        );
    if (!mounted || scope != target || returned == null) return;
    setState(() => _selectedZoneIds = returned.isEmpty ? {} : {returned});
  }

  @override
  void didUpdateWidget(covariant RanchHomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != scope) {
      _selectedZoneIds = {};
      _fitAllTrigger = 0;
      _mapCollapsed = false;
      _panelExpansion = 0.5;
      _draggingPanel = false;
      if (_selectedDeviceSns.isNotEmpty) {
        _selectedDeviceSns = {};
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) {
            ref.read(ranchHomeEditingDevicesProvider.notifier).state = false;
          }
        });
      }
      unawaited(_restoreMapPreference(scope));
    }
  }

  Future<void> _openZoneManagement(String? selectedZoneId) async {
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RanchZoneManagementPage(
          scope: scope,
          selectedZoneId: selectedZoneId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    ref.watch(ranchHomeZoneRefreshProvider(scope));
    final mapSummary = ref
        .watch(ranchZoneMapSummaryProvider(scope))
        .valueOrNull;
    final cachedZones = ref.watch(ranchCachedZonesProvider(scope));
    final rawZones = cachedZones.valueOrNull ?? <LocalZone>[];
    final zones = orderLocalZones(
      rawZones,
      ref.watch(ranchZoneOrderProvider(scope)),
    );
    final cachedDevices = ref.watch(ranchCachedDevicesProvider(scope));
    if ((cachedZones.isLoading && !cachedZones.hasValue) ||
        (cachedDevices.isLoading && !cachedDevices.hasValue)) {
      return const SafeArea(
        child: SingleChildScrollView(
          padding: MoxtonSpacing.cardPadding,
          child: Column(
            children: [
              MoxtonSkeletonBox(height: 48),
              SizedBox(height: MoxtonSpacing.tight),
              MoxtonSkeletonBox(height: 216, radius: MoxtonRadius.card),
              SizedBox(height: MoxtonSpacing.tight),
              MoxtonSkeletonBox(height: 48),
              SizedBox(height: MoxtonSpacing.tight),
              MoxtonSkeletonList(count: 2),
            ],
          ),
        ),
      );
    }
    final devices = cachedDevices.valueOrNull ?? <LocalDevice>[];
    final validZoneIds = {for (final z in zones) z.zoneId};
    final activeZoneIds = _selectedZoneIds.intersection(validZoneIds);
    final selectedZones = [
      for (final z in zones)
        if (activeZoneIds.contains(z.zoneId)) z,
    ];
    final selected = selectedZones.length == 1 ? selectedZones.single : null;
    final pendingLabels = <String>[];
    if (mapSummary != null && mapSummary.pendingTransferTasks.isNotEmpty) {
      final mobs = {
        for (final zone in mapSummary.zones)
          if (activeZoneIds.isEmpty || activeZoneIds.contains(zone.id))
            for (final flock in zone.flocks) flock.id: flock.name,
      };
      final names = {for (final zone in mapSummary.zones) zone.id: zone.name};
      for (final task in mapSummary.pendingTransferTasks) {
        final mob = mobs[task.flockId], dest = names[task.toZoneId];
        if (mob != null && dest != null) {
          pendingLabels.add(
            '$mob · ${strings.text('transferPending', {'zone': dest})}',
          );
        }
      }
    }
    final zoneIds = zones.map((z) => z.zoneId).toList(growable: false);
    final zoneColors = {
      for (final z in zones)
        z.zoneId: MoxtonColors.zoneColor(z.zoneId, zoneIds),
    };
    final deviceCounts = <String, int>{};
    for (final device in devices) {
      final zoneId = device.zoneId;
      if (zoneId != null && zoneId.isNotEmpty) {
        deviceCounts[zoneId] = (deviceCounts[zoneId] ?? 0) + 1;
      }
    }
    final visible = devices
        .where((d) => activeZoneIds.isEmpty || activeZoneIds.contains(d.zoneId))
        .toList();
    final filterSignature = (activeZoneIds.toList()..sort()).join(',');
    final manager =
        ref.watch(activeRanchRoleProvider)?.canManageDevices == true;
    final membership = ref.watch(activeRanchMembershipProvider);
    final canImport = ref.watch(activeRanchRoleProvider)?.canImport == true;
    final nativeMap =
        ref.watch(ranchInternetProvider).valueOrNull == true &&
        ref.watch(ranchMapsConfiguredProvider).valueOrNull == true;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final visibleSnSet = {for (final d in visible) d.deviceSn};
    final activeSelected = _selectedDeviceSns.intersection(visibleSnSet);
    final editingDevices = activeSelected.isNotEmpty;
    if (_selectedDeviceSns.isNotEmpty && !editingDevices) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selectedDeviceSns.isNotEmpty) {
          _setSelectedDevices({});
        }
      });
    }
    final allSelected =
        visible.isNotEmpty && activeSelected.length == visible.length;
    final singleSelectedDevice = activeSelected.length == 1
        ? visible.where((d) => d.deviceSn == activeSelected.single).firstOrNull
        : null;
    final canOpenSingleSettings =
        manager &&
        singleSelectedDevice != null &&
        widget.products[singleSelectedDevice.productType]?.supportsManagement ==
            true;
    return PopScope(
      canPop: !editingDevices,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && editingDevices) _setSelectedDevices({});
      },
      child: Scaffold(
        bottomNavigationBar: editingDevices
            ? _HomeDeviceActionDock(
                actions: [
                  _DockAction(
                    icon: Icons.aspect_ratio_outlined,
                    label: strings.text('homeToggleSize'),
                    onTap: () => unawaited(
                      _cardsKey.currentState?.toggleSizeFor(activeSelected),
                    ),
                  ),
                  _DockAction(
                    icon: Icons.vertical_align_top_rounded,
                    label: strings.text('homePinTop'),
                    onTap: () => unawaited(
                      _cardsKey.currentState?.pinToTop(activeSelected),
                    ),
                  ),
                  if (manager) ...[
                    _DockAction(
                      icon: Icons.drive_file_move_outline,
                      label: strings.text('homeMoveZone'),
                      onTap: () async {
                        final moved =
                            await _cardsKey.currentState?.moveZones(
                              activeSelected,
                            ) ??
                            false;
                        if (moved && mounted) _setSelectedDevices({});
                      },
                    ),
                    _DockAction(
                      icon: Icons.settings_outlined,
                      label: strings.text('homeSettings'),
                      onTap: canOpenSingleSettings
                          ? () {
                              final sn = activeSelected.single;
                              _setSelectedDevices({});
                              unawaited(
                                _cardsKey.currentState?.openSettings(sn),
                              );
                            }
                          : null,
                    ),
                  ] else if (devices.length > 1)
                    _DockAction(
                      icon: Icons.swap_vert_rounded,
                      label: strings.text('homeSortCards'),
                      onTap: () {
                        _setSelectedDevices({});
                        unawaited(_cardsKey.currentState?.openSortPage());
                      },
                    ),
                ],
              )
            : null,
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (editingDevices)
                    DecoratedBox(
                      decoration: const BoxDecoration(
                        color: MoxtonColors.surfaceRaised,
                        border: Border(
                          bottom: BorderSide(color: MoxtonColors.border),
                        ),
                      ),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: MoxtonSpacing.tight,
                          vertical: MoxtonSpacing.inline,
                        ),
                        child: Row(
                          children: [
                            TextButton(
                              onPressed: () => _setSelectedDevices(
                                allSelected ? {} : visibleSnSet,
                              ),
                              child: Text(
                                strings.text(
                                  allSelected
                                      ? 'homeClearSelection'
                                      : 'homeSelectAll',
                                ),
                              ),
                            ),
                            Expanded(
                              child: Text(
                                strings.text('homeSelectedCount', {
                                  'count': activeSelected.length,
                                }),
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleMedium
                                    ?.copyWith(
                                      fontFeatures: MoxtonType.figures,
                                    ),
                              ),
                            ),
                            IconButton(
                              tooltip: strings.text('homeDone'),
                              onPressed: () => _setSelectedDevices({}),
                              icon: const Icon(
                                Icons.check,
                                color: MoxtonColors.accentBright,
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                  else
                    Padding(
                      padding: const EdgeInsets.fromLTRB(
                        MoxtonSpacing.page,
                        MoxtonSpacing.tight,
                        MoxtonSpacing.page,
                        MoxtonSpacing.tight,
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: TextButton(
                              onPressed:
                                  widget.onSelectRanch ??
                                  () => showRanchSwitcherSheet(context),
                              style: TextButton.styleFrom(
                                alignment: Alignment.centerLeft,
                                padding: EdgeInsets.zero,
                                foregroundColor: MoxtonColors.textPrimary,
                              ),
                              child: Row(
                                children: [
                                  Flexible(
                                    child: Text(
                                      ref
                                              .watch(
                                                activeRanchMembershipProvider,
                                              )
                                              ?.name ??
                                          scope.ranchId,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleLarge,
                                    ),
                                  ),
                                  const SizedBox(width: MoxtonSpacing.iconGap),
                                  const Icon(
                                    Icons.expand_more,
                                    size: MoxtonIconSize.regular,
                                  ),
                                ],
                              ),
                            ),
                          ),
                          if (!editingDevices &&
                              ref.watch(ranchInternetProvider).valueOrNull ==
                                  true)
                            RanchWeatherTopAction(scope: scope),
                          if (_hasAddAction)
                            PopupMenuButton<_HomeAddAction>(
                              tooltip: strings.text('deviceActions'),
                              enabled: canImport,
                              useRootNavigator: true,
                              position: PopupMenuPosition.under,
                              icon: Icon(
                                Icons.add,
                                size: MoxtonIconSize.navigation,
                                color: canImport
                                    ? MoxtonColors.accentBright
                                    : MoxtonColors.textMuted,
                              ),
                              onSelected: (action) {
                                if (!mounted || !canImport) return;
                                switch (action) {
                                  case _HomeAddAction.add:
                                    _resolveAdd(selected?.zoneId)?.call();
                                  case _HomeAddAction.scan:
                                    onScan?.call();
                                }
                              },
                              itemBuilder: (context) => [
                                PopupMenuItem(
                                  value: _HomeAddAction.add,
                                  child: MoxtonMenuItem(
                                    Icons.devices_outlined,
                                    strings.text('addDevice'),
                                  ),
                                ),
                                PopupMenuItem(
                                  value: _HomeAddAction.scan,
                                  child: MoxtonMenuItem(
                                    Icons.qr_code_scanner,
                                    strings.text('quickScan'),
                                  ),
                                ),
                              ],
                            )
                          else
                            IconButton(
                              tooltip: strings.text('uiScanWoolAnalyzera9a2ce'),
                              onPressed: onScan,
                              icon: const Icon(
                                Icons.qr_code_scanner,
                                size: MoxtonIconSize.prominent,
                                color: MoxtonColors.accentBright,
                              ),
                            ),
                        ],
                      ),
                    ),
                  IgnorePointer(
                    ignoring: editingDevices,
                    child: AnimatedOpacity(
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 160),
                      opacity: editingDevices ? 0.42 : 1.0,
                      child: _HomeMapSection(
                        availableHeight: constraints.maxHeight,
                        filters: Padding(
                          padding: MoxtonSpacing.pageSides,
                          child: MoxtonExpandableFilterBar(
                            allLabel: strings.text('uiAllZonesc6f34d'),
                            selectedIds: activeZoneIds,
                            onToggle: _toggleZoneFilter,
                            onClearAll: _clearZoneFilters,
                            showClearAllWhenMultiple: false,
                            showClearOnSelected: false,
                            items: [
                              for (final zone in zones)
                                MoxtonFilterChipItem(
                                  id: zone.zoneId,
                                  label: zone.name,
                                  indicatorColor: zoneColors[zone.zoneId],
                                  count: deviceCounts[zone.zoneId],
                                ),
                            ],
                            trailing: IconButton(
                              tooltip: strings.text('zoneManage'),
                              onPressed: () =>
                                  _openZoneManagement(selected?.zoneId),
                              icon: const Icon(
                                Icons.format_list_bulleted_rounded,
                              ),
                            ),
                          ),
                        ),
                        children: [
                          Padding(
                            padding: MoxtonSpacing.pageSides,
                            child: AnimatedSize(
                              duration: reduceMotion
                                  ? Duration.zero
                                  : const Duration(milliseconds: 200),
                              curve: Curves.easeOutCubic,
                              alignment: Alignment.topCenter,
                              child: _mapCollapsed
                                  ? MoxtonCard(
                                      borderRadius: MoxtonRadius.control,
                                      padding: EdgeInsets.zero,
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          minHeight: kMinInteractiveDimension,
                                        ),
                                        child: Row(
                                          children: [
                                            Expanded(
                                              child: InkWell(
                                                onTap: () => unawaited(
                                                  _setMapCollapsed(
                                                    false,
                                                    nextPanelExpansion: 0.0,
                                                  ),
                                                ),
                                                child: ConstrainedBox(
                                                  constraints: const BoxConstraints(
                                                    minHeight:
                                                        kMinInteractiveDimension,
                                                  ),
                                                  child: Padding(
                                                    padding:
                                                        const EdgeInsetsDirectional.only(
                                                          start: MoxtonSpacing
                                                              .regular,
                                                          end: MoxtonSpacing
                                                              .tight,
                                                        ),
                                                    child: Row(
                                                      children: [
                                                        const Icon(
                                                          Icons.map_outlined,
                                                          size: MoxtonIconSize
                                                              .regular,
                                                          color: MoxtonColors
                                                              .textPrimary,
                                                        ),
                                                        const SizedBox(
                                                          width: MoxtonSpacing
                                                              .iconGap,
                                                        ),
                                                        Expanded(
                                                          child: Text.rich(
                                                            TextSpan(
                                                              children: [
                                                                TextSpan(
                                                                  text: strings
                                                                      .text(
                                                                        'homeExpandMap',
                                                                      ),
                                                                  style: Theme.of(
                                                                    context,
                                                                  ).textTheme.labelLarge,
                                                                ),
                                                                if (!nativeMap)
                                                                  TextSpan(
                                                                    text:
                                                                        ' · ${strings.text('homeMapOfflineShort')}',
                                                                    style: Theme.of(
                                                                      context,
                                                                    ).textTheme.labelSmall,
                                                                  ),
                                                              ],
                                                            ),
                                                            maxLines: 1,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                          width: MoxtonSpacing
                                                              .inline,
                                                        ),
                                                        const Icon(
                                                          Icons.expand_more,
                                                          size: MoxtonIconSize
                                                              .small,
                                                          color: MoxtonColors
                                                              .textSecondary,
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                            IconButton(
                                              tooltip: strings.text(
                                                'mapExpand',
                                              ),
                                              onPressed: () =>
                                                  _openFullscreenMap(
                                                    selected?.zoneId,
                                                  ),
                                              icon: const Icon(
                                                Icons.fullscreen,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    )
                                  : TweenAnimationBuilder<double>(
                                      tween: Tween<double>(
                                        end: MoxtonMapCameraMath.homeMapHeight(
                                          availableHeight:
                                              constraints.maxHeight,
                                          panelExpansion: _panelExpansion,
                                        ),
                                      ),
                                      duration: _draggingPanel || reduceMotion
                                          ? Duration.zero
                                          : const Duration(milliseconds: 220),
                                      curve: Curves.easeOutCubic,
                                      builder: (context, mapHeight, _) =>
                                          RanchMapCard(
                                            scope: scope,
                                            zones: zones,
                                            height: mapHeight,
                                            selectedZoneId: selected?.zoneId,
                                            selectedZoneIds: activeZoneIds,
                                            panelExpansion: _panelExpansion,
                                            statusToast: _panelExpansion <= 0.15
                                                ? strings.text(
                                                    'mapOverviewStatus',
                                                    {
                                                      'zones': zones.length,
                                                      'devices': devices.length,
                                                    },
                                                  )
                                                : null,
                                            deviceCounts: deviceCounts,
                                            zoneColors: zoneColors,
                                            fitAllTrigger: _fitAllTrigger,
                                            onSelected: (id) => setState(() {
                                              if (id.isEmpty) {
                                                _selectedZoneIds = {};
                                                _fitAllTrigger++;
                                              } else {
                                                _selectedZoneIds = {id};
                                              }
                                            }),
                                            onFitAll: _clearZoneFilters,
                                          ),
                                    ),
                            ),
                          ),
                          if (!_mapCollapsed)
                            Padding(
                              padding: MoxtonSpacing.pageSides,
                              child: MoxtonLinkedPanelHandle(
                                panelExpansion: _panelExpansion,
                                icon: _panelExpansion >= 0.75
                                    ? Icons.keyboard_double_arrow_up_rounded
                                    : Icons.keyboard_arrow_up_rounded,
                                tooltip: strings.text(
                                  _panelExpansion >= 0.75
                                      ? 'homeCollapseMap'
                                      : 'mapPanelExpand',
                                ),
                                onTap: _cyclePanelExpansion,
                                onVerticalDragStart: (_) {
                                  _panelDragStart = _panelExpansion;
                                  setState(() => _draggingPanel = true);
                                },
                                onVerticalDragUpdate: (details) {
                                  final travel = (constraints.maxHeight * 0.28)
                                      .clamp(120.0, 240.0);
                                  setState(() {
                                    _panelExpansion =
                                        (_panelExpansion -
                                                details.delta.dy / travel)
                                            .clamp(0.0, 1.45);
                                  });
                                },
                                onVerticalDragEnd: (details) {
                                  final velocityY =
                                      details.primaryVelocity ?? 0.0;
                                  if (MoxtonMapCameraMath.shouldCollapseMap(
                                    currentProgress: _panelExpansion,
                                    startProgress: _panelDragStart,
                                    velocityY: velocityY,
                                  )) {
                                    MoxtonHaptics.light();
                                    unawaited(
                                      _setMapCollapsed(
                                        true,
                                        nextPanelExpansion: 0.5,
                                      ),
                                    );
                                    return;
                                  }
                                  final settled =
                                      MoxtonMapCameraMath.settleDetent(
                                        currentProgress: _panelExpansion,
                                        startProgress: _panelDragStart,
                                        velocityY: velocityY,
                                      );
                                  setState(() {
                                    _draggingPanel = false;
                                    _panelExpansion = settled;
                                  });
                                },
                              ),
                            ),
                          if (pendingLabels.isNotEmpty)
                            Padding(
                              padding: MoxtonSpacing.pageSides,
                              child: ConstrainedBox(
                                constraints: const BoxConstraints(
                                  maxHeight: kMinInteractiveDimension * 2,
                                ),
                                child: SingleChildScrollView(
                                  primary: false,
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      for (final label in pendingLabels)
                                        Text(
                                          label,
                                          style: Theme.of(context)
                                              .textTheme
                                              .labelMedium
                                              ?.copyWith(
                                                color: MoxtonColors.warning,
                                              ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          if (membership?.role == RanchRole.owner &&
                              membership?.ranch['state_code'] == null) ...[
                            const SizedBox(height: MoxtonSpacing.tight),
                            Padding(
                              padding: MoxtonSpacing.pageSides,
                              child: MoxtonCard(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        const Icon(
                                          Icons.place_outlined,
                                          color: MoxtonColors.textSecondary,
                                        ),
                                        const SizedBox(
                                          width: MoxtonSpacing.tight,
                                        ),
                                        Expanded(
                                          child: Text(
                                            strings.text('locationPending'),
                                            style: Theme.of(
                                              context,
                                            ).textTheme.bodyMedium,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: MoxtonSpacing.tight),
                                    Align(
                                      alignment: AlignmentDirectional.centerEnd,
                                      child: MoxtonButton(
                                        variant: MoxtonButtonVariant.secondary,
                                        label: strings.text('setLocation'),
                                        onPressed: () async {
                                          await Navigator.of(
                                            context,
                                            rootNavigator: true,
                                          ).push<void>(
                                            MaterialPageRoute<void>(
                                              builder: (_) => RanchEditPage(
                                                membership: membership,
                                              ),
                                            ),
                                          );
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                          if (_mapCollapsed)
                            const SizedBox(height: MoxtonSpacing.tight),
                        ],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      MoxtonSpacing.page,
                      MoxtonSpacing.tight,
                      MoxtonSpacing.page,
                      MoxtonSpacing.tight,
                    ),
                    child: Row(
                      children: [
                        if (selected != null) ...[
                          Container(
                            width: 8,
                            height: 8,
                            decoration: BoxDecoration(
                              color:
                                  zoneColors[selected.zoneId] ??
                                  MoxtonColors.accentBright,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: MoxtonSpacing.iconGap),
                        ],
                        Expanded(
                          child: Text(
                            selectedZones.isEmpty
                                ? strings.text('homeAllDevicesTitle')
                                : selectedZones.length == 1
                                ? selectedZones.single.name
                                : selectedZones.map((z) => z.name).join(' · '),
                            style: Theme.of(context).textTheme.bodySmall,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: MoxtonSpacing.tight),
                        Text(
                          strings.text(
                            visible.length == 1
                                ? 'homeSingleDevice'
                                : 'homeDeviceCount',
                            {'count': visible.length},
                          ),
                          style: Theme.of(context).textTheme.bodySmall,
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: MoxtonFilterGridTransition(
                      filterKey: filterSignature,
                      child: visible.isEmpty
                          ? Container(
                              alignment: Alignment.center,
                              // 在滚动视口外为底部同步胶囊及其触控区留出空间。
                              padding: const EdgeInsets.only(
                                bottom:
                                    kMinInteractiveDimension +
                                    MoxtonSpacing.tight * 2,
                              ),
                              child: SingleChildScrollView(
                                // 空间不足时优先露出底部操作按钮。
                                reverse: true,
                                padding: MoxtonSpacing.pageSides,
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(
                                      Icons.sensors_outlined,
                                      size: MoxtonIconSize.empty,
                                      color: MoxtonColors.textMuted,
                                    ),
                                    const SizedBox(height: MoxtonSpacing.tight),
                                    Text(
                                      strings.text(
                                        activeZoneIds.isNotEmpty &&
                                                devices.isNotEmpty
                                            ? 'homeNoDevices'
                                            : 'homeRanchNoDevices',
                                      ),
                                      style: Theme.of(
                                        context,
                                      ).textTheme.titleMedium,
                                      textAlign: TextAlign.center,
                                    ),
                                    const SizedBox(height: MoxtonSpacing.tight),
                                    if (activeZoneIds.isNotEmpty &&
                                        devices.isNotEmpty)
                                      if ((_resolveAdd(selected?.zoneId) ??
                                              onScan)
                                          case final addAction?)
                                        Wrap(
                                          alignment: WrapAlignment.center,
                                          spacing: MoxtonSpacing.tight,
                                          runSpacing: MoxtonSpacing.tight,
                                          children: [
                                            FilledButton.icon(
                                              onPressed: addAction,
                                              icon: const Icon(Icons.add),
                                              label: Text(
                                                strings.text(
                                                  !_hasAddAction
                                                      ? 'homeAddAnalyzer'
                                                      : 'addDevice',
                                                ),
                                              ),
                                            ),
                                            OutlinedButton(
                                              onPressed: _clearZoneFilters,
                                              child: Text(
                                                strings.text(
                                                  'homeViewAllZones',
                                                ),
                                              ),
                                            ),
                                          ],
                                        )
                                      else
                                        FilledButton(
                                          onPressed: _clearZoneFilters,
                                          child: Text(
                                            strings.text('homeViewAllZones'),
                                          ),
                                        )
                                    else if (onScan != null)
                                      FilledButton.icon(
                                        onPressed:
                                            _resolveAdd(selected?.zoneId) ??
                                            onScan,
                                        icon: const Icon(Icons.add),
                                        label: Text(
                                          strings.text(
                                            !_hasAddAction
                                                ? 'homeAddAnalyzer'
                                                : 'addDevice',
                                          ),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            )
                          : RefreshIndicator(
                              onRefresh: () async {
                                await ref.read(
                                  ranchZoneListRefreshProvider(scope),
                                )();
                                ref.invalidate(ranchWeatherProvider(scope));
                                ref.invalidate(ranchCachedZonesProvider(scope));
                              },
                              child: HomeDeviceCards(
                                key: _cardsKey,
                                scope: scope,
                                products: widget.products,
                                zones: zones,
                                selectedZone: selected?.zoneId,
                                selectedZones: activeZoneIds,
                                devices: devices,
                                canManage: manager,
                                zoneColors: zoneColors,
                                selectedSns: activeSelected,
                                onLongPressDevice: _enterDeviceEdit,
                                onToggleSelect: _toggleDeviceSelection,
                                onZoneTap: _openFullscreenMap,
                              ),
                            ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _DockAction {
  const _DockAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
}

class _HomeDeviceActionDock extends StatelessWidget {
  const _HomeDeviceActionDock({required this.actions});

  final List<_DockAction> actions;

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: const BoxDecoration(
      color: MoxtonColors.surfaceRaised,
      border: Border(top: BorderSide(color: MoxtonColors.border)),
    ),
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: MoxtonSpacing.inline,
          vertical: MoxtonSpacing.inline,
        ),
        child: Row(
          children: [
            for (final action in actions)
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(MoxtonRadius.control),
                  onTap: action.onTap,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 56),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 6,
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            action.icon,
                            size: MoxtonIconSize.regular,
                            color: action.onTap != null
                                ? MoxtonColors.textPrimary
                                : MoxtonColors.textMuted,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            action.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: Theme.of(context).textTheme.labelSmall
                                ?.copyWith(
                                  color: action.onTap != null
                                      ? MoxtonColors.textPrimary
                                      : MoxtonColors.textMuted,
                                ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    ),
  );
}

class RanchProfilePage extends ConsumerWidget {
  const RanchProfilePage({
    required this.scope,
    required this.onLocaleChanged,
    required this.developmentBootstrap,
    super.key,
  });

  final RanchScope scope;
  final ValueChanged<Locale> onLocaleChanged;
  final bool developmentBootstrap;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = RanchStrings.of(context);
    final user = ref.watch(ranchUserProvider);
    final membership = ref.watch(activeRanchMembershipProvider);
    final summary = ref.watch(ranchLocalSummaryProvider(scope));
    final attention = ref.watch(ranchSyncAttentionProvider(scope)).valueOrNull;
    final languageCode = Localizations.localeOf(context).languageCode;
    final bottomInset = math.max(
      96.0,
      MediaQuery.paddingOf(context).bottom + 84.0,
    );

    final rawName = (user?['display_name'] as String?)?.trim() ?? '';
    final email = (user?['email'] as String?)?.trim() ?? '';
    final phone = (user?['phone_e164'] as String?)?.trim() ?? '';
    final accountIdentifier = email.isNotEmpty ? email : phone;
    final displayTitle = rawName.isNotEmpty
        ? rawName
        : accountIdentifier.isNotEmpty
        ? accountIdentifier
        : identityText(context, 'currentAccount');
    final showAccountLine =
        rawName.isNotEmpty &&
        accountIdentifier.isNotEmpty &&
        accountIdentifier != displayTitle;
    final ranchRoleLine = developmentBootstrap
        ? strings.text('uiLocalDevelopmentAccount4bcddd')
        : membership != null
        ? '${membership.name} · ${identityText(context, membership.role.name)}'
        : strings.text('uiMoxtonRanchAccounte05140');

    final syncTrailing = summary.when(
      loading: () => const MoxtonSkeletonBox(
        width: 56,
        height: 24,
        radius: MoxtonRadius.pill,
      ),
      error: (_, _) => MoxtonStatusBadge(
        label: strings.text('error'),
        color: MoxtonColors.error,
      ),
      data: (value) {
        final pendingUpload = math.max(
          value.pendingCloudCount,
          attention?.unresolvedCount ?? 0,
        );
        final pendingTotal = pendingUpload + value.pendingAckCount;
        final failedTotal =
            (attention?.failedCount ?? 0) + value.failedAckCount;
        if (failedTotal > 0) {
          return MoxtonStatusBadge(
            label: strings.text('profileSyncFailedCount', {
              'count': failedTotal,
            }),
            color: MoxtonColors.error,
          );
        }
        if (pendingTotal == 0) {
          return Text(
            strings.text('syncQueueStatusSynced'),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.end,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: MoxtonColors.textMuted),
          );
        }
        return MoxtonStatusBadge(
          label: strings.text('profileSyncPendingCount', {
            'count': pendingTotal,
          }),
          color: MoxtonColors.accentBright,
        );
      },
    );

    return Scaffold(
      appBar: AppBar(title: Text(strings.text('uiProfilea4cea4'))),
      body: ListView(
        padding: EdgeInsets.fromLTRB(
          MoxtonSpacing.page,
          MoxtonSpacing.tight,
          MoxtonSpacing.page,
          bottomInset,
        ),
        children: [
          MoxtonCard(
            padding: EdgeInsets.zero,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                InkWell(
                  key: const ValueKey('profile-identity-card'),
                  onTap: developmentBootstrap
                      ? null
                      : () => Navigator.of(context, rootNavigator: true).push(
                          MaterialPageRoute<void>(
                            builder: (_) => const RanchAccountPage(),
                          ),
                        ),
                  child: Padding(
                    padding: MoxtonSpacing.cardPadding,
                    child: Row(
                      children: [
                        Container(
                          width: 48,
                          height: 48,
                          decoration: BoxDecoration(
                            color: MoxtonColors.surfaceSelected,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: MoxtonColors.accent.withValues(
                                alpha: 0.45,
                              ),
                            ),
                          ),
                          child: const Center(
                            child: Icon(
                              Icons.person_outline,
                              color: MoxtonColors.accentBright,
                              size: MoxtonIconSize.prominent,
                            ),
                          ),
                        ),
                        const SizedBox(width: MoxtonSpacing.regular),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                displayTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                              if (showAccountLine) ...[
                                const SizedBox(height: 2),
                                Text(
                                  accountIdentifier,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.bodySmall,
                                ),
                              ],
                              const SizedBox(height: MoxtonSpacing.inline),
                              Text(
                                ranchRoleLine,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: Theme.of(context).textTheme.bodyMedium,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: MoxtonSpacing.iconGap),
                        if (developmentBootstrap)
                          const MoxtonStatusBadge(
                            label: 'DEV',
                            color: MoxtonColors.warning,
                          )
                        else
                          const Icon(
                            Icons.chevron_right,
                            color: MoxtonColors.textMuted,
                          ),
                      ],
                    ),
                  ),
                ),
                const Divider(),
                InkWell(
                  key: const ValueKey('profile-switch-ranch-btn'),
                  onTap: developmentBootstrap
                      ? null
                      : () => showRanchSwitcherSheet(context),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minHeight: kMinInteractiveDimension,
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: MoxtonSpacing.card,
                        vertical: MoxtonSpacing.tight,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            Icons.swap_horiz_rounded,
                            size: MoxtonIconSize.regular,
                            color: developmentBootstrap
                                ? MoxtonColors.textMuted
                                : MoxtonColors.accentBright,
                          ),
                          const SizedBox(width: MoxtonSpacing.tight),
                          Expanded(
                            child: Text(
                              strings.text('switchRanch'),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: Theme.of(context).textTheme.labelLarge
                                  ?.copyWith(
                                    color: developmentBootstrap
                                        ? MoxtonColors.textMuted
                                        : MoxtonColors.textPrimary,
                                  ),
                            ),
                          ),
                          if (membership != null) ...[
                            const SizedBox(width: MoxtonSpacing.iconGap),
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 132),
                              child: Text(
                                membership.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.end,
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ],
                          const SizedBox(width: MoxtonSpacing.inline),
                          const Icon(
                            Icons.expand_more,
                            size: MoxtonIconSize.regular,
                            color: MoxtonColors.textMuted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: MoxtonSpacing.section),
          _ProfileSectionHeader(strings.text('profileSectionRanchSync')),
          _ProfileMenuGroup(
            children: [
              _ProfileMenuRow(
                icon: Icons.location_on_outlined,
                label: strings.text('profileRanchAndMembers'),
                onTap: () => Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RanchManagementPage(),
                  ),
                ),
              ),
              const _ProfileMenuDivider(),
              _ProfileMenuRow(
                key: const ValueKey('profile-sync-queue-row'),
                icon: Icons.sync_rounded,
                label: strings.text('syncQueueTitle'),
                trailing: syncTrailing,
                onTap: () => Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute<void>(
                    builder: (_) => RanchCloudQueuePage(scope: scope),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: MoxtonSpacing.section),
          _ProfileSectionHeader(strings.text('profileSectionPreferences')),
          _ProfileMenuGroup(
            children: [
              _ProfileMenuRow(
                key: const ValueKey('profile-language-row'),
                icon: Icons.translate,
                label: strings.text('uiLanguage3572fe'),
                trailingText: strings.text(
                  languageCode == 'zh' ? 'languageChinese' : 'languageEnglish',
                ),
                onTap: () async {
                  final current = languageCode == 'zh' ? 'zh' : 'en';
                  final picked = await showMoxtonPickerSheet<String>(
                    context,
                    title: strings.text('uiLanguage3572fe'),
                    items: const ['zh', 'en'],
                    selected: current,
                    label: (code) => strings.text(
                      code == 'zh' ? 'languageChinese' : 'languageEnglish',
                    ),
                  );
                  if (picked != null && picked != current) {
                    onLocaleChanged(
                      picked == 'zh'
                          ? const Locale('zh', 'CN')
                          : const Locale('en', 'AU'),
                    );
                  }
                },
              ),
              const _ProfileMenuDivider(),
              _ProfileMenuRow(
                icon: Icons.privacy_tip_outlined,
                label: strings.text('profileLegalPrivacy'),
                onTap: () => Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RanchLegalPage(),
                  ),
                ),
              ),
              const _ProfileMenuDivider(),
              _ProfileMenuRow(
                icon: Icons.chat_bubble_outline,
                label: strings.text('profileFeedback'),
                onTap: () => Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RanchFeedbackPage(),
                  ),
                ),
              ),
              const _ProfileMenuDivider(),
              _ProfileMenuRow(
                icon: Icons.system_update_outlined,
                label: strings.text('profileVersionInfo'),
                onTap: () => Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RanchVersionPage(),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ProfileSectionHeader extends StatelessWidget {
  const _ProfileSectionHeader(this.title);
  final String title;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(
      left: MoxtonSpacing.inline,
      bottom: MoxtonSpacing.iconGap,
    ),
    child: Text(
      title,
      style: Theme.of(context).textTheme.labelMedium?.copyWith(
        color: MoxtonColors.textMuted,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

class _ProfileMenuDivider extends StatelessWidget {
  const _ProfileMenuDivider();

  @override
  Widget build(BuildContext context) => const Divider(
    indent: MoxtonSpacing.card + MoxtonIconSize.regular + MoxtonSpacing.tight,
    endIndent: MoxtonSpacing.card,
  );
}

class _ProfileMenuGroup extends StatelessWidget {
  const _ProfileMenuGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => MoxtonCard(
    padding: EdgeInsets.zero,
    child: Column(children: children),
  );
}

class _ProfileMenuRow extends StatelessWidget {
  const _ProfileMenuRow({
    required this.icon,
    required this.label,
    this.trailingText,
    this.trailing,
    this.onTap,
    super.key,
  });

  final IconData icon;
  final String label;
  final String? trailingText;
  final Widget? trailing;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 56),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: MoxtonSpacing.card,
          vertical: MoxtonSpacing.tight,
        ),
        child: Row(
          children: [
            Icon(
              icon,
              color: MoxtonColors.textSecondary,
              size: MoxtonIconSize.regular,
            ),
            const SizedBox(width: MoxtonSpacing.tight),
            Expanded(
              child: Text(
                label,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: Theme.of(context).textTheme.bodyLarge,
              ),
            ),
            if (trailing != null) ...[
              const SizedBox(width: MoxtonSpacing.iconGap),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 144),
                child: trailing!,
              ),
            ] else if (trailingText != null && trailingText!.isNotEmpty) ...[
              const SizedBox(width: MoxtonSpacing.iconGap),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 128),
                child: Text(
                  trailingText!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
            const SizedBox(width: MoxtonSpacing.inline),
            const Icon(
              Icons.chevron_right,
              color: MoxtonColors.textMuted,
              size: MoxtonIconSize.regular,
            ),
          ],
        ),
      ),
    ),
  );
}

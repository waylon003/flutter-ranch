part of 'ranch_maps.dart';

class _MapAction extends StatelessWidget {
  const _MapAction({required this.icon, required this.label, this.onPressed});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => MoxtonMapControl(
    child: IconButton(tooltip: label, onPressed: onPressed, icon: Icon(icon)),
  );
}

String _mapLayerKey(MapType type) => switch (type) {
  MapType.satellite => 'mapSatellite',
  MapType.hybrid => 'mapHybrid',
  _ => 'mapStandard',
};
Future<MapType?> _chooseMapType(BuildContext context, MapType current) =>
    showMoxtonPickerSheet<MapType>(
      context,
      title: RanchStrings.of(context).text('mapLayers'),
      selected: current,
      items: const [MapType.satellite, MapType.hybrid, MapType.normal],
      icon: (type) => switch (type) {
        MapType.satellite => Icons.satellite_alt_outlined,
        MapType.hybrid => Icons.layers_outlined,
        _ => Icons.map_outlined,
      },
      label: (type) => RanchStrings.of(context).text(_mapLayerKey(type)),
    );

Future<void> _fitMap(
  GoogleMapController? map,
  Iterable<ZoneVertex> values, {
  double padding = 48,
  bool animate = true,
}) async {
  final points = values.toList();
  if (map == null || points.isEmpty) return;
  final minLat = points.map((p) => p.latitude).reduce(math.min);
  final maxLat = points.map((p) => p.latitude).reduce(math.max);
  final minLng = points.map((p) => p.longitude).reduce(math.min);
  final maxLng = points.map((p) => p.longitude).reduce(math.max);
  Future<void> move(CameraUpdate update) =>
      animate ? map.animateCamera(update) : map.moveCamera(update);
  try {
    if ((maxLat - minLat).abs() < 1e-6 && (maxLng - minLng).abs() < 1e-6) {
      await move(CameraUpdate.newLatLngZoom(LatLng(minLat, minLng), 16));
      return;
    }
    await move(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(minLat, minLng),
          northeast: LatLng(maxLat, maxLng),
        ),
        padding,
      ),
    );
  } on Object {
    try {
      await move(CameraUpdate.newLatLngZoom(_center(points), 14));
    } on Object {
      /* 离开页面后不再操纵已释放的原生控制器。 */
    }
  }
}

CameraPosition _defaultRanchCamera(WidgetRef ref, RanchScope scope) {
  final ranch = ref
      .read(ranchMembershipsProvider)
      .where((r) => r.id == scope.ranchId)
      .firstOrNull
      ?.ranch;
  final lat = ranch?['latitude'], lng = ranch?['longitude'];
  return CameraPosition(
    target: lat is num && lng is num
        ? LatLng(lat.toDouble(), lng.toDouble())
        : const LatLng(-25.2744, 133.7751),
    zoom: lat is num ? 14 : 4,
  );
}

CameraPosition _ranchCamera(
  WidgetRef ref,
  RanchScope scope,
  Iterable<ZoneVertex> values,
) {
  final stored = ref.read(ranchMapViewProvider(scope)).camera;
  if (stored != null) return stored;
  final points = values.toList();
  if (points.isNotEmpty) {
    return CameraPosition(target: _center(points), zoom: 14);
  }
  return _defaultRanchCamera(ref, scope);
}

/// 原项目的全屏地图操作面：分区详情、图层和绘制都在地图内完成。
class RanchMapWorkspacePage extends ConsumerStatefulWidget {
  const RanchMapWorkspacePage({
    required this.scope,
    this.selectedZoneId,
    super.key,
  });
  final RanchScope scope;
  final String? selectedZoneId;
  @override
  ConsumerState<RanchMapWorkspacePage> createState() => _MapWorkspaceState();
}

class _MapWorkspaceState extends ConsumerState<RanchMapWorkspacePage> {
  GoogleMapController? _map;
  String? _selected;
  bool _refreshing = false;
  String? _error;
  double _sheetHeight = 0.0;
  bool _showOverviewToast = false;
  final _bitmaps = ZoneMapBitmaps();
  Set<Marker> _deviceMarkers = {};
  int _markerEpoch = 0;
  String? _markerSignature;

  @override
  void initState() {
    super.initState();
    _selected = widget.selectedZoneId;
    Future.microtask(_refresh);
  }

  @override
  void dispose() {
    _markerEpoch++;
    super.dispose();
  }

  void _syncDeviceMarkers(
    List<LocalZone> zones,
    Map<String, List<ZoneVertex>> boundaries,
    Map<String, Color> colors,
    Map<String, int> deviceCounts,
    Map<String, ZoneMapZoneSummary> zoneSummaries,
    String headUnit,
  ) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final scaler = MediaQuery.textScalerOf(context);
    final parts = <String>[
      '$ratio',
      '${scaler.scale(11)}',
      headUnit,
      _selected ?? '',
      for (final zone in zones)
        if (boundaries.containsKey(zone.zoneId))
          () {
            final summary = zoneSummaries[zone.zoneId];
            final head = summary?.totalHead ?? 0;
            final whp = summary?.flocks.any((f) => f.inWithholding) ?? false;
            return '${zone.zoneId}:${zone.name}:$head:$whp:${deviceCounts[zone.zoneId] ?? 0}:${colors[zone.zoneId]?.toARGB32()}:${zone.boundaryGeoJson}';
          }(),
    ];
    final sig = parts.join('|');
    if (sig == _markerSignature) return;
    _markerSignature = sig;
    unawaited(
      _rebuildDeviceMarkers(
        zones,
        boundaries,
        colors,
        deviceCounts,
        zoneSummaries,
        headUnit,
        ratio,
        scaler,
      ),
    );
  }

  Future<void> _rebuildDeviceMarkers(
    List<LocalZone> zones,
    Map<String, List<ZoneVertex>> boundaries,
    Map<String, Color> colors,
    Map<String, int> deviceCounts,
    Map<String, ZoneMapZoneSummary> zoneSummaries,
    String headUnit,
    double ratio,
    TextScaler scaler,
  ) async {
    final epoch = ++_markerEpoch;
    final entries =
        <
          ({
            LocalZone zone,
            List<ZoneVertex> points,
            int headcount,
            bool hasWithholding,
            int deviceCount,
          })
        >[
          for (final zone in zones)
            if (boundaries[zone.zoneId] case final points?)
              () {
                final summary = zoneSummaries[zone.zoneId];
                return (
                  zone: zone,
                  points: points,
                  headcount: summary?.totalHead ?? 0,
                  hasWithholding:
                      summary?.flocks.any((f) => f.inWithholding) ?? false,
                  deviceCount: deviceCounts[zone.zoneId] ?? 0,
                );
              }(),
        ];
    if (entries.isEmpty) {
      if (mounted && _deviceMarkers.isNotEmpty) {
        setState(() => _deviceMarkers = {});
      }
      return;
    }
    try {
      final icons = await Future.wait([
        for (final entry in entries)
          _bitmaps.zoneFieldStatusBadge(
            headcount: entry.headcount,
            hasWithholding: entry.hasWithholding,
            deviceCount: entry.deviceCount,
            zoneColor: colors[entry.zone.zoneId] ?? MoxtonColors.accentBright,
            selected: _selected == entry.zone.zoneId,
            zoneLabel: entry.zone.name,
            headUnit: headUnit,
            ratio: ratio,
            textScaler: scaler,
          ),
      ]);
      if (!mounted || epoch != _markerEpoch) return;
      setState(() {
        _deviceMarkers = {
          for (var i = 0; i < entries.length; i++)
            Marker(
              markerId: MarkerId('workspace-devices-${entries[i].zone.zoneId}'),
              position: _visualCenter(entries[i].points),
              icon: icons[i],
              anchor: const Offset(.5, .5),
              infoWindow: InfoWindow(title: entries[i].zone.name),
              consumeTapEvents: true,
              onTap: () => unawaited(_select(entries[i].zone)),
              zIndexInt: _selected == entries[i].zone.zoneId ? 3 : 2,
            ),
        };
      });
    } on Object {
      /* 图标渲染失败时保留原生多边形交互，不阻塞全屏地图浏览。 */
    }
  }

  Future<void> _fitAllZones(Map<String, List<ZoneVertex>> boundaries) async {
    final animate = !mounted || !MediaQuery.disableAnimationsOf(context);
    final allPoints = boundaries.values.expand((p) => p).toList();
    if (_map != null && allPoints.isNotEmpty) {
      await _fitMap(_map, allPoints, animate: animate);
      return;
    }
    if (_map != null) {
      try {
        final update = CameraUpdate.newCameraPosition(
          _defaultRanchCamera(ref, widget.scope),
        );
        if (animate) {
          await _map!.animateCamera(update);
        } else {
          await _map!.moveCamera(update);
        }
      } on Object {
        /* 离开页面后不再操纵已释放的原生控制器。 */
      }
    }
  }

  Future<void> _refresh() async {
    if (!mounted || _refreshing) return;
    setState(() => _refreshing = true);
    try {
      final repository = ref.read(ranchZoneRepositoryProvider);
      await repository.refresh(widget.scope);
      await repository.refreshMapSummary(widget.scope);
      ref.invalidate(ranchZoneMapSummaryProvider(widget.scope));
      ref.invalidate(ranchZoneMapContextProvider(widget.scope));
      if (mounted) setState(() => _error = null);
    } catch (_) {
      if (mounted) setState(() => _error = 'mapRefreshFailed');
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _openTransferSheet(
    LocalZone sourceZone,
    List<ZoneMapFlockSummary> flocks,
    List<LocalZone> allZones,
  ) async {
    final strings = RanchStrings.of(context);
    if (flocks.isEmpty) {
      showMoxtonToast(
        context,
        strings.text('mapTransferNoFlock'),
        type: MoxtonToastType.warning,
      );
      return;
    }
    final targets = allZones
        .where((z) => z.zoneId != sourceZone.zoneId)
        .toList(growable: false);
    if (targets.isEmpty) {
      showMoxtonToast(
        context,
        strings.text('mapTransferNeedOtherZone'),
        type: MoxtonToastType.warning,
      );
      return;
    }

    final transferred = await showMoxtonSheet<bool>(
      context,
      (sheet) => _ZoneTransferSheet(
        sourceZone: sourceZone,
        flocks: flocks,
        targets: targets,
        onSubmit: (flockId, targetZoneId, head) async {
          final now = DateTime.now();
          final isoDate =
              '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
          final clientUuid = newFieldUuid();
          await ref
              .read(ranchDatabaseProvider)
              .queueFieldMutation(
                widget.scope,
                mutationId: newFieldUuid(),
                kind: 'livestock_movement',
                targetId: flockId,
                clientUuid: clientUuid,
                payload: {
                  'client_uuid': clientUuid,
                  'event_type': 'TRANSFER',
                  'event_date': isoDate,
                  'headcount_delta': head,
                  'from_zone_id': sourceZone.zoneId,
                  'to_zone_id': targetZoneId,
                  'source_ref_type': 'MANUAL',
                },
              );
          await ref.read(ranchFieldMutationSyncProvider).sync(widget.scope);
        },
      ),
      title: strings.text('mapTransferTitle'),
      subtitle: sourceZone.name,
    );

    if (transferred == true && mounted) {
      showMoxtonToast(
        context,
        strings.text('mapTransferQueued'),
        type: MoxtonToastType.success,
      );
      await _refresh();
    }
  }

  Future<void> _edit(
    LocalZone? zone, {
    bool draw = true,
    Color zoneColor = MoxtonColors.accentBright,
  }) async {
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => RanchZoneEditorPage(
          scope: widget.scope,
          zone: zone,
          startDrawing: draw,
          zoneColor: zoneColor,
        ),
      ),
    );
    if (mounted) await _refresh();
  }

  Future<void> _select(LocalZone zone) async {
    final animate = !mounted || !MediaQuery.disableAnimationsOf(context);
    setState(() {
      _selected = zone.zoneId;
      _showOverviewToast = false;
    });
    await _fitMap(
      _map,
      ZoneGeometry.read(zone.boundaryGeoJson) ?? [],
      animate: animate,
    );
  }

  void _dismissDetails(Map<String, List<ZoneVertex>> boundaries) {
    setState(() {
      _selected = null;
      _showOverviewToast = true;
    });
    unawaited(_fitAllZones(boundaries));
  }

  Future<void> _deleteZone(LocalZone zone) async {
    final strings = RanchStrings.of(context);
    final confirmed = await showMoxtonConfirmDialog(
      context,
      title: strings.text('mapDeleteZone'),
      message: strings.text('mapDeleteZoneNotice'),
      confirmLabel: strings.text('mapDeleteZone'),
      destructive: true,
      barrierDismissible: false,
    );
    if (confirmed != true || !mounted) return;
    try {
      await runWithMoxtonLoading(
        context,
        strings.text('deletingZone'),
        () => ref
            .read(ranchZoneRepositoryProvider)
            .deleteZone(widget.scope, zone.zoneId),
      );
      if (mounted) setState(() => _selected = null);
    } catch (error) {
      if (mounted) {
        identityMessage(
          context,
          identityFailureText(context, error),
          type: MoxtonToastType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context), scope = widget.scope;
    ref.watch(ranchZoneMapRefreshProvider(scope));
    final mapSummary = ref
        .watch(ranchZoneMapSummaryProvider(scope))
        .valueOrNull;
    final mapContext =
        ref.watch(ranchZoneMapContextProvider(scope)).valueOrNull ??
        const ZoneMapContext();
    final rawZones =
        ref.watch(ranchCachedZonesProvider(scope)).valueOrNull ?? [];
    final zones = orderLocalZones(
      rawZones,
      ref.watch(ranchZoneOrderProvider(scope)),
    );
    final devices =
        ref.watch(ranchCachedDevicesProvider(scope)).valueOrNull ?? [];
    final selected = zones.where((z) => z.zoneId == _selected).firstOrNull;
    final online = ref.watch(ranchInternetProvider).valueOrNull == true;
    final configured =
        ref.watch(ranchMapsConfiguredProvider).valueOrNull == true;
    final manager = _manager(ref, scope);
    final canOperate = _canOperateAssets(ref, scope);
    final view = ref.read(ranchMapViewProvider(scope));
    final boundaries = _boundaries(zones);
    final zoneSummaries = {
      for (final z in mapSummary?.zones ?? const <ZoneMapZoneSummary>[])
        z.id: z,
    };
    final colors = computeRanchZoneColors(
      mode: view.layerMode,
      zones: zones,
      boundaries: boundaries,
      summary: mapSummary,
      context: mapContext,
    );
    if (online && configured) view.loadedNativeOnce = true;
    final showNative = configured && (online || view.loadedNativeOnce);
    final fallbackDeviceCounts = <String, int>{};
    for (final device in devices) {
      final zoneId = device.zoneId;
      if (zoneId != null && zoneId.isNotEmpty) {
        fallbackDeviceCounts[zoneId] = (fallbackDeviceCounts[zoneId] ?? 0) + 1;
      }
    }
    final deviceCounts = _resolveDeviceCounts(fallbackDeviceCounts, mapSummary);
    final headUnit = strings.text('mapHeadUnit');
    final transfers = mapSummary?.recentTransfers ?? const [];
    final transferPolylines = view.showTransfers && mapSummary != null
        ? buildTransferPolylines(transfers: transfers, boundaries: boundaries)
        : const <Polyline>{};
    if (showNative) {
      _syncDeviceMarkers(
        zones,
        boundaries,
        colors,
        deviceCounts,
        zoneSummaries,
        headUnit,
      );
    }
    final selectedPoints = ZoneGeometry.read(selected?.boundaryGeoJson) ?? [];
    final selectedSummary = selected == null
        ? null
        : zoneSummaries[selected.zoneId];
    final selectedFlocks = selectedSummary?.flocks ?? const [];
    final selectedAreaHa =
        (selectedSummary?.areaHa != null && selectedSummary!.areaHa! > 0)
        ? selectedSummary.areaHa!
        : ZoneDrawing(selectedPoints).hectares;
    final selectedPendingTasks = selected == null
        ? 0
        : mapContext.pendingTasksForZone(
            selected.zoneId,
            selectedFlocks.map((f) => f.id),
          );
    final nextNewZoneColor = MoxtonColors
        .zonePalette[zones.length % MoxtonColors.zonePalette.length];
    return PopScope<String>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) Navigator.of(context).pop(_selected ?? '');
      },
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: Stack(
          children: [
            if (showNative)
              Positioned.fill(
                child: GoogleMap(
                  initialCameraPosition: _ranchCamera(
                    ref,
                    scope,
                    boundaries.values.expand((p) => p),
                  ),
                  mapType: view.type,
                  gestureRecognizers: {
                    Factory<OneSequenceGestureRecognizer>(
                      () => EagerGestureRecognizer(),
                    ),
                  },
                  myLocationButtonEnabled: false,
                  mapToolbarEnabled: false,
                  zoomControlsEnabled: false,
                  compassEnabled: false,
                  padding: MoxtonMapCameraMath.unoccludedMapPadding(
                    topChrome: MediaQuery.paddingOf(context).top + 168,
                    bottomPanelHeight: selected == null
                        ? 94
                        : (_sheetHeight > 0 ? _sheetHeight + 24 : 240),
                    horizontal: 16,
                    extraBottom: 16,
                  ),
                  onMapCreated: (controller) {
                    _map = controller;
                    if (view.camera == null) {
                      unawaited(
                        _fitMap(
                          controller,
                          boundaries.values.expand((p) => p),
                          animate: !MediaQuery.disableAnimationsOf(context),
                        ),
                      );
                    }
                  },
                  onCameraMove: (camera) => view.camera = camera,
                  polygons: _polygons(
                    boundaries,
                    {?_selected},
                    zoneColors: colors,
                    onSelected: (id) {
                      final zone = zones
                          .where((z) => z.zoneId == id)
                          .firstOrNull;
                      if (zone != null) unawaited(_select(zone));
                    },
                  ),
                  polylines: transferPolylines,
                  markers: _deviceMarkers,
                ),
              ),
            SafeArea(
              child: Padding(
                padding: MoxtonSpacing.mapPadding,
                child: MoxtonTopProgressBar(
                  visible: _refreshing,
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final reservedHeight =
                          176.0 +
                          (_showOverviewToast && selected == null
                              ? 56.0
                              : 0.0) +
                          (!(online && configured) ? 84.0 : 0.0) +
                          (_error != null ? 140.0 : 0.0) +
                          48.0;
                      final drawerContentMaxHeight = math.max(
                        140.0,
                        constraints.maxHeight - reservedHeight,
                      );
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              _MapAction(
                                icon: Icons.arrow_back,
                                label: strings.text('mapBack'),
                                onPressed: () =>
                                    Navigator.pop(context, _selected ?? ''),
                              ),
                              const SizedBox(width: MoxtonSpacing.tight),
                              Expanded(
                                child: MoxtonMapTitle(strings.text('mapTitle')),
                              ),
                              const SizedBox(width: MoxtonSpacing.tight),
                              _MapAction(
                                icon: Icons.layers_outlined,
                                label: strings.text('mapLayers'),
                                onPressed: showNative
                                    ? () async {
                                        final type = await _chooseMapType(
                                          context,
                                          view.type,
                                        );
                                        if (mounted && type != null) {
                                          setState(() => view.type = type);
                                        }
                                      }
                                    : null,
                              ),
                              const SizedBox(width: MoxtonSpacing.iconGap),
                              _MapSearchButton(
                                map: () => showNative ? _map : null,
                              ),
                            ],
                          ),
                          const SizedBox(height: MoxtonSpacing.tight),
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              spacing: MoxtonSpacing.iconGap,
                              children: [
                                MoxtonZoneTab(
                                  label: strings.text('uiAllZonesc6f34d'),
                                  selected: _selected == null,
                                  onTap: () => _dismissDetails(boundaries),
                                ),
                                for (final zone in zones)
                                  MoxtonZoneTab(
                                    label: zone.name,
                                    selected: _selected == zone.zoneId,
                                    indicatorColor: colors[zone.zoneId],
                                    showClearWhenSelected: true,
                                    onClear: () => _dismissDetails(boundaries),
                                    onTap: () => _select(zone),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: MoxtonSpacing.iconGap),
                          // V2.1 紧凑图层切换胶囊（默认分区色 / 业务线归属 / 放牧密度）+ 72h 转场虚线箭头开关
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              spacing: MoxtonSpacing.iconGap,
                              children: [
                                MoxtonFilterPill(
                                  key: const ValueKey('map-layer-zone'),
                                  label: strings.text('mapLayerZone'),
                                  active:
                                      view.layerMode == RanchMapLayerMode.zone,
                                  leadingIcon: Icons.palette_outlined,
                                  trailingIcon: null,
                                  onTap: () {
                                    MoxtonHaptics.selection();
                                    setState(
                                      () => view.layerMode =
                                          RanchMapLayerMode.zone,
                                    );
                                  },
                                ),
                                MoxtonFilterPill(
                                  key: const ValueKey('map-layer-enterprise'),
                                  label: strings.text('mapLayerEnterprise'),
                                  active:
                                      view.layerMode ==
                                      RanchMapLayerMode.enterprise,
                                  leadingIcon: Icons.business_outlined,
                                  trailingIcon: null,
                                  onTap: () {
                                    MoxtonHaptics.selection();
                                    setState(
                                      () => view.layerMode =
                                          RanchMapLayerMode.enterprise,
                                    );
                                  },
                                ),
                                MoxtonFilterPill(
                                  key: const ValueKey('map-layer-stocking'),
                                  label: strings.text('mapLayerStocking'),
                                  active:
                                      view.layerMode ==
                                      RanchMapLayerMode.stocking,
                                  leadingIcon: Icons.grass_outlined,
                                  trailingIcon: null,
                                  onTap: () {
                                    MoxtonHaptics.selection();
                                    setState(
                                      () => view.layerMode =
                                          RanchMapLayerMode.stocking,
                                    );
                                  },
                                ),
                                MoxtonFilterPill(
                                  key: const ValueKey('map-transfers-toggle'),
                                  label: transfers.isNotEmpty
                                      ? '${strings.text('mapTransfers72h')} (${transfers.length})'
                                      : strings.text('mapTransfers72h'),
                                  active: view.showTransfers,
                                  leadingIcon: Icons.alt_route_rounded,
                                  trailingIcon: null,
                                  onTap: () {
                                    MoxtonHaptics.selection();
                                    setState(
                                      () => view.showTransfers =
                                          !view.showTransfers,
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                          if (_showOverviewToast && selected == null)
                            Padding(
                              padding: const EdgeInsets.only(
                                top: MoxtonSpacing.iconGap,
                              ),
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: MoxtonMapStatusToast(
                                  visible: true,
                                  label: strings.text('mapOverviewStatus', {
                                    'zones': zones.length,
                                    'devices': devices.length,
                                  }),
                                  onTap: () {
                                    setState(() => _showOverviewToast = false);
                                    unawaited(_fitAllZones(boundaries));
                                  },
                                ),
                              ),
                            ),
                          if (!(online && configured))
                            Padding(
                              padding: const EdgeInsets.only(
                                top: MoxtonSpacing.tight,
                              ),
                              child: MoxtonMapControl(
                                child: Padding(
                                  padding: MoxtonSpacing.controlPadding,
                                  child: Text(
                                    strings.text(
                                      showNative
                                          ? 'mapOfflineCached'
                                          : 'mapOffline',
                                    ),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.bodySmall,
                                  ),
                                ),
                              ),
                            ),

                          Expanded(
                            child: LayoutBuilder(
                              builder: (context, mapConstraints) => Stack(
                                children: [
                                  if (!showNative)
                                    Positioned.fill(
                                      child: RanchOfflineOutline(
                                        boundaries: boundaries,
                                        selectedZoneId: _selected,
                                        bottomOcclusion: selected == null
                                            ? 0.0
                                            : (_sheetHeight > 0
                                                  ? _sheetHeight * 0.35
                                                  : 72),
                                        zoneColors: colors,
                                        deviceCounts: deviceCounts,
                                        zoneSummaries: zoneSummaries,
                                        transfers: transfers,
                                        showTransfers: view.showTransfers,
                                        headUnit: headUnit,
                                        zoneNames: {
                                          for (final z in zones)
                                            z.zoneId: z.name,
                                        },
                                      ),
                                    ),
                                  if (mapConstraints.maxHeight >=
                                      kMinInteractiveDimension +
                                          MoxtonSpacing.tight)
                                    Positioned(
                                      right: 0,
                                      bottom: MoxtonSpacing.tight,
                                      child: _MapAction(
                                        icon: Icons.center_focus_strong,
                                        label: strings.text('mapFitAll'),
                                        onPressed: showNative
                                            ? () => _dismissDetails(boundaries)
                                            : null,
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                          MoxtonLinkedMapSheet(
                            visible: selected != null,
                            onHeightChanged: (height) {
                              if ((height - _sheetHeight).abs() >= 2.0) {
                                setState(() => _sheetHeight = height);
                                if (selected != null && _map != null) {
                                  unawaited(
                                    _fitMap(
                                      _map,
                                      selectedPoints,
                                      animate: !MediaQuery.disableAnimationsOf(
                                        context,
                                      ),
                                    ),
                                  );
                                }
                              }
                            },
                            onDismiss: () => _dismissDetails(boundaries),
                            child: selected == null
                                ? const SizedBox.shrink()
                                : ConstrainedBox(
                                    constraints: BoxConstraints(
                                      maxHeight: drawerContentMaxHeight,
                                    ),
                                    child: SingleChildScrollView(
                                      child: Column(
                                        mainAxisSize: MainAxisSize.min,
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Container(
                                                width: 10,
                                                height: 10,
                                                decoration: BoxDecoration(
                                                  color:
                                                      colors[selected.zoneId] ??
                                                      MoxtonColors.accentBright,
                                                  shape: BoxShape.circle,
                                                ),
                                              ),
                                              const SizedBox(
                                                width: MoxtonSpacing.iconGap,
                                              ),
                                              Expanded(
                                                child: Text(
                                                  selected.name,
                                                  style: Theme.of(
                                                    context,
                                                  ).textTheme.titleLarge,
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                              IconButton(
                                                tooltip: strings.text(
                                                  'mapCloseDetails',
                                                ),
                                                onPressed: () =>
                                                    _dismissDetails(boundaries),
                                                icon: const Icon(Icons.close),
                                              ),
                                            ],
                                          ),
                                          Text(
                                            strings.text('mapZoneSummary', {
                                              'devices':
                                                  deviceCounts[selected
                                                      .zoneId] ??
                                                  0,
                                              'area': selectedAreaHa
                                                  .toStringAsFixed(2),
                                            }),
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodyMedium
                                                ?.copyWith(
                                                  fontFeatures:
                                                      MoxtonType.figures,
                                                ),
                                          ),
                                          const SizedBox(
                                            height: MoxtonSpacing.inline,
                                          ),
                                          Wrap(
                                            spacing: MoxtonSpacing.iconGap,
                                            runSpacing: MoxtonSpacing.inline,
                                            children: [
                                              MoxtonStatusBadge(
                                                key: const ValueKey(
                                                  'map-zone-pending-tasks-badge',
                                                ),
                                                label: strings.text(
                                                  'mapZonePendingTasks',
                                                  {
                                                    'count':
                                                        selectedPendingTasks,
                                                  },
                                                ),
                                                color: selectedPendingTasks > 0
                                                    ? MoxtonColors.warning
                                                    : MoxtonColors
                                                          .textSecondary,
                                                icon: Icons.task_alt_outlined,
                                              ),
                                              if (selectedSummary?.dsePerHa !=
                                                  null)
                                                MoxtonStatusBadge(
                                                  label: strings.text(
                                                    'mapDensityUnit',
                                                    {
                                                      'value': selectedSummary!
                                                          .dsePerHa!
                                                          .toStringAsFixed(1),
                                                    },
                                                  ),
                                                  color: stockingDensityColor(
                                                    selectedSummary.dsePerHa,
                                                  ),
                                                  icon: Icons.grass_outlined,
                                                ),
                                            ],
                                          ),
                                          const SizedBox(
                                            height: MoxtonSpacing.iconGap,
                                          ),
                                          if (selectedFlocks.isEmpty)
                                            Text(
                                              strings.text('mapZoneNoFlocks'),
                                              style: Theme.of(
                                                context,
                                              ).textTheme.bodySmall,
                                            )
                                          else
                                            ConstrainedBox(
                                              constraints: BoxConstraints(
                                                maxHeight: _error != null
                                                    ? 84.0
                                                    : 124.0,
                                              ),
                                              child: SingleChildScrollView(
                                                child: Column(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    for (final flock
                                                        in selectedFlocks)
                                                      Padding(
                                                        padding:
                                                            const EdgeInsets.only(
                                                              bottom:
                                                                  MoxtonSpacing
                                                                      .inline,
                                                            ),
                                                        child: Container(
                                                          padding:
                                                              const EdgeInsets.symmetric(
                                                                horizontal:
                                                                    MoxtonSpacing
                                                                        .tight,
                                                                vertical:
                                                                    MoxtonSpacing
                                                                        .iconGap,
                                                              ),
                                                          decoration: BoxDecoration(
                                                            color: MoxtonColors
                                                                .surfaceRaised,
                                                            borderRadius:
                                                                BorderRadius.circular(
                                                                  MoxtonRadius
                                                                      .control,
                                                                ),
                                                            border: Border.all(
                                                              color:
                                                                  flock
                                                                      .inWithholding
                                                                  ? MoxtonColors
                                                                        .error
                                                                        .withValues(
                                                                          alpha:
                                                                              0.6,
                                                                        )
                                                                  : MoxtonColors
                                                                        .border,
                                                            ),
                                                          ),
                                                          child: Column(
                                                            crossAxisAlignment:
                                                                CrossAxisAlignment
                                                                    .start,
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              Row(
                                                                children: [
                                                                  Expanded(
                                                                    child: Text(
                                                                      flock
                                                                          .name,
                                                                      maxLines:
                                                                          1,
                                                                      overflow:
                                                                          TextOverflow
                                                                              .ellipsis,
                                                                      style: Theme.of(
                                                                        context,
                                                                      ).textTheme.titleSmall,
                                                                    ),
                                                                  ),
                                                                  const SizedBox(
                                                                    width: MoxtonSpacing
                                                                        .iconGap,
                                                                  ),
                                                                  Text(
                                                                    '${flock.quantity ?? 0} $headUnit',
                                                                    style: MoxtonType
                                                                        .tooltip,
                                                                  ),
                                                                ],
                                                              ),
                                                              if (flock
                                                                  .inWithholding) ...[
                                                                const SizedBox(
                                                                  height:
                                                                      MoxtonSpacing
                                                                          .inline,
                                                                ),
                                                                MoxtonStatusBadge(
                                                                  label: strings.text(
                                                                    'withholdingBadge',
                                                                    {
                                                                      'date': formatWithholdingDate(
                                                                        context,
                                                                        flock
                                                                            .withholdingUntil
                                                                            ?.toIso8601String(),
                                                                      ),
                                                                    },
                                                                  ),
                                                                  color:
                                                                      MoxtonColors
                                                                          .error,
                                                                  icon: Icons
                                                                      .warning_amber_rounded,
                                                                ),
                                                              ],
                                                            ],
                                                          ),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ),
                                            ),
                                          if (canOperate || manager)
                                            Padding(
                                              padding: const EdgeInsets.only(
                                                top: MoxtonSpacing.iconGap,
                                              ),
                                              child: Wrap(
                                                spacing: MoxtonSpacing.iconGap,
                                                runSpacing:
                                                    MoxtonSpacing.iconGap,
                                                crossAxisAlignment:
                                                    WrapCrossAlignment.center,
                                                children: [
                                                  if (canOperate) ...[
                                                    OutlinedButton.icon(
                                                      key: const ValueKey(
                                                        'map-action-transfer-btn',
                                                      ),
                                                      onPressed: () =>
                                                          _openTransferSheet(
                                                            selected,
                                                            selectedFlocks,
                                                            zones,
                                                          ),
                                                      icon: const Icon(
                                                        Icons
                                                            .swap_horiz_rounded,
                                                      ),
                                                      label: Text(
                                                        strings.text(
                                                          'mapActionTransfer',
                                                        ),
                                                      ),
                                                    ),
                                                    OutlinedButton.icon(
                                                      key: const ValueKey(
                                                        'map-action-apply-btn',
                                                      ),
                                                      onPressed: () async {
                                                        await showInventoryApplicationSheet(
                                                          context,
                                                          ref,
                                                          scope,
                                                          initialTargetType:
                                                              selectedFlocks
                                                                  .isNotEmpty
                                                              ? 'FLOCK'
                                                              : 'ZONE',
                                                          initialTargetId:
                                                              selectedFlocks
                                                                  .isNotEmpty
                                                              ? selectedFlocks
                                                                    .first
                                                                    .id
                                                              : selected.zoneId,
                                                        );
                                                        if (mounted) {
                                                          await _refresh();
                                                        }
                                                      },
                                                      icon: const Icon(
                                                        Icons
                                                            .medication_outlined,
                                                      ),
                                                      label: Text(
                                                        strings.text(
                                                          'mapActionApplyInput',
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                  if (manager) ...[
                                                    FilledButton.icon(
                                                      key: const ValueKey(
                                                        'map-action-edit-zone-btn',
                                                      ),
                                                      onPressed: online
                                                          ? () => _edit(
                                                              selected,
                                                              draw:
                                                                  online &&
                                                                  configured,
                                                              zoneColor:
                                                                  colors[selected
                                                                      .zoneId] ??
                                                                  MoxtonColors
                                                                      .accentBright,
                                                            )
                                                          : null,
                                                      icon: const Icon(
                                                        Icons.edit_outlined,
                                                      ),
                                                      label: Text(
                                                        strings.text(
                                                          'zoneEdit',
                                                        ),
                                                      ),
                                                    ),
                                                    IconButton(
                                                      tooltip: strings.text(
                                                        'mapDeleteZone',
                                                      ),
                                                      onPressed: online
                                                          ? () => _deleteZone(
                                                              selected,
                                                            )
                                                          : null,
                                                      color: MoxtonColors.error,
                                                      icon: const Icon(
                                                        Icons.delete_outline,
                                                      ),
                                                    ),
                                                  ],
                                                ],
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ),
                          ),
                          if (selected == null && manager)
                            Wrap(
                              spacing: MoxtonSpacing.tight,
                              runSpacing: MoxtonSpacing.tight,
                              children: [
                                FilledButton.icon(
                                  onPressed: online && configured
                                      ? () => _edit(
                                          null,
                                          zoneColor: nextNewZoneColor,
                                        )
                                      : null,
                                  icon: const Icon(Icons.draw_outlined),
                                  label: Text(strings.text('mapDrawZone')),
                                ),
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    backgroundColor: MoxtonColors.overlay,
                                  ),
                                  onPressed: online
                                      ? () => _edit(
                                          null,
                                          draw: false,
                                          zoneColor: nextNewZoneColor,
                                        )
                                      : null,
                                  icon: const Icon(Icons.add),
                                  label: Text(strings.text('mapQuickZone')),
                                ),
                              ],
                            ),
                          if (_error != null)
                            const SizedBox(height: MoxtonSpacing.iconGap),
                          MoxtonInlineAlert(
                            message: _error == null
                                ? null
                                : strings.text(_error!),
                            onRetry: _refresh,
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ZoneTransferSheet extends StatefulWidget {
  const _ZoneTransferSheet({
    required this.sourceZone,
    required this.flocks,
    required this.targets,
    required this.onSubmit,
  });

  final LocalZone sourceZone;
  final List<ZoneMapFlockSummary> flocks;
  final List<LocalZone> targets;
  final Future<void> Function(String flockId, String targetZoneId, int head)
  onSubmit;

  @override
  State<_ZoneTransferSheet> createState() => _ZoneTransferSheetState();
}

class _ZoneTransferSheetState extends State<_ZoneTransferSheet> {
  late String _selectedFlockId;
  late String? _targetZoneId;
  late final TextEditingController _headcountController;
  String? _errorText;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _selectedFlockId = widget.flocks.first.id;
    _targetZoneId = widget.targets.first.zoneId;
    _headcountController = TextEditingController(
      text: '${widget.flocks.first.quantity ?? 1}',
    );
  }

  @override
  void dispose() {
    _headcountController.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_submitting || _targetZoneId == null) return;
    final strings = RanchStrings.of(context);
    final head = int.tryParse(_headcountController.text.trim());
    if (head == null || head <= 0) {
      setState(() => _errorText = strings.text('mapTransferInvalidHeadcount'));
      return;
    }
    setState(() {
      _submitting = true;
      _errorText = null;
    });
    try {
      await widget.onSubmit(_selectedFlockId, _targetZoneId!, head);
      if (mounted) Navigator.pop(context, true);
    } on Object {
      if (mounted) {
        setState(() => _submitting = false);
        showMoxtonToast(
          context,
          strings.text('loadError'),
          type: MoxtonToastType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.flocks.length > 1) ...[
          MoxtonSelectField<String>(
            label: strings.text('mapTransferFlock'),
            value: _selectedFlockId,
            items: [for (final f in widget.flocks) f.id],
            itemLabel: (id) {
              final f = widget.flocks
                  .where((item) => item.id == id)
                  .firstOrNull;
              if (f == null) return id;
              return '${f.name} (${f.quantity ?? 0} ${strings.text('mapHeadUnit')})';
            },
            onChanged: (value) {
              if (value == null) return;
              final f = widget.flocks
                  .where((item) => item.id == value)
                  .firstOrNull;
              setState(() {
                _selectedFlockId = value;
                if (f?.quantity != null) {
                  _headcountController.text = '${f!.quantity}';
                }
                _errorText = null;
              });
            },
          ),
          const SizedBox(height: MoxtonSpacing.tight),
        ],
        MoxtonSelectField<String>(
          label: strings.text('mapTransferTargetZone'),
          value: _targetZoneId,
          items: [for (final z in widget.targets) z.zoneId],
          itemLabel: (id) =>
              widget.targets.where((z) => z.zoneId == id).firstOrNull?.name ??
              id,
          onChanged: (value) => setState(() {
            _targetZoneId = value;
            _errorText = null;
          }),
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        TextField(
          controller: _headcountController,
          keyboardType: TextInputType.number,
          style: Theme.of(
            context,
          ).textTheme.bodyLarge?.copyWith(fontFeatures: MoxtonType.figures),
          decoration: InputDecoration(
            labelText: strings.text('mapTransferHeadcount'),
            suffixText: strings.text('mapHeadUnit'),
            errorText: _errorText,
          ),
          onChanged: (_) {
            if (_errorText != null) setState(() => _errorText = null);
          },
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: _submitting
                    ? null
                    : () => Navigator.pop(context, false),
                child: Text(strings.text('cancel')),
              ),
            ),
            const SizedBox(width: MoxtonSpacing.tight),
            Expanded(
              flex: 2,
              child: FilledButton(
                key: const ValueKey('map-transfer-confirm-btn'),
                onPressed: _submitting || _targetZoneId == null
                    ? null
                    : _confirm,
                child: Text(strings.text('mapTransferConfirm')),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

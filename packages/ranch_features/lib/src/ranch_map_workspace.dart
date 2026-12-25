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
  ) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final scaler = MediaQuery.textScalerOf(context);
    final parts = <String>[
      '$ratio',
      '${scaler.scale(11)}',
      _selected ?? '',
      for (final zone in zones)
        if (boundaries.containsKey(zone.zoneId))
          '${zone.zoneId}:${zone.name}:${deviceCounts[zone.zoneId] ?? 0}:${colors[zone.zoneId]?.toARGB32()}:${zone.boundaryGeoJson}',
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
    double ratio,
    TextScaler scaler,
  ) async {
    final epoch = ++_markerEpoch;
    final entries = <({LocalZone zone, List<ZoneVertex> points, int count})>[
      for (final zone in zones)
        if (boundaries[zone.zoneId] case final points?)
          (zone: zone, points: points, count: deviceCounts[zone.zoneId] ?? 0),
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
          _bitmaps.zoneDeviceBadge(
            count: entry.count,
            zoneColor: colors[entry.zone.zoneId] ?? MoxtonColors.accentBright,
            selected: _selected == entry.zone.zoneId,
            zoneLabel: entry.zone.name,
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
      await ref.read(ranchZoneRepositoryProvider).refresh(widget.scope);
      await ref
          .read(ranchZoneRepositoryProvider)
          .refreshMapSummary(widget.scope);
      ref.invalidate(ranchZoneMapSummaryProvider(widget.scope));
      if (mounted) setState(() => _error = null);
    } catch (_) {
      if (mounted) setState(() => _error = 'mapRefreshFailed');
    } finally {
      if (mounted) setState(() => _refreshing = false);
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
    final view = ref.read(ranchMapViewProvider(scope)),
        boundaries = _boundaries(zones),
        colors = _zoneColors(zones);
    if (online && configured) view.loadedNativeOnce = true;
    final showNative = configured && (online || view.loadedNativeOnce);
    final deviceCounts = <String, int>{};
    for (final device in devices) {
      final zoneId = device.zoneId;
      if (zoneId != null && zoneId.isNotEmpty) {
        deviceCounts[zoneId] = (deviceCounts[zoneId] ?? 0) + 1;
      }
    }
    if (showNative) {
      _syncDeviceMarkers(zones, boundaries, colors, deviceCounts);
    }
    final selectedPoints = ZoneGeometry.read(selected?.boundaryGeoJson) ?? [];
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
                    topChrome: MediaQuery.paddingOf(context).top + 116,
                    bottomPanelHeight: selected == null
                        ? 94
                        : (_sheetHeight > 0 ? _sheetHeight + 24 : 200),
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
                  markers: _deviceMarkers,
                ),
              ),
            SafeArea(
              child: Padding(
                padding: MoxtonSpacing.mapPadding,
                child: MoxtonTopProgressBar(
                  visible: _refreshing,
                  child: Column(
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
                          _MapSearchButton(map: () => showNative ? _map : null),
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
                                style: Theme.of(context).textTheme.bodySmall,
                              ),
                            ),
                          ),
                        ),

                      if (showNative)
                        const Spacer()
                      else
                        Expanded(
                          child: RanchOfflineOutline(
                            boundaries: boundaries,
                            selectedZoneId: _selected,
                            bottomOcclusion: selected == null
                                ? 0.0
                                : (_sheetHeight > 0 ? _sheetHeight * 0.35 : 72),
                            zoneColors: colors,
                            deviceCounts: deviceCounts,
                            zoneNames: {
                              for (final z in zones) z.zoneId: z.name,
                            },
                          ),
                        ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: _MapAction(
                          icon: Icons.center_focus_strong,
                          label: strings.text('mapFitAll'),
                          onPressed: showNative
                              ? () => _dismissDetails(boundaries)
                              : null,
                        ),
                      ),
                      const SizedBox(height: MoxtonSpacing.tight),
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
                            : Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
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
                                          deviceCounts[selected.zoneId] ?? 0,
                                      'area': ZoneDrawing(
                                        selectedPoints,
                                      ).hectares.toStringAsFixed(2),
                                    }),
                                    style: Theme.of(context)
                                        .textTheme
                                        .bodyMedium
                                        ?.copyWith(
                                          fontFeatures: MoxtonType.figures,
                                        ),
                                  ),
                                  if (manager)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        top: MoxtonSpacing.tight,
                                      ),
                                      child: Row(
                                        children: [
                                          Expanded(
                                            child: FilledButton.icon(
                                              onPressed: online
                                                  ? () => _edit(
                                                      selected,
                                                      draw:
                                                          online && configured,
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
                                                strings.text('zoneEdit'),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(
                                            width: MoxtonSpacing.iconGap,
                                          ),
                                          IconButton(
                                            tooltip: strings.text(
                                              'mapDeleteZone',
                                            ),
                                            onPressed: online
                                                ? () => _deleteZone(selected)
                                                : null,
                                            color: MoxtonColors.error,
                                            icon: const Icon(
                                              Icons.delete_outline,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                      ),
                      if (selected == null && manager)
                        Wrap(
                          spacing: MoxtonSpacing.tight,
                          runSpacing: MoxtonSpacing.tight,
                          children: [
                            FilledButton.icon(
                              onPressed: online && configured
                                  ? () =>
                                        _edit(null, zoneColor: nextNewZoneColor)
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
                      MoxtonInlineAlert(
                        message: _error == null ? null : strings.text(_error!),
                        onRetry: _refresh,
                      ),
                    ],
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

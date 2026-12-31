part of 'ranch_maps.dart';

class _MapAction extends StatelessWidget {
  const _MapAction({
    required this.icon,
    required this.label,
    this.onPressed,
    this.active = false,
    this.size = kMinInteractiveDimension,
    super.key,
  });
  final bool active;
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final double size;
  @override
  Widget build(BuildContext context) => MoxtonMapControl(
    child: SizedBox(
      width: size,
      height: size,
      child: IconButton(
        tooltip: label,
        onPressed: onPressed,
        padding: EdgeInsets.zero,
        constraints: BoxConstraints.tightFor(width: size, height: size),
        style: IconButton.styleFrom(
          minimumSize: Size(size, size),
          fixedSize: Size(size, size),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          padding: EdgeInsets.zero,
        ),
        icon: active
            ? Badge(
                key: const ValueKey('map-layers-active'),
                backgroundColor: MoxtonColors.accentBright,
                child: Icon(icon),
              )
            : Icon(icon),
      ),
    ),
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

Future<void> _showMapLayers(
  BuildContext context,
  RanchMapView view, {
  required bool native,
  bool route = false,
  required int count,
  required StateSetter updateMap,
}) {
  final tr = RanchStrings.of(context).text;
  return showMoxtonSheet<void>(
    context,
    title: tr('mapLayers'),
    (_) => StatefulBuilder(
      builder: (_, updateSheet) {
        void change(VoidCallback apply) {
          if (!context.mounted) return;
          updateMap(apply);
          updateSheet(() {});
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (native) ...[
              Text(tr('mapBaseLayer')),
              Wrap(
                spacing: MoxtonSpacing.iconGap,
                children: [
                  for (final type in [
                    MapType.satellite,
                    MapType.hybrid,
                    MapType.normal,
                  ])
                    MoxtonZoneTab(
                      label: tr(_mapLayerKey(type)),
                      selected: view.type == type,
                      onTap: () => change(() => view.type = type),
                    ),
                ],
              ),
              const SizedBox(height: MoxtonSpacing.tight),
            ],
            Text(tr('mapZoneColour')),
            Wrap(
              spacing: MoxtonSpacing.iconGap,
              children: [
                for (final mode in RanchMapLayerMode.values)
                  MoxtonZoneTab(
                    key: ValueKey('map-layer-${mode.name}'),
                    label: tr(switch (mode) {
                      RanchMapLayerMode.zone => 'mapLayerZone',
                      RanchMapLayerMode.enterprise => 'mapLayerEnterprise',
                      RanchMapLayerMode.landUse => 'mapLayerLandUse',
                      RanchMapLayerMode.stocking => 'mapLayerStocking',
                    }),
                    selected: view.layerMode == mode,
                    onTap: () => change(() => view.layerMode = mode),
                  ),
              ],
            ),
            const SizedBox(height: MoxtonSpacing.iconGap),
            const Divider(),
            SwitchListTile.adaptive(
              key: const ValueKey('map-facilities-toggle'),
              contentPadding: EdgeInsets.zero,
              title: Text(tr('pinFacilities')),
              value: route || view.showFacilities,
              onChanged: route
                  ? null
                  : (enabled) => change(() => view.showFacilities = enabled),
            ),
            SwitchListTile.adaptive(
              key: const ValueKey('map-transfers-toggle'),
              contentPadding: EdgeInsets.zero,
              title: Text(
                count > 0
                    ? "${tr('mapTransfers72h')} ($count)"
                    : tr('mapTransfers72h'),
              ),
              value: view.showTransfers,
              onChanged: (enabled) =>
                  change(() => view.showTransfers = enabled),
            ),
          ],
        );
      },
    ),
  );
}

class _LandUseLegend extends StatelessWidget {
  const _LandUseLegend({
    required this.hasUnset,
    this.compact = false,
    this.notice,
  });

  final bool hasUnset;
  final bool compact;
  final Widget? notice;

  @override
  Widget build(BuildContext context) {
    final tr = RanchStrings.of(context).text;
    final items = {
      for (final entry in MoxtonColors.landUsePalette.entries)
        'landUse_${entry.key}': entry.value,
      if (hasUnset) 'landUseUnset': MoxtonColors.mapUnassigned,
    };
    final labels = Wrap(
      spacing: MoxtonSpacing.tight,
      runSpacing: MoxtonSpacing.inline,
      children: [
        for (final item in items.entries)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.circle, size: 10, color: item.value),
              const SizedBox(width: MoxtonSpacing.inline),
              Text(tr(item.key), style: Theme.of(context).textTheme.labelSmall),
            ],
          ),
      ],
    );
    return MoxtonMapControl(
      key: const ValueKey('map-land-use-legend'),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: MoxtonSpacing.tight,
          vertical: MoxtonSpacing.iconGap,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: MoxtonSpacing.inline,
          children: [
            ?notice,
            if (compact)
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: labels,
              )
            else
              labels,
          ],
        ),
      ),
    );
  }
}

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
    this.transferRoute,
    super.key,
  });
  final RanchScope scope;
  final String? selectedZoneId;
  final String? transferRoute;
  @override
  ConsumerState<RanchMapWorkspacePage> createState() => _MapWorkspaceState();
}

class _MapWorkspaceState extends ConsumerState<RanchMapWorkspacePage>
    with SingleTickerProviderStateMixin {
  late final AnimationController _landing;
  Map<String, ZoneHeadRoll> _rolls = const {};
  void _playLanding(
    String from,
    String to,
    int head,
    Map<String, ZoneMapZoneSummary> before,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return;
    // 限制原生标记位图生成频率，静止时没有定时器。
    int lastFrame = -1;
    void frame() {
      final progress = _landing.value;
      final current = (progress * 24).floor();
      if (current == lastFrame) return;
      lastFrame = current;
      setState(
        () => _rolls = progress == 1
            ? const {}
            : {
                from: ZoneHeadRoll(
                  before[from]?.totalHead ?? head,
                  -head,
                  progress,
                ),
                to: ZoneHeadRoll(before[to]?.totalHead ?? 0, head, progress),
              },
      );
    }

    _landing.stop();
    _landing.addListener(frame);
    _landing
        .forward(from: 0)
        .whenCompleteOrCancel(() => _landing.removeListener(frame));
  }

  GoogleMapController? _map;
  LatLng? _outlineCenter;
  String? _selected;
  String? _highlightedFlockId;
  String? _highlightedDeviceKey;
  bool _searchExpanded = false;
  bool _manualRefreshing = false;
  double _sheetHeight = 0.0;
  final _highlightedItemKey = GlobalKey();
  final _bitmaps = ZoneMapBitmaps();
  Set<Marker> _deviceMarkers = {};
  int _markerEpoch = 0;
  String? _markerSignature;

  @override
  void initState() {
    super.initState();
    _landing = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    );
    _selected = widget.selectedZoneId;
  }

  @override
  void dispose() {
    _landing.dispose();
    _markerEpoch++;
    super.dispose();
  }

  void _syncDeviceMarkers(
    List<LocalZone> zones,
    Map<String, List<ZoneVertex>> boundaries,
    Map<String, Color> colors,
    Map<String, ZoneMapZoneSummary> zoneSummaries,
    String headUnit,
  ) {
    final ratio = MediaQuery.devicePixelRatioOf(context);
    final scaler = MediaQuery.textScalerOf(context);
    final parts = <String>[
      '$ratio',
      for (final entry in _rolls.entries)
        '${entry.key}:${entry.value.progress}',
      '${scaler.scale(11)}',
      headUnit,
      _selected ?? '',
      for (final zone in zones)
        if (boundaries.containsKey(zone.zoneId))
          () {
            final summary = zoneSummaries[zone.zoneId];
            final head = summary?.totalHead ?? 0;
            final whp = summary?.flocks.any((f) => f.inWithholding) ?? false;
            return '${zone.zoneId}:${zone.name}:$head:$whp:${colors[zone.zoneId]?.toARGB32()}:${zone.boundaryGeoJson}';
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
            roll: _rolls[entry.zone.zoneId],
            hasWithholding: entry.hasWithholding,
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

  Future<void> _refresh({bool showSpinner = false}) async {
    if (!mounted) return;
    if (showSpinner) {
      setState(() => _manualRefreshing = true);
      ref.invalidate(_mapTaskRefresh(widget.scope));
    }
    try {
      await ref.read(ranchZoneListRefreshProvider(widget.scope))();
    } finally {
      if (mounted && showSpinner) setState(() => _manualRefreshing = false);
    }
  }

  Future<void> _openTransferSheet(
    LocalZone sourceZone,
    List<ZoneMapFlockSummary> flocks,
    List<LocalZone> allZones,
    Map<String, ZoneMapZoneSummary> before,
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

    final scope = widget.scope;
    late OfflineFieldQueueData? result;
    late String destination;
    late int quantity;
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
          result = await ref
              .read(ranchFieldMutationSyncProvider)
              .submit(
                scope,
                kind: 'livestock_movement',
                targetId: flockId,
                clientUuid: clientUuid,
                payload: {
                  'client_uuid': clientUuid,
                  'event_type': 'TRANSFER',
                  'event_date': isoDate,
                  // 整群移区不改变羊群本身的头数。
                  'headcount_delta': 0,
                  'from_zone_id': sourceZone.zoneId,
                  'to_zone_id': targetZoneId,
                  'source_ref_type': 'MANUAL',
                },
              );
          destination = targetZoneId;
          quantity = head;
        },
      ),
      title: strings.text('mapTransferTitle'),
      subtitle: sourceZone.name,
    );

    if (transferred == true && mounted && widget.scope == scope) {
      showFieldMutationToast(context, result);
      if (result?.status != 'synced' && result?.status != 'pending') return;
      setState(() {
        _selected = null;
        _highlightedFlockId = null;
        _highlightedDeviceKey = null;
      });
      final points = _boundaries(allZones);
      await WidgetsBinding.instance.endOfFrame;
      if (!mounted) return;
      await _fitMap(_map, [
        ...?points[sourceZone.zoneId],
        ...?points[destination],
      ], animate: false);
      if (!mounted) return;
      _playLanding(sourceZone.zoneId, destination, quantity, before);
      if (result?.status == 'synced') {
        await _refresh();
      }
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

  void _openSearch() {
    if (_searchExpanded) return;
    setState(() => _searchExpanded = true);
  }

  void _closeSearch() {
    if (!_searchExpanded) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _searchExpanded = false);
  }

  void _handleMapTap() {
    if (_searchExpanded) {
      _closeSearch();
      return;
    }
    if (_selected != null) {
      _dismissDetails();
    }
  }

  void _scheduleScrollToHighlighted() {
    if (_highlightedFlockId == null && _highlightedDeviceKey == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final targetContext = _highlightedItemKey.currentContext;
      if (targetContext == null) return;
      final reduced = MediaQuery.disableAnimationsOf(context);
      unawaited(
        Scrollable.ensureVisible(
          targetContext,
          alignment: 0.25,
          duration: reduced ? Duration.zero : const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        ),
      );
    });
  }

  Future<void> _select(LocalZone zone) async {
    if (_searchExpanded) _closeSearch();
    final animate = !mounted || !MediaQuery.disableAnimationsOf(context);
    setState(() {
      _selected = zone.zoneId;
      _highlightedFlockId = null;
      _highlightedDeviceKey = null;
    });
    await _fitMap(
      _map,
      ZoneGeometry.read(zone.boundaryGeoJson) ?? [],
      animate: animate,
    );
  }

  Future<void> _selectSearchMatch(_RanchSearchMatch match) async {
    _closeSearch();
    final animate = !mounted || !MediaQuery.disableAnimationsOf(context);
    setState(() {
      _selected = match.zone.zoneId;
      _highlightedFlockId = match.kind == _RanchSearchMatchKind.flock
          ? match.flockId
          : null;
      _highlightedDeviceKey = match.kind == _RanchSearchMatchKind.device
          ? match.deviceKey
          : null;
    });
    await _fitMap(
      _map,
      ZoneGeometry.read(match.zone.boundaryGeoJson) ?? [],
      animate: animate,
    );
    _scheduleScrollToHighlighted();
  }

  Future<void> _moveToSearchedPoint(LatLng target, bool showNative) async {
    _closeSearch();
    if (!mounted) return;
    final strings = RanchStrings.of(context);
    final controller = showNative ? _map : null;
    if (controller == null) {
      showMoxtonToast(
        context,
        strings.text('mapSearchUnavailable'),
        type: MoxtonToastType.warning,
      );
      return;
    }
    final reduce = MediaQuery.disableAnimationsOf(context);
    final update = CameraUpdate.newLatLngZoom(target, 17);
    try {
      if (reduce) {
        await controller.moveCamera(update);
      } else {
        await controller.animateCamera(update);
      }
    } catch (_) {
      if (mounted) {
        showMoxtonToast(
          context,
          strings.text('mapSearchUnavailable'),
          type: MoxtonToastType.error,
        );
      }
    }
  }

  void _dismissDetails() {
    setState(() {
      _selected = null;
      _highlightedFlockId = null;
      _highlightedDeviceKey = null;
    });
  }

  void _fitAllAndClear(Map<String, List<ZoneVertex>> boundaries) {
    if (_searchExpanded) _closeSearch();
    if (_selected != null ||
        _highlightedFlockId != null ||
        _highlightedDeviceKey != null) {
      setState(() {
        _selected = null;
        _highlightedFlockId = null;
        _highlightedDeviceKey = null;
      });
    }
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
      if (mounted) {
        setState(() {
          _selected = null;
          _highlightedFlockId = null;
          _highlightedDeviceKey = null;
        });
      }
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

  Widget _taskBadge(RanchScope scope, ({int open, int overdue}) counts) {
    final tr = RanchStrings.of(context).text;
    final hasOverdue = counts.overdue > 0;
    return Semantics(
      button: true,
      hint: tr('farmTasks'),
      child: InkWell(
        key: const ValueKey('map-zone-pending-tasks-badge'),
        onTap: () => Navigator.of(context, rootNavigator: true).push<void>(
          MaterialPageRoute<void>(builder: (_) => FarmTasksPage(scope: scope)),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            minHeight: kMinInteractiveDimension,
          ),
          child: Center(
            widthFactor: 1,
            child: MoxtonStatusBadge(
              label: tr(
                hasOverdue
                    ? 'mapZoneOverdueTasks'
                    : counts.open == 1
                    ? 'mapZonePendingTask'
                    : 'mapZonePendingTasks',
                {'count': counts.open, 'overdue': counts.overdue},
              ),
              color: hasOverdue ? MoxtonColors.error : MoxtonColors.warning,
              icon: hasOverdue ? Icons.schedule : Icons.task_alt_outlined,
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _createTask(LocalZone zone) async {
    final scope = widget.scope;
    final created = await showFarmTaskFormSheet(
      context,
      scope: scope,
      initialTargetType: 'ZONE',
      initialTargetId: zone.zoneId,
      initialTargetLabel: zone.name,
      titleFieldKey: const ValueKey('map-zone-task-title'),
      submitButtonKey: const ValueKey('map-zone-task-submit'),
    );
    if (created != null && mounted && widget.scope == scope) {
      identityMessage(context, RanchStrings.of(context).text('taskCreated'));
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context), scope = widget.scope;
    final issue =
        ref.watch(ranchHomeZoneRefreshProvider(scope)).error
            as ZoneRefreshIssue?;
    final pending = ref.watch(_pendingMoves(scope)).valueOrNull ?? const [];
    final mapSummary = _withPendingMoves(
      ref.watch(ranchZoneMapSummaryProvider(scope)).valueOrNull,
      pending,
    );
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
    final localFlocks =
        ref.watch(_activeLocalFlocks(scope)).valueOrNull ?? const [];
    final resolvedDevices = _resolveZoneDevices(mapSummary, devices);
    final selected = zones.where((z) => z.zoneId == _selected).firstOrNull;
    final online = ref.watch(ranchInternetProvider).valueOrNull == true;
    final configured =
        ref.watch(ranchMapsConfiguredProvider).valueOrNull == true;
    final manager = _manager(ref, scope);
    final canOperate = _canOperateAssets(ref, scope);
    final view = ref.read(ranchMapViewProvider(scope));
    final route = widget.transferRoute != null;
    final pins =
        mapSummary?.pins
            .where(
              (p) => p.visible(facilities: view.showFacilities, route: route),
            )
            .toList() ??
        <ZoneMapPin>[];
    void openPin(ZoneMapPin pin) =>
        _openPin(context, ref, scope, pin, canOperate);
    final showLegend = view.layerMode == RanchMapLayerMode.landUse;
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
      _syncDeviceMarkers(zones, boundaries, colors, zoneSummaries, headUnit);
    }
    final selectedPoints = ZoneGeometry.read(selected?.boundaryGeoJson) ?? [];
    final selectedSummary = selected == null
        ? null
        : zoneSummaries[selected.zoneId];
    final selectedFlocks = selected == null
        ? const <ZoneMapFlockSummary>[]
        : selectedSummary != null
        ? selectedSummary.flocks
        : [
            for (final flock in localFlocks)
              if (flock.zoneId == selected.zoneId)
                ZoneMapFlockSummary(
                  id: flock.flockId,
                  name: flock.name,
                  quantity: flock.quantity,
                  inWithholding: false,
                ),
          ];
    final destinations = <String, String>{
      for (final task
          in mapSummary?.pendingTransferTasks ?? const <PendingTransferTask>[])
        task.flockId:
            zoneSummaries[task.toZoneId]?.name ??
            zones.where((z) => z.zoneId == task.toZoneId).firstOrNull?.name ??
            strings.text('unassigned'),
    };
    final availableFlocks = selectedFlocks
        .where((f) => !destinations.containsKey(f.id))
        .toList();
    final selectedDevices = selected == null
        ? const <_ZoneDeviceItem>[]
        : resolvedDevices
              .where((d) => d.zoneId == selected.zoneId)
              .toList(growable: false);
    final selectedAreaHa =
        (selectedSummary?.areaHa != null && selectedSummary!.areaHa! > 0)
        ? selectedSummary.areaHa!
        : ZoneDrawing(selectedPoints).hectares;
    final member = ref.watch(activeRanchScopeProvider) == scope
        ? ref.watch(activeRanchMembershipProvider)
        : null;
    final taskCounts = selected != null && member != null && member.canReadTasks
        ? _zoneTasks(
            ref,
            scope,
            member,
            selected.zoneId,
            selectedSummary,
            mapSummary,
          )
        : (open: 0, overdue: 0);
    final nextNewZoneColor = MoxtonColors
        .zonePalette[zones.length % MoxtonColors.zonePalette.length];
    final safePadding = MediaQuery.paddingOf(context);
    final keyboardBottom = MediaQuery.viewInsetsOf(context).bottom;
    final maxDropdownHeight =
        (MediaQuery.sizeOf(context).height -
                safePadding.top -
                (keyboardBottom > 0 ? keyboardBottom : safePadding.bottom) -
                MoxtonSpacing.map * 2 -
                kMinInteractiveDimension -
                MoxtonSpacing.iconGap -
                16.0)
            .clamp(56.0, 360.0);
    final cameraPadding = MoxtonMapCameraMath.unoccludedMapPadding(
      topChrome: safePadding.top + 72 + (showLegend ? 84 : 0),
      bottomPanelHeight: selected == null
          ? 124
          : (_sheetHeight > 0 ? _sheetHeight + 28 : 256),
      horizontal: 16,
      extraBottom: 24,
    );
    return PopScope<String>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (didPop) return;
        if (_searchExpanded) {
          _closeSearch();
          return;
        }
        Navigator.of(context).pop(_selected ?? '');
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
                  onTap: (_) => _handleMapTap(),
                  padding: cameraPadding,
                  onMapCreated: (controller) {
                    _map = controller;
                    final targets = selectedPoints.isNotEmpty
                        ? selectedPoints
                        : boundaries.values.expand((p) => p).toList();
                    if (targets.isNotEmpty) {
                      unawaited(
                        _fitMap(
                          controller,
                          targets,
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
                    rolls: _rolls,
                    onSelected: (id) {
                      final zone = zones
                          .where((z) => z.zoneId == id)
                          .firstOrNull;
                      if (zone != null) unawaited(_select(zone));
                    },
                  ),
                  polylines: transferPolylines,
                  markers: {
                    ..._deviceMarkers,
                    ..._pinMarkers(context, ref, pins, openPin),
                  },
                ),
              ),
            if (showNative && canOperate)
              Positioned.fill(
                child: IgnorePointer(
                  child: Padding(
                    padding: cameraPadding,
                    child: const Center(
                      child: Icon(Icons.add, color: MoxtonColors.textPrimary),
                    ),
                  ),
                ),
              ),
            SafeArea(
              child: Padding(
                padding: MoxtonSpacing.mapPadding,
                child: LayoutBuilder(
                  builder: (context, constraints) {
                    final reservedHeight =
                        72.0 +
                        (showLegend ? 84.0 : 0.0) +
                        (!(online && configured) ? 84.0 : 0.0) +
                        (issue != null ? 140.0 : 0.0) +
                        128.0;
                    final drawerContentMaxHeight = math.max(
                      // 分区标题、摘要和待办按钮在小屏离线提示上方仍能完整显示。
                      kMinInteractiveDimension * 2 +
                          (taskCounts.open > 0 ? MoxtonSpacing.card * 2 : 0),
                      constraints.maxHeight - reservedHeight,
                    );
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (_searchExpanded)
                          const SizedBox(height: kMinInteractiveDimension)
                        else
                          Row(
                            children: [
                              _MapAction(
                                icon: Icons.arrow_back,
                                label: strings.text('mapBack'),
                                onPressed: () =>
                                    Navigator.pop(context, _selected ?? ''),
                              ),
                              const SizedBox(width: MoxtonSpacing.iconGap),
                              Expanded(
                                child: MoxtonMapControl(
                                  child: InkWell(
                                    key: const ValueKey('map-search-bar'),
                                    onTap: _openSearch,
                                    child: ConstrainedBox(
                                      constraints: const BoxConstraints(
                                        minHeight: kMinInteractiveDimension,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: MoxtonSpacing.tight,
                                        ),
                                        child: Row(
                                          children: [
                                            const Icon(
                                              Icons.search,
                                              size: MoxtonIconSize.regular,
                                              color: MoxtonColors.textSecondary,
                                            ),
                                            const SizedBox(
                                              width: MoxtonSpacing.iconGap,
                                            ),
                                            Expanded(
                                              child: Text(
                                                strings.text(
                                                  MediaQuery.textScalerOf(
                                                            context,
                                                          ).scale(16) >
                                                          18
                                                      ? 'mapSearch'
                                                      : zones.isNotEmpty
                                                      ? 'mapSearchRanchHint'
                                                      : 'mapSearchHint',
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: Theme.of(context)
                                                    .textTheme
                                                    .bodyMedium
                                                    ?.copyWith(
                                                      color: MoxtonColors
                                                          .textMuted,
                                                    ),
                                              ),
                                            ),
                                            if (_manualRefreshing) ...[
                                              const SizedBox(
                                                width: MoxtonSpacing.iconGap,
                                              ),
                                              const MoxtonSpinner(size: 14),
                                            ],
                                            if (pending.isNotEmpty) ...[
                                              const SizedBox(
                                                width: MoxtonSpacing.iconGap,
                                              ),
                                              Tooltip(
                                                message: strings.text(
                                                  'mapPendingTransfers',
                                                ),
                                                child: Container(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 6,
                                                        vertical: 3,
                                                      ),
                                                  decoration: BoxDecoration(
                                                    color: MoxtonColors.warning
                                                        .withValues(
                                                          alpha: 0.14,
                                                        ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                          MoxtonRadius.pill,
                                                        ),
                                                    border: Border.all(
                                                      color: MoxtonColors
                                                          .warning
                                                          .withValues(
                                                            alpha: 0.36,
                                                          ),
                                                    ),
                                                  ),
                                                  child: Row(
                                                    mainAxisSize:
                                                        MainAxisSize.min,
                                                    children: [
                                                      const Icon(
                                                        Icons
                                                            .cloud_upload_outlined,
                                                        key: ValueKey(
                                                          'map-transfers-pending',
                                                        ),
                                                        size: MoxtonIconSize
                                                            .small,
                                                        color: MoxtonColors
                                                            .warning,
                                                      ),
                                                      const SizedBox(width: 3),
                                                      Text(
                                                        '${pending.length}',
                                                        style: Theme.of(context)
                                                            .textTheme
                                                            .labelSmall
                                                            ?.copyWith(
                                                              color:
                                                                  MoxtonColors
                                                                      .warning,
                                                              fontWeight:
                                                                  FontWeight
                                                                      .w600,
                                                              fontFeatures:
                                                                  MoxtonType
                                                                      .figures,
                                                            ),
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: MoxtonSpacing.iconGap),
                              _MapAction(
                                key: const ValueKey('map-layers-btn'),
                                active:
                                    view.layerMode != RanchMapLayerMode.zone ||
                                    view.showTransfers ||
                                    view.showFacilities ||
                                    route,
                                icon: Icons.layers_outlined,
                                label: strings.text('mapLayers'),
                                onPressed: () => _showMapLayers(
                                  context,
                                  view,
                                  native: showNative,
                                  route: route,
                                  count: transfers.length,
                                  updateMap: setState,
                                ),
                              ),
                            ],
                          ),
                        if (widget.transferRoute case final label?)
                          Padding(
                            padding: const EdgeInsets.only(
                              top: MoxtonSpacing.iconGap,
                            ),
                            child: MoxtonMapTitle(label),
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

                        if (showLegend)
                          Padding(
                            padding: const EdgeInsets.only(
                              top: MoxtonSpacing.iconGap,
                            ),
                            child: _LandUseLegend(
                              hasUnset: colors.containsValue(
                                MoxtonColors.mapUnassigned,
                              ),
                            ),
                          ),
                        Expanded(
                          child: LayoutBuilder(
                            builder: (context, mapConstraints) => Stack(
                              children: [
                                if (!showNative)
                                  Positioned.fill(
                                    child: GestureDetector(
                                      behavior: HitTestBehavior.translucent,
                                      onTap: _handleMapTap,
                                      child: RanchOfflineOutline(
                                        pins: pins,
                                        onPin: openPin,
                                        onCenter: canOperate
                                            ? (center) =>
                                                  _outlineCenter = center
                                            : null,
                                        boundaries: boundaries,
                                        selectedZoneId: _selected,
                                        zoneColors: colors,
                                        deviceCounts: deviceCounts,
                                        zoneSummaries: zoneSummaries,
                                        rolls: _rolls,
                                        transfers: transfers,
                                        showTransfers: view.showTransfers,
                                        headUnit: headUnit,
                                        zoneNames: {
                                          for (final z in zones)
                                            z.zoneId: z.name,
                                        },
                                      ),
                                    ),
                                  ),
                                if (canOperate &&
                                    mapConstraints.maxHeight >=
                                        kMinInteractiveDimension)
                                  Positioned(
                                    left: 0,
                                    bottom: MoxtonSpacing.tight,
                                    child: MoxtonMapControl(
                                      child: TextButton.icon(
                                        key: const ValueKey('map-add-pin'),
                                        icon: const Icon(
                                          Icons.add_location_alt_outlined,
                                        ),
                                        label: Text(strings.text('pinAdd')),
                                        onPressed: () => _addPin(
                                          context,
                                          ref,
                                          scope,
                                          (!showNative
                                                  ? _outlineCenter
                                                  : null) ??
                                              _ranchCamera(
                                                ref,
                                                scope,
                                                boundaries.values.expand(
                                                  (p) => p,
                                                ),
                                              ).target,
                                          setState,
                                        ),
                                      ),
                                    ),
                                  ),
                                if (showNative &&
                                    mapConstraints.maxHeight >=
                                        kMinInteractiveDimension +
                                            MoxtonSpacing.tight)
                                  Positioned(
                                    right: 0,
                                    bottom: MoxtonSpacing.tight,
                                    child: _MapAction(
                                      key: const ValueKey('map-fit-all-btn'),
                                      icon: Icons.center_focus_strong,
                                      label: strings.text('mapFitAll'),
                                      onPressed: () =>
                                          _fitAllAndClear(boundaries),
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
                          onDismiss: _dismissDetails,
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
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            if (canCreateFarmTask(member))
                                              IconButton(
                                                key: const ValueKey(
                                                  'map-zone-create-task',
                                                ),
                                                tooltip: strings.text(
                                                  'taskCreate',
                                                ),
                                                icon: const Icon(
                                                  Icons.add_task,
                                                ),
                                                onPressed: () =>
                                                    _createTask(selected),
                                              ),
                                            IconButton(
                                              tooltip: strings.text(
                                                'mapCloseDetails',
                                              ),
                                              onPressed: _dismissDetails,
                                              icon: const Icon(Icons.close),
                                            ),
                                          ],
                                        ),
                                        Text(
                                          strings.text('mapZoneSummary', {
                                            'devices':
                                                deviceCounts[selected.zoneId] ??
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
                                        if (taskCounts.open > 0 ||
                                            selectedSummary?.dsePerHa !=
                                                null) ...[
                                          const SizedBox(
                                            height: MoxtonSpacing.inline,
                                          ),
                                          Wrap(
                                            spacing: MoxtonSpacing.iconGap,
                                            runSpacing: MoxtonSpacing.inline,
                                            children: [
                                              if (taskCounts.open > 0)
                                                _taskBadge(scope, taskCounts),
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
                                        ],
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
                                              maxHeight: issue != null
                                                  ? 84.0
                                                  : 124.0,
                                            ),
                                            child: SingleChildScrollView(
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  for (final flock
                                                      in selectedFlocks)
                                                    () {
                                                      final highlighted =
                                                          _highlightedFlockId ==
                                                          flock.id;
                                                      return KeyedSubtree(
                                                        key: highlighted
                                                            ? _highlightedItemKey
                                                            : null,
                                                        child: Padding(
                                                          padding:
                                                              const EdgeInsets.only(
                                                                bottom:
                                                                    MoxtonSpacing
                                                                        .inline,
                                                              ),
                                                          child: Semantics(
                                                            selected:
                                                                highlighted,
                                                            child: Container(
                                                              key: ValueKey(
                                                                'map-zone-flock-${flock.id}',
                                                              ),
                                                              padding: const EdgeInsets.symmetric(
                                                                horizontal:
                                                                    MoxtonSpacing
                                                                        .tight,
                                                                vertical:
                                                                    MoxtonSpacing
                                                                        .iconGap,
                                                              ),
                                                              decoration: BoxDecoration(
                                                                color:
                                                                    highlighted
                                                                    ? MoxtonColors
                                                                          .surfaceSelected
                                                                    : MoxtonColors
                                                                          .surface,
                                                                borderRadius:
                                                                    BorderRadius.circular(
                                                                      MoxtonRadius
                                                                          .control,
                                                                    ),
                                                                border:
                                                                    highlighted ||
                                                                        flock
                                                                            .inWithholding
                                                                    ? Border.all(
                                                                        color:
                                                                            highlighted
                                                                            ? MoxtonColors.accentBright
                                                                            : MoxtonColors.error.withValues(
                                                                                alpha: 0.6,
                                                                              ),
                                                                        width:
                                                                            highlighted
                                                                            ? 1.5
                                                                            : 1,
                                                                      )
                                                                    : null,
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
                                                                              TextOverflow.ellipsis,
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
                                                                  if (destinations[flock
                                                                          .id]
                                                                      case final destination?)
                                                                    Text(
                                                                      strings.text(
                                                                        'transferPending',
                                                                        {
                                                                          'zone':
                                                                              destination,
                                                                        },
                                                                      ),
                                                                      style: Theme.of(context)
                                                                          .textTheme
                                                                          .labelMedium
                                                                          ?.copyWith(
                                                                            color:
                                                                                MoxtonColors.warning,
                                                                          ),
                                                                    ),
                                                                  if (flock
                                                                      .inWithholding) ...[
                                                                    const SizedBox(
                                                                      height: MoxtonSpacing
                                                                          .inline,
                                                                    ),
                                                                    MoxtonStatusBadge(
                                                                      label: strings.text(
                                                                        'withholdingBadge',
                                                                        {
                                                                          'date': formatWithholdingDate(
                                                                            context,
                                                                            flock.withholdingUntil?.toIso8601String(),
                                                                          ),
                                                                        },
                                                                      ),
                                                                      color: MoxtonColors
                                                                          .error,
                                                                      icon: Icons
                                                                          .warning_amber_rounded,
                                                                    ),
                                                                  ],
                                                                ],
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                      );
                                                    }(),
                                                ],
                                              ),
                                            ),
                                          ),
                                        if (selectedDevices.isNotEmpty) ...[
                                          const SizedBox(
                                            height: MoxtonSpacing.iconGap,
                                          ),
                                          Text(
                                            strings.text('mapZoneDevicesTitle'),
                                            style: Theme.of(
                                              context,
                                            ).textTheme.labelMedium,
                                          ),
                                          const SizedBox(
                                            height: MoxtonSpacing.inline,
                                          ),
                                          for (final device in selectedDevices)
                                            () {
                                              final highlighted =
                                                  _highlightedDeviceKey ==
                                                  device.key;
                                              return KeyedSubtree(
                                                key: highlighted
                                                    ? _highlightedItemKey
                                                    : null,
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                        bottom: MoxtonSpacing
                                                            .inline,
                                                      ),
                                                  child: Semantics(
                                                    selected: highlighted,
                                                    child: Container(
                                                      key: ValueKey(
                                                        'map-zone-device-${device.key}',
                                                      ),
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
                                                        color: highlighted
                                                            ? MoxtonColors
                                                                  .surfaceSelected
                                                            : MoxtonColors
                                                                  .surface,
                                                        borderRadius:
                                                            BorderRadius.circular(
                                                              MoxtonRadius
                                                                  .control,
                                                            ),
                                                        border: highlighted
                                                            ? Border.all(
                                                                color: MoxtonColors
                                                                    .accentBright,
                                                                width: 1.5,
                                                              )
                                                            : null,
                                                      ),
                                                      child: Row(
                                                        children: [
                                                          Container(
                                                            key: ValueKey(
                                                              'map-zone-device-status-${device.key}',
                                                            ),
                                                            width: 8,
                                                            height: 8,
                                                            decoration: BoxDecoration(
                                                              color:
                                                                  device.online
                                                                  ? MoxtonColors
                                                                        .success
                                                                  : MoxtonColors
                                                                        .textMuted,
                                                              shape: BoxShape
                                                                  .circle,
                                                            ),
                                                          ),
                                                          const SizedBox(
                                                            width: MoxtonSpacing
                                                                .iconGap,
                                                          ),
                                                          Icon(
                                                            _mapDeviceIcon(
                                                              device
                                                                  .productType,
                                                            ),
                                                            size: MoxtonIconSize
                                                                .small,
                                                            color: highlighted
                                                                ? MoxtonColors
                                                                      .accentBright
                                                                : MoxtonColors
                                                                      .textSecondary,
                                                          ),
                                                          const SizedBox(
                                                            width: MoxtonSpacing
                                                                .iconGap,
                                                          ),
                                                          Expanded(
                                                            child: Text(
                                                              device.name,
                                                              maxLines: 1,
                                                              overflow:
                                                                  TextOverflow
                                                                      .ellipsis,
                                                              style:
                                                                  Theme.of(
                                                                        context,
                                                                      )
                                                                      .textTheme
                                                                      .titleSmall,
                                                            ),
                                                          ),
                                                          const SizedBox(
                                                            width: MoxtonSpacing
                                                                .iconGap,
                                                          ),
                                                          Text(
                                                            strings.text(
                                                              device.online
                                                                  ? 'mapDeviceOnline'
                                                                  : 'mapDeviceOffline',
                                                            ),
                                                            maxLines: 1,
                                                            style: Theme.of(context)
                                                                .textTheme
                                                                .labelSmall
                                                                ?.copyWith(
                                                                  color:
                                                                      device
                                                                          .online
                                                                      ? MoxtonColors
                                                                            .success
                                                                      : MoxtonColors
                                                                            .textMuted,
                                                                ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ),
                                                ),
                                              );
                                            }(),
                                        ],
                                        if (canOperate || manager)
                                          Padding(
                                            padding: const EdgeInsets.only(
                                              top: MoxtonSpacing.iconGap,
                                            ),
                                            child: Wrap(
                                              spacing: MoxtonSpacing.iconGap,
                                              runSpacing: MoxtonSpacing.iconGap,
                                              crossAxisAlignment:
                                                  WrapCrossAlignment.center,
                                              children: [
                                                if (canOperate) ...[
                                                  OutlinedButton.icon(
                                                    key: const ValueKey(
                                                      'map-action-transfer-btn',
                                                    ),
                                                    onPressed:
                                                        availableFlocks.isEmpty
                                                        ? null
                                                        : () =>
                                                              _openTransferSheet(
                                                                selected,
                                                                availableFlocks,
                                                                zones,
                                                                zoneSummaries,
                                                              ),
                                                    icon: const Icon(
                                                      Icons.swap_horiz_rounded,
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
                                                      Icons.medication_outlined,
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
                                                      strings.text('zoneEdit'),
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
                        if (issue != null)
                          const SizedBox(height: MoxtonSpacing.iconGap),
                        if (issue == ZoneRefreshIssue.unauthorized)
                          const _LoginBanner()
                        else
                          MoxtonInlineAlert(
                            message: issue == null
                                ? null
                                : strings.text(issue.messageKey),
                            onRetry: () =>
                                unawaited(_refresh(showSpinner: true)),
                          ),
                      ],
                    );
                  },
                ),
              ),
            ),
            if (_searchExpanded)
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  bottom: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(
                      MoxtonSpacing.map,
                      MoxtonSpacing.map,
                      MoxtonSpacing.map,
                      0,
                    ),
                    child: _InlineRanchSearchOverlay(
                      zones: zones,
                      localFlocks: localFlocks,
                      summary: mapSummary,
                      boundaries: boundaries,
                      zoneColors: colors,
                      devices: resolvedDevices,
                      headUnit: headUnit,
                      maxListHeight: maxDropdownHeight,
                      onClose: _closeSearch,
                      onSelectMatch: (match) =>
                          unawaited(_selectSearchMatch(match)),
                      onSelectLatLng: (point) =>
                          unawaited(_moveToSearchedPoint(point, showNative)),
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
  ZoneMapFlockSummary get _selectedFlock =>
      widget.flocks.firstWhere((f) => f.id == _selectedFlockId);
  int? get _headcount => _selectedFlock.quantity;
  String? _errorText;
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _selectedFlockId = widget.flocks.first.id;
    _targetZoneId = widget.targets.first.zoneId;
  }

  Future<void> _confirm() async {
    if (_submitting || _targetZoneId == null) return;
    final strings = RanchStrings.of(context);
    final head = _headcount;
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
    final selectedFlock = _selectedFlock;
    final withholdingDate = formatWithholdingDate(
      context,
      selectedFlock.withholdingUntil?.toIso8601String(),
    );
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
              setState(() {
                _selectedFlockId = value;
                _errorText = null;
              });
            },
          ),
          const SizedBox(height: MoxtonSpacing.tight),
        ],
        if (selectedFlock.inWithholding) ...[
          Semantics(
            liveRegion: true,
            child: Container(
              key: const ValueKey('map-transfer-whp-warning'),
              padding: const EdgeInsets.symmetric(
                horizontal: MoxtonSpacing.tight,
                vertical: MoxtonSpacing.iconGap,
              ),
              decoration: BoxDecoration(
                color: MoxtonColors.error.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(MoxtonRadius.control),
                border: Border.all(
                  color: MoxtonColors.error.withValues(alpha: 0.55),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  MoxtonStatusBadge(
                    label: strings.text('withholdingBadge', {
                      'date': withholdingDate,
                    }),
                    color: MoxtonColors.error,
                    icon: Icons.warning_amber_rounded,
                  ),
                  const SizedBox(height: MoxtonSpacing.inline),
                  Text(
                    strings.text('mapTransferWhpWarning', {
                      'date': withholdingDate,
                    }),
                    style: Theme.of(
                      context,
                    ).textTheme.bodySmall?.copyWith(color: MoxtonColors.error),
                  ),
                ],
              ),
            ),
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
        InputDecorator(
          decoration: InputDecoration(
            labelText: strings.text('mapTransferHeadcount'),
            errorText: _errorText,
          ),
          child: MoxtonMeasurement(
            '${_headcount ?? 0}',
            unit: strings.text('mapHeadUnit'),
          ),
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

// 仅在选中分区时刷新；离线时保留与任务中心相同的可见清单。
final _mapTaskRefresh = FutureProvider.autoDispose.family<void, RanchScope>((
  ref,
  scope,
) async {
  if (!ref.watch(ranchIdentityStartupProvider).hasValue ||
      !ref.watch(ranchCloudAuthorizedProvider) ||
      ref.watch(ranchInternetProvider).valueOrNull != true) {
    return;
  }
  ref.watch(ranchZoneMapRefreshProvider(scope));
  final member = ref.watch(activeRanchMembershipProvider);
  if (member == null ||
      !member.canReadTasks ||
      ref.watch(activeRanchScopeProvider) != scope) {
    return;
  }
  await ref.watch(ranchFieldMutationSyncProvider).refreshTasks(scope, member);
});

({int open, int overdue}) _zoneTasks(
  WidgetRef ref,
  RanchScope scope,
  RanchMembership member,
  String zoneId,
  ZoneMapZoneSummary? zone,
  ZoneMapSummary? summary,
) {
  ref.watch(_mapTaskRefresh(scope));
  final tasks = ref.watch(farmTasksProvider(scope)).valueOrNull ?? const [];
  final targets = ref.watch(taskTargetsProvider(scope));
  final today = ranchDay(DateTime.now(), member.ranch['time_zone'] as String?);
  final flockIds = zone?.flocks.map((f) => f.id).toSet();
  final deviceIds = summary?.devices
      .where((d) => d.zoneId == zoneId)
      .map((d) => d.id)
      .toSet();
  var open = 0, overdue = 0;
  for (final task in tasks) {
    if (!member.canSeeTask(scope, task) ||
        !const {'TODO', 'IN_PROGRESS'}.contains(task['status'])) {
      continue;
    }
    // 地图汇总含尚未同步的整群转场，优先按当前地图归属统计。
    final matches = switch (task['target_type']) {
      'FLOCK' when flockIds != null => flockIds.contains(task['target_id']),
      'DEVICE' when summary?.devices.isNotEmpty == true => deviceIds!.contains(
        task['target_id'],
      ),
      _ => targets[task['id']]?.zoneId == zoneId,
    };
    if (!matches) continue;
    open++;
    if (taskOverdueDays(task, today) > 0) overdue++;
  }
  return (open: open, overdue: overdue);
}

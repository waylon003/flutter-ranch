part of 'ranch_maps.dart';

class _MapAction extends StatelessWidget {
  const _MapAction({required this.icon, required this.label, this.onPressed});
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  @override
  Widget build(BuildContext context) => Material(
    color: MoxtonColors.surface.withValues(alpha: .96),
    borderRadius: BorderRadius.circular(14),
    elevation: 3,
    child: IconButton(
      tooltip: label,
      onPressed: onPressed,
      style: IconButton.styleFrom(
        minimumSize: const Size(48, 48),
        foregroundColor: MoxtonColors.textPrimary,
      ),
      icon: Icon(icon),
    ),
  );
}

Future<MapType?> _chooseMapType(
  BuildContext context,
  MapType current,
) => showModalBottomSheet<MapType>(
  context: context,
  showDragHandle: true,
  builder: (context) => SafeArea(
    child: Padding(
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            RanchStrings.of(context).text('mapLayers'),
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const SizedBox(height: 12),
          for (final type in [MapType.satellite, MapType.normal])
            ListTile(
              leading: Icon(
                type == MapType.satellite
                    ? Icons.satellite_alt_outlined
                    : Icons.map_outlined,
              ),
              title: Text(
                RanchStrings.of(context).text(
                  type == MapType.satellite ? 'mapSatellite' : 'mapStandard',
                ),
              ),
              trailing: current == type
                  ? const Icon(Icons.check, color: MoxtonColors.accentBright)
                  : null,
              onTap: () => Navigator.pop(context, type),
            ),
        ],
      ),
    ),
  ),
);

Future<void> _fitMap(
  GoogleMapController? map,
  Iterable<ZoneVertex> values,
) async {
  final points = values.toList();
  if (map == null || points.isEmpty) return;
  try {
    await map.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(
            points.map((p) => p.latitude).reduce(math.min),
            points.map((p) => p.longitude).reduce(math.min),
          ),
          northeast: LatLng(
            points.map((p) => p.latitude).reduce(math.max),
            points.map((p) => p.longitude).reduce(math.max),
          ),
        ),
        48,
      ),
    );
  } on Object {
    /* 离开页面后不再操纵已释放的原生控制器。 */
  }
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
  final ranch = ref
      .read(ranchMembershipsProvider)
      .where((r) => r.id == scope.ranchId)
      .firstOrNull
      ?.ranch;
  final lat = ranch?['latitude'], lng = ranch?['longitude'];
  return CameraPosition(
    target: lat is num && lng is num
        ? LatLng(lat.toDouble(), lng.toDouble())
        : const LatLng(-33.8688, 151.2093),
    zoom: lat is num ? 14 : 4,
  );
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
  @override
  void initState() {
    super.initState();
    _selected = widget.selectedZoneId;
    Future.microtask(_refresh);
  }

  Future<void> _refresh() async {
    if (!mounted || _refreshing) return;
    setState(() => _refreshing = true);
    try {
      await ref.read(ranchZoneRepositoryProvider).refresh(widget.scope);
      if (mounted) setState(() => _error = null);
    } catch (_) {
      if (mounted) setState(() => _error = 'mapRefreshFailed');
    } finally {
      if (mounted) setState(() => _refreshing = false);
    }
  }

  Future<void> _edit(LocalZone? zone, {bool draw = true}) async {
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => RanchZoneEditorPage(
          scope: widget.scope,
          zone: zone,
          startDrawing: draw,
        ),
      ),
    );
    if (mounted) await _refresh();
  }

  Future<void> _select(LocalZone zone) async {
    setState(() => _selected = zone.zoneId);
    await _fitMap(_map, ZoneGeometry.read(zone.boundaryGeoJson) ?? []);
  }

  Future<void> _deleteZone(LocalZone zone) async {
    final strings = RanchStrings.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(strings.text('mapDeleteZone')),
        content: Text(strings.text('mapDeleteZoneNotice')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(strings.text('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(strings.text('mapDeleteZone')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await ref
          .read(ranchZoneRepositoryProvider)
          .deleteZone(widget.scope, zone.zoneId);
      if (mounted) setState(() => _selected = null);
    } catch (error) {
      if (mounted) identityMessage(context, identityFailure(context, error));
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context), scope = widget.scope;
    final zones = ref.watch(ranchCachedZonesProvider(scope)).valueOrNull ?? [];
    final devices =
        ref.watch(ranchCachedDevicesProvider(scope)).valueOrNull ?? [];
    final selected = zones.where((z) => z.zoneId == _selected).firstOrNull;
    final online = ref.watch(ranchInternetProvider).valueOrNull == true;
    final native =
        online && ref.watch(ranchMapsConfiguredProvider).valueOrNull == true;
    final manager = _manager(ref, scope);
    final view = ref.read(ranchMapViewProvider(scope)),
        boundaries = _boundaries(zones);
    final selectedPoints = ZoneGeometry.read(selected?.boundaryGeoJson) ?? [];
    return PopScope<String>(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) Navigator.of(context).pop(_selected ?? '');
      },
      child: Scaffold(
        body: Stack(
          children: [
            Positioned.fill(
              child: native
                  ? GoogleMap(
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
                      padding: EdgeInsets.only(
                        top: MediaQuery.paddingOf(context).top + 116,
                        bottom: selected == null ? 110 : 200,
                      ),
                      onMapCreated: (controller) {
                        _map = controller;
                        if (view.camera == null) {
                          unawaited(
                            _fitMap(
                              controller,
                              boundaries.values.expand((p) => p),
                            ),
                          );
                        }
                      },
                      onCameraMove: (camera) => view.camera = camera,
                      polygons: _polygons(
                        boundaries,
                        _selected,
                        onSelected: (id) {
                          final zone = zones
                              .where((z) => z.zoneId == id)
                              .firstOrNull;
                          if (zone != null) unawaited(_select(zone));
                        },
                      ),
                    )
                  : RanchOfflineOutline(
                      boundaries: boundaries,
                      selectedZoneId: _selected,
                    ),
            ),
            SafeArea(
              child: Padding(
                padding: const EdgeInsets.all(16),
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
                        const SizedBox(width: 12),
                        Expanded(
                          child: Material(
                            color: MoxtonColors.surface.withValues(alpha: .95),
                            borderRadius: BorderRadius.circular(14),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 13,
                              ),
                              child: Text(
                                strings.text('mapTitle'),
                                style: Theme.of(context).textTheme.titleMedium,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        _MapAction(
                          icon: Icons.layers_outlined,
                          label: strings.text('mapLayers'),
                          onPressed: native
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
                      ],
                    ),
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: ChoiceChip(
                              label: Text(strings.text('uiAllZonesc6f34d')),
                              selected: _selected == null,
                              onSelected: (_) {
                                setState(() => _selected = null);
                                unawaited(
                                  _fitMap(
                                    _map,
                                    boundaries.values.expand((p) => p),
                                  ),
                                );
                              },
                            ),
                          ),
                          for (final zone in zones)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(zone.name),
                                selected: _selected == zone.zoneId,
                                onSelected: (_) => _select(zone),
                              ),
                            ),
                        ],
                      ),
                    ),
                    if (!native)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: MoxtonCard(
                          padding: const EdgeInsets.all(12),
                          child: Text(strings.text('mapOffline')),
                        ),
                      ),
                    if (_refreshing) const LinearProgressIndicator(),
                    const Spacer(),
                    Align(
                      alignment: Alignment.centerRight,
                      child: _MapAction(
                        icon: Icons.center_focus_strong,
                        label: strings.text('mapFitAll'),
                        onPressed: native
                            ? () => _fitMap(
                                _map,
                                boundaries.values.expand((p) => p),
                              )
                            : null,
                      ),
                    ),
                    const SizedBox(height: 12),
                    if (selected != null)
                      MoxtonCard(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    selected.name,
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleLarge,
                                  ),
                                ),
                                IconButton(
                                  tooltip: strings.text('mapCloseDetails'),
                                  onPressed: () =>
                                      setState(() => _selected = null),
                                  icon: const Icon(Icons.close),
                                ),
                              ],
                            ),
                            Text(
                              strings.text('mapZoneSummary', {
                                'devices': devices
                                    .where((d) => d.zoneId == selected.zoneId)
                                    .length,
                                'area': ZoneDrawing(
                                  selectedPoints,
                                ).hectares.toStringAsFixed(2),
                              }),
                            ),
                            if (manager)
                              Padding(
                                padding: const EdgeInsets.only(top: 12),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: FilledButton.icon(
                                        onPressed: online
                                            ? () =>
                                                  _edit(selected, draw: native)
                                            : null,
                                        icon: const Icon(Icons.edit_outlined),
                                        label: Text(strings.text('zoneEdit')),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    IconButton(
                                      tooltip: strings.text('mapDeleteZone'),
                                      onPressed: online
                                          ? () => _deleteZone(selected)
                                          : null,
                                      icon: const Icon(Icons.delete_outline),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      )
                    else if (manager)
                      Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        children: [
                          FilledButton.icon(
                            onPressed: native ? () => _edit(null) : null,
                            icon: const Icon(Icons.draw_outlined),
                            label: Text(strings.text('mapDrawZone')),
                          ),
                          FilledButton.tonalIcon(
                            onPressed: online
                                ? () => _edit(null, draw: false)
                                : null,
                            icon: const Icon(Icons.add),
                            label: Text(strings.text('mapQuickZone')),
                          ),
                        ],
                      ),
                    if (_error != null)
                      TextButton(
                        onPressed: _refresh,
                        child: Text(strings.text(_error!)),
                      ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'identity_pages.dart';
import 'ranch_pages.dart';
import 'zone_geometry.dart';
import 'zone_repository.dart';

bool _manager(WidgetRef ref, RanchScope scope) =>
    ref.watch(ranchAuthSessionProvider)?.userId == scope.userId &&
    ref
        .watch(ranchMembershipsProvider)
        .any((r) => r.id == scope.ranchId && r.role.canManageDevices);

Map<String, List<ZoneVertex>> _boundaries(List<LocalZone> zones) {
  final result = <String, List<ZoneVertex>>{};
  for (final zone in zones) {
    final points = ZoneGeometry.read(zone.boundaryGeoJson);
    if (points != null) result[zone.zoneId] = points;
  }
  return result;
}

LatLng _center(Iterable<ZoneVertex> vertices) {
  final points = vertices.toList();
  if (points.isEmpty) return const LatLng(-25.2744, 133.7751);
  return LatLng(
    points.map((p) => p.latitude).reduce((a, b) => a + b) / points.length,
    points.map((p) => p.longitude).reduce((a, b) => a + b) / points.length,
  );
}

Set<Polygon> _polygons(
  Map<String, List<ZoneVertex>> boundaries,
  String? selected, {
  ValueChanged<String>? onSelected,
}) => {
  for (final entry in boundaries.entries)
    Polygon(
      polygonId: PolygonId(entry.key),
      points: entry.value.map((p) => LatLng(p.latitude, p.longitude)).toList(),
      strokeColor: selected == null || selected == entry.key
          ? MoxtonColors.accentBright
          : MoxtonColors.textSecondary,
      fillColor: MoxtonColors.accentBright.withValues(alpha: .18),
      strokeWidth: selected == entry.key ? 3 : 2,
      consumeTapEvents: onSelected != null,
      onTap: onSelected == null ? null : () => onSelected(entry.key),
    ),
};

/// 原生地图仅在联网且平台确认配置密钥后构造；其余状态使用应用自绘轮廓。
class RanchMapCard extends ConsumerStatefulWidget {
  const RanchMapCard({
    required this.scope,
    required this.zones,
    this.selectedZoneId,
    this.onSelected,
    super.key,
  });
  final RanchScope scope;
  final List<LocalZone> zones;
  final String? selectedZoneId;
  final ValueChanged<String>? onSelected;
  @override
  ConsumerState<RanchMapCard> createState() => _RanchMapCardState();
}

class _RanchMapCardState extends ConsumerState<RanchMapCard>
    with WidgetsBindingObserver {
  String? _error;
  RanchScope? _refreshingScope;
  GoogleMapController? _map;
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant RanchMapCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope) {
      _error = null;
      unawaited(_refresh());
    }
    if (oldWidget.zones != widget.zones ||
        oldWidget.selectedZoneId != widget.selectedZoneId) {
      unawaited(_fit());
    }
  }

  Future<void> _fit() async {
    final map = _map;
    if (map == null) return;
    final boundaries = _boundaries(widget.zones);
    final selected = boundaries[widget.selectedZoneId];
    final points = selected ?? boundaries.values.expand((p) => p).toList();
    if (points.isEmpty) return;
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
          32,
        ),
      );
    } on Object {
      /* 页面切换或平台地图尚未就绪时仍保留轮廓数据。 */
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(ranchInternetProvider);
    }
  }

  Future<void> _refresh() async {
    final scope = widget.scope;
    if (_refreshingScope == scope) return;
    _refreshingScope = scope;
    try {
      await ref.read(ranchZoneRepositoryProvider).refresh(scope);
      if (mounted && widget.scope == scope) setState(() => _error = null);
    } on Object {
      if (mounted && widget.scope == scope) {
        setState(() => _error = 'mapRefreshFailed');
      }
    } finally {
      if (_refreshingScope == scope) _refreshingScope = null;
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    ref.listen(ranchInternetProvider, (before, after) {
      if (after.valueOrNull == true && before?.valueOrNull != true) {
        unawaited(_refresh());
      }
    });
    final internet = ref.watch(ranchInternetProvider);
    final configured =
        ref.watch(ranchMapsConfiguredProvider).valueOrNull == true;
    final native = internet.valueOrNull == true && configured;
    final boundaries = _boundaries(widget.zones);
    return MoxtonCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MoxtonAdaptiveHeader(
            title: Text(
              strings.text('mapTitle'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            status: MoxtonStatusBadge(
              label: strings.text(native ? 'mapSatellite' : 'mapOffline'),
              color: native
                  ? MoxtonColors.accentBright
                  : MoxtonColors.textSecondary,
              icon: native
                  ? Icons.satellite_alt_outlined
                  : Icons.cloud_off_outlined,
            ),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: SizedBox(
              height: 220,
              width: double.infinity,
              child: native
                  ? GoogleMap(
                      key: ValueKey(
                        '${widget.scope.userId}/${widget.scope.ranchId}',
                      ),
                      initialCameraPosition: CameraPosition(
                        target: _center(boundaries.values.expand((p) => p)),
                        zoom: boundaries.isEmpty ? 3.5 : 14,
                      ),
                      mapType: MapType.satellite,
                      onMapCreated: (controller) {
                        _map = controller;
                        unawaited(_fit());
                      },
                      polygons: _polygons(
                        boundaries,
                        widget.selectedZoneId,
                        onSelected: widget.onSelected,
                      ),
                      myLocationButtonEnabled: false,
                      zoomControlsEnabled: false,
                      mapToolbarEnabled: false,
                    )
                  : RanchOfflineOutline(
                      boundaries: boundaries,
                      selectedZoneId: widget.selectedZoneId,
                    ),
            ),
          ),
          const SizedBox(height: 10),
          if (internet.isLoading) Text(strings.text('mapChecking')),
          if (!configured)
            Text(
              strings.text('mapMissingKey'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          if (_error != null)
            Text(
              strings.text(_error!),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          Wrap(
            spacing: 8,
            children: [
              TextButton.icon(
                onPressed: () {
                  ref.invalidate(ranchInternetProvider);
                  unawaited(_refresh());
                },
                icon: const Icon(Icons.refresh),
                label: Text(strings.text('mapRetry')),
              ),
              TextButton.icon(
                onPressed: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        RanchZoneManagementPage(scope: widget.scope),
                  ),
                ),
                icon: const Icon(Icons.layers_outlined),
                label: Text(strings.text('zoneManage')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class RanchOfflineOutline extends StatelessWidget {
  const RanchOfflineOutline({
    required this.boundaries,
    this.selectedZoneId,
    super.key,
  });
  final Map<String, List<ZoneVertex>> boundaries;
  final String? selectedZoneId;
  @override
  Widget build(BuildContext context) => Semantics(
    label: RanchStrings.of(context).text('mapOffline'),
    child: ColoredBox(
      color: MoxtonColors.canvas,
      child: boundaries.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: Text(
                  RanchStrings.of(context).text('mapEmpty'),
                  textAlign: TextAlign.center,
                ),
              ),
            )
          : CustomPaint(
              painter: _BoundaryPainter(boundaries, selectedZoneId),
              size: Size.infinite,
            ),
    ),
  );
}

class _BoundaryPainter extends CustomPainter {
  const _BoundaryPainter(this.boundaries, this.selectedZoneId);
  final Map<String, List<ZoneVertex>> boundaries;
  final String? selectedZoneId;
  @override
  void paint(Canvas canvas, Size size) {
    final all = boundaries.values.expand((p) => p).toList();
    if (all.isEmpty) return;
    final minX = all.map((p) => p.longitude).reduce(math.min),
        maxX = all.map((p) => p.longitude).reduce(math.max);
    final minY = all.map((p) => p.latitude).reduce(math.min),
        maxY = all.map((p) => p.latitude).reduce(math.max);
    final longitudeScale = math
        .cos((minY + maxY) / 2 * math.pi / 180)
        .abs()
        .clamp(.01, 1.0);
    final width = math.max((maxX - minX) * longitudeScale, 1e-8),
        height = math.max(maxY - minY, 1e-8);
    final scale = math.min(
      (size.width - 24) / width,
      (size.height - 24) / height,
    );
    final origin = Offset(
      (size.width - width * scale) / 2,
      (size.height - height * scale) / 2,
    );
    for (final entry in boundaries.entries) {
      final path = Path();
      for (var i = 0; i < entry.value.length; i++) {
        final p = entry.value[i],
            x = origin.dx + (p.longitude - minX) * longitudeScale * scale,
            y = origin.dy + (maxY - p.latitude) * scale;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      path.close();
      final color = selectedZoneId == null || selectedZoneId == entry.key
          ? MoxtonColors.accentBright
          : MoxtonColors.textSecondary;
      canvas.drawPath(path, Paint()..color = color.withValues(alpha: .12));
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BoundaryPainter oldDelegate) =>
      oldDelegate.boundaries != boundaries ||
      oldDelegate.selectedZoneId != selectedZoneId;
}

class RanchZoneManagementPage extends ConsumerWidget {
  const RanchZoneManagementPage({required this.scope, super.key});
  final RanchScope scope;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = RanchStrings.of(context), manager = _manager(ref, scope);
    final zones = ref.watch(ranchCachedZonesProvider(scope));
    Future<void> open(LocalZone? zone) async {
      await Navigator.push(
        context,
        MaterialPageRoute<void>(
          builder: (_) => RanchZoneEditorPage(scope: scope, zone: zone),
        ),
      );
      try {
        await ref.read(ranchZoneRepositoryProvider).refresh(scope);
      } on Object {
        /* 保留缓存 */
      }
    }

    return Scaffold(
      appBar: AppBar(title: Text(strings.text('zoneManage'))),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          if (!manager) Text(strings.text('mapReadonly')),
          if (manager) ...[
            FilledButton.icon(
              onPressed: () => open(null),
              icon: const Icon(Icons.add),
              label: Text(strings.text('zoneNew')),
            ),
            const SizedBox(height: 8),
            Text(strings.text('zoneNameOnlyHint')),
          ],
          const SizedBox(height: 16),
          if (zones.isLoading) const Center(child: CircularProgressIndicator()),
          if (zones.valueOrNull?.isEmpty == true)
            Text(strings.text('zoneEmpty')),
          for (final zone in zones.valueOrNull ?? <LocalZone>[])
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: MoxtonCard(
                child: ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(zone.name),
                  subtitle: Text(
                    zone.boundaryGeoJson == null
                        ? strings.text('zoneNoBoundary')
                        : 'v${zone.version}',
                  ),
                  trailing: manager ? const Icon(Icons.edit_outlined) : null,
                  onTap: manager ? () => open(zone) : null,
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class RanchZoneEditorPage extends ConsumerStatefulWidget {
  const RanchZoneEditorPage({required this.scope, this.zone, super.key});
  final RanchScope scope;
  final LocalZone? zone;
  @override
  ConsumerState<RanchZoneEditorPage> createState() => _ZoneEditorState();
}

class _ZoneEditorState extends ConsumerState<RanchZoneEditorPage> {
  final _name = TextEditingController();
  List<ZoneVertex> _vertices = [];
  int? _version;
  bool _loading = true,
      _busy = false,
      _dirty = false,
      _boundaryEdited = false,
      _allowPop = false,
      _restored = false,
      _restoreFailed = false;
  String? _error;
  Future<void> _writes = Future.value();
  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    if (mounted) {
      setState(() {
        _loading = true;
        _restoreFailed = false;
        _error = null;
      });
    }
    try {
      final draft = await ref
          .read(ranchZoneRepositoryProvider)
          .readDraft(widget.scope, widget.zone?.zoneId);
      if (!mounted) return;
      setState(() {
        _name.text = draft?.name ?? widget.zone?.name ?? '';
        _vertices = [
          ...?draft?.vertices ??
              ZoneGeometry.read(widget.zone?.boundaryGeoJson),
        ];
        _version = draft?.version ?? widget.zone?.version;
        _boundaryEdited = draft?.boundaryEdited ?? false;
        _dirty = draft != null;
        _restored = draft != null;
        _loading = false;
      });
    } on Object {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = 'zoneDraftReadFailed';
          _restoreFailed = true;
        });
      }
    }
  }

  ZoneDraft get _draft => ZoneDraft(
    name: _name.text,
    vertices: [..._vertices],
    version: _version,
    boundaryEdited: _boundaryEdited,
  );
  Future<void> _persist() {
    if (_restoreFailed) {
      throw StateError('Draft must be restored before editing');
    }
    final repository = ref.read(ranchZoneRepositoryProvider), draft = _draft;
    _writes = _writes
        .catchError((Object _) {})
        .then(
          (_) =>
              repository.writeDraft(widget.scope, widget.zone?.zoneId, draft),
        );
    return _writes;
  }

  void _changed({bool boundary = false}) {
    setState(() {
      _dirty = true;
      _boundaryEdited |= boundary;
      _error = null;
    });
    unawaited(
      _persist().catchError((Object _) {
        if (mounted) setState(() => _error = 'zoneDraftReadFailed');
      }),
    );
  }

  Future<void> _leave() async {
    if (_busy) return;
    final strings = RanchStrings.of(context);
    final leave = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(strings.text('zoneDraftLeaveTitle')),
        content: Text(strings.text('zoneDraftLeaveBody')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(strings.text('zoneContinue')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(strings.text('zoneKeepDraft')),
          ),
        ],
      ),
    );
    if (leave != true || !mounted) return;
    try {
      await _persist();
      if (!mounted) return;
      setState(() => _allowPop = true);
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) Navigator.pop(context);
    } on Object {
      if (mounted) setState(() => _error = 'zoneDraftReadFailed');
    }
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await _writes;
      await ref
          .read(ranchZoneRepositoryProvider)
          .save(widget.scope, widget.zone?.zoneId, _draft);
      if (!mounted) return;
      setState(() {
        _dirty = false;
        _allowPop = true;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) Navigator.pop(context);
    } on FormatException {
      if (mounted) setState(() => _error = 'zoneGeometryInvalid');
    } catch (error) {
      if (mounted) {
        setState(
          () => _error =
              error is RanchFailure && error.kind == FailureKind.conflict
              ? 'zoneConflict'
              : error is RanchFailure && error.kind == FailureKind.network
              ? 'zoneOnlineRequired'
              : error is RanchFailure && error.code == 'ZONE_NAME_INVALID'
              ? 'zoneNameRequired'
              : null,
        );
      }
      if (mounted && _error == null) {
        setState(() => _error = identityFailure(context, error));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _discardDraft() async {
    final strings = RanchStrings.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(strings.text('zoneDiscardDraft')),
        content: Text(strings.text('zoneDiscardDraftNotice')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(strings.text('zoneContinue')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(strings.text('confirm')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() => _busy = true);
    try {
      await _writes;
      await ref
          .read(ranchZoneRepositoryProvider)
          .clearDraft(widget.scope, widget.zone?.zoneId);
      if (!mounted) return;
      setState(() {
        _dirty = false;
        _allowPop = true;
      });
      await WidgetsBinding.instance.endOfFrame;
      if (mounted) Navigator.pop(context);
    } on Object {
      if (mounted) setState(() => _error = 'zoneDraftReadFailed');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context),
        manager = _manager(ref, widget.scope);
    final online = ref.watch(ranchInternetProvider).valueOrNull == true;
    final configured =
        ref.watch(ranchMapsConfiguredProvider).valueOrNull == true;
    final enabled = manager && online && !_busy && !_loading && !_restoreFailed;
    final canDraw = enabled && configured;
    return PopScope(
      canPop: _allowPop || (!_dirty && !_busy),
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_leave());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            strings.text(widget.zone == null ? 'zoneNew' : 'zoneEdit'),
          ),
        ),
        body: _loading
            ? Center(child: Text(strings.text('zoneDraftLoading')))
            : ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  if (_restoreFailed) ...[
                    Text(strings.text('zoneDraftReadFailed')),
                    OutlinedButton(
                      onPressed: _load,
                      child: Text(strings.text('retry')),
                    ),
                  ],
                  if (_restored) Text(strings.text('zoneDraftRestored')),
                  TextField(
                    controller: _name,
                    enabled: enabled,
                    maxLength: 100,
                    decoration: InputDecoration(
                      labelText: strings.text('zoneName'),
                    ),
                    onChanged: (_) => _changed(),
                  ),
                  const SizedBox(height: 12),
                  if (!online) Text(strings.text('zoneOnlineRequired')),
                  if (!manager) Text(strings.text('mapReadonly')),
                  if (!configured) Text(strings.text('zoneNoNativeEdit')),
                  const SizedBox(height: 12),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: SizedBox(
                      height: 340,
                      child: online && configured
                          ? GoogleMap(
                              initialCameraPosition: CameraPosition(
                                target: _center(_vertices),
                                zoom: _vertices.isEmpty ? 4 : 15,
                              ),
                              mapType: MapType.satellite,
                              myLocationButtonEnabled: false,
                              mapToolbarEnabled: false,
                              onTap: canDraw
                                  ? (p) {
                                      if (_vertices.length < 999) {
                                        _vertices.add(
                                          ZoneVertex(p.longitude, p.latitude),
                                        );
                                        _changed(boundary: true);
                                      }
                                    }
                                  : null,
                              polygons: _vertices.length >= 3
                                  ? _polygons({'draft': _vertices}, 'draft')
                                  : {},
                              markers: {
                                for (var i = 0; i < _vertices.length; i++)
                                  Marker(
                                    markerId: MarkerId('$i'),
                                    position: LatLng(
                                      _vertices[i].latitude,
                                      _vertices[i].longitude,
                                    ),
                                    draggable: canDraw,
                                    infoWindow: InfoWindow(title: '${i + 1}'),
                                    onDragEnd: canDraw
                                        ? (p) {
                                            _vertices[i] = ZoneVertex(
                                              p.longitude,
                                              p.latitude,
                                            );
                                            _changed(boundary: true);
                                          }
                                        : null,
                                  ),
                              },
                            )
                          : RanchOfflineOutline(
                              boundaries: _vertices.length >= 3
                                  ? {'draft': _vertices}
                                  : {},
                              selectedZoneId: 'draft',
                            ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  Text(strings.text('zoneTapHint')),
                  Text(
                    strings.text('zoneVertices', {'count': _vertices.length}),
                  ),
                  Wrap(
                    spacing: 12,
                    children: [
                      TextButton.icon(
                        onPressed: canDraw && _vertices.isNotEmpty
                            ? () {
                                _vertices.removeLast();
                                _changed(boundary: true);
                              }
                            : null,
                        icon: const Icon(Icons.undo),
                        label: Text(strings.text('zoneUndo')),
                      ),
                      TextButton.icon(
                        onPressed: canDraw && _vertices.isNotEmpty
                            ? () {
                                _vertices.clear();
                                _changed(boundary: true);
                              }
                            : null,
                        icon: const Icon(Icons.clear),
                        label: Text(strings.text('zoneClear')),
                      ),
                    ],
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Semantics(
                        liveRegion: true,
                        child: Text(
                          strings.text(_error!),
                          style: const TextStyle(color: MoxtonColors.warning),
                        ),
                      ),
                    ),
                  FilledButton(
                    onPressed: enabled ? _save : null,
                    child: _busy
                        ? const SizedBox(
                            height: 20,
                            width: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Text(strings.text('save')),
                  ),
                  if (_restored || _error == 'zoneConflict')
                    TextButton(
                      onPressed: _busy ? null : _discardDraft,
                      child: Text(strings.text('zoneDiscardDraft')),
                    ),
                  const SizedBox(height: 12),
                  Text(strings.text('zoneNameOnlyHint')),
                ],
              ),
      ),
    );
  }
}

part of 'ranch_maps.dart';

class RanchZoneEditorPage extends ConsumerStatefulWidget {
  const RanchZoneEditorPage({
    required this.scope,
    this.zone,
    this.startDrawing = false,
    this.zoneColor = MoxtonColors.accentBright,
    super.key,
  });
  final RanchScope scope;
  final LocalZone? zone;
  final bool startDrawing;
  final Color zoneColor;
  @override
  ConsumerState<RanchZoneEditorPage> createState() => _ZoneEditorState();
}

class _ZoneEditorState extends ConsumerState<RanchZoneEditorPage> {
  final _name = TextEditingController();
  ZoneDrawing _drawing = ZoneDrawing();
  List<ZoneVertex> get _vertices => _drawing.points;
  set _vertices(List<ZoneVertex> value) => _drawing = ZoneDrawing(value);
  GoogleMapController? _map;
  late bool _drawingMode = widget.startDrawing;
  int? _version;
  bool _loading = true,
      _busy = false,
      _dirty = false,
      _boundaryEdited = false,
      _allowPop = false,
      _restored = false,
      _restoreFailed = false;
  final _bitmaps = ZoneMapBitmaps();
  BitmapDescriptor? _pointIcon, _startIcon;
  Set<Marker> _distanceMarkers = {};
  int _annotationEpoch = 0;
  Timer? _annotationTimer;
  String? _annotationConfiguration;
  String? _error;
  Future<void> _writes = Future.value();
  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final config =
        '${Localizations.localeOf(context)}-${MediaQuery.devicePixelRatioOf(context)}-${MediaQuery.textScalerOf(context).scale(13)}';
    if (config != _annotationConfiguration) {
      _annotationConfiguration = config;
      if (!_loading) unawaited(_refreshMapIcons());
    }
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
      unawaited(_refreshMapIcons());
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
    if (boundary) unawaited(_refreshMapIcons());
    unawaited(
      _persist().catchError((Object _) {
        if (mounted) setState(() => _error = 'zoneDraftReadFailed');
      }),
    );
  }

  Future<void> _refreshMapIcons() async {
    final epoch = ++_annotationEpoch;
    final drawing = ZoneDrawing(_vertices);
    final edges = drawing.edges(closed: !_drawingMode);
    final strings = RanchStrings.of(context),
        ratio = MediaQuery.devicePixelRatioOf(context),
        scaler = MediaQuery.textScalerOf(context);
    if (mounted) setState(() => _distanceMarkers = {});
    try {
      final icons = await Future.wait<BitmapDescriptor>([
        _bitmaps.point(start: false, ratio: ratio, color: widget.zoneColor),
        _bitmaps.point(start: true, ratio: ratio, color: widget.zoneColor),
        for (final edge in edges)
          _bitmaps.distance(
            strings.text(
              edge.meters >= 1000
                  ? 'mapDistanceKilometers'
                  : 'mapDistanceMeters',
              {
                'value': edge.meters >= 1000
                    ? (edge.meters / 1000).toStringAsFixed(2)
                    : edge.meters.toStringAsFixed(0),
              },
            ),
            ratio: ratio,
            textScaler: scaler,
            color: widget.zoneColor,
          ),
      ]);
      if (mounted && epoch == _annotationEpoch) {
        setState(() {
          _pointIcon = icons[0];
          _startIcon = icons[1];
          _distanceMarkers = {
            for (var i = 0; i < edges.length; i++)
              Marker(
                markerId: MarkerId('distance-$i'),
                position: LatLng(
                  edges[i].midpoint.latitude,
                  edges[i].midpoint.longitude,
                ),
                icon: icons[i + 2],
                anchor: const Offset(.5, .5),
                consumeTapEvents: true,
                onTap: () {},
                zIndexInt: 1,
              ),
          };
        });
      }
    } on Object {
      /* 原有边界和云端记录仍可编辑，重试交互负责恢复图标。 */
    }
  }

  void _finishBoundary() {
    if (!_drawing.canClose) {
      setState(() => _error = 'zoneGeometryInvalid');
      return;
    }
    setState(() {
      _drawingMode = false;
      _error = null;
    });
    unawaited(_refreshMapIcons());
  }

  void _startBoundary() {
    setState(() => _drawingMode = true);
    unawaited(_refreshMapIcons());
  }

  void _addPoint(LatLng point) {
    if (_drawing.add(ZoneVertex(point.longitude, point.latitude))) {
      _changed(boundary: true);
    }
  }

  Future<void> _clearBoundary() async {
    final strings = RanchStrings.of(context);
    final clear = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(strings.text('mapClearBoundary')),
        content: Text(strings.text('mapClearConfirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(strings.text('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(strings.text('mapClearBoundary')),
          ),
        ],
      ),
    );
    if (clear == true && mounted) {
      _drawing.clear();
      _changed(boundary: true);
    }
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
    _annotationEpoch++;
    _annotationTimer?.cancel();
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context), scope = widget.scope;
    final manager = _manager(ref, scope),
        online = ref.watch(ranchInternetProvider).valueOrNull == true;
    final configured =
        ref.watch(ranchMapsConfiguredProvider).valueOrNull == true;
    final enabled = manager && online && !_busy && !_loading && !_restoreFailed;
    final canDraw = enabled && configured && _drawingMode;
    final view = ref.read(ranchMapViewProvider(scope));
    final scale = MediaQuery.textScalerOf(context).scale(14) / 14;
    return PopScope(
      canPop: _allowPop || (!_dirty && !_busy),
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) unawaited(_leave());
      },
      child: Scaffold(
        resizeToAvoidBottomInset: true,
        body: _loading
            ? Center(child: Text(strings.text('zoneDraftLoading')))
            : Stack(
                children: [
                  Positioned.fill(
                    child: online && configured
                        ? GoogleMap(
                            initialCameraPosition: _ranchCamera(
                              ref,
                              scope,
                              _vertices,
                            ),
                            mapType: view.type,
                            gestureRecognizers: {
                              Factory<OneSequenceGestureRecognizer>(
                                () => EagerGestureRecognizer(),
                              ),
                            },
                            padding: EdgeInsets.only(
                              top: MediaQuery.paddingOf(context).top + 130,
                              bottom: _drawingMode ? 150 : 280,
                            ),
                            myLocationButtonEnabled: false,
                            mapToolbarEnabled: false,
                            zoomControlsEnabled: false,
                            compassEnabled: false,
                            onMapCreated: (controller) {
                              _map = controller;
                              if (_vertices.isNotEmpty) {
                                unawaited(_fitMap(controller, _vertices));
                              }
                            },
                            onCameraMove: (camera) => view.camera = camera,
                            onTap: canDraw ? _addPoint : null,
                            polygons: _vertices.length >= 3 && !_drawingMode
                                ? _polygons(
                                    {'draft': _vertices},
                                    'draft',
                                    zoneColors: {'draft': widget.zoneColor},
                                  )
                                : {},
                            polylines: _vertices.length >= 2 && _drawingMode
                                ? {
                                    Polyline(
                                      polylineId: const PolylineId(
                                        'draft-line',
                                      ),
                                      points: _vertices
                                          .map(
                                            (p) =>
                                                LatLng(p.latitude, p.longitude),
                                          )
                                          .toList(),
                                      color: widget.zoneColor,
                                      width: 3,
                                    ),
                                  }
                                : {},
                            markers: {
                              if (_pointIcon != null && _startIcon != null)
                                for (var i = 0; i < _vertices.length; i++)
                                  Marker(
                                    markerId: MarkerId('vertex-$i'),
                                    position: LatLng(
                                      _vertices[i].latitude,
                                      _vertices[i].longitude,
                                    ),
                                    icon: i == 0 ? _startIcon! : _pointIcon!,
                                    anchor: const Offset(.5, .5),
                                    draggable: canDraw,
                                    consumeTapEvents: true,
                                    zIndexInt: 2,
                                    onTap:
                                        i == 0 &&
                                            canDraw &&
                                            _vertices.length >= 3
                                        ? _finishBoundary
                                        : () {},
                                    onDrag: canDraw
                                        ? (point) {
                                            setState(() {
                                              _dirty = true;
                                              _boundaryEdited = true;
                                              _drawing.move(
                                                i,
                                                ZoneVertex(
                                                  point.longitude,
                                                  point.latitude,
                                                ),
                                              );
                                            });
                                            _annotationTimer?.cancel();
                                            _annotationTimer = Timer(
                                              const Duration(milliseconds: 80),
                                              () =>
                                                  unawaited(_refreshMapIcons()),
                                            );
                                          }
                                        : null,
                                    onDragEnd: canDraw
                                        ? (point) {
                                            _annotationTimer?.cancel();
                                            _drawing.move(
                                              i,
                                              ZoneVertex(
                                                point.longitude,
                                                point.latitude,
                                              ),
                                            );
                                            _changed(boundary: true);
                                          }
                                        : null,
                                  ),
                              ..._distanceMarkers,
                            },
                          )
                        : RanchOfflineOutline(
                            boundaries: _vertices.length >= 3
                                ? {'draft': _vertices}
                                : {},
                            selectedZoneId: 'draft',
                            zoneColors: {'draft': widget.zoneColor},
                          ),
                  ),
                  SafeArea(
                    child: Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            MoxtonSpacing.map,
                            MoxtonSpacing.map,
                            MoxtonSpacing.map,
                            0,
                          ),
                          child: Row(
                            children: [
                              _MapAction(
                                icon: Icons.arrow_back,
                                label: strings.text('mapBack'),
                                onPressed: _busy
                                    ? null
                                    : () {
                                        if (_dirty) {
                                          unawaited(_leave());
                                        } else {
                                          Navigator.pop(context);
                                        }
                                      },
                              ),
                              const SizedBox(width: MoxtonSpacing.tight),
                              Expanded(
                                child: MoxtonMapTitle(
                                  strings.text(
                                    _drawingMode
                                        ? 'mapDrawZone'
                                        : widget.zone == null
                                        ? 'zoneNew'
                                        : 'zoneEdit',
                                  ),
                                ),
                              ),
                              const SizedBox(width: MoxtonSpacing.tight),
                              _MapAction(
                                icon: Icons.layers_outlined,
                                label: strings.text('mapLayers'),
                                onPressed: online && configured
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
                        ),
                        if (_drawingMode)
                          Padding(
                            padding: const EdgeInsets.fromLTRB(
                              MoxtonSpacing.map,
                              MoxtonSpacing.tight,
                              MoxtonSpacing.map,
                              0,
                            ),
                            child: MoxtonCard(
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.touch_app_outlined,
                                    color: MoxtonColors.accentBright,
                                  ),
                                  const SizedBox(width: MoxtonSpacing.tight),
                                  Expanded(
                                    child: Text(
                                      strings.text('mapDrawHint'),
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        const Spacer(),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            MoxtonSpacing.map,
                            0,
                            MoxtonSpacing.map,
                            MoxtonSpacing.tight,
                          ),
                          child: Align(
                            alignment: Alignment.centerRight,
                            child: _MapAction(
                              icon: Icons.center_focus_strong,
                              label: strings.text('mapFitAll'),
                              onPressed:
                                  online && configured && _vertices.isNotEmpty
                                  ? () => _fitMap(_map, _vertices)
                                  : null,
                            ),
                          ),
                        ),
                        ConstrainedBox(
                          constraints: BoxConstraints(
                            maxHeight:
                                MediaQuery.sizeOf(context).height *
                                (scale > 1.4 ? 0.55 : 0.45),
                          ),
                          child: Material(
                            color: MoxtonColors.surfaceRaised,
                            borderRadius: const BorderRadius.vertical(
                              top: Radius.circular(MoxtonRadius.large),
                            ),
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.symmetric(
                                horizontal: MoxtonSpacing.page,
                                vertical: MoxtonSpacing.regular,
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          strings.text('mapAreaValue', {
                                            'area': _drawing.hectares
                                                .toStringAsFixed(2),
                                          }),
                                          style: Theme.of(
                                            context,
                                          ).textTheme.titleMedium,
                                        ),
                                      ),
                                      Text(
                                        strings.text('zoneVertices', {
                                          'count': _vertices.length,
                                        }),
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                  if (_vertices.length >= 2)
                                    Text(
                                      strings.text('mapPerimeterValue', {
                                        'length': _drawing.perimeterMeters
                                            .toStringAsFixed(0),
                                      }),
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  if (_restored)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        top: MoxtonSpacing.tight,
                                      ),
                                      child: Text(
                                        strings.text('zoneDraftRestored'),
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodySmall,
                                      ),
                                    ),
                                  if (!online)
                                    Text(strings.text('zoneOnlineRequired')),
                                  if (!manager)
                                    Text(strings.text('mapReadonly')),
                                  if (!configured)
                                    Text(
                                      strings.text('zoneNoNativeEdit'),
                                      style: Theme.of(
                                        context,
                                      ).textTheme.bodySmall,
                                    ),
                                  if (_restoreFailed) ...[
                                    Text(strings.text('zoneDraftReadFailed')),
                                    OutlinedButton(
                                      onPressed: _load,
                                      child: Text(strings.text('retry')),
                                    ),
                                  ],
                                  if (_error != null)
                                    Padding(
                                      padding: const EdgeInsets.only(
                                        top: MoxtonSpacing.tight,
                                      ),
                                      child: Semantics(
                                        liveRegion: true,
                                        child: Text(
                                          strings.text(_error!),
                                          style: const TextStyle(
                                            color: MoxtonColors.warning,
                                          ),
                                        ),
                                      ),
                                    ),
                                  if (_drawingMode) ...[
                                    if (_vertices.isEmpty)
                                      Align(
                                        alignment: Alignment.centerRight,
                                        child: TextButton(
                                          onPressed: enabled
                                              ? () => setState(
                                                  () => _drawingMode = false,
                                                )
                                              : null,
                                          child: Text(
                                            strings.text('mapQuickZone'),
                                          ),
                                        ),
                                      ),
                                    const SizedBox(height: MoxtonSpacing.tight),
                                    Row(
                                      children: [
                                        IconButton(
                                          tooltip: strings.text('zoneUndo'),
                                          onPressed:
                                              canDraw && _vertices.isNotEmpty
                                              ? () {
                                                  _drawing.undo();
                                                  _changed(boundary: true);
                                                }
                                              : null,
                                          icon: const Icon(Icons.undo),
                                        ),
                                        IconButton(
                                          tooltip: strings.text('mapRedo'),
                                          onPressed: canDraw && _drawing.canRedo
                                              ? () {
                                                  _drawing.redo();
                                                  _changed(boundary: true);
                                                }
                                              : null,
                                          icon: const Icon(Icons.redo),
                                        ),
                                        IconButton(
                                          tooltip: strings.text(
                                            'mapClearBoundary',
                                          ),
                                          onPressed:
                                              canDraw && _vertices.isNotEmpty
                                              ? _clearBoundary
                                              : null,
                                          icon: const Icon(
                                            Icons.delete_sweep_outlined,
                                          ),
                                        ),
                                        const SizedBox(
                                          width: MoxtonSpacing.tight,
                                        ),
                                        Expanded(
                                          child: FilledButton(
                                            onPressed:
                                                canDraw && _vertices.length >= 3
                                                ? _finishBoundary
                                                : null,
                                            child: Text(
                                              strings.text('mapFinishBoundary'),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ] else ...[
                                    const SizedBox(height: MoxtonSpacing.tight),
                                    TextField(
                                      controller: _name,
                                      enabled: enabled,
                                      maxLength: 100,
                                      autofocus: false,
                                      decoration: InputDecoration(
                                        labelText: strings.text('zoneName'),
                                        counterText: '',
                                      ),
                                      onChanged: (_) => _changed(),
                                    ),
                                    const SizedBox(height: MoxtonSpacing.tight),
                                    Row(
                                      children: [
                                        if (configured) ...[
                                          OutlinedButton.icon(
                                            onPressed: enabled
                                                ? _startBoundary
                                                : null,
                                            icon: const Icon(
                                              Icons.draw_outlined,
                                            ),
                                            label: Text(
                                              strings.text(
                                                _vertices.isEmpty
                                                    ? 'mapDrawZone'
                                                    : 'mapAdjustBoundary',
                                              ),
                                            ),
                                          ),
                                          const SizedBox(
                                            width: MoxtonSpacing.tight,
                                          ),
                                        ],
                                        Expanded(
                                          child: FilledButton(
                                            onPressed: enabled ? _save : null,
                                            child: _busy
                                                ? const SizedBox(
                                                    width: 20,
                                                    height: 20,
                                                    child:
                                                        CircularProgressIndicator(
                                                          strokeWidth: 2,
                                                        ),
                                                  )
                                                : Text(strings.text('save')),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                  if (_restored || _error == 'zoneConflict')
                                    TextButton(
                                      onPressed: _busy ? null : _discardDraft,
                                      child: Text(
                                        strings.text('zoneDiscardDraft'),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

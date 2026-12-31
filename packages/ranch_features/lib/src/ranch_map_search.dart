part of 'ranch_maps.dart';

LatLng? parseRanchCoordinates(String input) {
  final match = RegExp(
    r'^([+-]?(?:\d+(?:\.\d+)?|\.\d+))(?:\s*[,，]\s*|\s+)([+-]?(?:\d+(?:\.\d+)?|\.\d+))$',
  ).firstMatch(input.trim());
  if (match == null) return null;
  return _validLocation(double.tryParse(match[1]!), double.tryParse(match[2]!));
}

LatLng? _validLocation(num? lat, num? lng) {
  if (lat == null ||
      lng == null ||
      !lat.isFinite ||
      !lng.isFinite ||
      lat.abs() > 90 ||
      lng.abs() > 180) {
    return null;
  }
  return LatLng(lat.toDouble(), lng.toDouble());
}

final _activeLocalFlocks = StreamProvider.autoDispose
    .family<List<LocalFlock>, RanchScope>((ref, scope) {
      final db = ref.watch(ranchDatabaseProvider);
      return (db.select(db.localFlocks)..where(
            (f) =>
                f.accountId.equals(scope.userId) &
                f.ranchId.equals(scope.ranchId) &
                f.status.equals('active'),
          ))
          .watch();
    });

class _ZoneDeviceItem {
  const _ZoneDeviceItem({
    required this.key,
    required this.name,
    required this.zoneId,
    required this.productType,
    required this.online,
    this.deviceSn,
  });

  final String key;
  final String name;
  final String zoneId;
  final String productType;
  final bool online;
  final String? deviceSn;
}

IconData _mapDeviceIcon(String productType) => switch (productType) {
  'ai_camera' => Icons.videocam_outlined,
  'wool_analyzer' => Icons.sensors_outlined,
  'ear_tag_printer' => Icons.print_outlined,
  _ => Icons.memory_outlined,
};

List<_ZoneDeviceItem> _resolveZoneDevices(
  ZoneMapSummary? summary,
  List<LocalDevice> localDevices,
) {
  if (summary != null && summary.devices.isNotEmpty) {
    final usedSn = <String>{};
    final result = <_ZoneDeviceItem>[];
    for (final device in summary.devices) {
      final zoneId = device.zoneId;
      if (zoneId == null || zoneId.isEmpty) continue;
      final localMatch = localDevices.where((local) {
        if (usedSn.contains(local.deviceSn)) return false;
        return local.zoneId == zoneId &&
            local.name == device.name &&
            local.productType == device.productType;
      }).firstOrNull;
      if (localMatch != null) usedSn.add(localMatch.deviceSn);
      result.add(
        _ZoneDeviceItem(
          key: device.id,
          name: device.name,
          zoneId: zoneId,
          productType: device.productType,
          online: device.online,
          deviceSn: localMatch?.deviceSn,
        ),
      );
    }
    return result;
  }
  return [
    for (final device in localDevices)
      if (device.zoneId != null && device.zoneId!.isNotEmpty)
        _ZoneDeviceItem(
          key: device.deviceSn,
          name: device.name,
          zoneId: device.zoneId!,
          productType: device.productType,
          online: device.status == 'active',
          deviceSn: device.deviceSn,
        ),
  ];
}

enum _RanchSearchMatchKind { zone, flock, device }

class _RanchSearchMatch {
  const _RanchSearchMatch({
    required this.kind,
    required this.zone,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.iconColor,
    this.flockId,
    this.deviceKey,
  });

  final _RanchSearchMatchKind kind;
  final LocalZone zone;
  final IconData icon;
  final String title;
  final String subtitle;
  final Color? iconColor;
  final String? flockId;
  final String? deviceKey;

  ValueKey<String> get itemKey => switch (kind) {
    _RanchSearchMatchKind.zone => ValueKey('map-search-zone-${zone.zoneId}'),
    _RanchSearchMatchKind.flock => ValueKey('map-search-flock-$flockId'),
    _RanchSearchMatchKind.device => ValueKey('map-search-device-$deviceKey'),
  };
}

class _InlineRanchSearchOverlay extends ConsumerStatefulWidget {
  const _InlineRanchSearchOverlay({
    required this.zones,
    required this.localFlocks,
    required this.summary,
    required this.boundaries,
    required this.zoneColors,
    required this.devices,
    required this.headUnit,
    required this.maxListHeight,
    required this.onClose,
    required this.onSelectMatch,
    required this.onSelectLatLng,
  });

  final List<LocalZone> zones;
  final List<LocalFlock> localFlocks;
  final ZoneMapSummary? summary;
  final Map<String, List<ZoneVertex>> boundaries;
  final Map<String, Color> zoneColors;
  final List<_ZoneDeviceItem> devices;
  final String headUnit;
  final double maxListHeight;
  final VoidCallback onClose;
  final ValueChanged<_RanchSearchMatch> onSelectMatch;
  final ValueChanged<LatLng> onSelectLatLng;

  @override
  ConsumerState<_InlineRanchSearchOverlay> createState() =>
      _InlineRanchSearchOverlayState();
}

class _InlineRanchSearchOverlayState
    extends ConsumerState<_InlineRanchSearchOverlay> {
  final _token = newPlacesSessionToken();
  final _controller = TextEditingController();
  Timer? _timer;
  var _revision = 0;
  var _busy = false;
  String? _error;
  LatLng? _point;
  List<Map<String, dynamic>> _options = [];

  bool get _hasZones => widget.zones.isNotEmpty;

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _clear() {
    _timer?.cancel();
    _revision++;
    _controller.clear();
    setState(() {
      _busy = false;
      _error = null;
      _point = null;
      _options = [];
    });
  }

  List<_RanchSearchMatch> _buildRanchMatches(
    BuildContext context,
    String query,
  ) {
    final strings = RanchStrings.of(context);
    final q = query.trim().toLowerCase();
    final localById = {for (final f in widget.localFlocks) f.flockId: f};
    final summaryByZone = {
      for (final zone in widget.summary?.zones ?? const <ZoneMapZoneSummary>[])
        zone.id: zone,
    };
    final zoneMatches = <_RanchSearchMatch>[];
    final flockMatches = <_RanchSearchMatch>[];
    final deviceMatches = <_RanchSearchMatch>[];

    for (final zone in widget.zones) {
      final zoneSummary = summaryByZone[zone.zoneId];
      if (q.isEmpty || zone.name.toLowerCase().contains(q)) {
        final areaHa = (zoneSummary?.areaHa != null && zoneSummary!.areaHa! > 0)
            ? zoneSummary.areaHa!
            : (widget.boundaries[zone.zoneId] != null
                  ? ZoneDrawing(widget.boundaries[zone.zoneId]!).hectares
                  : 0.0);
        final subtitleParts = <String>[
          strings.text('mapSearchZoneType'),
          if (areaHa > 0)
            strings.text('mapAreaValue', {'area': areaHa.toStringAsFixed(2)}),
        ];
        zoneMatches.add(
          _RanchSearchMatch(
            kind: _RanchSearchMatchKind.zone,
            zone: zone,
            icon: Icons.fence_outlined,
            iconColor: widget.zoneColors[zone.zoneId],
            title: zone.name,
            subtitle: subtitleParts.join(' · '),
          ),
        );
      }

      if (zoneSummary != null) {
        for (final flock in zoneSummary.flocks) {
          final local = localById[flock.id];
          final businessNumber = local?.number.trim() ?? '';
          final headcount = flock.quantity ?? local?.quantity;
          final matchesQuery =
              q.isEmpty ||
              flock.name.toLowerCase().contains(q) ||
              (businessNumber.isNotEmpty &&
                  businessNumber.toLowerCase().contains(q));
          if (!matchesQuery) continue;
          final title = businessNumber.isNotEmpty
              ? '${flock.name} · $businessNumber'
              : flock.name;
          final subtitleParts = <String>[
            strings.text('mapSearchFlockType'),
            if (headcount != null) '$headcount ${widget.headUnit}',
            zone.name,
          ];
          flockMatches.add(
            _RanchSearchMatch(
              kind: _RanchSearchMatchKind.flock,
              zone: zone,
              icon: Icons.pets_outlined,
              title: title,
              subtitle: subtitleParts.join(' · '),
              flockId: flock.id,
            ),
          );
        }
      } else {
        for (final local in widget.localFlocks.where(
          (f) => f.zoneId == zone.zoneId,
        )) {
          final businessNumber = local.number.trim();
          final matchesQuery =
              q.isEmpty ||
              local.name.toLowerCase().contains(q) ||
              (businessNumber.isNotEmpty &&
                  businessNumber.toLowerCase().contains(q));
          if (!matchesQuery) continue;
          final title = businessNumber.isNotEmpty
              ? '${local.name} · $businessNumber'
              : local.name;
          final subtitleParts = <String>[
            strings.text('mapSearchFlockType'),
            if (local.quantity != null) '${local.quantity} ${widget.headUnit}',
            zone.name,
          ];
          flockMatches.add(
            _RanchSearchMatch(
              kind: _RanchSearchMatchKind.flock,
              zone: zone,
              icon: Icons.pets_outlined,
              title: title,
              subtitle: subtitleParts.join(' · '),
              flockId: local.flockId,
            ),
          );
        }
      }

      for (final device in widget.devices.where(
        (d) => d.zoneId == zone.zoneId,
      )) {
        final sn = device.deviceSn?.trim() ?? '';
        final matchesQuery =
            q.isEmpty ||
            device.name.toLowerCase().contains(q) ||
            (sn.isNotEmpty && sn.toLowerCase().contains(q));
        if (!matchesQuery) continue;
        final title = sn.isNotEmpty && sn != device.name
            ? '${device.name} · $sn'
            : device.name;
        deviceMatches.add(
          _RanchSearchMatch(
            kind: _RanchSearchMatchKind.device,
            zone: zone,
            icon: _mapDeviceIcon(device.productType),
            title: title,
            subtitle: '${strings.text('mapSearchDeviceType')} · ${zone.name}',
            deviceKey: device.key,
          ),
        );
      }
    }

    final all = [...zoneMatches, ...flockMatches, ...deviceMatches];
    return q.isEmpty ? all.take(24).toList(growable: false) : all;
  }

  void _onChanged(String raw, {bool submit = false}) {
    _timer?.cancel();
    final q = raw.trim();
    final point = parseRanchCoordinates(q);
    if (_hasZones) {
      setState(() {
        _point = point;
        _error = null;
      });
      if (submit) {
        if (point != null) {
          widget.onSelectLatLng(point);
          return;
        }
        final matches = _buildRanchMatches(context, q);
        if (matches.isNotEmpty) {
          widget.onSelectMatch(matches.first);
        }
      }
      return;
    }

    final revision = ++_revision;
    setState(() {
      _busy = false;
      _options = [];
      _error = null;
      _point = point;
    });
    if (q.isEmpty) return;
    if (point != null) {
      if (submit) widget.onSelectLatLng(point);
      return;
    }
    if (RegExp(r'^[+\-\d\s.，,]+$').hasMatch(q) && q.contains(RegExp('[,， ]'))) {
      if (submit) setState(() => _error = 'mapSearchInvalid');
      return;
    }
    if (q.length < 2 && !submit) return;
    _timer = Timer(
      submit ? Duration.zero : const Duration(milliseconds: 320),
      () async {
        if (!mounted || revision != _revision) return;
        setState(() => _busy = true);
        try {
          final response = await ref
              .read(ranchIdentityControllerProvider)
              .addressAutocomplete(
                q,
                language: identityLocale(context),
                sessionToken: _token,
              );
          if (!mounted || revision != _revision) return;
          setState(() {
            _options = response.configured
                ? response.suggestions
                      .where(
                        (s) =>
                            s['place_id'] is String &&
                            s['description'] is String,
                      )
                      .take(6)
                      .toList()
                : [];
            if (_options.isEmpty) {
              _error = response.configured
                  ? 'pickerEmpty'
                  : 'mapSearchDisabled';
            }
          });
        } catch (_) {
          if (mounted && revision == _revision) {
            setState(() => _error = 'mapSearchDisabled');
          }
        } finally {
          if (mounted && revision == _revision) setState(() => _busy = false);
        }
      },
    );
  }

  Future<void> _selectPlace(String id) async {
    if (_busy) return;
    final revision = ++_revision;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final details = await ref
          .read(ranchIdentityControllerProvider)
          .addressDetails(
            id,
            language: identityLocale(context),
            sessionToken: _token,
          );
      if (!mounted || revision != _revision) return;
      final point = _validLocation(
        details['latitude'] as num?,
        details['longitude'] as num?,
      );
      if (point == null) throw const FormatException();
      MoxtonHaptics.selection();
      widget.onSelectLatLng(point);
    } catch (_) {
      if (mounted && revision == _revision) {
        setState(() {
          _error = 'mapSearchDisabled';
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    final q = _controller.text.trim();
    final matches = _hasZones
        ? _buildRanchMatches(context, q)
        : const <_RanchSearchMatch>[];
    final showDropdown = _hasZones
        ? (matches.isNotEmpty || _point != null || q.isNotEmpty)
        : (_error != null || _point != null || _options.isNotEmpty);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Material(
          key: const ValueKey('map-inline-search-bar'),
          color: MoxtonColors.surfaceRaised,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(MoxtonRadius.control),
            side: const BorderSide(
              color: MoxtonColors.accentBright,
              width: 1.5,
            ),
          ),
          clipBehavior: Clip.antiAlias,
          child: ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: kMinInteractiveDimension,
            ),
            child: Row(
              children: [
                IconButton(
                  key: const ValueKey('map-search-collapse-btn'),
                  tooltip: strings.text('mapBack'),
                  onPressed: widget.onClose,
                  icon: const Icon(Icons.arrow_back),
                ),
                Expanded(
                  child: TextField(
                    key: const ValueKey('map-search-input'),
                    controller: _controller,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onChanged: _onChanged,
                    onSubmitted: (v) => _onChanged(v, submit: true),
                    decoration: InputDecoration(
                      hintText: strings.text(
                        _hasZones ? 'mapSearchRanchHint' : 'mapSearchHint',
                      ),
                      filled: false,
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                      errorBorder: InputBorder.none,
                      focusedErrorBorder: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(
                        vertical: MoxtonSpacing.tight,
                      ),
                    ),
                  ),
                ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.all(MoxtonSpacing.iconGap),
                    child: MoxtonSpinner(size: 14),
                  ),
                if (_controller.text.isNotEmpty)
                  IconButton(
                    key: const ValueKey('map-search-clear-btn'),
                    tooltip: strings.text('clearField'),
                    onPressed: _clear,
                    icon: const Icon(Icons.close),
                  )
                else
                  const SizedBox(width: MoxtonSpacing.tight),
              ],
            ),
          ),
        ),
        if (showDropdown) ...[
          const SizedBox(height: MoxtonSpacing.iconGap),
          Material(
            key: const ValueKey('map-search-suggestions'),
            color: MoxtonColors.surfaceRaised,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(MoxtonRadius.control),
              side: const BorderSide(color: MoxtonColors.border),
            ),
            clipBehavior: Clip.antiAlias,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: widget.maxListHeight),
              child: ListView(
                padding: EdgeInsets.zero,
                shrinkWrap: true,
                children: [
                  if (!_hasZones && _error != null)
                    Padding(
                      padding: const EdgeInsets.all(MoxtonSpacing.iconGap),
                      child: MoxtonInlineAlert(
                        message: strings.text(_error!),
                        type: MoxtonAlertType.warning,
                      ),
                    ),
                  if (_point != null)
                    ListTile(
                      leading: const Icon(Icons.my_location),
                      title: Text(strings.text('mapGo')),
                      onTap: () => widget.onSelectLatLng(_point!),
                    ),
                  if (_hasZones) ...[
                    if (matches.isEmpty && _point == null && q.isNotEmpty)
                      Padding(
                        padding: MoxtonSpacing.controlPadding,
                        child: Text(
                          strings.text('pickerEmpty'),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ),
                    for (final row in matches)
                      ListTile(
                        key: row.itemKey,
                        leading: Icon(
                          row.icon,
                          color: row.iconColor ?? MoxtonColors.textSecondary,
                        ),
                        title: Text(
                          row.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          row.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: () => widget.onSelectMatch(row),
                      ),
                  ] else ...[
                    for (final item in _options)
                      ListTile(
                        leading: const Icon(Icons.place_outlined),
                        title: Text(
                          item['description'] as String,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                        onTap: _busy
                            ? null
                            : () => _selectPlace(item['place_id'] as String),
                      ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _MapSearchButton extends StatelessWidget {
  const _MapSearchButton({required this.map, this.enabled = true});
  final GoogleMapController? Function() map;
  final bool enabled;

  Future<void> _openAddressSearch(BuildContext context) async {
    final strings = RanchStrings.of(context);
    final reduce = MediaQuery.disableAnimationsOf(context);
    final target = await showGeneralDialog<LatLng>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: MoxtonColors.canvas.withValues(alpha: .32),
      transitionDuration: moxtonDuration(context),
      pageBuilder: (_, _, _) => const _MapSearchPanel(),
    );
    if (!context.mounted || target == null) return;
    final controller = map();
    if (controller == null) {
      showMoxtonToast(
        context,
        strings.text('mapSearchUnavailable'),
        type: MoxtonToastType.warning,
      );
      return;
    }
    final update = CameraUpdate.newLatLngZoom(target, 17);
    try {
      if (reduce) {
        await controller.moveCamera(update);
      } else {
        await controller.animateCamera(update);
      }
    } catch (_) {
      if (context.mounted) {
        showMoxtonToast(
          context,
          strings.text('mapSearchUnavailable'),
          type: MoxtonToastType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => _MapAction(
    icon: Icons.search,
    label: RanchStrings.of(context).text('mapSearch'),
    onPressed: enabled ? () => _openAddressSearch(context) : null,
  );
}

class _MapSearchPanel extends ConsumerStatefulWidget {
  const _MapSearchPanel();
  @override
  ConsumerState<_MapSearchPanel> createState() => _MapSearchState();
}

class _MapSearchState extends ConsumerState<_MapSearchPanel> {
  final _token = newPlacesSessionToken();
  final _controller = TextEditingController();
  Timer? _timer;
  var _revision = 0;
  var _busy = false;
  String? _error;
  LatLng? _point;
  List<Map<String, dynamic>> _options = [];

  @override
  void dispose() {
    _timer?.cancel();
    _controller.dispose();
    super.dispose();
  }

  void _search(String raw, {bool submit = false}) {
    _timer?.cancel();
    final revision = ++_revision;
    final q = raw.trim();
    final point = parseRanchCoordinates(q);
    setState(() {
      _busy = false;
      _options = [];
      _error = null;
      _point = point;
    });
    if (q.isEmpty) return;
    if (point != null) {
      if (submit) Navigator.of(context).pop(point);
      return;
    }
    if (RegExp(r'^[+\-\d\s.，,]+$').hasMatch(q) && q.contains(RegExp('[,， ]'))) {
      if (submit) setState(() => _error = 'mapSearchInvalid');
      return;
    }
    if (q.length < 2 && !submit) return;
    _timer = Timer(
      submit ? Duration.zero : const Duration(milliseconds: 320),
      () async {
        setState(() => _busy = true);
        try {
          final response = await ref
              .read(ranchIdentityControllerProvider)
              .addressAutocomplete(
                q,
                language: identityLocale(context),
                sessionToken: _token,
              );
          if (!mounted || revision != _revision) return;
          setState(() {
            _options = response.configured
                ? response.suggestions
                      .where(
                        (s) =>
                            s['place_id'] is String &&
                            s['description'] is String,
                      )
                      .take(6)
                      .toList()
                : [];
            if (_options.isEmpty) {
              _error = response.configured
                  ? 'pickerEmpty'
                  : 'mapSearchDisabled';
            }
          });
        } catch (_) {
          if (mounted && revision == _revision) {
            setState(() => _error = 'mapSearchDisabled');
          }
        } finally {
          if (mounted && revision == _revision) setState(() => _busy = false);
        }
      },
    );
  }

  Future<void> _select(String id) async {
    if (_busy) return;
    final revision = ++_revision;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final details = await ref
          .read(ranchIdentityControllerProvider)
          .addressDetails(
            id,
            language: identityLocale(context),
            sessionToken: _token,
          );
      if (!mounted || revision != _revision) return;
      if (ModalRoute.isCurrentOf(context) != true) return;
      final point = _validLocation(
        details['latitude'] as num?,
        details['longitude'] as num?,
      );
      if (point == null) throw const FormatException();
      MoxtonHaptics.selection();
      Navigator.pop(context, point);
    } catch (_) {
      if (mounted && revision == _revision) {
        setState(() {
          _error = 'mapSearchDisabled';
          _busy = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          MoxtonSpacing.map,
          MoxtonSpacing.map,
          MoxtonSpacing.map,
          MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: Align(
          alignment: Alignment.topRight,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 480),
            child: MoxtonMapControl(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    autofocus: true,
                    controller: _controller,
                    textInputAction: TextInputAction.search,
                    onChanged: _search,
                    onSubmitted: (v) => _search(v, submit: true),
                    decoration: InputDecoration(
                      hintText: strings.text('mapSearchHint'),
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (_busy) ...[
                            const Padding(
                              padding: EdgeInsets.all(MoxtonSpacing.iconGap),
                              child: MoxtonSpinner(size: 14),
                            ),
                          ],
                          IconButton(
                            tooltip: MaterialLocalizations.of(
                              context,
                            ).closeButtonTooltip,
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                  ),
                  Flexible(
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          MoxtonInlineAlert(
                            message: _error == null
                                ? null
                                : strings.text(_error!),
                            type: MoxtonAlertType.warning,
                          ),
                          if (_point != null)
                            ListTile(
                              leading: const Icon(Icons.my_location),
                              title: Text(strings.text('mapGo')),
                              onTap: () => Navigator.pop(context, _point),
                            ),
                          for (final item in _options)
                            ListTile(
                              leading: const Icon(Icons.place_outlined),
                              title: Text(
                                item['description'] as String,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              onTap: _busy
                                  ? null
                                  : () => _select(item['place_id'] as String),
                            ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

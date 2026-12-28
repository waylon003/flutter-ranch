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

class _MapSearchButton extends StatelessWidget {
  const _MapSearchButton({
    required this.map,
    this.enabled = true,
    this.zones,
    this.scope,
    this.summary,
    this.devices = const [],
    this.onSelectZone,
  });
  final GoogleMapController? Function() map;
  final bool enabled;
  final List<LocalZone>? zones;
  final RanchScope? scope;
  final ZoneMapSummary? summary;
  final List<LocalDevice> devices;
  final ValueChanged<LocalZone>? onSelectZone;
  Future<void> _open(BuildContext context) async {
    if (zones != null && zones!.isNotEmpty && onSelectZone != null) {
      final target = scope!;
      final db = ProviderScope.containerOf(
        context,
        listen: false,
      ).read(ranchDatabaseProvider);
      final local =
          await (db.select(db.localFlocks)..where(
                (f) =>
                    f.accountId.equals(target.userId) &
                    f.ranchId.equals(target.ranchId) &
                    f.status.equals('active'),
              ))
              .get();
      if (!context.mounted) return;
      await showMoxtonSheet<void>(
        context,
        (_) => _RanchQuickSearchSheet(
          zones: zones!,
          local: local,
          summary: summary,
          devices: devices,
          onSelectZone: onSelectZone!,
        ),
        title: RanchStrings.of(context).text('mapSearch'),
      );
      return;
    }
    await _openAddressSearch(context);
  }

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
          strings.text('mapRefreshFailed'),
          type: MoxtonToastType.error,
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) => _MapAction(
    icon: Icons.search,
    label: RanchStrings.of(
      context,
    ).text(zones?.isNotEmpty == true ? 'mapSearchRanchHint' : 'mapSearch'),
    onPressed: enabled ? () => _open(context) : null,
  );
}

class _RanchQuickSearchSheet extends StatefulWidget {
  const _RanchQuickSearchSheet({
    required this.zones,
    required this.local,
    required this.summary,
    required this.devices,
    required this.onSelectZone,
  });
  final List<LocalZone> zones;
  final List<LocalFlock> local;
  final ZoneMapSummary? summary;
  final List<LocalDevice> devices;
  final ValueChanged<LocalZone> onSelectZone;

  @override
  State<_RanchQuickSearchSheet> createState() => _RanchQuickSearchSheetState();
}

class _RanchQuickSearchSheetState extends State<_RanchQuickSearchSheet> {
  final _query = TextEditingController();

  @override
  void dispose() {
    _query.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final q = _query.text.trim().toLowerCase();
    final numbers = {for (final f in widget.local) f.flockId: f.number};
    final summaryByZone = {
      for (final zone in widget.summary?.zones ?? const <ZoneMapZoneSummary>[])
        zone.id: zone,
    };
    final rows =
        <({LocalZone zone, IconData icon, String label, String name})>[];
    for (final zone in widget.zones) {
      if (q.isEmpty || zone.name.toLowerCase().contains(q)) {
        rows.add((
          zone: zone,
          icon: Icons.fence_outlined,
          label: RanchStrings.of(context).text('mapSearchZoneType'),
          name: zone.name,
        ));
      }
      final summary = summaryByZone[zone.zoneId];
      final names = {
        if (widget.summary == null)
          for (final f in widget.local)
            if (f.zoneId == zone.zoneId) f.flockId: f.name,
        for (final f in summary?.flocks ?? const <ZoneMapFlockSummary>[])
          f.id: f.name,
      };
      for (final entry in names.entries) {
        final number = numbers[entry.key] ?? entry.key;
        final name = '${entry.value} · $number';
        if (name.toLowerCase().contains(q) ||
            entry.key.toLowerCase().contains(q)) {
          rows.add((
            zone: zone,
            icon: Icons.pets_outlined,
            label: RanchStrings.of(context).text('mapSearchFlockType'),
            name: name,
          ));
        }
      }
      for (final device in widget.devices.where(
        (item) => item.zoneId == zone.zoneId,
      )) {
        if (q.isEmpty ||
            '${device.name} ${device.deviceSn}'.toLowerCase().contains(q)) {
          rows.add((
            zone: zone,
            icon: Icons.sensors_outlined,
            label: RanchStrings.of(context).text('mapSearchDeviceType'),
            name: '${device.name} · ${device.deviceSn}',
          ));
        }
      }
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TextField(
          controller: _query,
          autofocus: true,
          onChanged: (_) => setState(() {}),
          decoration: InputDecoration(
            hintText: RanchStrings.of(context).text('mapSearchRanchHint'),
            prefixIcon: const Icon(Icons.search),
            suffixIcon: _query.text.isEmpty
                ? null
                : IconButton(
                    onPressed: () {
                      _query.clear();
                      setState(() {});
                    },
                    icon: const Icon(Icons.close),
                  ),
          ),
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        if (rows.isEmpty && q.isNotEmpty)
          Padding(
            padding: MoxtonSpacing.controlPadding,
            child: Text(RanchStrings.of(context).text('pickerEmpty')),
          ),
        for (final row in q.isEmpty ? rows.take(12) : rows)
          ListTile(
            leading: Icon(row.icon, color: MoxtonColors.textSecondary),
            title: Text(row.name, maxLines: 1, overflow: TextOverflow.ellipsis),
            subtitle: Text(
              '${row.label} · ${row.zone.name}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
            onTap: () {
              widget.onSelectZone(row.zone);
              Navigator.pop(context);
            },
          ),
      ],
    );
  }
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

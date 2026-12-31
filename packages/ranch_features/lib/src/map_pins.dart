part of 'ranch_maps.dart';

extension _PinStyle on MapPinType {
  IconData get icon => switch (this) {
    MapPinType.hazard => Icons.warning_rounded,
    MapPinType.exclusion => Icons.block,
    MapPinType.gate => Icons.fence,
    MapPinType.water => Icons.water_drop,
  };
  Color get color => switch (this) {
    MapPinType.hazard => MoxtonColors.warning,
    MapPinType.exclusion => MoxtonColors.error,
    MapPinType.gate => MoxtonColors.accentBright,
    MapPinType.water => MoxtonColors.info,
  };
  String label(BuildContext context) =>
      RanchStrings.of(context).text('pin$code');
}

final _pinIcons = FutureProvider.autoDispose
    .family<Map<MapPinType, BitmapDescriptor>, double>((ref, ratio) async {
      final bitmaps = ZoneMapBitmaps();
      return {
        for (final type in MapPinType.values)
          type: await bitmaps.pin(type.icon, type.color, ratio),
      };
    });

Set<Marker> _pinMarkers(
  BuildContext context,
  WidgetRef ref,
  List<ZoneMapPin> pins,
  ValueChanged<ZoneMapPin> onTap,
) {
  if (pins.isEmpty) return {};
  final icons = ref
      .watch(_pinIcons(MediaQuery.devicePixelRatioOf(context)))
      .valueOrNull;
  return {
    for (final pin in pins)
      Marker(
        markerId: MarkerId('pin-${pin.id}'),
        position: LatLng(pin.lat, pin.lng),
        anchor: const Offset(.5, .5),
        zIndexInt: pin.type.safety ? 12 : 10,
        icon: icons?[pin.type] ?? BitmapDescriptor.defaultMarker,
        consumeTapEvents: true,
        onTap: () => onTap(pin),
      ),
  };
}

class _LoginBanner extends StatelessWidget {
  const _LoginBanner();
  @override
  Widget build(BuildContext context) {
    final tr = RanchStrings.of(context).text;
    void login() => identityReauthenticate(context);
    return MoxtonMapControl(
      child: InkWell(
        onTap: login,
        child: Padding(
          padding: const EdgeInsets.only(left: MoxtonSpacing.tight),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  tr('mapExpired'),
                  style: Theme.of(context).textTheme.labelMedium,
                ),
              ),
              const SizedBox(width: MoxtonSpacing.inline),
              FilledButton.icon(
                key: const ValueKey('map-login'),
                onPressed: login,
                style: FilledButton.styleFrom(
                  padding: const EdgeInsets.symmetric(
                    horizontal: MoxtonSpacing.tight,
                  ),
                ),
                iconAlignment: IconAlignment.end,
                icon: const Icon(
                  Icons.arrow_forward,
                  size: MoxtonIconSize.small,
                ),
                label: Text(tr('mapSignIn')),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

String _coordinates(LatLng point) =>
    '${point.latitude.toStringAsFixed(6)}, ${point.longitude.toStringAsFixed(6)}';

Future<void> _savePin(
  BuildContext context,
  WidgetRef ref,
  RanchScope scope,
  Map<String, dynamic> payload, {
  String? resolveId,
}) async {
  final member = ref.read(activeRanchMembershipProvider);
  if (ref.read(activeRanchScopeProvider) != scope ||
      !const {
        'operate',
        'admin',
      }.contains((member?.effectivePerms['asset'] as Map?)?['level'])) {
    identityMessage(context, RanchStrings.of(context).text('permissionDenied'));
    return;
  }
  final sync = ref.read(ranchFieldMutationSyncProvider);
  try {
    await sync.queuePin(scope, payload: payload, resolveId: resolveId);
    unawaited(sync.sync(scope));
  } on Object {
    if (context.mounted) {
      identityMessage(
        context,
        RanchStrings.of(context).text('mapStorageError'),
      );
    }
  }
}

Future<void> _openPin(
  BuildContext context,
  WidgetRef ref,
  RanchScope scope,
  ZoneMapPin pin,
  bool canOperate,
) async {
  final tr = RanchStrings.of(context).text;
  final resolve = await showMoxtonSheet<bool>(
    context,
    (sheet) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(pin.name, style: Theme.of(context).textTheme.titleLarge),
        if (pin.notes.isNotEmpty) Text(pin.notes),
        const SizedBox(height: MoxtonSpacing.iconGap),
        Text(_coordinates(LatLng(pin.lat, pin.lng)), style: MoxtonType.tooltip),
        if (canOperate && pin.status == 'ACTIVE' && pin.type.safety) ...[
          const SizedBox(height: MoxtonSpacing.section),
          FilledButton.icon(
            key: const ValueKey('pin-resolve'),
            onPressed: () => Navigator.pop(sheet, true),
            icon: const Icon(Icons.check),
            label: Text(tr('pinResolve')),
          ),
        ],
      ],
    ),
    header: (_) => Row(
      children: [
        Icon(pin.type.icon, color: pin.type.color),
        const SizedBox(width: MoxtonSpacing.iconGap),
        Expanded(
          child: Text(
            pin.type.label(context),
            style: Theme.of(
              context,
            ).textTheme.labelLarge?.copyWith(color: pin.type.color),
          ),
        ),
      ],
    ),
  );
  if (resolve == true && context.mounted) {
    await _savePin(context, ref, scope, {
      'status': 'RESOLVED',
    }, resolveId: pin.id);
  }
}

Future<void> _addPin(
  BuildContext context,
  WidgetRef ref,
  RanchScope scope,
  LatLng center,
  StateSetter update,
) async {
  final data = await showMoxtonSheet<Map<String, dynamic>>(
    context,
    (_) => _PinForm(center),
    title: RanchStrings.of(context).text('pinAdd'),
    subtitle: _coordinates(center),
  );
  if (data == null || !context.mounted) return;
  if (const {'GATE', 'WATER'}.contains(data['pin_type'])) {
    update(() => ref.read(ranchMapViewProvider(scope)).showFacilities = true);
  }
  await _savePin(context, ref, scope, data);
}

class _PinForm extends StatefulWidget {
  const _PinForm(this.center);
  final LatLng center;
  @override
  State<_PinForm> createState() => _PinFormState();
}

class _PinFormState extends State<_PinForm> {
  MapPinType type = MapPinType.hazard;
  final name = TextEditingController(), notes = TextEditingController();
  @override
  void dispose() {
    name.dispose();
    notes.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = RanchStrings.of(context).text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: MoxtonSpacing.iconGap,
          children: [
            for (final t in MapPinType.values)
              ChoiceChip(
                label: Text(t.label(context)),
                avatar: Icon(t.icon, color: t.color),
                showCheckmark: false,
                selected: type == t,
                onSelected: (_) => setState(() => type = t),
              ),
          ],
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        TextField(
          key: const ValueKey('pin-name'),
          controller: name,
          maxLength: 80,
          onChanged: (_) => setState(() {}),
          textInputAction: TextInputAction.next,
          decoration: InputDecoration(
            labelText: tr('pinName'),
            counterText: '',
          ),
        ),
        Wrap(
          spacing: MoxtonSpacing.iconGap,
          children: [
            for (final (key, t) in [
              ('pinFence', MapPinType.hazard),
              ('pinMud', MapPinType.hazard),
              ('pinLeak', MapPinType.water),
              ('pinNorth', MapPinType.gate),
            ])
              ActionChip(
                key: ValueKey(key),
                label: Text(tr(key)),
                onPressed: () => setState(() {
                  name.text = tr(key);
                  if (type != MapPinType.exclusion) type = t;
                }),
              ),
          ],
        ),
        const SizedBox(height: MoxtonSpacing.iconGap),
        TextField(
          controller: notes,
          decoration: InputDecoration(labelText: tr('pinNotes')),
        ),
        const SizedBox(height: MoxtonSpacing.section),
        FilledButton(
          key: const ValueKey('pin-save'),
          onPressed: name.text.trim().isEmpty
              ? null
              : () => Navigator.pop(context, {
                  'pin_type': type.code,
                  'name': name.text.trim(),
                  'notes': notes.text.trim(),
                  'lat': widget.center.latitude,
                  'lng': widget.center.longitude,
                }),
          child: Text(tr('pinSave')),
        ),
      ],
    );
  }
}

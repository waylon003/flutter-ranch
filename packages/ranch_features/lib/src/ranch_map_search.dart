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
  const _MapSearchButton({required this.map, this.enabled = true});
  final GoogleMapController? Function() map;
  final bool enabled;
  Future<void> _open(BuildContext context) async {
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
    label: RanchStrings.of(context).text('mapSearch'),
    onPressed: enabled ? () => _open(context) : null,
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
              child: MoxtonTopProgressBar(
                visible: _busy,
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
                        suffixIcon: IconButton(
                          tooltip: MaterialLocalizations.of(
                            context,
                          ).closeButtonTooltip,
                          onPressed: () => Navigator.pop(context),
                          icon: const Icon(Icons.close),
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
      ),
    );
  }
}

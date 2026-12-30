import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:drift/drift.dart' show BooleanExpressionOperators;
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';
import 'camera_album.dart';
import 'camera_ble.dart';
import 'camera_board.dart';
import 'camera_cloud.dart';
import 'camera_orchestrator.dart';
import 'camera_ota.dart';
import 'camera_video.dart';
import 'camera_wifi.dart';

enum _Source { device, cloud }

String _cameraMutationUuid() {
  final random = Random.secure();
  final bytes = List<int>.generate(16, (_) => random.nextInt(256));
  bytes[6] = (bytes[6] & 15) | 64;
  bytes[8] = (bytes[8] & 63) | 128;
  final hex = bytes.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

List<String> cameraCountActions({
  required bool canOperateAssets,
  required bool canOperateTasks,
}) => [
  if (canOperateAssets) 'TRANSFER',
  if (canOperateAssets) 'COUNT_ADJUST',
  if (canOperateAssets) 'TRADE',
  if (canOperateTasks) 'TASK',
];

class CounterPage extends ConsumerStatefulWidget {
  const CounterPage({
    required this.scope,
    required this.database,
    this.device,
    this.autoConnect = false,
    super.key,
  });
  final RanchScope scope;
  final RanchDatabase database;
  final LocalDevice? device;
  final bool autoConnect;
  @override
  ConsumerState<CounterPage> createState() => _CounterPageState();
}

class _ActiveCountDraft {
  const _ActiveCountDraft({
    required this.session,
    required this.total,
    required this.flocks,
    required this.zones,
    required this.tasks,
    required this.canOperateTasks,
    required this.canOperateAssets,
  });

  final CameraJson session;
  final int total;
  final List<Map<String, dynamic>> flocks;
  final List<Map<String, dynamic>> zones;
  final List<Map<String, dynamic>> tasks;
  final bool canOperateTasks;
  final bool canOperateAssets;
}

class _CameraCountApplicationOverlay extends StatefulWidget {
  const _CameraCountApplicationOverlay({
    required this.draft,
    required this.onDismiss,
    required this.onSubmit,
    super.key,
  });

  final _ActiveCountDraft draft;
  final VoidCallback onDismiss;
  final Future<void> Function(Map<String, dynamic> payload) onSubmit;

  @override
  State<_CameraCountApplicationOverlay> createState() =>
      _CameraCountApplicationOverlayState();
}

class _CameraCountApplicationOverlayState
    extends State<_CameraCountApplicationOverlay> {
  late String _action = widget.draft.canOperateAssets ? 'TRANSFER' : 'TASK';
  String? _flock, _zone, _task;
  String _trade = 'SALE';
  bool _submitting = false;
  MoxtonMorphStage _tradeStage = MoxtonMorphStage.entry;
  String? _tradeError;
  bool _withholdingAck = false;
  final _unitPrice = TextEditingController();
  final _amount = TextEditingController();

  @override
  void dispose() {
    _unitPrice.dispose();
    _amount.dispose();
    super.dispose();
  }

  double? _parseOptionalNonNegative(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final parsed = double.tryParse(trimmed);
    if (parsed == null || parsed < 0 || !parsed.isFinite) return double.nan;
    return parsed;
  }

  void _enterTradeConfirm(Map<String, dynamic>? flock) {
    final strings = RanchStrings.of(context);
    final unit = _parseOptionalNonNegative(_unitPrice.text);
    final total = _parseOptionalNonNegative(_amount.text);
    if ((unit != null && unit.isNaN) || (total != null && total.isNaN)) {
      setState(() => _tradeError = strings.text('cameraTradeInvalidPrice'));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _tradeError = null;
      _withholdingAck = false;
      _tradeStage = MoxtonMorphStage.confirm;
    });
  }

  Future<void> _pickMapItem({
    required String title,
    required List<Map<String, dynamic>> items,
    required String? current,
    required ValueChanged<String> onPicked,
  }) async {
    if (items.isEmpty) return;
    final chosen = await showMoxtonPickerSheet<String>(
      context,
      title: title,
      items: [for (final item in items) item['id'] as String],
      selected: current,
      searchable: items.length > 6,
      label: (id) {
        final found = items.where((v) => v['id'] == id).firstOrNull;
        return '${found?['name'] ?? found?['title'] ?? id}';
      },
      detail: (id) {
        final found = items.where((v) => v['id'] == id).firstOrNull;
        final qty = found?['quantity'];
        if (qty is num) {
          return '${qty.toInt()} ${RanchStrings.of(context).text('cameraSheep')}';
        }
        final planned = found?['planned_date'];
        if (planned is String && planned.isNotEmpty) return planned;
        return null;
      },
    );
    if (!mounted || chosen == null) return;
    onPicked(chosen);
  }

  Future<void> _submit(Map<String, dynamic>? flock) async {
    if (_submitting) return;
    if (_action == 'TASK') {
      if (_task == null) return;
      setState(() => _submitting = true);
      try {
        await widget.onSubmit({
          'operation': 'apply_camera_count',
          'task_id': _task,
        });
      } finally {
        if (mounted) setState(() => _submitting = false);
      }
      return;
    }
    if (_flock == null || (_action == 'TRANSFER' && _zone == null)) return;
    if (_action == 'TRADE') {
      final unit = _parseOptionalNonNegative(_unitPrice.text);
      final total = _parseOptionalNonNegative(_amount.text);
      if ((unit != null && unit.isNaN) || (total != null && total.isNaN)) {
        setState(() {
          _tradeStage = MoxtonMorphStage.entry;
          _tradeError = RanchStrings.of(
            context,
          ).text('cameraTradeInvalidPrice');
        });
        return;
      }
      final inWithholdingSale =
          _trade == 'SALE' && flock?['in_withholding'] == true;
      if (inWithholdingSale && !_withholdingAck) return;
    }
    setState(() => _submitting = true);
    try {
      await widget.onSubmit({
        'event_type': _action == 'TRADE' ? _trade : _action,
        'flock_id': _flock,
        if (_action == 'TRANSFER') ...{
          'from_zone_id': flock?['zone_id'],
          'to_zone_id': _zone,
        },
        if (_action == 'TRADE' && _unitPrice.text.trim().isNotEmpty)
          'unit_price': num.tryParse(_unitPrice.text.trim()),
        if (_action == 'TRADE' && _amount.text.trim().isNotEmpty)
          'total_amount': num.tryParse(_amount.text.trim()),
      });
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    String tr(String key, [Map<String, Object> args = const {}]) =>
        strings.text(key, args);
    final draft = widget.draft;
    final actionCodes = cameraCountActions(
      canOperateAssets: draft.canOperateAssets,
      canOperateTasks: draft.canOperateTasks,
    );
    if (actionCodes.isEmpty) return const SizedBox.shrink();
    if (!actionCodes.contains(_action)) {
      _action = actionCodes.first;
    }
    final flock = draft.flocks.where((v) => v['id'] == _flock).firstOrNull;
    final zoneItems = draft.zones
        .where((v) => v['id'] != flock?['zone_id'])
        .toList();
    final selectedZone = zoneItems.where((v) => v['id'] == _zone).firstOrNull;
    final selectedTask = draft.tasks.where((v) => v['id'] == _task).firstOrNull;
    final inWithholdingSale =
        _action == 'TRADE' &&
        _trade == 'SALE' &&
        flock?['in_withholding'] == true;
    final withholdingUntil = formatWithholdingDate(
      context,
      flock?['withholding_until'],
    );
    final canBaseSubmit = _action == 'TASK'
        ? _task != null
        : _flock != null && (_action != 'TRANSFER' || _zone != null);

    final bool isTradeConfirm =
        _action == 'TRADE' && _tradeStage == MoxtonMorphStage.confirm;
    final String primaryLabel = _action == 'TRADE'
        ? (isTradeConfirm
              ? (inWithholdingSale
                    ? tr('withholdingConfirm')
                    : tr('cameraTradeConfirmSubmit'))
              : tr('cameraTradeReview'))
        : tr('cameraApplyCount');
    final VoidCallback? primaryAction = !canBaseSubmit
        ? null
        : _action == 'TRADE'
        ? (isTradeConfirm
              ? (!inWithholdingSale || _withholdingAck
                    ? () => _submit(flock)
                    : null)
              : () => _enterTradeConfirm(flock))
        : () => _submit(flock);

    final quickItems = <MoxtonQuickActionItem<String>>[
      for (final code in actionCodes)
        switch (code) {
          'TRANSFER' => MoxtonQuickActionItem(
            value: 'TRANSFER',
            label: tr('cameraCountTransfer'),
            subtitle: tr('cameraCountTransferSub'),
            icon: Icons.swap_horiz_rounded,
          ),
          'COUNT_ADJUST' => MoxtonQuickActionItem(
            value: 'COUNT_ADJUST',
            label: tr('cameraCountAdjust'),
            subtitle: tr('cameraCountAdjustSub'),
            icon: Icons.fact_check_outlined,
          ),
          'TRADE' => MoxtonQuickActionItem(
            value: 'TRADE',
            label: tr('cameraCountTrade'),
            subtitle: tr('cameraCountTradeSub'),
            icon: Icons.local_shipping_outlined,
          ),
          _ => MoxtonQuickActionItem(
            value: 'TASK',
            label: tr('cameraCountTask'),
            subtitle: tr('cameraCountTaskSub'),
            icon: Icons.assignment_turned_in_outlined,
          ),
        },
    ];

    return MoxtonQuickActionsSheet<String>(
      title: tr('cameraApplyCount'),
      metricValue: '${draft.total}',
      metricUnit: tr('cameraSheep'),
      actions: quickItems,
      selectedAction: _action,
      onSelectAction: (next) => setState(() {
        _action = next;
        _tradeStage = MoxtonMorphStage.entry;
        _tradeError = null;
        _withholdingAck = false;
      }),
      primaryLabel: primaryLabel,
      primaryLoading: _submitting,
      primaryDestructive: isTradeConfirm && inWithholdingSale,
      onPrimaryPressed: primaryAction,
      onDismiss: widget.onDismiss,
      detailBuilder: (context, action) {
        if (action == 'TRADE') {
          final parsedUnit = _parseOptionalNonNegative(_unitPrice.text);
          final parsedTotal = _parseOptionalNonNegative(_amount.text);
          final validUnit = parsedUnit != null && !parsedUnit.isNaN
              ? parsedUnit
              : null;
          final validTotal = parsedTotal != null && !parsedTotal.isNaN
              ? parsedTotal
              : null;
          final computedTotal =
              validTotal ??
              (validUnit != null ? validUnit * draft.total : null);
          final anchorLabel = validTotal != null
              ? tr('cameraCountTotalAmount')
              : validUnit != null
              ? tr('cameraTradeEstimatedTotal')
              : tr(
                  _trade == 'SALE' ? 'cameraCountSale' : 'cameraCountPurchase',
                );
          final anchorValue = computedTotal != null
              ? '\$${computedTotal.toStringAsFixed(2)}'
              : '${draft.total}';
          final anchorUnit = computedTotal != null ? null : tr('cameraSheep');
          final flockLabel = flock != null
              ? '${flock['name'] ?? flock['id']}'
              : tr('cameraCountPickFlock');
          final anchorSubtitle = computedTotal != null
              ? '$flockLabel · ${draft.total} ${tr('cameraSheep')}'
              : '$flockLabel · ${tr('cameraTradePriceOptional')}';

          return MoxtonValueConfirmMorph(
            stage: _tradeStage,
            showFooter: false,
            anchorLabel: anchorLabel,
            anchorValue: anchorValue,
            anchorUnit: anchorUnit,
            anchorSubtitle: anchorSubtitle,
            anchorHighlightColor: inWithholdingSale ? MoxtonColors.error : null,
            anchorBadge: inWithholdingSale
                ? MoxtonStatusBadge(
                    label: tr('withholdingBadge', {'date': withholdingUntil}),
                    color: MoxtonColors.error,
                    icon: Icons.warning_amber_rounded,
                  )
                : null,
            validationError: _tradeError,
            destructiveConfirm: inWithholdingSale,
            continueLabel: tr('cameraTradeReview'),
            confirmLabel: inWithholdingSale
                ? tr('withholdingConfirm')
                : tr('cameraTradeConfirmSubmit'),
            onContinue: canBaseSubmit ? () => _enterTradeConfirm(flock) : null,
            onBack: () => setState(() {
              _tradeStage = MoxtonMorphStage.entry;
              _withholdingAck = false;
            }),
            onConfirm: () => _submit(flock),
            entryChild: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MoxtonSheetPickerField(
                  label: tr('cameraCountFlock'),
                  valueText: flock != null
                      ? '${flock['name'] ?? flock['id']}'
                      : draft.flocks.isEmpty
                      ? tr('cameraCountNoFlocks')
                      : tr('cameraCountPickFlock'),
                  hasValue: flock != null,
                  icon: Icons.pets_outlined,
                  enabled: draft.flocks.isNotEmpty && !_submitting,
                  onTap: draft.flocks.isEmpty
                      ? null
                      : () => _pickMapItem(
                          title: tr('cameraCountFlock'),
                          items: draft.flocks,
                          current: _flock,
                          onPicked: (id) => setState(() {
                            _flock = id;
                            _zone = null;
                            _withholdingAck = false;
                          }),
                        ),
                ),
                const SizedBox(height: MoxtonSpacing.tight),
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: [
                    ButtonSegment(
                      value: 'SALE',
                      label: Text(
                        tr('cameraCountSale'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    ButtonSegment(
                      value: 'PURCHASE',
                      label: Text(
                        tr('cameraCountPurchase'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                  selected: {_trade},
                  onSelectionChanged: (v) => setState(() {
                    _trade = v.first;
                    _withholdingAck = false;
                  }),
                ),
                const SizedBox(height: MoxtonSpacing.tight),
                TextField(
                  controller: _unitPrice,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    fontFeatures: MoxtonType.figures,
                  ),
                  onChanged: (_) => setState(() => _tradeError = null),
                  decoration: InputDecoration(
                    labelText: tr('cameraCountUnitPrice'),
                  ),
                ),
                const SizedBox(height: MoxtonSpacing.tight),
                TextField(
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                    fontFeatures: MoxtonType.figures,
                  ),
                  onChanged: (_) => setState(() => _tradeError = null),
                  decoration: InputDecoration(
                    labelText: tr('cameraCountTotalAmount'),
                  ),
                ),
              ],
            ),
            confirmBanner: inWithholdingSale
                ? MoxtonInlineAlert(
                    type: MoxtonAlertType.error,
                    message: tr('withholdingBadge', {'date': withholdingUntil}),
                    description: tr('withholdingSaleWarning', {
                      'date': withholdingUntil,
                    }),
                  )
                : null,
            confirmRows: [
              MoxtonConfirmSummaryRow(
                label: tr('cameraCountFlock'),
                value: flockLabel,
                icon: Icons.pets_outlined,
              ),
              MoxtonConfirmSummaryRow(
                label: tr('cameraCountTrade'),
                value: tr(
                  _trade == 'SALE' ? 'cameraCountSale' : 'cameraCountPurchase',
                ),
                valueColor: inWithholdingSale ? MoxtonColors.error : null,
              ),
              MoxtonConfirmSummaryRow(
                label: tr('quantity'),
                value: '${draft.total} ${tr('cameraSheep')}',
              ),
              if (validUnit != null)
                MoxtonConfirmSummaryRow(
                  label: tr('cameraCountUnitPrice'),
                  value: '\$${validUnit.toStringAsFixed(2)}',
                ),
              MoxtonConfirmSummaryRow(
                label: tr('cameraCountTotalAmount'),
                value: computedTotal != null
                    ? '\$${computedTotal.toStringAsFixed(2)}'
                    : tr('cameraTradePriceOptional'),
              ),
            ],
            confirmExtra: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (inWithholdingSale) ...[
                  MoxtonCard(
                    backgroundColor: Color.alphaBlend(
                      MoxtonColors.error.withValues(alpha: 0.10),
                      MoxtonColors.surface,
                    ),
                    borderColor: MoxtonColors.error.withValues(alpha: 0.65),
                    borderRadius: MoxtonRadius.control,
                    padding: EdgeInsets.zero,
                    child: CheckboxListTile(
                      value: _withholdingAck,
                      activeColor: MoxtonColors.error,
                      checkColor: MoxtonColors.canvas,
                      controlAffinity: ListTileControlAffinity.leading,
                      onChanged: _submitting
                          ? null
                          : (value) =>
                                setState(() => _withholdingAck = value == true),
                      title: Text(
                        tr('cameraTradeWithholdingAck'),
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                          color: MoxtonColors.textPrimary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: MoxtonSpacing.tight),
                ],
                OutlinedButton.icon(
                  onPressed: _submitting
                      ? null
                      : () => setState(() {
                          _tradeStage = MoxtonMorphStage.entry;
                          _withholdingAck = false;
                        }),
                  icon: const Icon(
                    Icons.arrow_back_rounded,
                    size: MoxtonIconSize.small,
                  ),
                  label: Text(tr('morphBackToEdit')),
                ),
              ],
            ),
          );
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (action != 'TASK')
              MoxtonSheetPickerField(
                label: tr('cameraCountFlock'),
                valueText: flock != null
                    ? '${flock['name'] ?? flock['id']}'
                    : draft.flocks.isEmpty
                    ? tr('cameraCountNoFlocks')
                    : tr('cameraCountPickFlock'),
                hasValue: flock != null,
                icon: Icons.pets_outlined,
                enabled: draft.flocks.isNotEmpty && !_submitting,
                onTap: draft.flocks.isEmpty
                    ? null
                    : () => _pickMapItem(
                        title: tr('cameraCountFlock'),
                        items: draft.flocks,
                        current: _flock,
                        onPicked: (id) => setState(() {
                          _flock = id;
                          _zone = null;
                        }),
                      ),
              ),
            if (action == 'TRANSFER') ...[
              const SizedBox(height: MoxtonSpacing.tight),
              MoxtonCard(
                padding: const EdgeInsets.symmetric(
                  horizontal: MoxtonSpacing.regular,
                  vertical: MoxtonSpacing.tight,
                ),
                borderRadius: MoxtonRadius.control,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      tr('cameraCountFromZone'),
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: MoxtonSpacing.inline),
                    Text(
                      '${flock?['zone_name'] ?? draft.zones.where((z) => z['id'] == flock?['zone_id']).firstOrNull?['name'] ?? tr('cameraCountUnknownZone')}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              MoxtonSheetPickerField(
                label: tr('cameraCountToZone'),
                valueText: selectedZone != null
                    ? '${selectedZone['name'] ?? selectedZone['id']}'
                    : zoneItems.isEmpty
                    ? tr('cameraCountNoZones')
                    : tr('cameraCountPickZone'),
                hasValue: selectedZone != null,
                icon: Icons.place_outlined,
                enabled: zoneItems.isNotEmpty && !_submitting,
                onTap: zoneItems.isEmpty
                    ? null
                    : () => _pickMapItem(
                        title: tr('cameraCountToZone'),
                        items: zoneItems,
                        current: _zone,
                        onPicked: (id) => setState(() => _zone = id),
                      ),
              ),
            ],
            if (action == 'COUNT_ADJUST' && flock != null) ...[
              const SizedBox(height: MoxtonSpacing.tight),
              MoxtonCard(
                borderRadius: MoxtonRadius.control,
                padding: MoxtonSpacing.controlPadding,
                child: Text(
                  tr('cameraCountDifference').replaceFirst(
                    '{count}',
                    (draft.total - ((flock['quantity'] as num?)?.toInt() ?? 0))
                        .toString(),
                  ),
                  style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: MoxtonColors.textPrimary,
                    fontFeatures: MoxtonType.figures,
                  ),
                ),
              ),
            ],
            if (action == 'TASK') ...[
              MoxtonSheetPickerField(
                label: tr('cameraCountTask'),
                valueText: selectedTask != null
                    ? '${selectedTask['title'] ?? selectedTask['name'] ?? selectedTask['id']}'
                    : draft.tasks.isEmpty
                    ? tr('cameraCountNoTasks')
                    : tr('cameraCountPickTask'),
                hasValue: selectedTask != null,
                icon: Icons.assignment_outlined,
                enabled: draft.tasks.isNotEmpty && !_submitting,
                onTap: draft.tasks.isEmpty
                    ? null
                    : () => _pickMapItem(
                        title: tr('cameraCountTask'),
                        items: draft.tasks,
                        current: _task,
                        onPicked: (id) => setState(() => _task = id),
                      ),
              ),
            ],
          ],
        );
      },
    );
  }
}

class _CounterPageState extends ConsumerState<CounterPage> {
  // 仅指定序列号的验收机可使用独立模拟端口，真实设备沿用固件地址。
  static const _simSn = String.fromEnvironment('COUNTER_SIM_SN');
  static const _simHost = String.fromEnvironment('COUNTER_SIM_HOST');
  static const _simPort = int.fromEnvironment(
    'COUNTER_SIM_PORT',
    defaultValue: 8080,
  );
  bool get _simulated =>
      kDebugMode &&
      _simHost.isNotEmpty &&
      _simSn.isNotEmpty &&
      widget.device?.deviceSn == _simSn;
  final _host = TextEditingController(text: '10.42.0.1');
  final _hotspotSsid = TextEditingController();
  final _hotspotPsk = TextEditingController();
  final _wifi = const CameraWifiChannel();
  final _updateStore = CameraLocalUpdateStore();
  CameraBoard? _board;
  CameraArchive? _archive;
  StreamSubscription<CameraJson>? _subscription;
  StreamSubscription<bool>? _bindingSubscription;
  bool? _bound;
  Timer? _again;
  CameraJson _status = {};
  String? _sdp,
      _error,
      _cloudNotice,
      _stageText,
      _otaEventStatus,
      _activeApSsid;
  Future<void> Function()? _currentConnection;
  bool _busy = false, _recording = false, _stale = false;
  bool _previewExpanded = false,
      _previewStopped = false,
      _joinedHotspot = false;
  double? _progress;
  _Source _source = _Source.cloud;
  bool _hasMore = false, _album = false, _editNetwork = false;
  int _revision = 0;
  int _timelineIndex = 0;
  bool _filterByTimeline = false;
  ValueNotifier<MoxtonConnectionSheetState>? _connectionSheet;
  bool _connectionSheetOpen = false;
  _ActiveCountDraft? _activeCountDraft;
  CameraJson? _transfer;
  List<CameraLocalUpdateItem> _cachedUpdates = const [];
  CameraRemoteUpdateInfo? _remoteUpdates;

  void _setPreviewExpanded(bool value) {
    if (_previewExpanded == value) return;
    setState(() => _previewExpanded = value);
    if (value) {
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]),
      );
      unawaited(
        SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky),
      );
    } else {
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
        ]),
      );
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
  }

  final _localIndex = <(int, int, int), CameraJson>{};
  (int, int, int) _key(CameraJson session, int id) =>
      (session['session_id'] as int, session['started_at_ms'] ?? 0, id);
  List<CameraJson> _sessions = [];
  String _t(String key, [Map<String, Object> args = const {}]) =>
      RanchStrings.of(context).text(key, args);
  String _updateType(String type) => switch (type.toLowerCase()) {
    'app' => _t('cameraUpdateApp'),
    'model' => _t('cameraUpdateModel'),
    'firmware' => _t('cameraUpdateFirmware'),
    _ => _t('cameraUpdateOther'),
  };

  bool get _active =>
      mounted &&
      ref.read(activeRanchScopeProvider) == widget.scope &&
      !ref.read(ranchAccountsLeavingProvider).contains(widget.scope.userId);
  bool get _selected {
    final device = widget.device;
    return device != null &&
        device.accountId == widget.scope.userId &&
        device.ranchId == widget.scope.ranchId &&
        device.productType == 'ai_camera' &&
        device.deviceSn.trim().isNotEmpty &&
        device.deviceSn.trim() == device.deviceSn;
  }

  bool get _control =>
      mounted &&
      _selected &&
      _bound == true &&
      widget.device!.status == 'active' &&
      ref.read(cameraControlScopeProvider) == widget.scope;

  bool get _canOperateAssets {
    final level =
        (ref.read(activeRanchMembershipProvider)?.effectivePerms['asset']
                as Map?)?['level']
            as String? ??
        'none';
    return const {'operate', 'admin'}.contains(level);
  }

  Future<void> _applyCameraCount(CameraJson session) async {
    final total = session['total'];
    if (total is! num || total < 0 || _archive == null) return;
    final client = ref.read(cloudHttpClientProvider);
    final root = '/ranches/${Uri.encodeComponent(widget.scope.ranchId)}';
    Future<List<Map<String, dynamic>>> list(String path) async =>
        (jsonDecode(
                  (await client.request(
                    'GET',
                    '$root$path',
                    scope: widget.scope,
                  )).body,
                )
                as List)
            .whereType<Map>()
            .map((v) => v.cast<String, dynamic>())
            .toList();
    var flocks = <Map<String, dynamic>>[];
    var zones = <Map<String, dynamic>>[];
    try {
      if (_canOperateAssets) {
        flocks = await list('/flocks');
        zones = await list('/zones');
      }
    } on Object {
      flocks =
          await (widget.database.select(widget.database.localFlocks)..where(
                (v) =>
                    v.accountId.equals(widget.scope.userId) &
                    v.ranchId.equals(widget.scope.ranchId) &
                    v.status.equals('active'),
              ))
              .get()
              .then(
                (rows) => rows
                    .map(
                      (v) => <String, dynamic>{
                        'id': v.flockId,
                        'name': v.name,
                        'quantity': v.quantity,
                        'zone_id': v.zoneId,
                      },
                    )
                    .toList(),
              );
      zones =
          await (widget.database.select(widget.database.localZones)..where(
                (v) =>
                    v.accountId.equals(widget.scope.userId) &
                    v.ranchId.equals(widget.scope.ranchId),
              ))
              .get()
              .then(
                (rows) => rows
                    .map(
                      (v) => <String, dynamic>{'id': v.zoneId, 'name': v.name},
                    )
                    .toList(),
              );
    }
    if (!mounted) return;
    final canOperateTasks =
        ref.read(activeRanchMembershipProvider)?.canOperateTasks == true;
    var tasks = <Map<String, dynamic>>[];
    if (canOperateTasks) {
      try {
        final member = ref.read(activeRanchMembershipProvider)!;
        try {
          final response = await client.request(
            'GET',
            '$root/tasks',
            scope: widget.scope,
          );
          tasks = (jsonDecode(response.body) as List)
              .whereType<Map>()
              .map((v) => v.cast<String, dynamic>())
              .toList();
          await widget.database.saveTasks(widget.scope, tasks);
        } on Object {
          tasks = await widget.database.cachedTasks(widget.scope);
        }
        tasks = tasks
            .where(
              (v) =>
                  const {'TODO', 'IN_PROGRESS'}.contains(v['status']) &&
                  member.canSeeTask(widget.scope, v),
            )
            .toList();
      } on Object {
        tasks = [];
      }
      if (!mounted) return;
    }
    if (!mounted) return;
    setState(() {
      _activeCountDraft = _ActiveCountDraft(
        session: session,
        total: total.toInt(),
        flocks: flocks,
        zones: zones,
        tasks: tasks,
        canOperateTasks: canOperateTasks,
        canOperateAssets: _canOperateAssets,
      );
    });
  }

  Future<void> _commitCameraCount(
    CameraJson session,
    Map<String, dynamic> chosen,
  ) async {
    if (!mounted ||
        _archive == null ||
        ref.read(activeRanchScopeProvider) != widget.scope) {
      return;
    }
    final clientUuid = _cameraMutationUuid();
    final sourceId = await _archive!.deviceId();
    final sourceKey =
        session['id']?.toString() ??
        '${session['session_id']}-${session['started_at_ms']}';
    final copy = Map<String, dynamic>.from(chosen);
    final payload = copy['operation'] == 'apply_camera_count'
        ? <String, dynamic>{
            'source_ref_id': sourceId,
            'source_ref_key': sourceKey,
          }
        : <String, dynamic>{
            'event_type': copy['event_type'],
            'event_date': DateTime.now().toIso8601String().substring(0, 10),
            'source_ref_type': 'CAMERA_SESSION',
            'source_ref_id': sourceId,
            'source_ref_key': sourceKey,
            'client_uuid': clientUuid,
            if (copy['to_zone_id'] != null) 'to_zone_id': copy['to_zone_id'],
            if (copy['from_zone_id'] != null)
              'from_zone_id': copy['from_zone_id'],
            if (copy['unit_price'] != null) 'unit_price': copy['unit_price'],
            if (copy['total_amount'] != null)
              'total_amount': copy['total_amount'],
          };
    if (copy['operation'] == 'apply_camera_count') {
      await widget.database.queueFieldMutation(
        widget.scope,
        mutationId: _cameraMutationUuid(),
        kind: 'livestock_movement',
        targetId: copy['task_id'] as String,
        clientUuid: clientUuid,
        payload: payload,
      );
    } else {
      final flockId = copy.remove('flock_id') as String;
      await widget.database.queueFieldMutation(
        widget.scope,
        mutationId: _cameraMutationUuid(),
        kind: 'livestock_movement',
        targetId: flockId,
        clientUuid: clientUuid,
        payload: payload,
      );
    }
    if (!mounted) return;
    setState(() => _activeCountDraft = null);
    _message('cameraCountQueued');
  }

  bool _matchesBle(CameraBleController ble) =>
      _control && ble.isConnected && ble.connectedSn == widget.device!.deviceSn;

  Future<void> _requireControl() async {
    if (!_control) throw const RanchFailure(FailureKind.forbidden);
    await _archive!.requireBinding();
    if (!_control) throw const RanchFailure(FailureKind.forbidden);
  }

  CameraArchive _create(String sn) => CameraArchive(
    widget.database,
    () => ref.read(cloudHttpClientProvider),
    widget.scope,
    sn,
  );
  @override
  void initState() {
    super.initState();
    final d = widget.device;
    _editNetwork = d == null;
    if (d != null && _selected) {
      _archive = _create(d.deviceSn);
      _bindingSubscription = _archive!.watchBinding().listen((bound) {
        if (!mounted) return;
        if (!bound) {
          final ble = ref.read(cameraBleControllerProvider);
          if (ble.isConnected && ble.connectedSn == d.deviceSn) {
            unawaited(ble.disconnect(releaseSession: false));
          }
          _revokeConnection();
        }
        setState(() => _bound = bound);
      });
      Future.microtask(() async {
        await _run(() async {
          if (!_active) return;
          try {
            await _archive!.requireBinding();
            _bound ??= true;
          } on RanchFailure {
            _bound ??= false;
          }
          final ip = await _archive!.address();
          if (mounted) {
            _host.text = _simulated ? _simHost : ip ?? _host.text;
          }
          await _load(_Source.cloud);
        });
        if (mounted && widget.autoConnect && _control && _board == null) {
          final ble = ref.read(cameraBleControllerProvider);
          final canReuseBle = !_simulated && _matchesBle(ble);
          await _run(canReuseBle ? _connectByBle : _connect, connecting: true);
        }
      });
    }
  }

  void _message(String key) {
    if (mounted) {
      showMoxtonToast(context, _t(key), type: MoxtonToastType.info);
    }
  }

  Future<void> _run(
    Future<void> Function() task, {
    bool connecting = false,
  }) async {
    if (!mounted || _busy) return;
    setState(() {
      _busy = true;
      _currentConnection = connecting ? task : null;
      _error = null;
      _stageText = null;
    });
    try {
      if (connecting) {
        if (!_control) throw const RanchFailure(FailureKind.forbidden);
        await _archive!.authorizeConnection(
          refreshIdentity: ref
              .read(ranchIdentityControllerProvider)
              .refreshIdentity,
          canControl: () => _control,
        );
      }
      await task();
    } catch (e) {
      final lostAccess =
          e is RanchFailure &&
          (e.code == 'CAMERA_IDENTITY' ||
              e.code == 'CAMERA_UNCLAIMED' ||
              e.kind == FailureKind.forbidden ||
              e.kind == FailureKind.unauthorized);
      if (lostAccess && _board != null) _revokeConnection();
      if ((connecting || lostAccess) && _board == null) {
        await _releaseHotspot();
        if (mounted && _matchesBle(ref.read(cameraBleControllerProvider))) {
          await ref
              .read(cameraBleControllerProvider)
              .disconnect(releaseSession: false);
        }
      }
      if (mounted) {
        setState(() {
          _stageText = null;
          _error = switch (e) {
            RanchFailure(code: 'CAMERA_SSID_REQUIRED') => 'cameraSsidRequired',
            TimeoutException() => 'cameraConnectTimeout',
            RanchFailure(code: 'CAMERA_UNCLAIMED') => 'cameraUnclaimed',
            RanchFailure(code: 'CAMERA_NOT_FOUND') => 'cameraTargetNotFound',
            RanchFailure(code: 'CAMERA_IDENTITY') => 'cameraIdentity',
            RanchFailure(kind: FailureKind.unauthorized) => 'permissionDenied',
            RanchFailure(kind: FailureKind.forbidden) => 'permissionDenied',
            RanchFailure(kind: FailureKind.conflict) => 'cameraConflict',
            FormatException() => 'cameraInvalid',
            _ =>
              connecting || (_board == null && _source != _Source.cloud)
                  ? 'cameraFailed'
                  : 'cameraTransferError',
          };
        });
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _currentConnection = null;
          _progress = null;
          _transfer = null;
          if (_error == null) _stageText = null;
        });
      }
    }
  }

  Future<void> _releaseHotspot() async {
    if (!_joinedHotspot) return;
    _joinedHotspot = false;
    _activeApSsid = null;
    await _wifi.disconnectHotspot().catchError((_) {});
  }

  void _revokeConnection() {
    _again?.cancel();
    unawaited(_subscription?.cancel());
    _board?.close();
    _board = null;
    _recording = false;
    _sdp = null;
    _status = {};
    unawaited(_releaseHotspot());
  }

  Future<void> _connect({int port = 8080}) async {
    await _requireControl();
    if (!mounted) return;
    final host = _host.text.trim();
    final store = _archive!;
    final container = ProviderScope.containerOf(context, listen: false);
    final board = CameraBoard(
      host,
      port: _simulated && host == _simHost ? _simPort : port,
      authorize: () async {
        await store.requireBinding();
        if (container.read(cameraControlScopeProvider) != store.scope) {
          throw const RanchFailure(FailureKind.forbidden);
        }
      },
    );
    try {
      final info = await board.identify(expected: store.sn);
      await _requireControl();
      await store.remember(board.origin.host);
      if (!_control) throw const RanchFailure(FailureKind.forbidden);
      setState(() {
        _board = board;
        _editNetwork = false;
        _stale = false;
        _previewStopped = false;
        _source = _Source.device;
        _sessions = [];
      });
      final state = info['status'];
      if (state is CameraJson) {
        _status = state['data'] is CameraJson ? state['data'] : state;
        _recording =
            _status['counter_running'] == true || _status['recording'] == true;
      }
      if (!board.collector) _listen(board);
      await _preview();
      await _load(_Source.device);
      unawaited(_refreshCachedUpdates());
    } finally {
      if (board != _board) board.close();
    }
  }

  Future<void> _connectWithSheet(
    Future<void> Function() task, {
    required bool bleFlow,
  }) async {
    if (!mounted || _busy || _archive == null) return;
    final device = widget.device;
    final ble = ref.read(cameraBleControllerProvider);
    final bleReady = _matchesBle(ble);
    final connDevice = MoxtonConnectionDevice(
      id: _archive!.sn,
      name: device?.name ?? _archive!.sn,
      subtitle: bleFlow
          ? _archive!.sn
          : (_hotspotSsid.text.trim().isNotEmpty
                ? '${_hotspotSsid.text.trim()} · ${_host.text.trim()}'
                : _host.text.trim()),
      icon: Icons.filter_center_focus_outlined,
      transportLabel: _t(
        bleFlow ? 'connectionTransportBleWifi' : 'connectionTransportWifi',
      ),
    );

    MoxtonConnectionSheetState initialState() => MoxtonConnectionSheetState(
      phase: bleFlow && !bleReady
          ? MoxtonConnectionPhase.scanning
          : MoxtonConnectionPhase.connecting,
      title: _t('cameraConnectSheetTitle'),
      statusText: _t(bleFlow ? 'cameraStageSearch' : 'cameraStageWifi'),
      helperText: _t('addHubDistanceTip'),
      devices: bleFlow && !bleReady ? const [] : [connDevice],
      selectedDeviceId: connDevice.id,
      progress: bleFlow ? 0.14 : 0.35,
      canDismiss: false,
    );

    final notifier = ValueNotifier<MoxtonConnectionSheetState>(initialState());
    _connectionSheet?.dispose();
    _connectionSheet = notifier;
    _connectionSheetOpen = true;

    Future<void> executeAttempt() async {
      if (!mounted || !_connectionSheetOpen) return;
      notifier.value = initialState();
      await _run(task, connecting: true);
      if (!mounted || !_connectionSheetOpen) return;
      if (_board != null && _error == null) {
        notifier.value = notifier.value.copyWith(
          phase: MoxtonConnectionPhase.connected,
          devices: [connDevice],
          selectedDeviceId: connDevice.id,
          progress: 1.0,
          statusText: _t('cameraConnectStageReady'),
          clearErrorMessage: true,
          canDismiss: true,
        );
        final reduced = MediaQuery.disableAnimationsOf(context);
        if (!reduced) {
          await Future<void>.delayed(const Duration(milliseconds: 260));
        }
        if (mounted && _connectionSheetOpen) {
          Navigator.of(context, rootNavigator: true).pop();
        }
      } else {
        notifier.value = notifier.value.copyWith(
          phase: MoxtonConnectionPhase.failed,
          devices: [connDevice],
          selectedDeviceId: connDevice.id,
          clearProgress: true,
          errorMessage: _error != null ? _t(_error!) : _t('cameraFailed'),
          primaryActionLabel: _t('connectionActionRetry'),
          secondaryActionLabel: _t('cameraConnectManualFallback'),
          canDismiss: true,
        );
      }
    }

    unawaited(executeAttempt());
    try {
      await showMoxtonConnectionSheet<void>(
        context,
        stateListenable: notifier,
        radarIcon: Icons.filter_center_focus_outlined,
        onPrimaryAction: () => unawaited(executeAttempt()),
        onSecondaryAction: () {
          Navigator.of(context, rootNavigator: true).pop();
          if (mounted) {
            setState(() => _editNetwork = true);
          }
        },
      );
    } finally {
      _connectionSheetOpen = false;
      if (_connectionSheet == notifier) {
        _connectionSheet = null;
      }
      notifier.dispose();
    }
  }

  void _updateConnectionSheetStage(String stageKey) {
    final notifier = _connectionSheet;
    if (notifier == null || !_connectionSheetOpen || !mounted) return;
    final sn = _archive?.sn ?? '';
    final connDevice = MoxtonConnectionDevice(
      id: sn,
      name: widget.device?.name ?? sn,
      subtitle: sn,
      icon: Icons.filter_center_focus_outlined,
      transportLabel: _t('connectionTransportBleWifi'),
    );
    final (phase, progress, showCard) = switch (stageKey) {
      'cameraStageSearch' => (MoxtonConnectionPhase.scanning, 0.14, false),
      'cameraStageSync' => (MoxtonConnectionPhase.connecting, 0.26, true),
      'cameraStageConnect' => (MoxtonConnectionPhase.connecting, 0.34, true),
      'cameraStagePair' => (MoxtonConnectionPhase.connecting, 0.46, true),
      'cameraStageSecure' => (MoxtonConnectionPhase.connecting, 0.58, true),
      'cameraStagePermissions' => (
        MoxtonConnectionPhase.connecting,
        0.64,
        true,
      ),
      'cameraStageWait' => (MoxtonConnectionPhase.connecting, 0.72, true),
      'cameraStageWifi' => (MoxtonConnectionPhase.connecting, 0.84, true),
      'cameraStageSession' => (MoxtonConnectionPhase.connecting, 0.92, true),
      'cameraStageStart' => (MoxtonConnectionPhase.connecting, 0.97, true),
      _ => (MoxtonConnectionPhase.connecting, 0.5, true),
    };
    notifier.value = notifier.value.copyWith(
      phase: phase,
      statusText: _t(stageKey),
      progress: progress,
      devices: showCard ? [connDevice] : const [],
      selectedDeviceId: showCard ? connDevice.id : null,
      clearErrorMessage: true,
      canDismiss: false,
    );
  }

  Future<void> _connectByBle() async {
    if (!_control) return;
    final ble = ref.read(cameraBleControllerProvider);
    final orchestrator = CameraBleConnectOrchestrator(ble: ble, wifi: _wifi);
    final result = await orchestrator.connectByBle(
      expectedSn: _archive!.sn,
      scope: widget.scope,
      authorize: _requireControl,
      onStage: (stage) {
        if (mounted) {
          setState(() => _stageText = _t(stage));
          _updateConnectionSheetStage(stage);
        }
      },
    );
    _joinedHotspot = result.apSsid.isNotEmpty;
    await _requireControl();
    _host.text = result.host;
    _activeApSsid = result.apSsid.isNotEmpty ? result.apSsid : null;
    await _connect(port: result.port);
    if (_matchesBle(ble)) {
      ble.startKeepAlive(result.deviceSn, _archive!.requireBinding);
    }
    if (mounted && result.status.isNotEmpty) {
      setState(() => _status = {...result.status, ..._status});
    }
  }

  Future<void> _connectHotspotAndBoard() async {
    if (!_control) return;
    final ssid = _hotspotSsid.text.trim();
    if (ssid.isEmpty) {
      throw const RanchFailure(
        FailureKind.validation,
        code: 'CAMERA_SSID_REQUIRED',
      );
    }
    final host = _host.text.trim().isEmpty ? '10.42.0.1' : _host.text.trim();
    setState(() => _stageText = _t('cameraStageWifi'));
    await _wifi.connectHotspot(
      ssid: ssid,
      psk: _hotspotPsk.text.trim(),
      timeoutSec: 30,
      expectedHost: host,
      expectedPort: 8080,
    );
    _joinedHotspot = true;
    await _requireControl();
    _activeApSsid = ssid;
    await Future<void>.delayed(const Duration(milliseconds: 300));
    await _connect();
  }

  Future<void> _refreshCachedUpdates() async {
    final sku = _effectiveSkuId;
    if (sku.isEmpty) return;
    try {
      final list = await _updateStore.listCached(skuId: sku);
      if (mounted) setState(() => _cachedUpdates = list);
    } catch (_) {}
  }

  String get _effectiveSkuId {
    final fromBoard = _board?.skuId?.trim() ?? '';
    if (fromBoard.isNotEmpty) return fromBoard;
    final fromStatus = _status['sku_id']?.toString().trim() ?? '';
    if (fromStatus.isNotEmpty) return fromStatus;
    final ble = ref.read(cameraBleControllerProvider);
    if (!_matchesBle(ble)) return '';
    return ble.lastStatusData?['sku_id']?.toString().trim() ?? '';
  }

  Future<void> _setControlMode(String mode) async {
    if (!_control || _board == null) return;
    await _requireControl();
    final normalized = mode.trim().toUpperCase();
    final ble = ref.read(cameraBleControllerProvider);
    if (_matchesBle(ble)) {
      final status = await ble.refreshStatus();
      await _requireControl();
      if (!_matchesBle(ble) || status['device_sn'] != _archive!.sn) {
        await ble.disconnect(releaseSession: false);
        throw const RanchFailure(FailureKind.conflict, code: 'CAMERA_IDENTITY');
      }
      await ble.setControlMode(normalized);
    } else if (_board != null) {
      await _board!.setControlMode(normalized);
    }
    if (!mounted) return;
    setState(() {
      _status = {..._status, 'control_mode': normalized};
    });
    showMoxtonToast(
      context,
      _t('cameraModeChanged', {
        'mode': _t(
          normalized == 'AUTO' ? 'cameraModeAuto' : 'cameraModeManual',
        ),
      }),
      type: MoxtonToastType.success,
    );
  }

  Future<void> _installUpdate(CameraLocalUpdateItem item) async {
    final board = _board;
    if (!_control || board == null) return;
    if (!await _confirm(
      _t('cameraOtaInstallConfirm', {
        'type': _updateType(item.type),
        'version': item.version,
      }),
      _t('cameraOtaInstall'),
    )) {
      return;
    }
    if (!_control || _board != board) return;
    if (!_previewStopped && _sdp != null) {
      await _stopPreviewOnly();
    }
    await board.installLocalUpdate(
      item,
      onProgress: (p, stage) {
        if (!mounted) return;
        setState(() {
          _progress = p;
          _stageText = switch (stage) {
            'create_session' => _t('cameraPreparingUpdate'),
            'hashing' => _t('cameraVerifyingUpdate'),
            'uploading' => _t('cameraUploadingUpdate', {
              'percent': (p * 100).clamp(0, 100).round(),
            }),
            'committing' => _t('cameraInstallingUpdate'),
            _ => _t('cameraOtaInstallDone'),
          };
        });
      },
    );
    if (!mounted) return;
    try {
      await board.identify(expected: _archive!.sn);
    } catch (_) {
      // 设备重启生效期间可能短暂断开，忽略本次刷新异常。
    }
    _message('cameraOtaInstallDone');
  }

  void _listen(CameraBoard board) {
    if (!mounted || board != _board || !_control) return;
    _subscription = board.events().listen(
      (event) {
        if (_control && _board == board) {
          final updateEvent = event['_event']?.toString();
          if (updateEvent != null && updateEvent.startsWith('UPDATE_')) {
            setState(() {
              _otaEventStatus = switch (updateEvent) {
                'UPDATE_FAILED' || 'UPDATE_ERROR' => 'cameraUpdateFailed',
                'UPDATE_DONE' || 'UPDATE_SUCCESS' => 'cameraOtaInstallDone',
                _ => 'cameraUpdateStatus',
              };
              _stale = false;
            });
            return;
          }
          setState(() {
            _status = {..._status, ...event};
            _stale = false;
            if (event['counter_running'] is bool) {
              _recording = event['counter_running'];
            }
          });
        }
      },
      onError: (Object error) {},
      onDone: () {
        if (mounted && board == _board) {
          setState(() {
            _status = {};
            _stale = true;
          });
          _again = Timer(const Duration(seconds: 2), () => _listen(board));
        }
      },
    );
  }

  Future<void> _retryPreview() async {
    setState(() {
      _sdp = null;
      _previewStopped = false;
    });
    await _preview();
  }

  Future<void> _stopPreviewOnly() async {
    final board = _board;
    if (board == null) return;
    _setPreviewExpanded(false);
    setState(() {
      _sdp = null;
      _previewStopped = true;
    });
    try {
      await board.stopPreview();
    } catch (_) {
      // 设备侧已停止预览时忽略重复停止错误。
    }
  }

  Future<void> _resetCounter() async {
    if (!_control || _board == null) return;
    if (!await _confirm(
      _t('cameraResetConfirm'),
      _t('cameraResetCount'),
      danger: true,
    )) {
      return;
    }
    if (!_control || _board == null) return;
    await _board!.resetCounter();
    if (!mounted) return;
    setState(() {
      _status = {
        ..._status,
        'counter_total': 0,
        'total_count': 0,
        'total': 0,
        'counter_left_to_right': 0,
        'counter_right_to_left': 0,
      };
    });
    _message('cameraResetDone');
  }

  Future<void> _deleteSession(CameraJson session) async {
    final board = _board;
    final id = session['session_id'];
    if (!_control || board == null || id is! int) return;
    if (!await _confirm(
      _t('cameraDeleteSessionConfirm', {'number': id}),
      _t('cameraDeleteSession'),
      danger: true,
    )) {
      return;
    }
    if (!_control || _board != board) return;
    await board.deleteSession(id, deleteFiles: true);
    if (_active) await _load(_Source.device);
    _message('cameraSessionDeleted');
  }

  Future<void> _backupAllPending() async {
    if (!_control || _archive == null) return;
    final pending = <CameraJson>[];
    final seen = <int>{};
    for (final s in _sessions) {
      final id = s['session_id'];
      if (id is! int || !seen.add(id)) continue;
      final videos = (s['videos'] as List?)?.cast<CameraJson>() ?? const [];
      final hasPendingVideo = videos.any((v) {
        final clip = CameraClip(s, v);
        final saved = _localIndex[_key(s, clip.id)];
        final backedUp = clip.backedUp || saved?['backed_up'] == true;
        return !backedUp && saved != null;
      });
      final countOnlyPending = videos.isEmpty && s['cloud_synced'] != true;
      if (_canBackUp(s) && (hasPendingVideo || countOnlyPending)) {
        pending.add(s);
      }
    }
    if (pending.isEmpty) return;
    var done = 0;
    await runWithMoxtonLoading(context, _t('backupRunning'), () async {
      for (final s in pending) {
        if (!_control) break;
        setState(() {
          _transfer = s;
          _progress = done / pending.length;
        });
        await _archive!.upload(s);
        done++;
        if (mounted) {
          setState(() => _progress = done / pending.length);
        }
      }
    });
    if (_active) await _load(_source);
    if (mounted) {
      showMoxtonToast(
        context,
        _t('cameraBackupAllDone', {'done': done}),
        type: MoxtonToastType.success,
      );
    }
  }

  Future<void> _showDeviceInfoSheet() async {
    final board = _board;
    if (board == null) return;
    await _refreshCachedUpdates();
    if (!mounted) return;
    final ble = ref.read(cameraBleControllerProvider);
    final sku = _effectiveSkuId;
    final kind = resolveCameraDeviceKind(sku);
    var sheetBusy = false;
    String? sheetNotice;

    await showMoxtonSheet<void>(
      context,
      (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final strings = RanchStrings.of(sheetContext);
          final unknown = strings.text('deviceUnknownValue');
          final kindLabel = switch (kind) {
            CameraDeviceKind.hasScreen => strings.text('cameraKindHasScreen'),
            CameraDeviceKind.noScreen => strings.text('cameraKindNoScreen'),
            CameraDeviceKind.unknown => unknown,
          };

          Widget row(String labelKey, String value) => Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    strings.text(labelKey),
                    style: Theme.of(sheetContext).textTheme.bodySmall,
                  ),
                ),
                const SizedBox(width: MoxtonSpacing.tight),
                Flexible(
                  child: Text(
                    value,
                    textAlign: TextAlign.end,
                    style: Theme.of(sheetContext).textTheme.bodyMedium
                        ?.copyWith(fontFeatures: MoxtonType.figures),
                  ),
                ),
              ],
            ),
          );

          Future<void> checkCloudUpdates() async {
            if (sheetBusy || sku.isEmpty) return;
            setSheetState(() {
              sheetBusy = true;
              sheetNotice = null;
            });
            try {
              final client = CameraUpdateServerClient(
                baseUrl: CameraUpdateServerClient.configuredBaseUrl,
                store: _updateStore,
              );
              final info = await client.fetchLatest(sku);
              if (!sheetContext.mounted) return;
              if (mounted) setState(() => _remoteUpdates = info);
              setSheetState(() {
                sheetNotice = (info == null || info.availableItems.isEmpty)
                    ? strings.text('cameraOtaNoRemote')
                    : null;
              });
            } catch (_) {
              if (sheetContext.mounted) {
                setSheetState(
                  () => sheetNotice = strings.text('cameraUpdateFailed'),
                );
              }
            } finally {
              if (sheetContext.mounted) {
                setSheetState(() => sheetBusy = false);
              }
            }
          }

          Future<void> downloadRemote(CameraRemoteUpdateItem item) async {
            if (sheetBusy || sku.isEmpty) return;
            setSheetState(() {
              sheetBusy = true;
              sheetNotice = null;
            });
            try {
              final client = CameraUpdateServerClient(
                baseUrl: CameraUpdateServerClient.configuredBaseUrl,
                store: _updateStore,
              );
              await client.downloadPackage(skuId: sku, item: item);
              await _refreshCachedUpdates();
              if (!sheetContext.mounted) return;
              setSheetState(
                () => sheetNotice = strings.text('cameraOtaDownloaded'),
              );
            } catch (_) {
              if (sheetContext.mounted) {
                setSheetState(
                  () => sheetNotice = strings.text('cameraUpdateFailed'),
                );
              }
            } finally {
              if (sheetContext.mounted) {
                setSheetState(() => sheetBusy = false);
              }
            }
          }

          final hasUpdateServer = CameraUpdateServerClient.configuredBaseUrl
              .trim()
              .isNotEmpty;
          final remoteItems = _remoteUpdates?.availableItems ?? const [];

          return SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MoxtonSheetTitle(
                  strings.text('cameraDeviceInfo'),
                  subtitle: _archive?.sn,
                ),
                const SizedBox(height: MoxtonSpacing.regular),
                row('cameraSku', sku.isNotEmpty ? sku : unknown),
                row('cameraDeviceKind', kindLabel),
                row(
                  'cameraIp',
                  _activeApSsid != null
                      ? '$_activeApSsid · ${board.origin.host}:${board.origin.port}'
                      : '${board.origin.host}:${board.origin.port}',
                ),
                row(
                  'cameraBleConnectState',
                  strings.text(
                    _matchesBle(ble)
                        ? 'cameraBleConnected'
                        : 'cameraBleDisconnected',
                  ),
                ),
                row('cameraAppVersion', board.appVersion ?? unknown),
                row('cameraModelVersion', board.modelVersion ?? unknown),
                row(
                  'cameraSseState',
                  strings.text(
                    _stale ? 'cameraSseReconnecting' : 'cameraSseLive',
                  ),
                ),
                if (board.storage case final disk?) ...[
                  const SizedBox(height: MoxtonSpacing.tight),
                  _storage(disk),
                ],
                const Divider(height: MoxtonSpacing.section),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        strings.text('cameraOtaTitle'),
                        style: Theme.of(sheetContext).textTheme.titleSmall,
                      ),
                    ),
                    if (hasUpdateServer && sku.isNotEmpty)
                      TextButton.icon(
                        onPressed: sheetBusy ? null : checkCloudUpdates,
                        icon: const Icon(Icons.cloud_sync_outlined, size: 18),
                        label: Text(strings.text('cameraOtaCheckCloud')),
                      ),
                  ],
                ),
                MoxtonTopProgressBar(visible: sheetBusy),
                MoxtonInlineAlert(
                  message: sheetNotice,
                  type: sheetNotice == strings.text('cameraUpdateFailed')
                      ? MoxtonAlertType.error
                      : MoxtonAlertType.info,
                ),
                if (_otaEventStatus != null) ...[
                  const SizedBox(height: MoxtonSpacing.inline),
                  Text(
                    strings.text('cameraOtaEventStatus', {
                      'status': _t(_otaEventStatus!),
                    }),
                    style: Theme.of(
                      sheetContext,
                    ).textTheme.bodySmall?.copyWith(color: MoxtonColors.info),
                  ),
                ],
                if (remoteItems.isNotEmpty) ...[
                  const SizedBox(height: MoxtonSpacing.tight),
                  for (final item in remoteItems)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${_updateType(item.type)} ${item.version}'),
                      subtitle: Text(
                        '${(item.sizeBytes / 1048576).toStringAsFixed(1)} MB',
                      ),
                      trailing: FilledButton.tonal(
                        onPressed: sheetBusy
                            ? null
                            : () => downloadRemote(item),
                        child: Text(strings.text('cameraOtaDownload')),
                      ),
                    ),
                ],
                const SizedBox(height: MoxtonSpacing.inline),
                if (_cachedUpdates.isEmpty)
                  Text(
                    hasUpdateServer
                        ? strings.text('cameraOtaEmpty')
                        : '${strings.text('cameraOtaEmpty')} · ${strings.text('cameraOtaNoServerHint')}',
                    style: Theme.of(sheetContext).textTheme.bodySmall,
                  )
                else
                  for (final item in _cachedUpdates)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${_updateType(item.type)} ${item.version}'),
                      subtitle: Text(
                        '${(item.sizeBytes / 1048576).toStringAsFixed(1)} MB',
                      ),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: strings.text('cameraOtaDeleteCache'),
                            onPressed: sheetBusy
                                ? null
                                : () async {
                                    await _updateStore.deletePackage(item);
                                    await _refreshCachedUpdates();
                                    setSheetState(() {});
                                  },
                            icon: const Icon(Icons.delete_outline, size: 18),
                          ),
                          FilledButton.tonal(
                            onPressed: _busy || sheetBusy
                                ? null
                                : () {
                                    Navigator.pop(sheetContext);
                                    unawaited(_run(() => _installUpdate(item)));
                                  },
                            child: Text(strings.text('cameraOtaInstall')),
                          ),
                        ],
                      ),
                    ),
              ],
            ),
          );
        },
      ),
    );
  }

  Future<void> _preview() async {
    if (!_control || _board == null) return;
    try {
      final sdp = await _board!.preview();
      if (_control) setState(() => _sdp = sdp);
    } catch (_) {
      if (mounted) setState(() => _error = 'cameraRetryVideo');
    }
  }

  Future<void> _record() async {
    if (!_control || _board == null) return;
    final next = !_recording;
    await _board!.record(next);
    if (!mounted) return;
    setState(() => _recording = next);
    if (!_recording) await _load(_Source.device);
  }

  /// 主动「断开连接」：停止计数/预览 + 退出设备热点 + 发送 BLE release_session 并断开蓝牙。
  Future<void> _disconnect() async {
    final board = _board;
    final ble = ref.read(cameraBleControllerProvider);
    if (board == null && !_matchesBle(ble)) return;
    if (board != null && _recording) {
      await board.record(false);
      if (!mounted) return;
      setState(() => _recording = false);
    }
    _again?.cancel();
    await _subscription?.cancel();
    if (mounted) {
      _setPreviewExpanded(false);
      setState(() {
        _board = null;
        _status = {};
        _sdp = null;
        _previewStopped = false;
        _activeApSsid = null;
      });
    }
    try {
      await board?.stopPreview();
    } catch (_) {
    } finally {
      board?.close();
      await _releaseHotspot();
      if (_matchesBle(ble)) {
        await ble.disconnect();
      }
      if (mounted) await _load(_Source.cloud);
    }
  }

  /// 「返回首页」语义：停止预览与 SSE、释放无外网热点恢复手机联网，但保持 BLE 连接便于下次秒连。
  @override
  void dispose() {
    if (_previewExpanded) {
      unawaited(
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
        ]),
      );
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    }
    _again?.cancel();
    _subscription?.cancel();
    _bindingSubscription?.cancel();
    _archive?.close();
    final board = _board;
    if (board != null) {
      unawaited(
        board.stopPreview().catchError((_) {}).whenComplete(board.close),
      );
    }
    unawaited(_releaseHotspot());
    _connectionSheetOpen = false;
    _connectionSheet?.dispose();
    _connectionSheet = null;
    _host.dispose();
    _hotspotSsid.dispose();
    _hotspotPsk.dispose();
    super.dispose();
  }

  Future<void> _load(_Source source, {bool more = false}) async {
    if (!mounted) return;
    setState(() {
      _source = source;
      if (!more) {
        _sessions = [];
        _hasMore = false;
        _cloudNotice = null;
        _timelineIndex = 0;
        _filterByTimeline = false;
        _revision++;
      }
    });
    final store = _archive;
    if (store == null) return;
    final local = await store.local();
    if (!_active) return;
    _localIndex.clear();
    for (final session in local) {
      for (final video in (session['videos'] as List).cast<CameraJson>()) {
        _localIndex[_key(session, video['id'])] = video;
      }
    }
    List<CameraJson> data;
    String? notice;
    if (source == _Source.device) {
      data = await _board?.sessions(offset: _sessions.length) ?? <CameraJson>[];
      if (_board?.collector == true) {
        for (final item in data) {
          item['total'] = null;
        }
      }
    } else {
      try {
        final remote = await store.history();
        data = CameraArchive.mergeCloudAndLocal(remote, local);
      } catch (e) {
        if (local.isEmpty) rethrow;
        data = CameraArchive.mergeCloudAndLocal(const [], local);
        notice = e is RanchFailure && e.code == 'CAMERA_UNCLAIMED'
            ? 'cameraUnclaimed'
            : 'cameraCloudOfflineNotice';
      }
    }
    if (mounted) {
      setState(() {
        _hasMore = source == _Source.device && data.length == 50;
        _cloudNotice = notice;
        _sessions = [..._sessions, ...data];
      });
      if (source == _Source.device && _board != null) {
        unawaited(_discover(_board!, data, _revision));
      }
    }
  }

  // 顺序查询板端分段信息，不占用录像控制。切换来源或刷新后丢弃旧结果。
  Future<void> _discover(
    CameraBoard board,
    List<CameraJson> sessions,
    int revision,
  ) async {
    for (final session in sessions) {
      if (!_control || board != _board || revision != _revision) return;
      try {
        final videos =
            session['video_kept_count'] == 0 || session['video_count'] == 0
            ? <CameraJson>[]
            : await board.videos(session['session_id']);
        if (!mounted || revision != _revision) return;
        setState(() => session['videos'] = videos);
      } catch (_) {
        if (!mounted || revision != _revision) return;
        setState(() => session['videoError'] = true);
      }
    }
  }

  Future<bool> _confirm(
    String title,
    String action, {
    bool danger = false,
  }) async {
    return showMoxtonConfirmDialog(
      context,
      title: title,
      confirmLabel: action,
      destructive: danger,
      barrierDismissible: !danger,
    );
  }

  bool _canSave(CameraJson s) =>
      (s['started_at_ms'] ?? 0) > 0 &&
      (s['ended_at_ms'] ?? 0) > 0 &&
      s['total'] != null;
  bool _canBackUp(CameraJson s) =>
      _canSave(s) || ((s['started_at_ms'] ?? 0) == 0 && s['total'] == null);

  Future<void> _openClip(CameraClip clip, ClipMedia media) async {
    if (!_active || _busy) return;
    final s = clip.session;
    final source = _source;
    final saved = _localIndex[_key(s, clip.id)];
    final backedUp = clip.backedUp || saved?['backed_up'] == true;
    final action = await Navigator.of(context, rootNavigator: true)
        .push<ClipAction>(
          MaterialPageRoute(
            builder: (_) => CameraClipPage(
              clip: clip,
              media: media,
              sn: _archive!.sn,
              actions: [
                if (_control &&
                    media.path == null &&
                    (source == _Source.device || backedUp))
                  ClipAction.download,
                if (_control &&
                    !backedUp &&
                    _canBackUp(s) &&
                    media.path != null)
                  ClipAction.backup,
                if (_control && source == _Source.device && _canSave(s))
                  ClipAction.keepCount,
                if (_control &&
                    source == _Source.device &&
                    ref.read(activeRanchRoleProvider)?.canManageDevices == true)
                  ClipAction.delete,
              ],
            ),
          ),
        );
    if (action == null || !_control || source != _source) return;
    await _run(() => _handleAction(action, s, clip.video));
  }

  Future<void> _handleAction(
    ClipAction action,
    CameraJson s, [
    CameraJson? video,
  ]) async {
    if (!_control) return;
    final source = _source;
    final store = _archive!;
    if (action == ClipAction.keepCount) {
      await store.saveSession(s);
      await _load(source);
      _message('cameraSaved');
      return;
    }
    if (action == ClipAction.backup) {
      await _upload(s);
      return;
    }
    final v = video!;
    if (action == ClipAction.delete) {
      if (!await _confirm(
        _t('cameraDeleteConfirm'),
        _t('cameraDelete'),
        danger: true,
      )) {
        return;
      }
      if (!_control ||
          ref.read(activeRanchRoleProvider)?.canManageDevices != true) {
        return;
      }
      await _board!.deleteVideo(v['id']);
      await _load(_Source.device);
      return;
    }
    setState(() => _transfer = v);
    if (source == _Source.device) {
      await store.download(_board!, s, v, (p) {
        if (mounted) setState(() => _progress = p);
      });
    } else {
      if (!await _confirm(
            _t('cameraDataUse', {
              'mb': (v['byte_size'] / 1048576).toStringAsFixed(1),
            }),
            _t('cameraDownload'),
          ) ||
          !_control) {
        return;
      }
      await store.fromCloud(s, v);
    }
    if (mounted) {
      _message('cameraSaved');
      await _load(source);
    }
  }

  Future<void> _upload(CameraJson session) async {
    final saved = (await _archive!.local())
        .where(
          (item) =>
              CameraArchive.sessionIdentity(item) ==
              CameraArchive.sessionIdentity(session),
        )
        .firstOrNull;
    final pendingVideos = ((saved?['videos'] ?? session['videos']) as List)
        .cast<CameraJson>()
        .where((v) => v['id'] is int && v['backed_up'] != true);
    final bytes = pendingVideos.fold<int>(
      0,
      (n, v) => n + (v['byte_size'] as int),
    );
    if (bytes > 0 &&
        !await _confirm(
          _t('cameraDataUse', {'mb': (bytes / 1048576).toStringAsFixed(1)}),
          _t('cameraBackup'),
        )) {
      return;
    }
    if (!_control) return;
    setState(() => _transfer = session);
    await _archive!.upload(session);
    if (_active) await _load(_source);
    _message('cameraUploaded');
  }

  Widget _reading(String label, Object? n, [String? unit]) => Column(
    mainAxisSize: MainAxisSize.min,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(_t(label), style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: MoxtonSpacing.inline),
      MoxtonMeasurement(
        n == null ? _t('deviceUnknownValue') : '$n',
        unit: n == null ? null : unit,
      ),
    ],
  );
  Widget _storage(({int total, int used}) disk) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          _t('cameraStorage', {
            'used': (disk.used / 1e9).toStringAsFixed(1),
            'total': (disk.total / 1e9).toStringAsFixed(1),
          }),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: MoxtonSpacing.iconGap),
        MoxtonMeter(value: disk.used / disk.total, color: MoxtonColors.info),
      ],
    );
  }

  Widget _countOnly(CameraJson s) {
    final retry = s['videoError'] == true;
    final loading = !retry && s['videos'] == null;
    final stamp = s['started_at_ms'] ?? 0;
    final keep = _source == _Source.device && _canSave(s);
    final backup =
        _source == _Source.cloud && s['cloud_synced'] != true && _canBackUp(s);
    return MoxtonCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MoxtonSectionTitle(
            title: stamp > 0
                ? DateTime.fromMillisecondsSinceEpoch(
                    stamp,
                  ).toString().substring(11, 19)
                : _t('cameraClipNumber', {'number': s['session_id']}),
            subtitle: loading
                ? null
                : _t(retry ? 'cameraTransferError' : 'cameraNoVideos'),
            trailing: s['total'] == null
                ? null
                : MoxtonMeasurement('${s['total']}', unit: _t('cameraSheep')),
          ),
          MoxtonTopProgressBar(visible: loading),
          if (_control && !loading)
            Wrap(
              children: [
                if (retry)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () {
                            setState(() => s.remove('videoError'));
                            unawaited(_discover(_board!, [s], _revision));
                          },
                    child: Text(_t('refresh')),
                  ),
                if (keep || backup)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _run(
                            () => _handleAction(
                              keep ? ClipAction.keepCount : ClipAction.backup,
                              s,
                            ),
                          ),
                    child: Text(_t(keep ? 'cameraKeepCount' : 'cameraBackup')),
                  ),
                if (s['total'] is num &&
                    (_canOperateAssets ||
                        ref
                                .read(activeRanchMembershipProvider)
                                ?.canOperateTasks ==
                            true))
                  TextButton.icon(
                    onPressed: () => _run(() => _applyCameraCount(s)),
                    icon: const Icon(Icons.pets_outlined),
                    label: Text(_t('cameraApplyCount')),
                  ),
                if (_source == _Source.device && _board != null)
                  TextButton(
                    onPressed: _busy
                        ? null
                        : () => _run(() => _deleteSession(s)),
                    style: TextButton.styleFrom(
                      foregroundColor: MoxtonColors.error,
                    ),
                    child: Text(_t('cameraDeleteSession')),
                  ),
              ],
            ),
        ],
      ),
    );
  }

  Widget _tile(CameraClip clip) {
    final s = clip.session;
    final cloud = _source == _Source.cloud;
    final saved = _localIndex[_key(s, clip.id)];
    final cached =
        saved != null &&
        (clip.bytes == 0 || saved['byte_size'] == clip.bytes) &&
        (clip.video['sha256'] == null ||
            saved['sha256'] == clip.video['sha256']);
    final backedUp = clip.backedUp || saved?['backed_up'] == true;
    final canBackup =
        _control && !backedUp && _canBackUp(s) && (cloud || cached);
    final canDownload = _control && !cached && (!cloud || backedUp);
    final quick = canBackup ? ClipAction.backup : ClipAction.download;
    final canApply =
        s['total'] is num &&
        (_canOperateAssets ||
            ref.read(activeRanchMembershipProvider)?.canOperateTasks == true);
    return CameraAlbumTile(
      key: ObjectKey(clip.video),
      clip: clip,
      cloud: cloud,
      enabled: !_busy && (cached || _control),
      busy: _transfer == clip.video || _transfer == s,
      progress: _progress,
      load: () => clip.media(
        _archive!,
        _source == _Source.device ? _board : null,
        saved,
      ),
      open: (media) => _openClip(clip, media),
      action: !canBackup && !canDownload && !canApply
          ? null
          : Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (canApply)
                  IconButton(
                    tooltip: _t('cameraApplyCount'),
                    onPressed: _busy
                        ? null
                        : () => _run(() => _applyCameraCount(s)),
                    icon: const Icon(Icons.pets_outlined),
                  ),
                if (canBackup || canDownload)
                  IconButton(
                    tooltip: _t(
                      canBackup ? 'cameraBackupSession' : 'cameraDownload',
                    ),
                    onPressed: _busy
                        ? null
                        : () => _run(() => _handleAction(quick, s, clip.video)),
                    icon: Icon(
                      canBackup
                          ? Icons.cloud_upload_outlined
                          : Icons.download_outlined,
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _summary(List<CameraClip> clips) {
    final cloud = _source == _Source.cloud;
    final done = clips.where((clip) {
      if (cloud) return clip.backedUp;
      final saved = _localIndex[_key(clip.session, clip.id)];
      return saved != null &&
          (clip.bytes == 0 || saved['byte_size'] == clip.bytes) &&
          (clip.video['sha256'] == null ||
              saved['sha256'] == clip.video['sha256']);
    }).length;
    final pendingBackupCount = cloud
        ? clips.where((clip) {
            final saved = _localIndex[_key(clip.session, clip.id)];
            final backedUp = clip.backedUp || saved?['backed_up'] == true;
            return !backedUp && saved != null && _canBackUp(clip.session);
          }).length
        : 0;
    return MoxtonCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _t(cloud ? 'cameraBackupSummary' : 'cameraDownloadSummary'),
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              Text('$done / ${clips.length}', style: MoxtonType.tooltip),
            ],
          ),
          const SizedBox(height: MoxtonSpacing.iconGap),
          MoxtonMeter(value: done / clips.length, color: MoxtonColors.success),
          if (cloud && _control && pendingBackupCount > 0) ...[
            const SizedBox(height: MoxtonSpacing.tight),
            Align(
              alignment: AlignmentDirectional.centerEnd,
              child: FilledButton.tonalIcon(
                onPressed: _busy ? null : () => _run(_backupAllPending),
                icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                label: Text(_t('cameraBackupAll')),
              ),
            ),
          ],
        ],
      ),
    );
  }

  List<Widget> _history(BuildContext context) {
    final rows = <Widget>[];
    final compact =
        MediaQuery.sizeOf(context).width < 360 ||
        MediaQuery.textScalerOf(context).scale(16) > 19;
    final columns = compact ? 1 : 2;
    final visibleSessions = _sessions.length >= 2 && _filterByTimeline
        ? [_sessions[_timelineIndex.clamp(0, _sessions.length - 1)]]
        : _sessions;
    final groups = <String, List<CameraClip>>{};
    final counts = <String, List<CameraJson>>{};
    for (final s in visibleSessions) {
      final stamp = s['started_at_ms'] ?? 0;
      final date = stamp > 0
          ? DateTime.fromMillisecondsSinceEpoch(
              stamp,
            ).toString().substring(0, 10)
          : _t('cameraUndated');
      final clips = groups.putIfAbsent(date, () => []);
      final videos = (s['videos'] as List?)?.cast<CameraJson>();
      if (videos == null || videos.isEmpty) {
        (counts[date] ??= []).add(s);
      } else {
        clips.addAll(videos.map((v) => CameraClip(s, v)));
      }
    }
    if (_album) {
      final clips = groups.values.expand((group) => group).toList();
      if (clips.isNotEmpty) {
        rows.add(_summary(clips));
        rows.add(const SizedBox(height: MoxtonSpacing.regular));
      }
    }
    for (final group in groups.entries) {
      final clips = group.value;
      rows.add(
        Padding(
          padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  group.key,
                  style: Theme.of(context).textTheme.labelLarge,
                ),
              ),
              if (clips.isNotEmpty)
                Text(
                  _t('cameraClips', {'number': clips.length}),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
      );
      for (var i = 0; i < clips.length; i += columns) {
        rows.add(
          Padding(
            padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: MoxtonSpacing.tight,
              children: [
                for (int j = 0; j < columns; j++)
                  Expanded(
                    child: i + j < clips.length
                        ? _tile(clips[i + j])
                        : const SizedBox.shrink(),
                  ),
              ],
            ),
          ),
        );
      }
      for (final session in counts[group.key] ?? <CameraJson>[]) {
        rows.add(
          Padding(
            padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
            child: _countOnly(session),
          ),
        );
      }
    }
    return rows;
  }

  @override
  Widget build(BuildContext context) {
    ref.watch(cameraControlScopeProvider);
    ref.listen(cameraControlScopeProvider, (previous, next) {
      if (previous != widget.scope || next == widget.scope) return;
      _revokeConnection();
    });
    final connected = _board != null && _control;
    if (!_selected || ref.watch(activeRanchScopeProvider) != widget.scope) {
      return Scaffold(
        appBar: AppBar(),
        body: Center(child: Text(_t('permissionDenied'))),
      );
    }
    final liveTotal =
        _status['counter_total'] ?? _status['total_count'] ?? _status['total'];
    final liveL2r = _status['counter_left_to_right'];
    final liveR2l = _status['counter_right_to_left'];
    final liveBattery = _status['battery_percent'];
    final liveTemp = _status['temperature'];
    final counterStateKey = _recording
        ? 'cameraStateRunning'
        : _status['counter_paused'] == true
        ? 'cameraStatePaused'
        : 'cameraStateIdle';
    final counterStateColor = _recording
        ? MoxtonColors.error
        : _status['counter_paused'] == true
        ? MoxtonColors.warning
        : MoxtonColors.textSecondary;
    if (_previewExpanded && connected && _sdp != null) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) _setPreviewExpanded(false);
        },
        child: Scaffold(
          backgroundColor: MoxtonColors.canvas,
          body: CameraVideo(
            sdp: _sdp,
            recording: _recording && !_stale,
            expanded: true,
            onExpand: () => _setPreviewExpanded(false),
            onRetry: () => _run(_retryPreview),
            liveHud: Row(
              children: [
                Expanded(
                  child: Center(
                    child: MoxtonMapControl(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: MoxtonSpacing.regular,
                          vertical: MoxtonSpacing.iconGap,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            MoxtonStatusBadge(
                              label: _t(counterStateKey),
                              icon: _recording
                                  ? Icons.fiber_manual_record
                                  : Icons.sensors_outlined,
                              color: counterStateColor,
                            ),
                            if (_board?.collector != true) ...[
                              const SizedBox(width: MoxtonSpacing.tight),
                              MoxtonMeasurement(
                                liveTotal == null
                                    ? _t('deviceUnknownValue')
                                    : '$liveTotal',
                                unit: liveTotal == null
                                    ? null
                                    : _t('cameraSheep'),
                              ),
                            ],
                            if (liveBattery != null) ...[
                              const SizedBox(width: MoxtonSpacing.tight),
                              Text(
                                '$liveBattery${_t('metricPercent')}',
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(
                                      fontFeatures: MoxtonType.figures,
                                    ),
                              ),
                            ],
                            if (liveTemp != null) ...[
                              const SizedBox(width: MoxtonSpacing.iconGap),
                              Text(
                                '$liveTemp${_t('cameraDegrees')}',
                                style: Theme.of(context).textTheme.labelMedium
                                    ?.copyWith(
                                      fontFeatures: MoxtonType.figures,
                                    ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: MoxtonSpacing.inline),
                MoxtonMapControl(
                  child: IconButton(
                    tooltip: _t(_recording ? 'cameraStop' : 'cameraStart'),
                    onPressed: _busy || !_control ? null : () => _run(_record),
                    color: _recording
                        ? MoxtonColors.error
                        : MoxtonColors.accentBright,
                    icon: Icon(
                      _recording
                          ? Icons.stop_circle_outlined
                          : Icons.fiber_manual_record,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }
    return PopScope(
      canPop: !_recording && !_album && _activeCountDraft == null,
      onPopInvokedWithResult: (didPop, result) async {
        if (didPop) return;
        if (_activeCountDraft != null) {
          setState(() => _activeCountDraft = null);
          return;
        }
        if (_album) {
          setState(() => _album = false);
          return;
        }
        if (_busy || !_recording) return;
        if (await _confirm(_t('cameraLeave'), _t('cameraStop'), danger: true) &&
            mounted) {
          await _run(_disconnect);
          if (context.mounted && !_recording) Navigator.pop(context);
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            _album
                ? _t('cameraHistory')
                : (widget.device?.name ?? _t('sheepCounter')),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          leading: _album
              ? BackButton(onPressed: () => setState(() => _album = false))
              : null,
          actions: [
            if (connected && !_album)
              IconButton(
                tooltip: _t('cameraDeviceInfo'),
                onPressed: _showDeviceInfoSheet,
                icon: const Icon(Icons.info_outline),
              ),
            if (!_album && _archive != null)
              IconButton(
                tooltip: _t('cameraAlbum'),
                onPressed: _recording
                    ? null
                    : () => setState(() => _album = true),
                icon: const Icon(Icons.video_library_outlined),
              ),
            if ((connected ||
                    _matchesBle(ref.watch(cameraBleControllerProvider))) &&
                !_album)
              IconButton(
                tooltip: _t('cameraDisconnect'),
                onPressed: _busy || _recording ? null : () => _run(_disconnect),
                icon: const Icon(Icons.link_off),
              ),
          ],
        ),
        body: Stack(
          children: [
            SafeArea(
              top: false,
              child: MoxtonTopProgressBar(
                visible: _busy,
                value: _progress,
                child: Column(
                  children: [
                    if (_stageText != null)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(
                          MoxtonSpacing.page,
                          MoxtonSpacing.iconGap,
                          MoxtonSpacing.page,
                          0,
                        ),
                        child: Align(
                          alignment: AlignmentDirectional.centerStart,
                          child: Text(
                            _stageText!,
                            style: Theme.of(context).textTheme.bodySmall
                                ?.copyWith(
                                  color: _error != null
                                      ? MoxtonColors.error
                                      : MoxtonColors.accentBright,
                                ),
                          ),
                        ),
                      ),
                    Padding(
                      padding: MoxtonSpacing.pageSides,
                      child: MoxtonInlineAlert(
                        message: _error == null ? null : _t(_error!),
                        onDismiss: () => setState(() => _error = null),
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        key: ValueKey(_album),
                        padding: MoxtonSpacing.pageInsets(context),
                        children: [
                          if (!_album) ...[
                            MoxtonSectionTitle(
                              title: _t('counterPreview'),
                              subtitle: _archive?.sn,
                              trailing: MoxtonStatusBadge(
                                label: _t(
                                  connected
                                      ? (_stale
                                            ? 'uiConnectionInterrupted07f817'
                                            : 'homeConnected')
                                      : 'homeDisconnected',
                                ),
                                color: connected
                                    ? (_stale
                                          ? MoxtonColors.warning
                                          : MoxtonColors.success)
                                    : MoxtonColors.textSecondary,
                              ),
                            ),
                            const SizedBox(height: MoxtonSpacing.tight),
                            if (!connected && _control)
                              Builder(
                                builder: (context) {
                                  final ble = ref.watch(
                                    cameraBleControllerProvider,
                                  );
                                  final bleReady = _matchesBle(ble);
                                  return MoxtonCard(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        Row(
                                          children: [
                                            Icon(
                                              bleReady
                                                  ? Icons.bluetooth_connected
                                                  : Icons.wifi_outlined,
                                              color: bleReady
                                                  ? MoxtonColors.success
                                                  : MoxtonColors.accentBright,
                                            ),
                                            const SizedBox(
                                              width: MoxtonSpacing.tight,
                                            ),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(
                                                    _t('cameraHotspotTitle'),
                                                    style: Theme.of(
                                                      context,
                                                    ).textTheme.titleSmall,
                                                  ),
                                                  Text(
                                                    bleReady
                                                        ? '${_t('cameraBleConnected')} · ${_host.text}'
                                                        : _host.text,
                                                    style: Theme.of(
                                                      context,
                                                    ).textTheme.bodySmall,
                                                  ),
                                                ],
                                              ),
                                            ),
                                            IconButton(
                                              tooltip: _t('cameraIp'),
                                              onPressed: _busy
                                                  ? null
                                                  : () => setState(
                                                      () => _editNetwork =
                                                          !_editNetwork,
                                                    ),
                                              icon: Icon(
                                                _editNetwork
                                                    ? Icons.expand_less
                                                    : Icons.settings_outlined,
                                              ),
                                            ),
                                          ],
                                        ),
                                        if (_editNetwork) ...[
                                          const SizedBox(
                                            height: MoxtonSpacing.tight,
                                          ),
                                          Text(_t('cameraGuide')),
                                          const SizedBox(
                                            height: MoxtonSpacing.tight,
                                          ),
                                          if (Platform.isAndroid)
                                            OutlinedButton.icon(
                                              icon: const Icon(Icons.wifi),
                                              label: Text(_t('cameraWifi')),
                                              onPressed: _busy
                                                  ? null
                                                  : () => _run(() async {
                                                      final opened =
                                                          await const MethodChannel(
                                                            'moxton.ranch/network_settings',
                                                          ).invokeMethod<bool>(
                                                            'openWifi',
                                                          );
                                                      if (opened != true) {
                                                        throw const RanchFailure(
                                                          FailureKind.network,
                                                        );
                                                      }
                                                    }),
                                            ),
                                          const SizedBox(
                                            height: MoxtonSpacing.tight,
                                          ),
                                          TextField(
                                            controller: _host,
                                            onChanged: (_) {
                                              if (_error != null) {
                                                setState(() {
                                                  _error = null;
                                                  _stageText = null;
                                                });
                                              }
                                            },
                                            enabled: !_busy,
                                            keyboardType:
                                                const TextInputType.numberWithOptions(
                                                  decimal: true,
                                                ),
                                            decoration: InputDecoration(
                                              labelText: _t('cameraIp'),
                                            ),
                                          ),
                                          if (Platform.isAndroid &&
                                              !_simulated) ...[
                                            const SizedBox(
                                              height: MoxtonSpacing.tight,
                                            ),
                                            TextField(
                                              controller: _hotspotSsid,
                                              onChanged: (_) {
                                                if (_error != null) {
                                                  setState(() {
                                                    _error = null;
                                                    _stageText = null;
                                                  });
                                                }
                                              },
                                              enabled: !_busy,
                                              decoration: InputDecoration(
                                                labelText: _t(
                                                  'cameraHotspotSsid',
                                                ),
                                              ),
                                            ),
                                            const SizedBox(
                                              height: MoxtonSpacing.iconGap,
                                            ),
                                            TextField(
                                              controller: _hotspotPsk,
                                              onChanged: (_) {
                                                if (_error != null) {
                                                  setState(() {
                                                    _error = null;
                                                    _stageText = null;
                                                  });
                                                }
                                              },
                                              enabled: !_busy,
                                              obscureText: true,
                                              decoration: InputDecoration(
                                                labelText: _t(
                                                  'cameraHotspotPsk',
                                                ),
                                              ),
                                            ),
                                            const SizedBox(
                                              height: MoxtonSpacing.iconGap,
                                            ),
                                            MoxtonButton(
                                              icon:
                                                  Icons.wifi_tethering_outlined,
                                              variant:
                                                  MoxtonButtonVariant.secondary,
                                              loading:
                                                  _currentConnection ==
                                                  _connectHotspotAndBoard,
                                              onPressed: _busy
                                                  ? null
                                                  : () => _connectWithSheet(
                                                      _connectHotspotAndBoard,
                                                      bleFlow: false,
                                                    ),
                                              label: _t('cameraHotspotJoin'),
                                            ),
                                          ],
                                        ],
                                        const SizedBox(
                                          height: MoxtonSpacing.iconGap,
                                        ),
                                        MoxtonButton(
                                          icon: Icons.link,
                                          loading:
                                              _currentConnection == _connect,
                                          onPressed: _busy
                                              ? null
                                              : () => _connectWithSheet(
                                                  _connect,
                                                  bleFlow: false,
                                                ),
                                          label: _t('cameraConnect'),
                                        ),
                                        if (!_simulated &&
                                            (Platform.isAndroid ||
                                                Platform.isIOS)) ...[
                                          const SizedBox(
                                            height: MoxtonSpacing.iconGap,
                                          ),
                                          MoxtonButton(
                                            icon: Icons.bluetooth_searching,
                                            variant:
                                                MoxtonButtonVariant.secondary,
                                            loading:
                                                _currentConnection ==
                                                _connectByBle,
                                            onPressed: _busy
                                                ? null
                                                : () => _connectWithSheet(
                                                    _connectByBle,
                                                    bleFlow: true,
                                                  ),
                                            label: _t('cameraBleConnect'),
                                          ),
                                        ],
                                      ],
                                    ),
                                  );
                                },
                              ),
                            if (connected) ...[
                              ClipRRect(
                                borderRadius: BorderRadius.circular(
                                  MoxtonRadius.card,
                                ),
                                child: AspectRatio(
                                  aspectRatio: 16 / 9,
                                  child: _previewStopped
                                      ? ColoredBox(
                                          color: MoxtonColors.surface,
                                          child: Center(
                                            child: Padding(
                                              padding: MoxtonSpacing.pageSides,
                                              child: Column(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Text(
                                                    _t(
                                                      'cameraPreviewPausedHint',
                                                    ),
                                                    textAlign: TextAlign.center,
                                                    style: Theme.of(
                                                      context,
                                                    ).textTheme.bodySmall,
                                                  ),
                                                  const SizedBox(
                                                    height: MoxtonSpacing.tight,
                                                  ),
                                                  FilledButton.tonalIcon(
                                                    onPressed: _busy
                                                        ? null
                                                        : () => _run(
                                                            _retryPreview,
                                                          ),
                                                    icon: const Icon(
                                                      Icons.play_circle_outline,
                                                    ),
                                                    label: Text(
                                                      _t('cameraOpenPreview'),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        )
                                      : _sdp == null
                                      ? Center(
                                          child: _busy
                                              ? const MoxtonSpinner(size: 28)
                                              : OutlinedButton(
                                                  onPressed: () =>
                                                      _run(_preview),
                                                  child: Text(
                                                    _t('cameraRetryVideo'),
                                                  ),
                                                ),
                                        )
                                      : CameraVideo(
                                          sdp: _sdp,
                                          recording: _recording && !_stale,
                                          onExpand: () =>
                                              _setPreviewExpanded(true),
                                          onRetry: () => _run(_retryPreview),
                                        ),
                                ),
                              ),
                              const SizedBox(height: MoxtonSpacing.iconGap),
                              Wrap(
                                alignment: WrapAlignment.spaceBetween,
                                crossAxisAlignment: WrapCrossAlignment.center,
                                spacing: MoxtonSpacing.tight,
                                runSpacing: MoxtonSpacing.inline,
                                children: [
                                  MoxtonStatusBadge(
                                    label: _t(counterStateKey),
                                    icon: _recording
                                        ? Icons.fiber_manual_record
                                        : Icons.sensors_outlined,
                                    color: counterStateColor,
                                  ),
                                  Wrap(
                                    spacing: MoxtonSpacing.inline,
                                    children: [
                                      TextButton.icon(
                                        onPressed: _busy
                                            ? null
                                            : () => _run(
                                                _previewStopped
                                                    ? _retryPreview
                                                    : _stopPreviewOnly,
                                              ),
                                        icon: Icon(
                                          _previewStopped
                                              ? Icons.videocam_outlined
                                              : Icons.videocam_off_outlined,
                                          size: 18,
                                        ),
                                        label: Text(
                                          _t(
                                            _previewStopped
                                                ? 'cameraOpenPreview'
                                                : 'cameraPausePreview',
                                          ),
                                        ),
                                      ),
                                      if (!_previewStopped)
                                        TextButton.icon(
                                          onPressed: _busy
                                              ? null
                                              : () => _run(_retryPreview),
                                          icon: const Icon(
                                            Icons.refresh,
                                            size: 18,
                                          ),
                                          label: Text(_t('cameraRetryVideo')),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                              const SizedBox(height: MoxtonSpacing.inline),
                              MoxtonCard(
                                child: Wrap(
                                  spacing: MoxtonSpacing.section,
                                  runSpacing: MoxtonSpacing.tight,
                                  children: [
                                    _reading(
                                      'homeCount',
                                      liveTotal,
                                      _t('cameraSheep'),
                                    ),
                                    if (liveL2r != null ||
                                        liveR2l != null ||
                                        _board?.collector != true) ...[
                                      _reading(
                                        'cameraLeftToRight',
                                        liveL2r,
                                        _t('cameraSheep'),
                                      ),
                                      _reading(
                                        'cameraRightToLeft',
                                        liveR2l,
                                        _t('cameraSheep'),
                                      ),
                                    ],
                                    _reading(
                                      'counterBattery',
                                      liveBattery,
                                      _t('metricPercent'),
                                    ),
                                    _reading(
                                      'counterTemp',
                                      liveTemp,
                                      _t('cameraDegrees'),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: MoxtonSpacing.tight),
                              Builder(
                                builder: (context) {
                                  final rawMode =
                                      (_status['control_mode'] ??
                                              _status['mode'])
                                          ?.toString()
                                          .trim()
                                          .toUpperCase() ??
                                      '';
                                  final hasControlMode =
                                      rawMode == 'AUTO' || rawMode == 'MANUAL';
                                  final bleConnected = _matchesBle(
                                    ref.watch(cameraBleControllerProvider),
                                  );
                                  final showModeSwitch =
                                      _board?.collector != true &&
                                      (hasControlMode || bleConnected);
                                  final controlMode = hasControlMode
                                      ? rawMode
                                      : 'MANUAL';
                                  final allowManualOps =
                                      !hasControlMode ||
                                      controlMode == 'MANUAL';

                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    children: [
                                      if (_otaEventStatus != null) ...[
                                        MoxtonCard(
                                          backgroundColor:
                                              MoxtonColors.surfaceRaised,
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: MoxtonSpacing.tight,
                                            vertical: MoxtonSpacing.iconGap,
                                          ),
                                          child: Text(
                                            _t('cameraOtaEventStatus', {
                                              'status': _t(_otaEventStatus!),
                                            }),
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall
                                                ?.copyWith(
                                                  color: MoxtonColors.info,
                                                ),
                                          ),
                                        ),
                                        const SizedBox(
                                          height: MoxtonSpacing.tight,
                                        ),
                                      ],
                                      if (showModeSwitch) ...[
                                        Row(
                                          children: [
                                            Expanded(
                                              child: Text(
                                                _t('cameraControlMode'),
                                                style: Theme.of(
                                                  context,
                                                ).textTheme.labelLarge,
                                              ),
                                            ),
                                            SegmentedButton<String>(
                                              showSelectedIcon: false,
                                              segments: [
                                                ButtonSegment<String>(
                                                  value: 'AUTO',
                                                  label: Text(
                                                    _t('cameraModeAuto'),
                                                  ),
                                                ),
                                                ButtonSegment<String>(
                                                  value: 'MANUAL',
                                                  label: Text(
                                                    _t('cameraModeManual'),
                                                  ),
                                                ),
                                              ],
                                              selected: {controlMode},
                                              onSelectionChanged:
                                                  _busy || !_control
                                                  ? null
                                                  : (selection) {
                                                      if (selection
                                                          .isNotEmpty) {
                                                        unawaited(
                                                          _run(
                                                            () =>
                                                                _setControlMode(
                                                                  selection
                                                                      .first,
                                                                ),
                                                          ),
                                                        );
                                                      }
                                                    },
                                            ),
                                          ],
                                        ),
                                        if (!allowManualOps) ...[
                                          const SizedBox(
                                            height: MoxtonSpacing.inline,
                                          ),
                                          Text(
                                            _t('cameraModeAutoHint'),
                                            style: Theme.of(context)
                                                .textTheme
                                                .bodySmall
                                                ?.copyWith(
                                                  color: MoxtonColors.warning,
                                                ),
                                          ),
                                        ],
                                        const SizedBox(
                                          height: MoxtonSpacing.tight,
                                        ),
                                      ],
                                      LayoutBuilder(
                                        builder: (context, constraints) {
                                          final stacked =
                                              constraints.maxWidth < 380 ||
                                              MediaQuery.textScalerOf(
                                                    context,
                                                  ).scale(14) >
                                                  17;
                                          final primaryBtn = FilledButton.icon(
                                            onPressed:
                                                _busy ||
                                                    !_control ||
                                                    !allowManualOps
                                                ? null
                                                : () => _run(_record),
                                            style: _recording
                                                ? FilledButton.styleFrom(
                                                    backgroundColor:
                                                        MoxtonColors.error,
                                                  )
                                                : null,
                                            icon: Icon(
                                              _recording
                                                  ? Icons.stop_circle_outlined
                                                  : Icons.fiber_manual_record,
                                            ),
                                            label: Text(
                                              _t(
                                                _recording
                                                    ? 'cameraStop'
                                                    : 'cameraStart',
                                              ),
                                            ),
                                          );
                                          if (_board?.collector == true) {
                                            return SizedBox(
                                              width: double.infinity,
                                              child: primaryBtn,
                                            );
                                          }
                                          final resetBtn = OutlinedButton.icon(
                                            onPressed:
                                                _busy ||
                                                    !_control ||
                                                    !allowManualOps
                                                ? null
                                                : () => _run(_resetCounter),
                                            icon: const Icon(Icons.restart_alt),
                                            label: Text(_t('cameraResetCount')),
                                          );
                                          if (stacked) {
                                            return Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.stretch,
                                              children: [
                                                primaryBtn,
                                                const SizedBox(
                                                  height: MoxtonSpacing.tight,
                                                ),
                                                resetBtn,
                                              ],
                                            );
                                          }
                                          return Row(
                                            children: [
                                              Expanded(child: primaryBtn),
                                              const SizedBox(
                                                width: MoxtonSpacing.tight,
                                              ),
                                              resetBtn,
                                            ],
                                          );
                                        },
                                      ),
                                    ],
                                  );
                                },
                              ),
                            ],
                            const SizedBox(height: MoxtonSpacing.section),
                          ],
                          MoxtonSectionTitle(
                            title: _album ? _archive!.sn : _t('cameraHistory'),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!_album &&
                                    _source == _Source.cloud &&
                                    _control &&
                                    _sessions.any((s) {
                                      if (!_canBackUp(s)) return false;
                                      final videos =
                                          (s['videos'] as List?)
                                              ?.cast<CameraJson>() ??
                                          const [];
                                      if (videos.isEmpty) {
                                        return s['cloud_synced'] != true;
                                      }
                                      return videos.any((v) {
                                        final clip = CameraClip(s, v);
                                        final saved =
                                            _localIndex[_key(s, clip.id)];
                                        final backedUp =
                                            clip.backedUp ||
                                            saved?['backed_up'] == true;
                                        return !backedUp && saved != null;
                                      });
                                    }))
                                  TextButton.icon(
                                    onPressed: _busy
                                        ? null
                                        : () => _run(_backupAllPending),
                                    icon: const Icon(
                                      Icons.cloud_upload_outlined,
                                      size: 18,
                                    ),
                                    label: Text(_t('cameraBackupAll')),
                                  ),
                                IconButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _run(() => _load(_source)),
                                  tooltip: _t('refresh'),
                                  icon: const Icon(Icons.refresh),
                                ),
                              ],
                            ),
                          ),
                          SizedBox(
                            width: double.infinity,
                            child: SegmentedButton<_Source>(
                              showSelectedIcon: false,
                              segments: [
                                for (final source in _Source.values)
                                  ButtonSegment<_Source>(
                                    value: source,
                                    label: Text(
                                      _t(switch (source) {
                                        _Source.device =>
                                          'counterDeviceHistory',
                                        _Source.cloud => 'cameraCloud',
                                      }),
                                    ),
                                  ),
                              ],
                              selected: {_source},
                              onSelectionChanged: (selection) {
                                if (!_busy && selection.isNotEmpty) {
                                  _run(() => _load(selection.first));
                                }
                              },
                            ),
                          ),
                          const SizedBox(height: MoxtonSpacing.tight),
                          if (_source == _Source.cloud &&
                              _cloudNotice != null) ...[
                            Text(
                              _t(_cloudNotice!),
                              style: Theme.of(context).textTheme.bodySmall
                                  ?.copyWith(color: MoxtonColors.warning),
                            ),
                            const SizedBox(height: MoxtonSpacing.tight),
                          ],
                          if (_source == _Source.device &&
                              connected &&
                              _board?.storage != null) ...[
                            _storage(_board!.storage!),
                            const SizedBox(height: MoxtonSpacing.tight),
                          ],
                          if (_sessions.isEmpty && !_busy && _error == null)
                            RanchEmptyState(
                              title: _t(
                                _source == _Source.device && !connected
                                    ? 'counterDeviceOffline'
                                    : _source == _Source.cloud &&
                                          _archive == null
                                    ? 'cameraUnclaimed'
                                    : 'homeCountEmpty',
                              ),
                              icon: Icons.history,
                            ),
                          if (_sessions.length >= 2) ...[
                            Builder(
                              builder: (context) {
                                final clampedIdx = _timelineIndex.clamp(
                                  0,
                                  _sessions.length - 1,
                                );
                                final maxTotal = _sessions.fold<double>(1, (
                                  best,
                                  item,
                                ) {
                                  final t =
                                      (item['total'] as num?)?.toDouble() ??
                                      1.0;
                                  return t > best ? t : best;
                                });
                                return MoxtonTimelineRuler(
                                  title: _t('timelineTitleCounter'),
                                  selectedIndex: clampedIdx,
                                  onSelected: (index) =>
                                      setState(() => _timelineIndex = index),
                                  trailingAction: MoxtonFilterPill(
                                    label: _t(
                                      _filterByTimeline
                                          ? 'timelineShowAll'
                                          : 'timelineFilterStop',
                                    ),
                                    active: _filterByTimeline,
                                    trailingIcon: null,
                                    onTap: () => setState(
                                      () => _filterByTimeline =
                                          !_filterByTimeline,
                                    ),
                                  ),
                                  stops: [
                                    for (final (i, s) in _sessions.indexed)
                                      () {
                                        final stamp =
                                            (s['started_at_ms'] as num?)
                                                ?.toInt() ??
                                            0;
                                        final dt = stamp > 0
                                            ? DateTime.fromMillisecondsSinceEpoch(
                                                stamp,
                                              )
                                            : null;
                                        String two(int n) =>
                                            n.toString().padLeft(2, '0');
                                        final tick = dt != null
                                            ? '${two(dt.month)}/${two(dt.day)}'
                                            : '#${s['session_id'] ?? i + 1}';
                                        final header = dt != null
                                            ? '${dt.year}-${two(dt.month)}-${two(dt.day)} ${two(dt.hour)}:${two(dt.minute)}'
                                            : _t('timelineSessionBadge', {
                                                'number':
                                                    s['session_id'] ?? (i + 1),
                                              });
                                        final total = s['total'];
                                        final clipCount =
                                            (s['videos'] as List?)?.length ?? 0;
                                        final detail = clipCount > 0
                                            ? _t('timelineClipsSummary', {
                                                'count': clipCount,
                                              })
                                            : _t('timelineSessionBadge', {
                                                'number':
                                                    s['session_id'] ?? (i + 1),
                                              });
                                        final level = total is num
                                            ? (total.toDouble() / maxTotal)
                                                  .clamp(0.18, 1.0)
                                            : 0.45;
                                        return MoxtonTimelineStop(
                                          id: '${s['id'] ?? s['session_id'] ?? i}',
                                          tickLabel: tick,
                                          headerLabel: header,
                                          primaryValue: total != null
                                              ? '$total'
                                              : '#${s['session_id'] ?? (i + 1)}',
                                          primaryUnit: total != null
                                              ? _t('cameraSheep')
                                              : null,
                                          detailText: detail,
                                          activityLevel: level,
                                        );
                                      }(),
                                  ],
                                );
                              },
                            ),
                            const SizedBox(height: MoxtonSpacing.tight),
                          ],
                          ..._history(context),
                          if (_source == _Source.device &&
                              _board?.collector != true &&
                              _sessions.isNotEmpty &&
                              _hasMore)
                            TextButton(
                              onPressed: _busy
                                  ? null
                                  : () =>
                                        _run(() => _load(_source, more: true)),
                              child: Text(_t('cameraMore')),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            if (_activeCountDraft case final draft?)
              Positioned.fill(
                child: _CameraCountApplicationOverlay(
                  key: ValueKey(
                    draft.session['id'] ??
                        '${draft.session['session_id']}-${draft.session['started_at_ms']}',
                  ),
                  draft: draft,
                  onDismiss: () {
                    if (mounted) setState(() => _activeCountDraft = null);
                  },
                  onSubmit: (chosen) =>
                      _commitCameraCount(draft.session, chosen),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

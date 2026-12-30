import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'field_mutation_sync.dart';
import 'field_photo.dart';
import 'ranch_database_provider.dart';

Future<void> showInventoryApplicationSheet(
  BuildContext context,
  WidgetRef ref,
  RanchScope scope, {
  String? initialTargetType,
  String? initialTargetId,
}) async {
  final client = ref.read(cloudHttpClientProvider);
  final root = '/ranches/${Uri.encodeComponent(scope.ranchId)}';
  List<Map<String, dynamic>> inventories = [];
  List<Map<String, dynamic>> flocks = [];
  List<Map<String, dynamic>> zones = [];
  try {
    inventories =
        (jsonDecode(
                  (await client.request(
                    'GET',
                    '$root/inventories',
                    scope: scope,
                  )).body,
                )
                as List)
            .whereType<Map>()
            .map((v) => v.cast<String, dynamic>())
            .toList();
    await ref
        .read(ranchDatabaseProvider)
        .putCloudCache(scope, 'cloud:inventories', inventories);
    flocks =
        (jsonDecode(
                  (await client.request(
                    'GET',
                    '$root/flocks',
                    scope: scope,
                  )).body,
                )
                as List)
            .whereType<Map>()
            .map((v) => v.cast<String, dynamic>())
            .toList();
    zones =
        (jsonDecode(
                  (await client.request(
                    'GET',
                    '$root/zones',
                    scope: scope,
                  )).body,
                )
                as List)
            .whereType<Map>()
            .map((v) => v.cast<String, dynamic>())
            .toList();
  } on Object {
    final cached = await ref
        .read(ranchDatabaseProvider)
        .readCloudCache(scope, 'cloud:inventories');
    inventories = (cached as List? ?? const [])
        .whereType<Map>()
        .map((v) => v.cast<String, dynamic>())
        .toList();
    flocks =
        ((await ref
                        .read(ranchDatabaseProvider)
                        .readCloudCache(scope, 'cloud:flocks'))
                    as List? ??
                const [])
            .whereType<Map>()
            .map((v) => v.cast<String, dynamic>())
            .toList();
    zones =
        ((await ref
                        .read(ranchDatabaseProvider)
                        .readCloudCache(scope, 'cloud:zones'))
                    as List? ??
                const [])
            .whereType<Map>()
            .map((v) => v.cast<String, dynamic>())
            .toList();
  }
  if (!context.mounted) return;
  await Navigator.of(context, rootNavigator: true).push<void>(
    MaterialPageRoute<void>(
      builder: (_) => InventoryApplicationPage(
        scope: scope,
        inventories: inventories,
        flocks: flocks,
        zones: zones,
        initialTargetType: initialTargetType,
        initialTargetId: initialTargetId,
      ),
    ),
  );
}

/// 农资 / 兽药施用登记独立全屏页，保留库存余量、停药期警告卡与二次核对确认流。
class InventoryApplicationPage extends ConsumerWidget {
  const InventoryApplicationPage({
    required this.scope,
    required this.inventories,
    required this.flocks,
    required this.zones,
    this.initialTargetType,
    this.initialTargetId,
    super.key,
  });

  final RanchScope scope;
  final List<Map<String, dynamic>> inventories;
  final List<Map<String, dynamic>> flocks;
  final List<Map<String, dynamic>> zones;
  final String? initialTargetType;
  final String? initialTargetId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final strings = RanchStrings.of(context);
    return Scaffold(
      backgroundColor: MoxtonColors.canvas,
      appBar: AppBar(title: Text(strings.text('inventoryTitle'))),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: MoxtonSpacing.pageInsets(context),
          child: _InventoryForm(
            scope: scope,
            ref: ref,
            inventories: inventories,
            flocks: flocks,
            zones: zones,
            initialTargetType: initialTargetType,
            initialTargetId: initialTargetId,
          ),
        ),
      ),
    );
  }
}

class _InventoryForm extends StatefulWidget {
  const _InventoryForm({
    required this.scope,
    required this.ref,
    required this.inventories,
    required this.flocks,
    required this.zones,
    this.initialTargetType,
    this.initialTargetId,
  });
  final RanchScope scope;
  final WidgetRef ref;
  final List<Map<String, dynamic>> inventories, flocks, zones;
  final String? initialTargetType;
  final String? initialTargetId;
  @override
  State<_InventoryForm> createState() => _InventoryFormState();
}

class _InventoryFormState extends State<_InventoryForm> {
  String? _category = 'LIVESTOCK_TREATMENT';
  String? _inventoryId;
  String? _targetId;
  late String _targetType;
  DateTime _date = DateTime.now();
  MoxtonMorphStage _stage = MoxtonMorphStage.entry;
  String? _validationError;
  bool _submitting = false;
  final _quantity = TextEditingController();

  @override
  void initState() {
    super.initState();
    _targetType = widget.initialTargetType == 'ZONE' ? 'ZONE' : 'FLOCK';
    _targetId = widget.initialTargetId;
  }

  @override
  void dispose() {
    _quantity.dispose();
    super.dispose();
  }

  String _isoDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  void _continueToConfirm(
    RanchStrings strings,
    Map<String, dynamic>? selected,
  ) {
    if (selected == null) {
      setState(() => _validationError = strings.text('inventorySelectItem'));
      return;
    }
    if (_targetId == null) {
      setState(() => _validationError = strings.text('inventorySelectTarget'));
      return;
    }
    final parsed = num.tryParse(_quantity.text.trim());
    if (parsed == null || parsed <= 0 || !parsed.isFinite) {
      setState(
        () => _validationError = strings.text('inventoryInvalidQuantity'),
      );
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _validationError = null;
      _stage = MoxtonMorphStage.confirm;
    });
  }

  Future<void> _submitApplication() async {
    if (_submitting || _inventoryId == null || _targetId == null) return;
    final parsed = num.tryParse(_quantity.text.trim());
    if (parsed == null || parsed <= 0 || !parsed.isFinite) {
      setState(() {
        _stage = MoxtonMorphStage.entry;
        _validationError = RanchStrings.of(
          context,
        ).text('inventoryInvalidQuantity');
      });
      return;
    }
    setState(() => _submitting = true);
    try {
      final uuid = newFieldUuid();
      final day = _isoDate(_date);
      final payload = <String, dynamic>{
        'operation': 'inventory_apply',
        'client_uuid': uuid,
        'target_type': _targetType,
        'target_id': _targetId,
        'applied_date': day,
        'quantity_used': parsed,
      };
      await widget.ref
          .read(ranchDatabaseProvider)
          .queueFieldMutation(
            widget.scope,
            mutationId: newFieldUuid(),
            kind: 'livestock_movement',
            targetId: _inventoryId!,
            clientUuid: uuid,
            payload: payload,
          );
      await widget.ref.read(ranchFieldMutationSyncProvider).sync(widget.scope);
      final queued =
          (await widget.ref
                  .read(ranchDatabaseProvider)
                  .fieldMutationHistory(widget.scope))
              .where((item) => item.clientUuid == uuid)
              .firstOrNull;
      if (mounted) {
        final strings = RanchStrings.of(context);
        final conflict = queued?.errorCode == 'INSUFFICIENT_STOCK';
        showMoxtonToast(
          context,
          strings.text(
            conflict ? 'inventoryInsufficientStock' : 'inventorySavedOffline',
          ),
          type: conflict ? MoxtonToastType.error : MoxtonToastType.success,
        );
        Navigator.pop(context);
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    String tr(String key, [Map<String, Object> args = const {}]) =>
        strings.text(key, args);
    final items = widget.inventories
        .where((v) => v['category'] == _category && v['is_active'] != false)
        .toList();
    if (!items.any((v) => v['id'] == _inventoryId)) _inventoryId = null;
    final selected = items.where((v) => v['id'] == _inventoryId).firstOrNull;
    final targets = _targetType == 'FLOCK' ? widget.flocks : widget.zones;
    if (!targets.any((v) => v['id'] == _targetId)) _targetId = null;
    final selectedTarget = targets
        .where((v) => v['id'] == _targetId)
        .firstOrNull;
    final locale = Localizations.localeOf(context);
    String dateText(DateTime date) => locale.languageCode == 'zh'
        ? _isoDate(date)
        : '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

    final unit = (selected?['unit'] as String?) ?? '';
    final remaining = (selected?['remaining_qty'] as num?)?.toDouble() ?? 0.0;
    final qtyParsed = double.tryParse(_quantity.text.trim());
    final qtyDisplay = qtyParsed != null && qtyParsed > 0
        ? _quantity.text.trim()
        : '0';
    final exceedsStock =
        selected != null && qtyParsed != null && qtyParsed > remaining;
    final whpDays = (selected?['meat_whp_days'] as num?)?.toInt() ?? 0;
    final esiDays = (selected?['esi_days'] as num?)?.toInt() ?? 0;
    final hasWithholding =
        _category == 'LIVESTOCK_TREATMENT' && (whpDays > 0 || esiDays > 0);
    final maxWhp = whpDays >= esiDays ? whpDays : esiDays;
    final clearDate = _date.add(Duration(days: maxWhp));
    final clearDateFormatted = formatWithholdingDate(
      context,
      _isoDate(clearDate),
    );
    final canSeeSensitive =
        ((widget.ref
                    .read(activeRanchMembershipProvider)
                    ?.effectivePerms['finance']
                as Map?)?['sensitive']
            as bool?) ==
        true;
    final costPerUnit = (selected?['cost_per_unit'] as num?)?.toDouble();

    final subtitleParts = <String>[
      if (selected != null) '${selected['name'] ?? ''}',
      if (selectedTarget != null) '${selectedTarget['name'] ?? ''}',
    ];

    return MoxtonValueConfirmMorph(
      stage: _stage,
      showAnchorInEntry: false,
      anchorLabel: tr('inventoryQuantity'),
      anchorValue: qtyDisplay,
      anchorUnit: unit.isNotEmpty ? unit : null,
      anchorSubtitle: subtitleParts.isNotEmpty
          ? subtitleParts.join(' · ')
          : tr('inventoryTitle'),
      anchorHighlightColor: hasWithholding ? MoxtonColors.error : null,
      anchorBadge: hasWithholding
          ? MoxtonStatusBadge(
              label: tr('withholdingBadge', {'date': clearDateFormatted}),
              color: MoxtonColors.error,
              icon: Icons.warning_amber_rounded,
            )
          : null,
      validationError: _validationError,
      destructiveConfirm: hasWithholding,
      loading: _submitting,
      continueLabel: tr('inventoryReviewApply'),
      confirmLabel: tr('inventoryConfirmApply'),
      onContinue: () => _continueToConfirm(strings, selected),
      onBack: () => setState(() => _stage = MoxtonMorphStage.entry),
      onConfirm: _submitApplication,
      entryChild: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: 'LIVESTOCK_TREATMENT',
                label: Text(
                  tr('inventoryMedicine'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ButtonSegment(
                value: 'FEED',
                label: Text(
                  tr('inventoryFeed'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
            selected: {_category!},
            onSelectionChanged: (value) => setState(() {
              _category = value.first;
              _inventoryId = null;
              _validationError = null;
            }),
          ),
          const SizedBox(height: MoxtonSpacing.tight),
          MoxtonSelectField<String>(
            label: tr(
              _category == 'FEED'
                  ? 'inventoryChooseFeed'
                  : 'inventoryChooseMedicine',
            ),
            value: _inventoryId,
            items: [for (final item in items) item['id'] as String],
            itemLabel: (id) =>
                items.where((v) => v['id'] == id).firstOrNull?['name']
                    as String? ??
                '',
            onChanged: (value) => setState(() {
              _inventoryId = value;
              _validationError = null;
            }),
          ),
          if (selected != null) ...[
            const SizedBox(height: MoxtonSpacing.tight),
            MoxtonCard(
              borderRadius: MoxtonRadius.control,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${tr('inventoryRemaining')}: ${selected['remaining_qty'] ?? 0} $unit',
                    style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: MoxtonColors.textPrimary,
                      fontFeatures: MoxtonType.figures,
                    ),
                  ),
                  const SizedBox(height: MoxtonSpacing.inline),
                  Text(
                    tr('inventoryWithholding', {
                      'days': whpDays,
                      'esi': esiDays,
                    }),
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: hasWithholding
                          ? MoxtonColors.error
                          : MoxtonColors.textSecondary,
                      fontFeatures: MoxtonType.figures,
                    ),
                  ),
                  if (canSeeSensitive && costPerUnit != null) ...[
                    const SizedBox(height: MoxtonSpacing.inline),
                    Text(
                      '${tr('inventoryCost')}: ${unit.isNotEmpty ? tr('inventoryCostPerUnit', {'price': '${selected['cost_per_unit']}', 'unit': unit}) : '\$${selected['cost_per_unit']}'}',
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        fontFeatures: MoxtonType.figures,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          const SizedBox(height: MoxtonSpacing.tight),
          SegmentedButton<String>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: 'FLOCK',
                label: Text(
                  tr('livestock'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              ButtonSegment(
                value: 'ZONE',
                label: Text(
                  tr('zone'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
            selected: {_targetType},
            onSelectionChanged: (value) => setState(() {
              _targetType = value.first;
              _targetId = null;
              _validationError = null;
            }),
          ),
          const SizedBox(height: MoxtonSpacing.tight),
          MoxtonSelectField<String>(
            label: tr(
              _targetType == 'ZONE'
                  ? 'inventoryTargetZone'
                  : 'inventoryTargetFlock',
            ),
            value: _targetId,
            items: [for (final item in targets) item['id'] as String],
            itemLabel: (id) =>
                targets.where((v) => v['id'] == id).firstOrNull?['name']
                    as String? ??
                '',
            onChanged: (value) => setState(() {
              _targetId = value;
              _validationError = null;
            }),
          ),
          const SizedBox(height: MoxtonSpacing.tight),
          TextField(
            controller: _quantity,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            style: Theme.of(
              context,
            ).textTheme.bodyLarge?.copyWith(fontFeatures: MoxtonType.figures),
            onChanged: (_) => setState(() => _validationError = null),
            decoration: InputDecoration(
              labelText: tr('inventoryQuantity'),
              suffixText: unit.isNotEmpty ? unit : null,
            ),
          ),
          if (exceedsStock) ...[
            const SizedBox(height: MoxtonSpacing.iconGap),
            MoxtonInlineAlert(
              type: MoxtonAlertType.warning,
              message: tr('inventoryExceedsStockWarning', {
                'remaining': remaining.toStringAsFixed(1),
                'unit': unit,
              }),
            ),
          ],
          const SizedBox(height: MoxtonSpacing.tight),
          OutlinedButton.icon(
            onPressed: () async {
              final value = await showMoxtonDatePicker(
                context,
                initialDate: _date,
                firstDate: DateTime(2000),
                lastDate: DateTime(2100),
              );
              if (value != null) setState(() => _date = value);
            },
            icon: const Icon(Icons.calendar_today_outlined),
            label: Text('${tr('inventoryDate')}: ${dateText(_date)}'),
          ),
        ],
      ),
      confirmBanner: hasWithholding
          ? MoxtonInlineAlert(
              type: MoxtonAlertType.error,
              message: tr('inventoryWithholdingEnd', {
                'date': clearDateFormatted,
              }),
              description: tr('inventoryWithholdingConfirmHint', {
                'days': whpDays,
                'esi': esiDays,
              }),
            )
          : exceedsStock
          ? MoxtonInlineAlert(
              type: MoxtonAlertType.warning,
              message: tr('inventoryExceedsStockWarning', {
                'remaining': remaining.toStringAsFixed(1),
                'unit': unit,
              }),
            )
          : null,
      confirmRows: [
        MoxtonConfirmSummaryRow(
          label: tr('inventoryTitle'),
          value: '${selected?['name'] ?? ''}',
          icon: _category == 'LIVESTOCK_TREATMENT'
              ? Icons.medication_outlined
              : Icons.grass_outlined,
        ),
        MoxtonConfirmSummaryRow(
          label: tr('inventoryTarget'),
          value: '${selectedTarget?['name'] ?? ''}',
          icon: _targetType == 'FLOCK'
              ? Icons.pets_outlined
              : Icons.place_outlined,
        ),
        MoxtonConfirmSummaryRow(
          label: tr('inventoryQuantity'),
          value: '$qtyDisplay ${unit.trim()}'.trim(),
        ),
        MoxtonConfirmSummaryRow(
          label: tr('inventoryRemainingAfter'),
          value: '${(remaining - (qtyParsed ?? 0)).toStringAsFixed(2)} $unit'
              .trim(),
          valueColor: exceedsStock ? MoxtonColors.error : null,
        ),
        MoxtonConfirmSummaryRow(
          label: tr('inventoryDate'),
          value: dateText(_date),
        ),
        if (hasWithholding)
          MoxtonConfirmSummaryRow(
            label: tr('withholdingBadge', {'date': clearDateFormatted}),
            value: tr('inventoryWithholding', {
              'days': whpDays,
              'esi': esiDays,
            }),
            valueColor: MoxtonColors.error,
            icon: Icons.warning_amber_rounded,
          ),
        if (canSeeSensitive && costPerUnit != null && qtyParsed != null)
          MoxtonConfirmSummaryRow(
            label: tr('inventoryCost'),
            value: '\$${(costPerUnit * qtyParsed).toStringAsFixed(2)}',
          ),
      ],
    );
  }
}

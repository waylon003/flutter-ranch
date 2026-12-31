import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'field_mutation_feedback.dart';
import 'field_mutation_sync.dart';
import 'field_photo.dart';
import 'ranch_database_provider.dart';
import 'zone_repository.dart';

const inventoryCategories = <String>[
  'LIVESTOCK_TREATMENT',
  'FEED',
  'PADDOCK_INPUT',
];

// 首项为该分类的默认计量单位，提交时保留标准大小写。
const _inventoryUnits = <String, List<String>>{
  'LIVESTOCK_TREATMENT': ['mL', 'L', 'dose', 'g'],
  'FEED': ['kg', 't', 'bale', 'bag', 'block'],
  'PADDOCK_INPUT': ['L', 'mL', 'kg', 't', 'bag'],
};

/// 与固定资产及后端 `POST /ranches/:id/inventories`（asset:admin）保持一致的库存创建权限判定。
bool canCreateInventory(RanchMembership? member, [RanchScope? scope]) =>
    member != null &&
    (scope == null || member.id == scope.ranchId) &&
    ((member.effectivePerms['asset'] as Map?)?['level'] as String?) == 'admin';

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

/// 农资 / 兽药施用登记独立全屏页，保留库存余量、停药期警告卡、二次核对确认流及在线快速补录入口。
class InventoryApplicationPage extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    return Scaffold(
      backgroundColor: MoxtonColors.canvas,
      appBar: AppBar(title: Text(strings.text('inventoryTitle'))),
      body: SafeArea(
        top: false,
        child: _InventoryForm(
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
}

String _isoDateString(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String _formatLocalizedDate(BuildContext context, DateTime date) =>
    Localizations.localeOf(context).languageCode == 'zh'
    ? _isoDateString(date)
    : '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

String _categoryLabelKey(String category) => switch (category) {
  'FEED' => 'inventoryFeed',
  'PADDOCK_INPUT' => 'inventoryPaddockInput',
  _ => 'inventoryMedicine',
};

String _categoryChooseKey(String category) => switch (category) {
  'FEED' => 'inventoryChooseFeed',
  'PADDOCK_INPUT' => 'inventoryChoosePaddockInput',
  _ => 'inventoryChooseMedicine',
};

IconData _categoryIcon(String category) => switch (category) {
  'FEED' => Icons.grass_outlined,
  'PADDOCK_INPUT' => Icons.eco_outlined,
  _ => Icons.medication_outlined,
};

class _InventoryForm extends ConsumerStatefulWidget {
  const _InventoryForm({
    required this.scope,
    required this.inventories,
    required this.flocks,
    required this.zones,
    this.initialTargetType,
    this.initialTargetId,
  });
  final RanchScope scope;
  final List<Map<String, dynamic>> inventories, flocks, zones;
  final String? initialTargetType;
  final String? initialTargetId;
  @override
  ConsumerState<_InventoryForm> createState() => _InventoryFormState();
}

class _InventoryFormState extends ConsumerState<_InventoryForm> {
  late List<Map<String, dynamic>> _inventories;
  String _category = 'LIVESTOCK_TREATMENT';
  String? _inventoryId;
  String? _targetId;
  late String _targetType;
  DateTime _date = DateTime.now();
  MoxtonMorphStage _stage = MoxtonMorphStage.entry;
  String? _validationError;
  bool _submitting = false;
  final _quantity = TextEditingController();
  final _notes = TextEditingController();
  final _topToast = MoxtonTopToastController();
  bool _notesExpanded = false;

  @override
  void initState() {
    super.initState();
    _inventories = List<Map<String, dynamic>>.of(widget.inventories);
    _targetType = widget.initialTargetType == 'ZONE' ? 'ZONE' : 'FLOCK';
    _targetId = widget.initialTargetId;
  }

  @override
  void didUpdateWidget(covariant _InventoryForm oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.inventories != widget.inventories) {
      _inventories = List<Map<String, dynamic>>.of(widget.inventories);
    }
  }

  @override
  void dispose() {
    _quantity.dispose();
    _notes.dispose();
    _topToast.dispose();
    super.dispose();
  }

  Future<void> _openQuickAdd() async {
    final member = ref.read(activeRanchMembershipProvider);
    if (!canCreateInventory(member, widget.scope)) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final created = await _showQuickCreateInventorySheet(
      context,
      scope: widget.scope,
      initialCategory: _category,
    );
    if (created == null || !mounted) return;
    final createdId = created['id'] as String?;
    if (createdId == null || createdId.isEmpty) return;
    final createdCategory = created['category'] as String?;
    final nextInventories = <Map<String, dynamic>>[
      created,
      ..._inventories.where((v) => v['id'] != createdId),
    ];
    setState(() {
      _inventories = nextInventories;
      if (createdCategory != null &&
          inventoryCategories.contains(createdCategory)) {
        _category = createdCategory;
      }
      _inventoryId = createdId;
      _validationError = null;
    });
    try {
      await ref
          .read(ranchDatabaseProvider)
          .putCloudCache(widget.scope, 'cloud:inventories', nextInventories);
    } on Object {
      // 本地缓存写回异常不影响服务端已创建并自动选中的农资项。
    }
    if (mounted) {
      _topToast.show(
        RanchStrings.of(context).text('inventoryQuickCreated'),
        type: MoxtonToastType.success,
      );
    }
  }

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
      final day = _isoDateString(_date);
      final notes = _notes.text.trim();
      final payload = <String, dynamic>{
        'operation': 'inventory_apply',
        'client_uuid': uuid,
        'target_type': _targetType,
        'target_id': _targetId,
        'applied_date': day,
        'quantity_used': parsed,
        if (notes.isNotEmpty) 'notes': notes,
      };
      final result = await ref
          .read(ranchFieldMutationSyncProvider)
          .submit(
            widget.scope,
            kind: 'livestock_movement',
            targetId: _inventoryId!,
            clientUuid: uuid,
            payload: payload,
          );
      if (mounted) {
        showFieldMutationToast(context, result);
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
    final member = ref.watch(activeRanchMembershipProvider);
    final canQuickAdd = canCreateInventory(member, widget.scope);

    final items = _inventories
        .where((v) => v['category'] == _category && v['is_active'] != false)
        .toList();
    if (!items.any((v) => v['id'] == _inventoryId)) _inventoryId = null;
    final selected = items.where((v) => v['id'] == _inventoryId).firstOrNull;
    final targets = _targetType == 'FLOCK' ? widget.flocks : widget.zones;
    if (!targets.any((v) => v['id'] == _targetId)) _targetId = null;
    final selectedTarget = targets
        .where((v) => v['id'] == _targetId)
        .firstOrNull;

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
      _isoDateString(clearDate),
    );
    final canSeeSensitive =
        ((member?.effectivePerms['finance'] as Map?)?['sensitive'] as bool?) ==
        true;
    final costPerUnit = (selected?['cost_per_unit'] as num?)?.toDouble();
    final trimmedNotes = _notes.text.trim();

    final subtitleParts = <String>[
      if (selected != null) '${selected['name'] ?? ''}',
      if (selectedTarget != null) '${selectedTarget['name'] ?? ''}',
    ];

    final inventorySelector = MoxtonSelectField<String>(
      key: const ValueKey('inventory-item-select'),
      label: tr(_categoryChooseKey(_category)),
      value: _inventoryId,
      items: [for (final item in items) item['id'] as String],
      itemLabel: (id) =>
          items.where((v) => v['id'] == id).firstOrNull?['name'] as String? ??
          '',
      onChanged: (value) => setState(() {
        _inventoryId = value;
        _validationError = null;
      }),
    );

    return MoxtonTopToastHost(
      controller: _topToast,
      child: SingleChildScrollView(
        padding: MoxtonSpacing.pageInsets(context),
        child: MoxtonValueConfirmMorph(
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
              MoxtonEdgeFadeScroll(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsetsDirectional.only(
                    end: MoxtonSpacing.regular,
                  ),
                  child: Row(
                    children: [
                      for (final category in inventoryCategories)
                        Padding(
                          padding: const EdgeInsetsDirectional.only(
                            end: MoxtonSpacing.iconGap,
                          ),
                          child: MoxtonZoneTab(
                            key: ValueKey('inventory-category-$category'),
                            icon: _categoryIcon(category),
                            label: tr(_categoryLabelKey(category)),
                            selected: _category == category,
                            onTap: () => setState(() {
                              _category = category;
                              _inventoryId = null;
                              _validationError = null;
                            }),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              if (!canQuickAdd)
                inventorySelector
              else
                LayoutBuilder(
                  builder: (context, constraints) {
                    final quickAddBtn = OutlinedButton.icon(
                      key: const ValueKey('inventory-quick-add-btn'),
                      onPressed: _openQuickAdd,
                      icon: const Icon(Icons.add, size: MoxtonIconSize.small),
                      label: Text(
                        tr('inventoryQuickAdd'),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                    final stacked =
                        constraints.maxWidth < 340 ||
                        MediaQuery.textScalerOf(context).scale(15) > 18;
                    if (stacked) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          inventorySelector,
                          const SizedBox(height: MoxtonSpacing.iconGap),
                          Align(
                            alignment: AlignmentDirectional.centerEnd,
                            child: quickAddBtn,
                          ),
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: inventorySelector),
                        const SizedBox(width: MoxtonSpacing.iconGap),
                        Padding(
                          padding: const EdgeInsets.only(top: 4),
                          child: quickAddBtn,
                        ),
                      ],
                    );
                  },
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
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(fontFeatures: MoxtonType.figures),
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
                key: const ValueKey('inventory-target-select'),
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
                key: const ValueKey('inventory-quantity-field'),
                controller: _quantity,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                style: Theme.of(context).textTheme.bodyLarge?.copyWith(
                  fontFeatures: MoxtonType.figures,
                ),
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
                label: Text(
                  '${tr('inventoryDate')}: ${_formatLocalizedDate(context, _date)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              if (_notesExpanded || _notes.text.isNotEmpty)
                TextField(
                  key: const ValueKey('inventory-notes-field'),
                  controller: _notes,
                  autofocus: _notesExpanded && _notes.text.isEmpty,
                  maxLength: 255,
                  minLines: 1,
                  maxLines: 3,
                  decoration: InputDecoration(
                    labelText: tr('inventoryNotes'),
                    counterText: '',
                  ),
                )
              else
                OutlinedButton.icon(
                  key: const ValueKey('inventory-notes-trigger'),
                  onPressed: () => setState(() => _notesExpanded = true),
                  icon: const Icon(Icons.notes_outlined),
                  label: Text(
                    tr('inventoryNotes'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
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
              icon: _categoryIcon(_category),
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
              value:
                  '${(remaining - (qtyParsed ?? 0)).toStringAsFixed(2)} $unit'
                      .trim(),
              valueColor: exceedsStock ? MoxtonColors.error : null,
            ),
            MoxtonConfirmSummaryRow(
              label: tr('inventoryDate'),
              value: _formatLocalizedDate(context, _date),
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
            if (trimmedNotes.isNotEmpty)
              MoxtonConfirmSummaryRow(
                label: tr('inventoryNotes'),
                value: trimmedNotes,
              ),
          ],
        ),
      ),
    );
  }
}

typedef _QuickInventoryFooterState = ({bool saving, String? error});

Future<Map<String, dynamic>?> _showQuickCreateInventorySheet(
  BuildContext context, {
  required RanchScope scope,
  required String initialCategory,
}) async {
  final formKey = GlobalKey<_QuickCreateInventorySheetState>();
  final footerState = ValueNotifier<_QuickInventoryFooterState>((
    saving: false,
    error: null,
  ));
  try {
    return await showMoxtonSheet<Map<String, dynamic>>(
      context,
      (_) => _QuickCreateInventorySheet(
        key: formKey,
        scope: scope,
        initialCategory: initialCategory,
        footerNotifier: footerState,
      ),
      title: RanchStrings.of(context).text('inventoryQuickAddTitle'),
      footer: (sheet) => Consumer(
        builder: (context, ref, _) {
          final allowed = canCreateInventory(
            ref.watch(activeRanchMembershipProvider),
            scope,
          );
          if (!allowed) return const SizedBox.shrink();
          final tr = RanchStrings.of(context).text;
          return ValueListenableBuilder<_QuickInventoryFooterState>(
            valueListenable: footerState,
            builder: (context, state, _) => Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (state.error != null) ...[
                  MoxtonInlineAlert(
                    type: MoxtonAlertType.error,
                    message: tr(state.error!),
                  ),
                  const SizedBox(height: MoxtonSpacing.iconGap),
                ],
                FilledButton(
                  key: const ValueKey('quick-inv-submit-btn'),
                  onPressed: state.saving
                      ? null
                      : () => formKey.currentState?.submit(),
                  child: state.saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(
                          tr('inventoryQuickSave'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  } finally {
    footerState.dispose();
  }
}

class _QuickCreateInventorySheet extends ConsumerStatefulWidget {
  const _QuickCreateInventorySheet({
    required this.scope,
    required this.initialCategory,
    required this.footerNotifier,
    super.key,
  });

  final RanchScope scope;
  final String initialCategory;
  final ValueNotifier<_QuickInventoryFooterState> footerNotifier;

  @override
  ConsumerState<_QuickCreateInventorySheet> createState() =>
      _QuickCreateInventorySheetState();
}

class _QuickCreateInventorySheetState
    extends ConsumerState<_QuickCreateInventorySheet> {
  late String _category;
  final _name = TextEditingController();
  final _batchNo = TextEditingController();
  final _unit = TextEditingController();
  final _remainingQty = TextEditingController();
  final _whpDays = TextEditingController();
  final _esiDays = TextEditingController();
  final _costPerUnit = TextEditingController();
  DateTime? _expiryDate;
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _category = inventoryCategories.contains(widget.initialCategory)
        ? widget.initialCategory
        : 'LIVESTOCK_TREATMENT';
    _unit.text = _inventoryUnits[_category]!.first;
  }

  @override
  void dispose() {
    _name.dispose();
    _batchNo.dispose();
    _unit.dispose();
    _remainingQty.dispose();
    _whpDays.dispose();
    _esiDays.dispose();
    _costPerUnit.dispose();
    super.dispose();
  }

  void _syncFooter() {
    widget.footerNotifier.value = (saving: _saving, error: _error);
  }

  void _setError(String? key) {
    setState(() => _error = key);
    _syncFooter();
  }

  Future<void> submit() async {
    if (_saving) return;
    final member = ref.read(activeRanchMembershipProvider);
    if (!canCreateInventory(member, widget.scope)) {
      _setError('permissionDenied');
      return;
    }
    if (ref.read(ranchInternetProvider).valueOrNull == false) {
      _setError('inventoryQuickOfflineNotice');
      return;
    }

    final name = _name.text.trim();
    if (name.isEmpty) {
      _setError('inventoryQuickNameRequired');
      return;
    }
    final unit = _unit.text.trim();
    if (unit.isEmpty) {
      _setError('inventoryQuickUnitRequired');
      return;
    }
    final remaining = num.tryParse(_remainingQty.text.trim());
    if (remaining == null || remaining < 0 || !remaining.isFinite) {
      _setError('inventoryQuickRemainingInvalid');
      return;
    }
    final rawWhp = _whpDays.text.trim();
    final whp = rawWhp.isEmpty ? 0 : int.tryParse(rawWhp);
    if (whp == null || whp < 0) {
      _setError('inventoryQuickWhpInvalid');
      return;
    }
    final rawEsi = _esiDays.text.trim();
    final esi = rawEsi.isEmpty ? 0 : int.tryParse(rawEsi);
    if (esi == null || esi < 0) {
      _setError('inventoryQuickEsiInvalid');
      return;
    }
    final rawCost = _costPerUnit.text.trim();
    num? cost;
    if (rawCost.isNotEmpty) {
      cost = num.tryParse(rawCost);
      if (cost == null || cost < 0 || !cost.isFinite) {
        _setError('inventoryQuickCostInvalid');
        return;
      }
    }

    final batchNo = _batchNo.text.trim();
    final body = <String, dynamic>{
      'category': _category,
      'name': name,
      if (batchNo.isNotEmpty) 'batch_no': batchNo,
      if (_expiryDate != null) 'expiry_date': _isoDateString(_expiryDate!),
      'unit': unit,
      'remaining_qty': remaining,
      'meat_whp_days': whp,
      'esi_days': esi,
      'cost_per_unit': ?cost,
    };

    FocusManager.instance.primaryFocus?.unfocus();
    setState(() {
      _saving = true;
      _error = null;
    });
    _syncFooter();
    try {
      final response = await ref
          .read(cloudHttpClientProvider)
          .request(
            'POST',
            '/ranches/${Uri.encodeComponent(widget.scope.ranchId)}/inventories',
            scope: widget.scope,
            body: body,
          );
      if (!mounted) return;
      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (decoded is! Map ||
          decoded['id'] is! String ||
          (decoded['id'] as String).isEmpty) {
        setState(() {
          _saving = false;
          _error = 'inventoryQuickSaveError';
        });
        _syncFooter();
        return;
      }
      Navigator.of(context).pop(decoded.cast<String, dynamic>());
    } on Object catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = switch (error) {
          RanchFailure(kind: FailureKind.forbidden) => 'permissionDenied',
          RanchFailure(kind: FailureKind.validation) => 'failureValidation',
          RanchFailure(kind: FailureKind.conflict) => 'failureConflict',
          RanchFailure(kind: FailureKind.network) => 'inventoryQuickSaveError',
          _ => 'inventoryQuickSaveError',
        };
      });
      _syncFooter();
    }
  }

  @override
  Widget build(BuildContext context) {
    final tr = RanchStrings.of(context).text;
    final member = ref.watch(activeRanchMembershipProvider);
    if (!canCreateInventory(member, widget.scope)) {
      return Text(tr('permissionDenied'));
    }
    final isOffline = ref.watch(ranchInternetProvider).valueOrNull == false;
    const gap = SizedBox(height: MoxtonSpacing.tight);
    const decimal = TextInputType.numberWithOptions(decimal: true);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (isOffline) ...[
          MoxtonInlineAlert(
            type: MoxtonAlertType.warning,
            message: tr('inventoryQuickOfflineNotice'),
          ),
          gap,
        ],
        MoxtonEdgeFadeScroll(
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsetsDirectional.only(
              end: MoxtonSpacing.regular,
            ),
            child: Row(
              children: [
                for (final category in inventoryCategories)
                  Padding(
                    padding: const EdgeInsetsDirectional.only(
                      end: MoxtonSpacing.iconGap,
                    ),
                    child: MoxtonZoneTab(
                      key: ValueKey('quick-inv-cat-$category'),
                      icon: _categoryIcon(category),
                      label: tr(_categoryLabelKey(category)),
                      selected: _category == category,
                      onTap: _saving
                          ? () {}
                          : () => setState(() {
                              if (category == _category) return;
                              final current = _unit.text.trim();
                              if (current.isEmpty ||
                                  current ==
                                      _inventoryUnits[_category]!.first) {
                                _unit.text = _inventoryUnits[category]!.first;
                              }
                              _category = category;
                              _error = null;
                              _syncFooter();
                            }),
                    ),
                  ),
              ],
            ),
          ),
        ),
        gap,
        TextFormField(
          key: const ValueKey('quick-inv-name'),
          controller: _name,
          enabled: !_saving,
          maxLength: 120,
          decoration: InputDecoration(
            labelText: tr('inventoryQuickName'),
            counterText: '',
          ),
          onChanged: (_) {
            if (_error != null) _setError(null);
          },
        ),
        gap,
        TextFormField(
          key: const ValueKey('quick-inv-unit'),
          controller: _unit,
          enabled: !_saving,
          maxLength: 16,
          decoration: InputDecoration(
            labelText: tr('inventoryQuickUnit'),
            hintText: tr('inventoryQuickUnitHint'),
            counterText: '',
          ),
          onChanged: (_) {
            if (_error != null) _setError(null);
          },
        ),
        const SizedBox(height: MoxtonSpacing.inline),
        ValueListenableBuilder<TextEditingValue>(
          valueListenable: _unit,
          builder: (context, value, _) => Wrap(
            spacing: MoxtonSpacing.iconGap,
            runSpacing: MoxtonSpacing.inline,
            children: [
              for (final unit in _inventoryUnits[_category]!)
                ChoiceChip(
                  key: ValueKey('quick-inv-unit-$unit'),
                  label: ConstrainedBox(
                    constraints: const BoxConstraints(
                      minWidth: MoxtonSpacing.regular,
                    ),
                    child: Text(unit, textAlign: TextAlign.center),
                  ),
                  selected: value.text.trim() == unit,
                  showCheckmark: false,
                  materialTapTargetSize: MaterialTapTargetSize.padded,
                  onSelected: _saving
                      ? null
                      : (_) {
                          _unit.text = unit;
                          if (_error != null) _setError(null);
                        },
                ),
            ],
          ),
        ),
        gap,
        TextFormField(
          key: const ValueKey('quick-inv-remaining'),
          controller: _remainingQty,
          enabled: !_saving,
          keyboardType: decimal,
          style: Theme.of(
            context,
          ).textTheme.bodyLarge?.copyWith(fontFeatures: MoxtonType.figures),
          decoration: InputDecoration(
            labelText: tr('inventoryQuickRemainingQty'),
          ),
          onChanged: (_) {
            if (_error != null) _setError(null);
          },
        ),
        gap,
        TextFormField(
          key: const ValueKey('quick-inv-batch'),
          controller: _batchNo,
          enabled: !_saving,
          maxLength: 64,
          decoration: InputDecoration(
            labelText: tr('inventoryQuickBatchNo'),
            counterText: '',
          ),
        ),
        gap,
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                key: const ValueKey('quick-inv-expiry'),
                onPressed: _saving
                    ? null
                    : () async {
                        final picked = await showMoxtonDatePicker(
                          context,
                          initialDate: _expiryDate ?? DateTime.now(),
                          firstDate: DateTime(2000),
                          lastDate: DateTime(2100),
                        );
                        if (picked != null && mounted) {
                          setState(() => _expiryDate = picked);
                        }
                      },
                icon: const Icon(Icons.event_outlined),
                label: Text(
                  _expiryDate == null
                      ? tr('inventoryQuickExpiryDate')
                      : '${tr('inventoryQuickExpiryDate')}: ${_formatLocalizedDate(context, _expiryDate!)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ),
            if (_expiryDate != null) ...[
              const SizedBox(width: MoxtonSpacing.iconGap),
              IconButton(
                tooltip: tr('taskClearDate'),
                onPressed: _saving
                    ? null
                    : () => setState(() => _expiryDate = null),
                icon: const Icon(Icons.close_rounded),
              ),
            ],
          ],
        ),
        gap,
        TextFormField(
          key: const ValueKey('quick-inv-whp'),
          controller: _whpDays,
          enabled: !_saving,
          keyboardType: TextInputType.number,
          style: Theme.of(
            context,
          ).textTheme.bodyLarge?.copyWith(fontFeatures: MoxtonType.figures),
          decoration: InputDecoration(labelText: tr('inventoryQuickWhpDays')),
          onChanged: (_) {
            if (_error != null) _setError(null);
          },
        ),
        gap,
        TextFormField(
          key: const ValueKey('quick-inv-esi'),
          controller: _esiDays,
          enabled: !_saving,
          keyboardType: TextInputType.number,
          style: Theme.of(
            context,
          ).textTheme.bodyLarge?.copyWith(fontFeatures: MoxtonType.figures),
          decoration: InputDecoration(labelText: tr('inventoryQuickEsiDays')),
          onChanged: (_) {
            if (_error != null) _setError(null);
          },
        ),
        gap,
        TextFormField(
          key: const ValueKey('quick-inv-cost'),
          controller: _costPerUnit,
          enabled: !_saving,
          keyboardType: decimal,
          style: Theme.of(
            context,
          ).textTheme.bodyLarge?.copyWith(fontFeatures: MoxtonType.figures),
          decoration: InputDecoration(
            labelText: tr('inventoryQuickCostPerUnit'),
          ),
          onChanged: (_) {
            if (_error != null) _setError(null);
          },
        ),
      ],
    );
  }
}

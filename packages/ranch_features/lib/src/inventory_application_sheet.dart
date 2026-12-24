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
  RanchScope scope,
) async {
  final client = ref.read(cloudHttpClientProvider);
  final root = '/ranches/${Uri.encodeComponent(scope.ranchId)}';
  List<Map<String, dynamic>> inventories = [];
  List<Map<String, dynamic>> flocks = [];
  List<Map<String, dynamic>> zones = [];
  try {
    inventories =
        (jsonDecode(
                  (await client.requestV2(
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
  final strings = RanchStrings.of(context);
  String tr(String key, [Map<String, Object> args = const {}]) =>
      strings.text(key, args);
  await showMoxtonSheet<void>(
    context,
    (sheet) => _InventoryForm(
      scope: scope,
      ref: ref,
      inventories: inventories,
      flocks: flocks,
      zones: zones,
    ),
    title: tr('inventoryTitle'),
  );
}

class _InventoryForm extends StatefulWidget {
  const _InventoryForm({
    required this.scope,
    required this.ref,
    required this.inventories,
    required this.flocks,
    required this.zones,
  });
  final RanchScope scope;
  final WidgetRef ref;
  final List<Map<String, dynamic>> inventories, flocks, zones;
  @override
  State<_InventoryForm> createState() => _InventoryFormState();
}

class _InventoryFormState extends State<_InventoryForm> {
  String? _category = 'LIVESTOCK_TREATMENT';
  String? _inventoryId;
  String? _targetId;
  String _targetType = 'FLOCK';
  DateTime _date = DateTime.now();
  final _quantity = TextEditingController();
  @override
  void dispose() {
    _quantity.dispose();
    super.dispose();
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
    final locale = Localizations.localeOf(context);
    String dateText(DateTime date) => locale.languageCode == 'zh'
        ? '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}'
        : '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<String>(
          segments: [
            ButtonSegment(
              value: 'LIVESTOCK_TREATMENT',
              label: Text(tr('inventoryMedicine')),
            ),
            ButtonSegment(value: 'FEED', label: Text(tr('inventoryFeed'))),
          ],
          selected: {_category!},
          onSelectionChanged: (value) => setState(() {
            _category = value.first;
            _inventoryId = null;
          }),
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        DropdownButtonFormField<String>(
          initialValue: _inventoryId,
          isExpanded: true,
          decoration: InputDecoration(labelText: tr('inventoryTitle')),
          items: [
            for (final item in items)
              DropdownMenuItem(
                value: item['id'] as String,
                child: Text(
                  item['name'] as String? ?? '',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (value) => setState(() => _inventoryId = value),
        ),
        if (selected != null) ...[
          const SizedBox(height: MoxtonSpacing.tight),
          MoxtonCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${tr('inventoryRemaining')}: ${selected['remaining_qty'] ?? 0} ${selected['unit'] ?? ''}',
                ),
                Text(
                  tr('inventoryWithholding', {
                    'days': (selected['meat_whp_days'] as num?)?.toInt() ?? 0,
                    'esi': (selected['esi_days'] as num?)?.toInt() ?? 0,
                  }),
                ),
                if (((widget.ref
                                    .read(activeRanchMembershipProvider)
                                    ?.effectivePerms['finance']
                                as Map?)?['sensitive']
                            as bool?) ==
                        true &&
                    selected['cost_per_unit'] != null)
                  Text(
                    '${tr('inventoryCost')}: ${selected['cost_per_unit']} ${selected['unit'] ?? ''}',
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: MoxtonSpacing.tight),
        SegmentedButton<String>(
          segments: [
            ButtonSegment(value: 'FLOCK', label: Text(tr('livestock'))),
            ButtonSegment(value: 'ZONE', label: Text(tr('inventoryTarget'))),
          ],
          selected: {_targetType},
          onSelectionChanged: (value) => setState(() {
            _targetType = value.first;
            _targetId = null;
          }),
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        DropdownButtonFormField<String>(
          initialValue: _targetId,
          isExpanded: true,
          decoration: InputDecoration(labelText: tr('inventoryTarget')),
          items: [
            for (final item in targets)
              DropdownMenuItem(
                value: item['id'] as String,
                child: Text(
                  item['name'] as String? ?? '',
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: (value) => setState(() => _targetId = value),
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        TextField(
          controller: _quantity,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: tr('inventoryQuantity')),
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        OutlinedButton.icon(
          onPressed: () async {
            final value = await showDatePicker(
              context: context,
              initialDate: _date,
              firstDate: DateTime(2000),
              lastDate: DateTime(2100),
            );
            if (value != null) setState(() => _date = value);
          },
          icon: const Icon(Icons.calendar_today_outlined),
          label: Text('${tr('inventoryDate')}: ${dateText(_date)}'),
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        FilledButton(
          onPressed:
              selected == null ||
                  _targetId == null ||
                  (num.tryParse(_quantity.text) ?? 0) <= 0
              ? null
              : () async {
                  final uuid = newFieldUuid();
                  final day =
                      '${_date.year.toString().padLeft(4, '0')}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}';
                  final payload = <String, dynamic>{
                    'operation': 'inventory_apply',
                    'client_uuid': uuid,
                    'target_type': _targetType,
                    'target_id': _targetId,
                    'applied_date': day,
                    'quantity_used': num.parse(_quantity.text),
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
                  await widget.ref
                      .read(ranchFieldMutationSyncProvider)
                      .sync(widget.scope);
                  final queued =
                      (await widget.ref
                              .read(ranchDatabaseProvider)
                              .fieldMutationHistory(widget.scope))
                          .where((item) => item.clientUuid == uuid)
                          .firstOrNull;
                  if (context.mounted) {
                    final conflict = queued?.errorCode == 'INSUFFICIENT_STOCK';
                    showMoxtonToast(
                      context,
                      tr(
                        conflict
                            ? 'inventoryInsufficientStock'
                            : 'inventorySavedOffline',
                      ),
                      type: conflict
                          ? MoxtonToastType.error
                          : MoxtonToastType.success,
                    );
                    Navigator.pop(context);
                  }
                },
          child: Text(tr('inventoryApply')),
        ),
      ],
    );
  }
}

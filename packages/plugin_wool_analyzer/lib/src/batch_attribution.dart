import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'cloud_providers.dart';
import 'providers.dart';

final batchOptionsProvider = StreamProvider.autoDispose
    .family<BatchOptions, RanchScope>(
      (ref, scope) => ref.watch(woolDatabaseProvider).watchBatchOptions(scope),
    );

typedef _BatchKey = (RanchScope, String, int);
final _decisionProvider = StreamProvider.autoDispose
    .family<BatchDecision, _BatchKey>((ref, key) {
      final db = ref.watch(woolDatabaseProvider);
      final (scope, sn, id) = key;
      return db.watchBatchDecision(scope, sn, id);
    });

class WoolBatchAttribution extends ConsumerWidget {
  const WoolBatchAttribution(
    this.scope,
    this.record, {
    this.detail = false,
    super.key,
  });
  final RanchScope scope;
  final LocalWoolRecord record;
  final bool detail;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final t = RanchStrings.of(context).text;
    final db = ref.watch(woolDatabaseProvider);
    final options = ref.watch(batchOptionsProvider(scope)).valueOrNull;
    if (options == null) return const SizedBox.shrink();
    final sn = record.deviceSn;
    final id = record.batchId;
    final uploaded =
        record.cloudBatchId != null ||
        record.isArchived ||
        record.cloudStatus == 'synced';
    final decision = uploaded
        ? const BatchDecision(ready: true)
        : ref.watch(_decisionProvider((scope, sn, id))).valueOrNull;
    if (decision == null) return const SizedBox.shrink();
    final editable =
        !uploaded &&
        decision.ready != true &&
        ref.watch(woolCanImportProvider(scope));
    final flock = decision.flockId ?? record.flockId;
    final zone = decision.zoneId ?? record.zoneId;
    final link = [
      if (flock != null) options.names[flock] ?? flock,
      if (zone != null) options.zones[zone] ?? zone,
    ].join(' · ');
    final waiting = editable && (!options.isEmpty || decision.ready == false);
    final label = waiting
        ? t('batchWaiting')
        : link.isEmpty
        ? t('batchUnlinked')
        : link;
    final text = Theme.of(context).textTheme;
    Future<void> save({String? flockId, String? zoneId}) async {
      if (!context.mounted || !ref.read(woolCanImportProvider(scope))) return;
      final engine = ref.read(woolCloudReportsProvider) == null
          ? null
          : ref.read(woolCloudSyncProvider);
      await db.chooseBatch(scope, sn, id, flockId: flockId, zoneId: zoneId);
      try {
        await engine?.run(scope);
      } on RanchFailure {
        if (context.mounted) showMoxtonToast(context, t('batchOffline'));
      }
    }

    Future<void> select() async {
      final state = await db.prepareBatch(scope, sn, id, empty: false);
      if (!context.mounted || state.ready == true || state.conflict) return;
      final result = await showMoxtonSheet<({String? flock, String? zone})>(
        context,
        (_) => _Picker(options),
        title: t('batchContext'),
        subtitle: record.batchName,
      );
      if (result != null) {
        await save(flockId: result.flock, zoneId: result.zone);
      }
    }

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: MoxtonSpacing.iconGap),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text("${t('batchContext')} · $label", style: text.bodyMedium),
          if (detail &&
              record.currentFlockKnown &&
              record.isTagged &&
              record.currentFlockId != flock)
            Text(
              "${t('batchCurrent')} · ${options.names[record.currentFlockId] ?? record.currentFlockId ?? t('batchNone')}",
            ),
          if (!detail || !uploaded)
            Text(
              t(
                record.cloudStatus == 'synced' || record.isArchived
                    ? 'batchSynced'
                    : 'batchPending',
              ),
              style: text.bodySmall?.copyWith(
                color: record.cloudStatus == 'synced' || record.isArchived
                    ? MoxtonColors.success
                    : MoxtonColors.warning,
              ),
            ),
          if (editable) ...[
            if (decision.error != null)
              Text(
                t(decision.conflict ? 'batchConflict' : 'batchInvalid'),
                style: text.bodyMedium?.copyWith(color: MoxtonColors.warning),
              ),
            if (!decision.conflict && !options.isEmpty) ...[
              const SizedBox(height: MoxtonSpacing.tight),
              FilledButton(
                onPressed: select,
                child: Text(t('batchChoose'), textAlign: TextAlign.center),
              ),
            ],
            TextButton(
              onPressed: () => save(),
              child: Text(
                t(decision.conflict ? 'batchAccept' : 'batchSkip'),
                textAlign: TextAlign.center,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _Picker extends StatefulWidget {
  const _Picker(this.options);
  final BatchOptions options;
  @override
  State<_Picker> createState() => _PickerState();
}

class _PickerState extends State<_Picker> {
  static const _clearSentinel = '__moxton_batch_clear__';
  String? flock, zone;

  Future<void> _pickFlock(BuildContext context) async {
    final options = widget.options;
    final t = RanchStrings.of(context).text;
    final chosen = await showMoxtonPickerSheet<String>(
      context,
      title: t('batchFlock'),
      items: [_clearSentinel, ...options.flocks.keys],
      label: (id) =>
          id == _clearSentinel ? t('batchNoFlock') : (options.flocks[id] ?? id),
      selected: flock ?? _clearSentinel,
      searchable: options.flocks.length > 6,
    );
    if (!mounted || chosen == null) return;
    setState(() {
      flock = chosen == _clearSentinel ? null : chosen;
      zone = flock == null ? null : options.flockZones[flock];
    });
  }

  Future<void> _pickZone(BuildContext context) async {
    final options = widget.options;
    final t = RanchStrings.of(context).text;
    final chosen = await showMoxtonPickerSheet<String>(
      context,
      title: t('batchZone'),
      items: [_clearSentinel, ...options.zones.keys],
      label: (id) =>
          id == _clearSentinel ? t('batchNoZone') : (options.zones[id] ?? id),
      selected: zone ?? _clearSentinel,
      searchable: options.zones.length > 6,
    );
    if (!mounted || chosen == null) return;
    setState(() {
      zone = chosen == _clearSentinel ? null : chosen;
    });
  }

  @override
  Widget build(BuildContext context) {
    final options = widget.options;
    final t = RanchStrings.of(context).text;
    final fixed = options.flockZones[flock];
    const gap = SizedBox(height: MoxtonSpacing.tight);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(t('batchHelp')),
        if (options.flocks.isNotEmpty) ...[
          gap,
          MoxtonSheetPickerField(
            label: t('batchFlock'),
            valueText: flock != null
                ? (options.flocks[flock] ?? flock!)
                : t('batchNoFlock'),
            hasValue: flock != null,
            icon: Icons.pets_outlined,
            onTap: () => _pickFlock(context),
          ),
        ],
        if (options.zones.isNotEmpty) ...[
          gap,
          if (fixed == null)
            MoxtonSheetPickerField(
              label: t('batchZone'),
              valueText: zone != null
                  ? (options.zones[zone] ?? zone!)
                  : t('batchNoZone'),
              hasValue: zone != null,
              icon: Icons.place_outlined,
              onTap: () => _pickZone(context),
            )
          else ...[
            Text(
              t('batchZone'),
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: MoxtonColors.textSecondary,
              ),
            ),
            const SizedBox(height: MoxtonSpacing.inline),
            Text(
              options.zones[fixed]!,
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ],
        ],
        if (flock != null) ...[gap, Text(t('batchInherit'))],
        const SizedBox(height: MoxtonSpacing.section),
        FilledButton(
          onPressed: flock == null && zone == null
              ? null
              : () => Navigator.pop(context, (flock: flock, zone: zone)),
          child: Text(t('batchConfirm'), textAlign: TextAlign.center),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, (flock: null, zone: null)),
          child: Text(t('batchSkip'), textAlign: TextAlign.center),
        ),
      ],
    );
  }
}

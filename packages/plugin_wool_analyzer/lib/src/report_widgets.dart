import 'dart:io';
import 'dart:typed_data';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:printing/printing.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:share_plus/share_plus.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'histogram.dart';
import 'cloud_providers.dart';
import 'cloud_photo_actions.dart';
import 'photo_service.dart';
import 'providers.dart';
import 'batch_attribution.dart';
import 'report_export.dart';

final _incompleteHistory = StreamProvider.autoDispose.family<int, RanchScope>(
  (ref, scope) =>
      ref.watch(woolCloudReportsProvider)?.watchIncomplete(scope) ??
      Stream.value(0),
);

class WoolReportsPage extends ConsumerStatefulWidget {
  const WoolReportsPage({required this.scope, super.key});
  final RanchScope scope;

  @override
  ConsumerState<WoolReportsPage> createState() => _WoolReportsPageState();
}

class _WoolReportsPageState extends ConsumerState<WoolReportsPage> {
  String? _batch;
  String? _animal;
  WoolIdentity? _identity;
  String? _device;
  String? _zone;
  String? _flock;
  Map<String, String> get _flockNames =>
      ref.read(batchOptionsProvider(widget.scope)).valueOrNull?.names ?? {};
  DateTimeRange? _dates;
  var _measuredTime = false;
  int _timelineIndex = 0;
  bool _filterByTimeline = false;
  bool _refreshing = false;
  bool _backingUp = false;
  Object? _cloudError;
  Future<void> _backupPhotos() async {
    final scope = widget.scope;
    if (_backingUp || !ref.read(woolCanImportProvider(scope))) return;
    setState(() => _backingUp = true);
    try {
      final progress = await ref.read(woolCloudSyncProvider).run(scope);
      if (!mounted || widget.scope != scope) return;
      if (progress.awaitingChoice > 0) {
        showMoxtonToast(
          context,
          RanchStrings.of(context).text('batchNeedsChoice'),
          type: MoxtonToastType.warning,
        );
        return;
      }
      final complete = await backUpWoolPhotos(
        context,
        ref.read(woolCloudPhotoProvider),
        scope,
      );
      if (mounted && widget.scope == scope && complete) {
        showMoxtonToast(
          context,
          RanchStrings.of(context).text('backupDone'),
          type: MoxtonToastType.success,
        );
      }
    } catch (error) {
      if (mounted && widget.scope == scope) setState(() => _cloudError = error);
    } finally {
      if (mounted && widget.scope == scope) setState(() => _backingUp = false);
    }
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    final scope = widget.scope;
    final repo = ref.read(woolCloudReportsProvider);
    if (repo == null || _refreshing) return;
    setState(() {
      _refreshing = true;
      _cloudError = null;
    });
    try {
      await repo.refresh(scope);
    } catch (e) {
      if (mounted && widget.scope == scope) setState(() => _cloudError = e);
    } finally {
      if (mounted && widget.scope == scope) {
        setState(() => _refreshing = false);
      }
    }
  }

  @override
  void initState() {
    super.initState();
    Future.microtask(_refresh);
  }

  @override
  void didUpdateWidget(covariant WoolReportsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope) {
      _batch = null;
      _animal = null;
      _identity = null;
      _device = null;
      _flock = null;
      _zone = null;
      _dates = null;
      _measuredTime = false;
      _timelineIndex = 0;
      _filterByTimeline = false;
      _refreshing = false;
      _backingUp = false;
      _cloudError = null;
      Future.microtask(_refresh);
    }
  }

  bool get _hasAnyFilter =>
      _batch != null ||
      _identity != null ||
      _animal != null ||
      _device != null ||
      _zone != null ||
      _flock != null ||
      _dates != null ||
      _measuredTime;

  int get _advancedFilterCount =>
      (_device != null ? 1 : 0) +
      (_zone != null ? 1 : 0) +
      (_flock != null ? 1 : 0) +
      (_measuredTime ? 1 : 0);

  void _clearAllFilters() => setState(() {
    _batch = null;
    _animal = null;
    _identity = null;
    _device = null;
    _flock = null;
    _zone = null;
    _dates = null;
    _measuredTime = false;
    _timelineIndex = 0;
    _filterByTimeline = false;
  });

  Future<void> _pickOption({
    required String title,
    required String allLabel,
    required List<String> options,
    required String? current,
    required ValueChanged<String?> onSelected,
    Map<String, String> labels = const {},
    bool searchable = false,
  }) async {
    final chosen = await showMoxtonPickerSheet<String>(
      context,
      title: title,
      items: [_clearFilterSentinel, ...options],
      label: (item) =>
          item == _clearFilterSentinel ? allLabel : labels[item] ?? item,
      selected: current ?? _clearFilterSentinel,
      searchable: searchable,
    );
    if (!mounted || chosen == null) return;
    onSelected(chosen == _clearFilterSentinel ? null : chosen);
  }

  Future<void> _openMoreFilters({
    required Map<String, String> devices,
    required List<String> flocks,
  }) async {
    final result = await showMoxtonSheet<_AdvancedFiltersResult>(
      context,
      (_) => _AdvancedFiltersSheet(
        devices: devices,
        flocks: flocks,
        flockNames: _flockNames,
        zones:
            ref.read(batchOptionsProvider(widget.scope)).valueOrNull?.zones ??
            {},
        initialZone: _zone,
        initialDevice: _device,
        initialFlock: _flock,
        initialMeasuredTime: _measuredTime,
      ),
    );
    if (!mounted || result == null) return;
    setState(() {
      _device = result.device;
      _flock = result.flock;
      _zone = result.zone;
      _measuredTime = result.measuredTime;
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    final database = ref.watch(woolDatabaseProvider);
    final repo = ref.watch(woolCloudReportsProvider);
    final incomplete =
        ref.watch(_incompleteHistory(widget.scope)).valueOrNull ?? 0;
    final options = ref.watch(batchOptionsProvider(widget.scope)).valueOrNull;
    final records =
        repo?.watch(widget.scope) ?? database.watchRecords(widget.scope);
    return Scaffold(
      appBar: AppBar(
        title: Text(strings.text('uiRanchReports8af319')),
        actions: [
          if (ref.watch(woolCanImportProvider(widget.scope)))
            IconButton(
              onPressed: _backingUp ? null : _backupPhotos,
              tooltip: strings.text('backupPhotos'),
              icon: _backingUp
                  ? const MoxtonSpinner()
                  : const Icon(Icons.cloud_upload_outlined),
            ),
        ],
      ),
      body: StreamBuilder<List<LocalWoolRecord>>(
        key: ValueKey(widget.scope),
        stream: records,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return RanchStateView(
              state: RanchViewState.error,
              title: strings.text('uiLocalReportsCouldNotBeLoaded7b5785'),
            );
          }
          if (!snapshot.hasData) {
            return RanchStateView(
              state: RanchViewState.loading,
              title: strings.text('uiLoadingReportsae7c93'),
              loadingBuilder: (_) => const Padding(
                padding: MoxtonSpacing.cardPadding,
                child: MoxtonSkeletonList(),
              ),
            );
          }
          final all = snapshot.data!;
          final groups = _groupByBatch(all);
          final names = <String, int>{};
          for (final group in groups.values) {
            final name = group.first.batchName;
            names[name] = (names[name] ?? 0) + 1;
          }
          final devices = {
            for (final record in all)
              record.reportDeviceKey: _deviceLabel(strings, record),
          };
          final batchLabels = groups.map((key, group) {
            final r = group.first;
            return MapEntry(
              key,
              names[r.batchName] == 1
                  ? r.batchName
                  : '${r.batchName} · ${devices[r.reportDeviceKey]} · #${r.batchId}',
            );
          });
          final batches = batchLabels.keys.toList()
            ..sort((a, b) => batchLabels[a]!.compareTo(batchLabels[b]!));
          final animals = all.earTags.toList()..sort();
          final flocks = {
            ...?options?.names.keys,
            ...all.map((r) => r.flockId).whereType<String>(),
          }.toList();
          final filtered = all
              .where(
                (record) =>
                    (_batch == null || record.reportBatchKey == _batch) &&
                    (_identity == null || record.identity == _identity) &&
                    (_animal == null ||
                        record.isTagged && record.animalId == _animal) &&
                    (_device == null || record.reportDeviceKey == _device) &&
                    (_flock == null || record.flockId == _flock) &&
                    (_zone == null || record.zoneId == _zone) &&
                    (!_measuredTime || record.record['measured_at'] != null) &&
                    _matchesDate(record),
              )
              .toList(growable: false);
          filtered.sort((a, b) {
            final left = _date(a), right = _date(b);
            return left == null
                ? (right == null ? 0 : 1)
                : right == null
                ? -1
                : right.compareTo(left);
          });
          final width = MediaQuery.sizeOf(context).width;
          final moreCount = _advancedFilterCount;
          final list = ListView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: MoxtonSpacing.pageInsets(
              context,
              top: MoxtonSpacing.inline,
            ),
            children: [
              Row(
                children: [
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        spacing: MoxtonSpacing.iconGap,
                        children: [
                          MoxtonFilterPill(
                            label:
                                batchLabels[_batch] ??
                                strings.text('uiAllBatches3f37df'),
                            active: _batch != null,
                            onTap: () => _pickOption(
                              title: strings.text('uiAllBatches3f37df'),
                              allLabel: strings.text('uiAllBatches3f37df'),
                              options: batches,
                              labels: batchLabels,
                              current: _batch,
                              onSelected: (v) => setState(() => _batch = v),
                            ),
                          ),
                          MoxtonFilterPill(
                            label:
                                _animal ?? strings.text('uiAllEarTags56fea5'),
                            active: _animal != null,
                            onTap: () => _pickOption(
                              title: strings.text('uiAllEarTags56fea5'),
                              allLabel: strings.text('uiAllEarTags56fea5'),
                              options: animals,
                              current: _animal,
                              onSelected: (v) => setState(() {
                                _animal = v;
                                if (v != null) _identity = WoolIdentity.tagged;
                              }),
                              searchable: true,
                            ),
                          ),
                          MoxtonFilterPill(
                            label: _dates == null
                                ? strings.text('filterDates')
                                : '${_shortDate(_dates!.start)}–${_shortDate(_dates!.end)}',
                            active: _dates != null,
                            leadingIcon: Icons.date_range_outlined,
                            onTap: () async {
                              final selected = await showDateRangePicker(
                                context: context,
                                firstDate: DateTime(1970),
                                lastDate: DateTime(2100),
                                initialDateRange: _dates,
                              );
                              if (mounted && selected != null) {
                                setState(() => _dates = selected);
                              }
                            },
                          ),
                          MoxtonFilterPill(
                            label: moreCount > 0
                                ? '${strings.text('reportFilterMore')} · $moreCount'
                                : strings.text('reportFilterMore'),
                            active: moreCount > 0,
                            leadingIcon: Icons.tune,
                            trailingIcon: null,
                            onTap: () => _openMoreFilters(
                              devices: devices,
                              flocks: flocks,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_hasAnyFilter) ...[
                    const SizedBox(width: MoxtonSpacing.inline),
                    const SizedBox(
                      height: 22,
                      child: VerticalDivider(width: 1),
                    ),
                    TextButton(
                      onPressed: _clearAllFilters,
                      child: Text(strings.text('reportFilterReset')),
                    ),
                  ],
                ],
              ),
              MoxtonInlineAlert(
                message: _cloudError != null
                    ? strings.text('cloudReportsCached')
                    : null,
                type: MoxtonAlertType.offline,
              ),
              if (incomplete > 0)
                Padding(
                  padding: const EdgeInsets.only(top: MoxtonSpacing.tight),
                  child: MoxtonInlineAlert(
                    type: MoxtonAlertType.warning,
                    message: strings.text('reportHistoryIncomplete', {
                      'count': incomplete,
                    }),
                    onRetry: _refreshing ? null : _refresh,
                  ),
                ),
              const SizedBox(height: MoxtonSpacing.tight),
              if (all.isNotEmpty)
                Wrap(
                  spacing: MoxtonSpacing.iconGap,
                  runSpacing: MoxtonSpacing.inline,
                  children: [
                    for (final option in <WoolIdentity?, String>{
                      null: 'allSources',
                      WoolIdentity.tagged: 'withTag',
                      WoolIdentity.temporary: 'temporarySample',
                      if (all.any((r) => r.identity == WoolIdentity.review))
                        WoolIdentity.review: 'sourceReview',
                    }.entries)
                      MoxtonFilterPill(
                        label: strings.text(option.value),
                        trailingIcon: null,
                        active: _identity == option.key,
                        onTap: () => setState(() {
                          _identity = option.key;
                          _animal = null;
                        }),
                      ),
                  ],
                ),
              const SizedBox(height: MoxtonSpacing.tight),
              if (filtered.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: MoxtonSpacing.section),
                  child: RanchEmptyState(
                    title: all.isEmpty
                        ? strings.text('uiNoLocalTestRecordsYet4ba0a9')
                        : strings.text('uiNoTestsMatchTheseFilters3d450a'),
                    description: all.isEmpty && incomplete > 0
                        ? null
                        : all.isEmpty
                        ? strings.text('reportEmptyHintClean')
                        : strings.text('uiClearOrAdjustTheBatchEarTag53185d'),
                    level: RanchEmptyLevel.page,
                    actionLabel: all.isEmpty || !_hasAnyFilter
                        ? null
                        : strings.text('reportFilterReset'),
                    onAction: all.isEmpty || !_hasAnyFilter
                        ? null
                        : _clearAllFilters,
                  ),
                )
              else ...[
                _summary(context, filtered),
                if (filtered.length >= 2) ...[
                  const SizedBox(height: MoxtonSpacing.tight),
                  Builder(
                    builder: (context) {
                      final clampedIdx = _timelineIndex.clamp(
                        0,
                        filtered.length - 1,
                      );
                      final focused = filtered[clampedIdx];
                      final maxPoints = filtered.fold<double>(1, (best, item) {
                        final pts =
                            ((item.record['stats'] as Map?)?['points'] as num?)
                                ?.toDouble() ??
                            1.0;
                        return pts > best ? pts : best;
                      });
                      return MoxtonTimelineRuler(
                        title: strings.text('timelineTitleWool'),
                        selectedIndex: clampedIdx,
                        onSelected: (index) =>
                            setState(() => _timelineIndex = index),
                        trailingAction: Wrap(
                          spacing: MoxtonSpacing.inline,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            MoxtonFilterPill(
                              label: strings.text(
                                _filterByTimeline
                                    ? 'timelineShowAll'
                                    : 'timelineFilterStop',
                              ),
                              active: _filterByTimeline,
                              trailingIcon: null,
                              onTap: () => setState(
                                () => _filterByTimeline = !_filterByTimeline,
                              ),
                            ),
                            TextButton(
                              onPressed: () =>
                                  Navigator.of(
                                    context,
                                    rootNavigator: true,
                                  ).push(
                                    MaterialPageRoute<void>(
                                      builder: (_) => WoolRecordPage(
                                        recordId: focused.recordId,
                                        scope: widget.scope,
                                      ),
                                    ),
                                  ),
                              child: Text(strings.text('timelineOpenRecord')),
                            ),
                          ],
                        ),
                        stops: [
                          for (final (i, item) in filtered.indexed)
                            MoxtonTimelineStop(
                              id: item.recordId,
                              tickLabel: _timelineTickLabel(
                                _date(item),
                                fallbackIndex: i + 1,
                              ),
                              headerLabel: _formatReadableTime(
                                _measuredTime
                                    ? item.record['measured_at']
                                    : item.receivedAt,
                                fallback: _date(item),
                              ),
                              primaryValue:
                                  '${(item.record['stats'] as Map)['mean']}',
                              primaryUnit: strings.text('metricMicrons'),
                              detailText:
                                  '${item.animalId} · ${item.batchName}',
                              activityLevel:
                                  ((((item.record['stats'] as Map?)?['points']
                                                      as num?)
                                                  ?.toDouble() ??
                                              1.0) /
                                          maxPoints)
                                      .clamp(0.18, 1.0),
                            ),
                        ],
                      );
                    },
                  ),
                ],
                for (final group in _groupByBatch(
                  filtered.length >= 2 && _filterByTimeline
                      ? [filtered[_timelineIndex.clamp(0, filtered.length - 1)]]
                      : filtered,
                ).values) ...[
                  const SizedBox(height: MoxtonSpacing.section),
                  _batchReport(
                    context,
                    database,
                    widget.scope,
                    group.first.batchName,
                    group,
                    expanded: width >= 720,
                  ),
                  for (final record in group)
                    _recordRow(
                      context,
                      widget.scope,
                      record,
                      measuredTime: _measuredTime,
                      highlighted:
                          filtered.length >= 2 &&
                          record.recordId ==
                              filtered[_timelineIndex.clamp(
                                    0,
                                    filtered.length - 1,
                                  )]
                                  .recordId,
                    ),
                ],
              ],
            ],
          );
          return MoxtonTopProgressBar(
            visible: _refreshing,
            child: repo == null
                ? list
                : RefreshIndicator(
                    backgroundColor: MoxtonColors.surfaceRaised,
                    color: MoxtonColors.accentBright,
                    onRefresh: _refresh,
                    child: list,
                  ),
          );
        },
      ),
    );
  }

  DateTime? _date(LocalWoolRecord record) => _measuredTime
      ? DateTime.tryParse(record.record['measured_at'] as String? ?? '')
      : record.receivedAt;
  bool _matchesDate(LocalWoolRecord record) {
    if (_dates == null) return true;
    final date = _date(record)?.toLocal();
    if (date == null) return false;
    final end = _dates!.end;
    return !date.isBefore(_dates!.start) &&
        date.isBefore(DateTime(end.year, end.month, end.day + 1));
  }
}

Map<String, List<LocalWoolRecord>> _groupByBatch(
  List<LocalWoolRecord> records,
) {
  final result = <String, List<LocalWoolRecord>>{};
  for (final record in records) {
    result.putIfAbsent(record.reportBatchKey, () => []).add(record);
  }
  return result;
}

String _deviceLabel(RanchStrings strings, LocalWoolRecord record) {
  final id = record.archivedDeviceId;
  if (id == null) return record.deviceSn;
  final name = strings.text('reportArchivedDevice', {'sn': record.deviceSn});
  return '$name · ${id.split('-').first}';
}

const _clearFilterSentinel = '__moxton_filter_clear__';

String _twoDigits(int n) => n.toString().padLeft(2, '0');

String _shortDate(DateTime date) =>
    '${_twoDigits(date.month)}/${_twoDigits(date.day)}';

String _timelineTickLabel(DateTime? date, {required int fallbackIndex}) {
  if (date == null) return '#$fallbackIndex';
  final local = date.toLocal();
  return '${_twoDigits(local.month)}/${_twoDigits(local.day)}';
}

String _formatReadableTime(Object? raw, {DateTime? fallback}) {
  DateTime? parsed;
  if (raw is DateTime) {
    parsed = raw.toLocal();
  } else if (raw is String && raw.trim().isNotEmpty) {
    final text = raw.trim();
    parsed = DateTime.tryParse(text)?.toLocal();
    if (parsed == null) return text;
  }
  parsed ??= fallback?.toLocal();
  if (parsed == null) return '';
  return '${parsed.year}-${_twoDigits(parsed.month)}-${_twoDigits(parsed.day)} '
      '${_twoDigits(parsed.hour)}:${_twoDigits(parsed.minute)}';
}

class _AdvancedFiltersResult {
  const _AdvancedFiltersResult({
    required this.device,
    required this.zone,
    required this.flock,
    required this.measuredTime,
  });

  final String? device;
  final String? zone;
  final String? flock;
  final bool measuredTime;
}

class _AdvancedFiltersSheet extends StatefulWidget {
  const _AdvancedFiltersSheet({
    required this.devices,
    required this.flocks,
    required this.zones,
    required this.initialZone,
    required this.flockNames,
    required this.initialDevice,
    required this.initialFlock,
    required this.initialMeasuredTime,
  });

  final Map<String, String> devices;
  final List<String> flocks;
  final Map<String, String> zones;
  final String? initialZone;
  final Map<String, String> flockNames;
  final String? initialDevice;
  final String? initialFlock;
  final bool initialMeasuredTime;

  @override
  State<_AdvancedFiltersSheet> createState() => _AdvancedFiltersSheetState();
}

class _AdvancedFiltersSheetState extends State<_AdvancedFiltersSheet> {
  late String? _device = widget.initialDevice;
  late String? _zone = widget.initialZone;
  late String? _flock = widget.initialFlock;
  late bool _measuredTime = widget.initialMeasuredTime;

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        MoxtonSheetTitle(strings.text('reportFilterMore')),
        const SizedBox(height: MoxtonSpacing.regular),
        Text(
          strings.text('reportFilterFlock'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: MoxtonSpacing.iconGap),
        Wrap(
          spacing: MoxtonSpacing.iconGap,
          runSpacing: MoxtonSpacing.iconGap,
          children: [
            MoxtonZoneTab(
              label: strings.text('allFlocks'),
              selected: _flock == null,
              onTap: () => setState(() => _flock = null),
            ),
            for (final flock in widget.flocks)
              MoxtonZoneTab(
                label: widget.flockNames[flock] ?? flock,
                selected: _flock == flock,
                onTap: () => setState(() => _flock = flock),
              ),
          ],
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        if (widget.zones.isNotEmpty) ...[
          Text(
            strings.text('batchZone'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          const SizedBox(height: MoxtonSpacing.iconGap),
          MoxtonFilter(
            label: strings.text('batchAllZones'),
            value: widget.zones.containsKey(_zone) ? _zone : null,
            items: widget.zones.keys.toList(),
            labels: widget.zones,
            onChanged: (v) => setState(() => _zone = v),
          ),
          const SizedBox(height: MoxtonSpacing.regular),
        ],
        Text(
          strings.text('uiDevicesfd8052'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: MoxtonSpacing.iconGap),
        Wrap(
          spacing: MoxtonSpacing.iconGap,
          runSpacing: MoxtonSpacing.iconGap,
          children: [
            MoxtonZoneTab(
              label: strings.text('uiAllDevices25b606'),
              selected: _device == null,
              onTap: () => setState(() => _device = null),
            ),
            for (final device in widget.devices.keys)
              MoxtonZoneTab(
                label: widget.devices[device]!,
                selected: _device == device,
                onTap: () => setState(() => _device = device),
              ),
          ],
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        Text(
          strings.text('reportFilterTimeBasis'),
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: MoxtonSpacing.iconGap),
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<bool>(
            showSelectedIcon: false,
            segments: [
              ButtonSegment(
                value: false,
                label: Text(strings.text('reportTimeBasisCloud')),
              ),
              ButtonSegment(
                value: true,
                label: Text(strings.text('reportTimeBasisMeasured')),
              ),
            ],
            selected: {_measuredTime},
            onSelectionChanged: (values) =>
                setState(() => _measuredTime = values.first),
          ),
        ),
        const SizedBox(height: MoxtonSpacing.section),
        Row(
          children: [
            Expanded(
              child: OutlinedButton(
                onPressed: () => Navigator.pop(
                  context,
                  const _AdvancedFiltersResult(
                    device: null,
                    zone: null,
                    flock: null,
                    measuredTime: false,
                  ),
                ),
                child: Text(strings.text('reportFilterReset')),
              ),
            ),
            const SizedBox(width: MoxtonSpacing.tight),
            Expanded(
              child: FilledButton(
                onPressed: () => Navigator.pop(
                  context,
                  _AdvancedFiltersResult(
                    device: _device,
                    zone: _zone,
                    flock: _flock,
                    measuredTime: _measuredTime,
                  ),
                ),
                child: Text(strings.text('reportFilterApply')),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

Widget _summary(BuildContext context, List<LocalWoolRecord> records) {
  return MoxtonCard(
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      spacing: MoxtonSpacing.iconGap,
      children: [
        Expanded(
          child: _metric(
            RanchStrings.of(context).text('uiTests1e8df2'),
            '${records.length}',
          ),
        ),
        Expanded(
          child: _metric(
            RanchStrings.of(context).text('uiUniqueEarTagsa8ca6e'),
            '${records.earTags.length}',
          ),
        ),
        Expanded(
          child: _metric(
            RanchStrings.of(context).text('temporaryTests'),
            '${records.temporaryCount}',
          ),
        ),
      ],
    ),
  );
}

Widget _metric(String label, String value) => Column(
  crossAxisAlignment: CrossAxisAlignment.start,
  children: [
    Text(label, style: const TextStyle(color: MoxtonColors.textSecondary)),
    const SizedBox(height: MoxtonSpacing.inline),
    MoxtonMeasurement(value),
  ],
);

Widget _batchReport(
  BuildContext context,
  RanchDatabase database,
  RanchScope scope,
  String batch,
  List<LocalWoolRecord> records, {
  required bool expanded,
}) {
  final locale = Localizations.localeOf(context).languageCode == 'zh'
      ? 'zh-CN'
      : 'en-AU';
  final distributions = records
      .map(
        (record) => DistributionHistogram(
          binWidthUm: record.binWidthUm,
          bins: record.distributionBins,
        ),
      )
      .toList(growable: false);
  final merged = mergeDistributionHistograms(distributions);
  final count = records.earTags.length;
  return MoxtonCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(batch, style: Theme.of(context).textTheme.titleLarge),
        WoolBatchAttribution(
          scope,
          records.firstWhere(
            (r) => r.cloudStatus != 'synced',
            orElse: () => records.first,
          ),
        ),
        if (records.first.isArchived)
          Text(
            _deviceLabel(RanchStrings.of(context), records.first),
            style: Theme.of(context).textTheme.bodySmall,
          ),
        Text(
          RanchStrings.of(context).text('uiTestsUniqueEarTags5b0e66', {
            'p0': '${records.length}',
            'p1': '$count',
            'temporary': records.temporaryCount,
          }),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        Row(
          children: [
            Icon(
              merged == null ? Icons.info_outline : Icons.bar_chart_rounded,
              size: MoxtonIconSize.regular,
              color: MoxtonColors.accentBright,
            ),
            const SizedBox(width: MoxtonSpacing.iconGap),
            Expanded(
              child: Text(
                merged != null
                    ? RanchStrings.of(context).text(
                        'uiMerged256BinsEstimatedFromBinsff2326',
                        {'p0': merged.stepLabel},
                      )
                    : RanchStrings.of(context).text(
                        'uiBinWidthsDifferDistributionsCannotBeMerged36a55c',
                      ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
        if (merged != null)
          Padding(
            padding: const EdgeInsets.only(top: MoxtonSpacing.tight),
            child: WoolHistogramChart(
              bins: merged.bins,
              binWidthUm: merged.binWidthUm,
              stepLabel: merged.stepLabel,
              plotHeight: expanded ? 200 : 156,
            ),
          ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Wrap(
            children: [
              TextButton.icon(
                onPressed: () => _export(
                  context: context,
                  locale: locale,
                  database: database,
                  scope: scope,
                  contextRecords: records,
                  batchName: batch,
                ),
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: Text(RanchStrings.of(context).text('reportPdf')),
              ),
              TextButton.icon(
                onPressed: () => _exportLongImage(
                  context: context,
                  locale: locale,
                  database: database,
                  scope: scope,
                  records: records,
                  title: batch,
                ),
                icon: const Icon(Icons.image_outlined),
                label: Text(RanchStrings.of(context).text('uiLongImageb5fd0d')),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

Future<void> _export({
  required BuildContext context,
  required String locale,
  required RanchDatabase database,
  required RanchScope scope,
  required List<LocalWoolRecord> contextRecords,
  required String batchName,
}) => runWithMoxtonLoading(
  context,
  RanchStrings.of(context).text('generatingReport'),
  () async {
    final bytes = await const WoolReportExporter().pdf(
      WoolReportDocument(
        title: batchName,
        locale: locale,
        records: contextRecords,
        missingPhotoCount: await _missingPhotoCount(
          database,
          scope,
          contextRecords,
        ),
        photosByRecordId: await _cachedPreviews(
          database,
          scope,
          contextRecords,
        ),
      ),
    );
    await WoolShareService().share(
      bytes,
      'moxton-wool-report.pdf',
      'application/pdf',
    );
  },
);

Future<void> _exportLongImage({
  required BuildContext context,
  required String locale,
  required RanchDatabase database,
  required RanchScope scope,
  required List<LocalWoolRecord> records,
  required String title,
}) => runWithMoxtonLoading(
  context,
  RanchStrings.of(context).text('generatingReport'),
  () async {
    final pages = await const WoolReportExporter().longImages(
      WoolReportDocument(
        title: title,
        locale: locale,
        records: records,
        missingPhotoCount: await _missingPhotoCount(database, scope, records),
        photosByRecordId: await _cachedPreviews(database, scope, records),
      ),
    );
    if (!context.mounted) return;
    if (pages.isEmpty) {
      showMoxtonToast(
        context,
        RanchStrings.of(context).text('reportImageTooLarge'),
        type: MoxtonToastType.warning,
      );
      return;
    }
    await WoolShareService().shareImages(pages, 'batch-report');
  },
);

Future<int> _missingPhotoCount(
  RanchDatabase database,
  RanchScope scope,
  List<LocalWoolRecord> records,
) async {
  var missing = 0;
  for (final record in records.where((value) => value.detailsAvailable)) {
    final photos = await database.listPhotos(scope, record.recordId);
    final cached = <String>{
      for (final photo in photos)
        if (photo.variant == 'original' &&
            photo.downloadState == 'cached' &&
            photo.localPath != null &&
            File(photo.localPath!).existsSync())
          '${photo.photoIndex}:${photo.sha256}',
    };
    missing += (record.originalCount - cached.length).clamp(
      0,
      record.originalCount,
    );
  }
  return missing;
}

Future<Map<String, List<Uint8List>>> _cachedPreviews(
  RanchDatabase database,
  RanchScope scope,
  List<LocalWoolRecord> records,
) async {
  final result = <String, List<Uint8List>>{};
  for (final record in records) {
    final photos = await database.listPhotos(scope, record.recordId);
    for (final photo in photos.where(
      (entry) =>
          entry.variant == 'preview' &&
          entry.downloadState == 'cached' &&
          entry.localPath != null,
    )) {
      final file = File(photo.localPath!);
      if (await file.exists()) {
        result
            .putIfAbsent(record.recordId, () => [])
            .add(await file.readAsBytes());
      }
    }
  }
  return result;
}

Widget _recordRow(
  BuildContext context,
  RanchScope scope,
  LocalWoolRecord record, {
  bool measuredTime = false,
  bool highlighted = false,
}) {
  final formatted = _formatReadableTime(
    measuredTime ? record.record['measured_at'] : record.receivedAt,
  );
  final stamp = formatted.isEmpty
      ? RanchStrings.of(context).text('notInCloud')
      : formatted;
  final tile = ListTile(
    contentPadding: highlighted
        ? const EdgeInsets.symmetric(horizontal: MoxtonSpacing.tight)
        : EdgeInsets.zero,
    title: Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: MoxtonSpacing.tight,
      runSpacing: MoxtonSpacing.tight,
      children: [
        Text(
          RanchStrings.of(context).text(record.sourceLabel),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        Text(record.animalId, style: Theme.of(context).textTheme.titleMedium),
        Wrap(
          spacing: MoxtonSpacing.tight,
          children: [
            MoxtonMeasurement(
              '${record.record['stats']['mean']}',
              unit: RanchStrings.of(context).text('metricMicrons'),
            ),
            MoxtonMeasurement(
              '${record.record['stats']['cv']}',
              unit: RanchStrings.of(context).text('metricPercent'),
            ),
          ],
        ),
      ],
    ),
    subtitle: Text('$stamp  ·  ${record.deviceSn}'),
    onTap: () => Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => WoolRecordPage(recordId: record.recordId, scope: scope),
      ),
    ),
  );
  if (!highlighted) return tile;
  return Padding(
    padding: const EdgeInsets.only(top: MoxtonSpacing.inline),
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: MoxtonColors.surfaceSelected,
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        border: Border.all(color: MoxtonColors.accent.withValues(alpha: 0.55)),
      ),
      child: tile,
    ),
  );
}

Widget _heroMetric(
  BuildContext context,
  String label,
  String value,
  String unit,
) => MoxtonCard(
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Text(label, style: Theme.of(context).textTheme.bodyMedium),
      const SizedBox(height: MoxtonSpacing.tight),
      MoxtonMeasurement(value, unit: unit, primary: true),
    ],
  ),
);

Widget _measurementStats(BuildContext context, Map<String, dynamic> stats) {
  final strings = RanchStrings.of(context);
  final unit = strings.text('metricMicrons');
  return MoxtonCard(
    child: LayoutBuilder(
      builder: (context, constraints) {
        final minWidth = MediaQuery.textScalerOf(context).scale(66);
        final columns = constraints.maxWidth >= 5 * minWidth
            ? 5
            : constraints.maxWidth >= 3 * minWidth
            ? 3
            : 2;
        return Wrap(
          spacing: MoxtonSpacing.iconGap,
          runSpacing: MoxtonSpacing.tight,
          children: [
            for (final (label, key) in const [
              ('metricMin', 'minimum'),
              ('metricMax', 'maximum'),
              ('metricMedian', 'median'),
              ('metricDeviation', 'stddev'),
              ('metricPoints', 'points'),
            ])
              if (stats[key] != null)
                SizedBox(
                  width:
                      (constraints.maxWidth -
                          (columns - 1) * MoxtonSpacing.iconGap) /
                      columns,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        strings.text(label),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: MoxtonSpacing.inline),
                      MoxtonMeasurement(
                        '${stats[key]}',
                        unit: key == 'points' ? null : unit,
                      ),
                    ],
                  ),
                ),
          ],
        );
      },
    ),
  );
}

final _liveMeasurement = StreamProvider.autoDispose
    .family<LocalWoolRecord?, (RanchScope, String)>((ref, key) {
      final (scope, id) = key;
      return ref
          .watch(woolCloudReportsProvider)!
          .watch(scope)
          .map((rows) => rows.where((r) => r.recordId == id).firstOrNull);
    });

class WoolRecordPage extends ConsumerStatefulWidget {
  const WoolRecordPage({
    required this.recordId,
    required this.scope,
    super.key,
  });
  final String recordId;
  final RanchScope scope;

  @override
  ConsumerState<WoolRecordPage> createState() => _WoolRecordPageState();
}

class _WoolRecordPageState extends ConsumerState<WoolRecordPage> {
  var _loading = true;
  var _downloading = false;
  LocalWoolRecord? _record;
  RanchFailure? _failure;
  List<PhotoIndexData> _photos = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final database = ref.read(woolDatabaseProvider);
      final repo = ref.read(woolCloudReportsProvider);
      final record = repo == null
          ? await database.readRecord(widget.scope, widget.recordId)
          : await repo.read(widget.scope, widget.recordId);
      final photos = await database.listPhotos(widget.scope, widget.recordId);
      if (!mounted) return;
      setState(() {
        _record = record;
        _photos = photos;
        _loading = false;
      });
    } on RanchFailure catch (failure) {
      if (!mounted) return;
      setState(() {
        _failure = failure;
        _loading = false;
      });
    }
  }

  Future<void> _connectAndDownload([PhotoIndexData? selected]) async {
    if (_downloading) return;
    if (!ref.read(woolCanImportProvider(widget.scope))) return;
    final writeEpoch = ref
        .read(woolDatabaseProvider)
        .accountWriteEpoch(widget.scope.userId);
    setState(() {
      _downloading = true;
      _failure = null;
    });
    try {
      if (selected != null &&
          selected.uploadState == 'uploaded' &&
          _record?.cloudStatus != 'conflict') {
        await ref
            .read(woolCloudPhotoProvider)
            .download(
              widget.scope,
              recordId: widget.recordId,
              photoIndex: selected.photoIndex,
              variant: selected.variant,
              expectedWriteEpoch: writeEpoch,
            );
        return;
      }
      final current = await ref
          .read(woolDatabaseProvider)
          .readRecord(widget.scope, widget.recordId);
      if (!mounted || current == null || current.isArchived) return;
      var session = ref.read(woolActiveSessionProvider);
      var previous = ref.read(woolLastDeviceProvider);
      if (previous == null) {
        final stored = await ref
            .read(woolConnectionServiceProvider)
            .readLastDeviceTarget(widget.scope.userId);
        if (stored != null) {
          previous = WoolLastDevice(
            origin: stored.origin,
            deviceSn: stored.deviceSn,
            mode: stored.mode,
          );
          ref.read(woolLastDeviceProvider.notifier).state = previous;
        }
      }
      if ((session == null || session.identity.deviceSn != _record?.deviceSn) &&
          previous != null &&
          previous.deviceSn == _record?.deviceSn) {
        session = await ref
            .read(woolConnectionServiceProvider)
            .resume(
              scope: widget.scope,
              origin: previous.origin,
              deviceSn: previous.deviceSn,
            );
        ref.read(woolActiveSessionProvider.notifier).state = session;
      }
      if (session == null ||
          session.isCancelled ||
          session.identity.deviceSn != _record?.deviceSn) {
        throw const RanchFailure(
          FailureKind.network,
          code: 'RESCAN_DEVICE_TO_DOWNLOAD',
        );
      }
      if (_photos.isEmpty) {
        await ref
            .read(woolPhotoServiceProvider)
            .manifest(session, widget.recordId);
        _photos = await ref
            .read(woolDatabaseProvider)
            .listPhotos(widget.scope, widget.recordId);
      }
      final photo =
          selected ??
          _photos.cast<PhotoIndexData?>().firstWhere(
            (value) =>
                value != null &&
                value.variant == 'preview' &&
                value.localPath == null &&
                value.downloadState != 'unavailable',
            orElse: () => null,
          );
      if (photo == null) return;
      await ref
          .read(woolPhotoServiceProvider)
          .download(
            session,
            recordId: widget.recordId,
            photoIndex: photo.photoIndex,
            variant: photo.variant,
            expectedWriteEpoch: writeEpoch,
          );
      if (mounted) await _load();
    } on RanchFailure catch (failure) {
      if (!mounted) return;
      setState(() => _failure = failure);
    } on WoolPhotoGone {
      if (!mounted) return;
      setState(
        () => _failure = const RanchFailure(
          FailureKind.notFound,
          code: 'PHOTO_GONE',
        ),
      );
    } on WoolPhotoUnavailable {
      if (!mounted) return;
      setState(
        () => _failure = const RanchFailure(
          FailureKind.notFound,
          code: 'PHOTO_NOT_AVAILABLE',
        ),
      );
    } catch (_) {
      if (mounted) {
        setState(() => _failure = const RanchFailure(FailureKind.unknown));
      }
    } finally {
      if (mounted) {
        await _load();
        if (mounted) setState(() => _downloading = false);
      }
    }
  }

  Future<void> _showExportSheet(LocalWoolRecord record) async {
    final strings = RanchStrings.of(context);
    final reportLocale = Localizations.localeOf(context).languageCode == 'zh'
        ? 'zh-CN'
        : 'en-AU';
    final format = await showMoxtonPickerSheet<String>(
      context,
      title: strings.text('reportShareAction'),
      subtitle: '${record.animalId} · ${record.batchName}',
      items: const ['pdf', 'image'],
      label: (id) => strings.text(
        id == 'pdf' ? 'uiSharePDF60b9be' : 'uiShareLongImageaaeeb7',
      ),
      icon: (id) =>
          id == 'pdf' ? Icons.picture_as_pdf_outlined : Icons.image_outlined,
    );
    if (!mounted || format == null) return;
    final db = ref.read(woolDatabaseProvider);
    final title = '${record.animalId} · ${record.batchName}';
    if (format == 'pdf') {
      await _export(
        context: context,
        locale: reportLocale,
        database: db,
        scope: widget.scope,
        contextRecords: [record],
        batchName: title,
      );
    } else {
      await _exportLongImage(
        context: context,
        locale: reportLocale,
        database: db,
        scope: widget.scope,
        records: [record],
        title: title,
      );
    }
  }

  void _openPhotoViewer(String path) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.92),
      builder: (dialogContext) => Stack(
        children: [
          Center(
            child: InteractiveViewer(
              minScale: 1,
              maxScale: 4,
              child: Image.file(File(path), fit: BoxFit.contain),
            ),
          ),
          SafeArea(
            child: Align(
              alignment: Alignment.topRight,
              child: Padding(
                padding: const EdgeInsets.all(MoxtonSpacing.tight),
                child: IconButton(
                  onPressed: () => Navigator.pop(dialogContext),
                  icon: const Icon(
                    Icons.close,
                    color: MoxtonColors.textPrimary,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(RanchStrings.of(context).text('uiTestDetails7c43bb')),
      actions: [
        if (_record != null)
          IconButton(
            tooltip: RanchStrings.of(context).text('reportShareAction'),
            onPressed: () => _showExportSheet(_record!),
            icon: const Icon(Icons.share_outlined),
          ),
      ],
    ),
    body: _loading
        ? const Padding(
            padding: MoxtonSpacing.cardPadding,
            child: MoxtonSkeletonList(),
          )
        : _failure != null && _record == null
        ? Center(
            child: Text(
              RanchStrings.of(context).text('uiCouldNotLoadTheRecord433da0'),
            ),
          )
        : _record == null
        ? RanchEmptyState(
            title: RanchStrings.of(
              context,
            ).text('uiRecordNotFoundOnThisDevicef8c7f5'),
            level: RanchEmptyLevel.page,
          )
        : _liveContent(_record!),
  );

  Widget _liveContent(LocalWoolRecord initial) {
    final repo = ref.watch(woolCloudReportsProvider);
    if (repo == null) return _content(initial);
    final current = ref
        .watch(_liveMeasurement((widget.scope, initial.recordId)))
        .valueOrNull;
    return _content(current ?? initial);
  }

  Widget _content(LocalWoolRecord record) {
    final stats = record.record['stats'] as Map<String, dynamic>;
    final reportLocale = Localizations.localeOf(context).languageCode == 'zh'
        ? 'zh-CN'
        : 'en-AU';
    final comparable = ref
        .watch(woolDatabaseProvider)
        .watchRecords(widget.scope)
        .map(
          (rows) => rows
              .where(
                (value) =>
                    value.recordId != record.recordId &&
                    record.relatedTo(value),
              )
              .toList(),
        );
    return ListView(
      padding: MoxtonSpacing.pageInsets(context),
      children: [
        MoxtonCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                RanchStrings.of(context).text(record.sourceLabel),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: MoxtonColors.textSecondary,
                ),
              ),
              const SizedBox(height: MoxtonSpacing.inline),
              Text(
                record.animalId,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              Text(
                '${record.batchName}  ·  ${record.deviceSn}',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: MoxtonSpacing.inline),
              Text(
                _formatReadableTime(record.record['time']),
                style: Theme.of(context).textTheme.bodySmall,
              ),
              WoolBatchAttribution(widget.scope, record, detail: true),
              if (record.isArchived)
                Text(
                  RanchStrings.of(context).text('reportArchivedReadOnly'),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
            ],
          ),
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: _heroMetric(
                  context,
                  RanchStrings.of(context).text('uiMeanDiameterbeb931'),
                  '${stats['mean']}',
                  RanchStrings.of(context).text('metricMicrons'),
                ),
              ),
              const SizedBox(width: MoxtonSpacing.tight),
              Expanded(
                child: _heroMetric(
                  context,
                  RanchStrings.of(context).text('metricCV'),
                  '${stats['cv']}',
                  RanchStrings.of(context).text('metricPercent'),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        _measurementStats(context, stats),
        const SizedBox(height: MoxtonSpacing.section),
        _histogramCard(
          title: RanchStrings.of(context).text('ui31BinOverview503795'),
          subtitle: RanchStrings.of(context).text('ui1MPerBin498338'),
          chart: WoolHistogramChart(
            bins: record.statsBins,
            binWidthUm: 1,
            stepLabel: RanchStrings.of(context).text('ui31Bins1Mda7a8a'),
            plotHeight: 176,
          ),
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        _histogramCard(
          title: RanchStrings.of(context).text('ui256BinDetail571836'),
          subtitle: RanchStrings.of(
            context,
          ).text('uiMPerBin822c18', {'p0': '${record.binWidthUm}'}),
          chart: WoolHistogramChart(
            bins: record.distributionBins,
            binWidthUm: record.binWidthUm,
            stepLabel: RanchStrings.of(
              context,
            ).text('histogramStep', {'step': record.binWidthUm}),
            plotHeight: 204,
          ),
        ),
        const SizedBox(height: MoxtonSpacing.section),
        MoxtonCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              MoxtonSectionTitle(
                title: RanchStrings.of(context).text('reportPhotosSection'),
              ),
              const SizedBox(height: MoxtonSpacing.tight),
              for (final photo in _photos)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  onTap:
                      photo.downloadState == 'cached' && photo.localPath != null
                      ? () => _openPhotoViewer(photo.localPath!)
                      : null,
                  leading:
                      photo.downloadState == 'cached' && photo.localPath != null
                      ? ClipRRect(
                          borderRadius: BorderRadius.circular(
                            MoxtonRadius.label,
                          ),
                          child: Image.file(
                            File(photo.localPath!),
                            width: 56,
                            height: 56,
                            fit: BoxFit.cover,
                            errorBuilder: (context, error, stack) =>
                                const Icon(Icons.broken_image_outlined),
                          ),
                        )
                      : const Icon(Icons.photo_outlined),
                  title: Text(
                    RanchStrings.of(context).text(
                      photo.downloadState == 'cached'
                          ? 'photoCached'
                          : photo.downloadState == 'unavailable'
                          ? 'photoGone'
                          : 'devicePhotoKind',
                      {'variant': photo.variant},
                    ),
                  ),
                  subtitle: Text(
                    photo.downloadState == 'cached'
                        ? RanchStrings.of(context).text('reportPhotoReady')
                        : photo.downloadState == 'unavailable'
                        ? RanchStrings.of(
                            context,
                          ).text('uiTheDeviceRemovedThisImageTheTestce6dae')
                        : RanchStrings.of(
                            context,
                          ).text('uiImageNotDownloadedRecordAndACKAref8c391'),
                  ),
                  trailing: photo.downloadState == 'cached'
                      ? const Icon(
                          Icons.chevron_right,
                          color: MoxtonColors.textMuted,
                        )
                      : IconButton(
                          onPressed:
                              !ref.watch(woolCanImportProvider(widget.scope)) ||
                                  _downloading ||
                                  (record.isArchived &&
                                      photo.uploadState != 'uploaded') ||
                                  photo.downloadState == 'unavailable'
                              ? null
                              : () => _connectAndDownload(photo),
                          tooltip: RanchStrings.of(
                            context,
                          ).text('uiDownloadImage196f30'),
                          icon: const Icon(Icons.download),
                        ),
                ),
              if (_photos.isEmpty) ...[
                Text(
                  RanchStrings.of(context).text('uiImagesNotDownloaded6a31d1'),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
                if (!record.isArchived) ...[
                  const SizedBox(height: MoxtonSpacing.tight),
                  MoxtonButton(
                    variant: MoxtonButtonVariant.secondary,
                    loading: _downloading,
                    onPressed:
                        !ref.watch(woolCanImportProvider(widget.scope)) ||
                            _downloading
                        ? null
                        : _connectAndDownload,
                    icon: Icons.photo_outlined,
                    label: RanchStrings.of(
                      context,
                    ).text('uiViewDeviceImagesf169ef'),
                  ),
                ],
              ],

              if (_failure != null) ...[
                const SizedBox(height: MoxtonSpacing.tight),
                MoxtonInlineAlert(
                  message: _failure!.code == 'PHOTO_GONE'
                      ? RanchStrings.of(
                          context,
                        ).text('uiImageRemovedFromDevice410PHOTOGONEffe461')
                      : RanchStrings.of(
                          context,
                        ).text('uiImageDownloadFaileda1bfb8'),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        SelectableText(
          RanchStrings.of(
            context,
          ).text('reportRecordId', {'id': record.recordId}),
          style: Theme.of(context).textTheme.bodySmall,
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        MoxtonCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              StreamBuilder<List<LocalWoolRecord>>(
                stream: comparable,
                builder: (context, snapshot) => Text(
                  snapshot.hasData && snapshot.data!.isNotEmpty
                      ? RanchStrings.of(
                          context,
                        ).text('uiRetestComparison5f7e58', {
                          'p0':
                              Localizations.localeOf(context).languageCode ==
                                  'zh'
                              ? (snapshot.data!
                                    .map((value) => value.animalId)
                                    .join('、'))
                              : (snapshot.data!
                                    .map((value) => value.animalId)
                                    .join(', ')),
                        })
                      : RanchStrings.of(
                          context,
                        ).text('uiRetestGroupNoS8c793d', {
                          'p0': '${record.record['retest_group'] ?? '—'}',
                          'p1': '${record.record['retest_number']}',
                          'p2': '${record.record['elapsed_seconds'] ?? '—'}',
                        }),
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
              StreamBuilder<List<LocalWoolRecord>>(
                stream: comparable,
                builder: (context, snapshot) {
                  final history = (snapshot.data ?? const <LocalWoolRecord>[])
                      .where((p) => p.recordId != record.recordId)
                      .toList(growable: false);
                  if (history.isEmpty) return const SizedBox.shrink();
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const SizedBox(height: MoxtonSpacing.tight),
                      const Divider(),
                      const SizedBox(height: MoxtonSpacing.tight),
                      Text(
                        RanchStrings.of(context).text(
                          record.isTagged
                              ? 'uiEarTagHistory7353a9'
                              : 'sampleRounds',
                        ),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      for (final previous in history)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            _formatReadableTime(previous.record['time']),
                          ),
                          subtitle: Text(previous.batchName),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              MoxtonMeasurement(
                                '${previous.record['stats']['mean']}',
                                unit: RanchStrings.of(
                                  context,
                                ).text('metricMicrons'),
                              ),
                              const SizedBox(width: MoxtonSpacing.inline),
                              const Icon(
                                Icons.chevron_right,
                                color: MoxtonColors.textMuted,
                              ),
                            ],
                          ),
                          onTap: () =>
                              Navigator.of(context, rootNavigator: true).push(
                                MaterialPageRoute<void>(
                                  builder: (_) => WoolRecordPage(
                                    recordId: previous.recordId,
                                    scope: widget.scope,
                                  ),
                                ),
                              ),
                        ),
                    ],
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: MoxtonSpacing.regular),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _export(
                  context: context,
                  locale: reportLocale,
                  database: ref.read(woolDatabaseProvider),
                  scope: widget.scope,
                  contextRecords: [record],
                  batchName: '${record.animalId} · ${record.batchName}',
                ),
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: Text(RanchStrings.of(context).text('uiSharePDF60b9be')),
              ),
            ),
            const SizedBox(width: MoxtonSpacing.tight),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => _exportLongImage(
                  context: context,
                  locale: reportLocale,
                  database: ref.read(woolDatabaseProvider),
                  scope: widget.scope,
                  records: [record],
                  title: '${record.animalId} · ${record.batchName}',
                ),
                icon: const Icon(Icons.image_outlined),
                label: Text(
                  RanchStrings.of(context).text('uiShareLongImageaaeeb7'),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

Widget _histogramCard({
  required String title,
  required String subtitle,
  required WoolHistogramChart chart,
}) => MoxtonCard(
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      MoxtonSectionTitle(
        title: title,
        subtitle: subtitle,
        trailing: const Icon(
          Icons.bar_chart_rounded,
          color: MoxtonColors.textSecondary,
          size: MoxtonIconSize.regular,
        ),
      ),
      const SizedBox(height: MoxtonSpacing.tight),
      chart,
    ],
  ),
);

class WoolHistogramChart extends StatelessWidget {
  const WoolHistogramChart({
    required this.bins,
    required this.binWidthUm,
    required this.stepLabel,
    this.plotHeight,
    this.onBinSelected,
    super.key,
  });

  final List<int> bins;
  final double binWidthUm;
  final String stepLabel;
  final double? plotHeight;
  final ValueChanged<int?>? onBinSelected;

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    final overview = bins.length == 31;
    var maximum = 0;
    var peakIndex = 0;
    var totalFibers = 0;
    final cumulative = List<int>.filled(bins.length, 0);
    for (var i = 0; i < bins.length; i++) {
      final count = bins[i];
      totalFibers += count;
      cumulative[i] = totalFibers;
      if (count > maximum) {
        maximum = count;
        peakIndex = i;
      }
    }

    String rangeFor(int index) {
      if (overview) {
        return index == 30
            ? strings.text('histogramLastBin')
            : strings.text('histogramRange', {
                'start': index,
                'end': index + 1,
              });
      }
      return distributionBinLabel(index, binWidthUm);
    }

    String pct(int count) => totalFibers <= 0
        ? '0.0%'
        : '${(count * 100 / totalFibers).toStringAsFixed(1)}%';

    final yInterval = maximum <= 3 ? 1.0 : (maximum / 3).ceilToDouble();
    final maxY = maximum <= 1 ? 1.0 : (maximum / yInterval).ceil() * yInterval;
    final scaler = MediaQuery.textScalerOf(context);
    double labelWidth(String label) {
      final painter = TextPainter(
        text: TextSpan(text: label, style: MoxtonType.axis),
        textDirection: Directionality.of(context),
        textScaler: scaler,
      )..layout();
      final width = painter.width;
      painter.dispose();
      return width;
    }

    final axisWidth = labelWidth('${maxY.toInt()}') + MoxtonSpacing.tight;
    final tickWidth = labelWidth(
      overview
          ? strings.text('histogramLastTick')
          : '${(255 * binWidthUm).toInt()}',
    );
    final bottomAxisHeight =
        scaler.scale(MoxtonType.axis.fontSize!) * 1.2 + MoxtonSpacing.iconGap;
    final reducedMotion = MediaQuery.disableAnimationsOf(context);
    final fiberUnit = strings.text('chartFiberUnit');
    final restingMeta = MoxtonChartBinMeta(
      rangeLabel: stepLabel,
      primaryValue: '$totalFibers',
      primaryUnit: fiberUnit,
      details: [
        MoxtonChartMetricDetail(
          label: strings.text('chartDetailPeak'),
          value: bins.isEmpty ? '—' : rangeFor(peakIndex),
          highlight: true,
        ),
        MoxtonChartMetricDetail(
          label: strings.text('chartDetailFibers'),
          value: bins.isEmpty ? '0' : '${bins[peakIndex]}',
        ),
        MoxtonChartMetricDetail(
          label: strings.text('chartDetailStep'),
          value: stepLabel,
        ),
      ],
    );

    return Semantics(
      label: strings.text('uiBinHistogramb0b0bb', {
        'p0': '${bins.length}',
        'p1': stepLabel,
      }),
      child: MoxtonChartScrubFrame(
        itemCount: bins.length,
        plotLeftInset: axisWidth,
        plotRightInset: tickWidth / 2,
        plotTopInset: MoxtonSpacing.regular,
        plotBottomInset: bottomAxisHeight,
        plotHeight: plotHeight,
        onSelectionChanged: onBinSelected,
        restingSummary: restingMeta,
        binBuilder: (index) {
          final count = bins[index];
          final range = rangeFor(index);
          return MoxtonChartBinMeta(
            rangeLabel: range,
            primaryValue: '$count',
            primaryUnit: fiberUnit,
            details: [
              MoxtonChartMetricDetail(
                label: strings.text('chartDetailRange'),
                value: range,
                highlight: true,
              ),
              MoxtonChartMetricDetail(
                label: strings.text('chartDetailShare'),
                value: pct(count),
              ),
              MoxtonChartMetricDetail(
                label: strings.text('chartDetailCumulative'),
                value: pct(cumulative[index]),
              ),
            ],
          );
        },
        chartBuilder: (context, activeIndex, isScrubbing) => Padding(
          padding: EdgeInsetsDirectional.only(
            top: MoxtonSpacing.regular,
            end: tickWidth / 2,
          ),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final plotWidth = (constraints.maxWidth - axisWidth).clamp(
                1.0,
                double.infinity,
              );
              final pitch = plotWidth / bins.length;
              final barWidth = pitch * (overview ? .72 : .92);
              var showInterval = overview ? 5 : 32;
              while (showInterval < bins.length &&
                  showInterval * pitch < tickWidth + MoxtonSpacing.tight) {
                showInterval *= 2;
              }
              return BarChart(
                BarChartData(
                  maxY: maxY,
                  minY: 0,
                  alignment: BarChartAlignment.spaceEvenly,
                  barTouchData: BarTouchData(enabled: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    rightTitles: const AxisTitles(
                      sideTitles: SideTitles(showTitles: false),
                    ),
                    leftTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: axisWidth,
                        interval: yInterval,
                        getTitlesWidget: (value, meta) => Text(
                          value.toInt().toString(),
                          style: MoxtonType.axis,
                        ),
                      ),
                    ),
                    bottomTitles: AxisTitles(
                      sideTitles: SideTitles(
                        showTitles: true,
                        reservedSize: bottomAxisHeight,
                        interval: showInterval.toDouble(),
                        getTitlesWidget: (value, meta) {
                          final index = value.toInt();
                          if (index < 0 ||
                              index >= bins.length ||
                              index % showInterval != 0) {
                            return const SizedBox.shrink();
                          }
                          final highlightTick =
                              activeIndex != null &&
                              (activeIndex - index).abs() < showInterval / 2;
                          return Padding(
                            padding: const EdgeInsets.only(
                              top: MoxtonSpacing.iconGap,
                            ),
                            child: Text(
                              overview
                                  ? (index == 30
                                        ? strings.text('histogramLastTick')
                                        : '$index')
                                  : '${(index * binWidthUm).toInt()}',
                              style: MoxtonType.axis.copyWith(
                                color: highlightTick
                                    ? MoxtonColors.accentBright
                                    : MoxtonColors.textSecondary,
                                fontWeight: highlightTick
                                    ? FontWeight.w700
                                    : null,
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  gridData: FlGridData(
                    horizontalInterval: yInterval,
                    drawVerticalLine: false,
                    getDrawingHorizontalLine: (value) => FlLine(
                      color: MoxtonColors.chartGrid,
                      strokeWidth: 0.8,
                      dashArray: const [4, 4],
                    ),
                  ),
                  borderData: FlBorderData(show: false),
                  barGroups: [
                    for (var index = 0; index < bins.length; index++)
                      BarChartGroupData(
                        x: index,
                        barRods: [
                          BarChartRodData(
                            toY: bins[index].toDouble(),
                            width: barWidth,
                            gradient: _barGradient(
                              overview: overview,
                              index: index,
                              activeIndex: activeIndex,
                            ),
                            borderRadius: MoxtonRadius.bar,
                          ),
                        ],
                      ),
                  ],
                ),
                duration: reducedMotion
                    ? Duration.zero
                    : const Duration(milliseconds: 120),
              );
            },
          ),
        ),
      ),
    );
  }

  LinearGradient _barGradient({
    required bool overview,
    required int index,
    required int? activeIndex,
  }) {
    if (activeIndex != null) {
      if (index == activeIndex) {
        return const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [MoxtonColors.accentBright, MoxtonColors.accent],
        );
      }
      return LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          MoxtonColors.chartBarSoft.withValues(alpha: 0.36),
          MoxtonColors.chartBarSoft.withValues(alpha: 0.2),
        ],
      );
    }
    return LinearGradient(
      begin: Alignment.topCenter,
      end: Alignment.bottomCenter,
      colors: [
        overview && index == 30
            ? MoxtonColors.chartBarSoft
            : MoxtonColors.chartBar,
        MoxtonColors.chartBarSoft.withValues(alpha: .78),
      ],
    );
  }
}

class WoolShareService {
  Future<void> share(List<int> bytes, String fileName, String mimeType) async {
    if (mimeType == 'application/pdf') {
      await Printing.sharePdf(
        bytes: Uint8List.fromList(bytes),
        filename: fileName,
      );
      return;
    }
    await SharePlus.instance.share(
      ShareParams(
        files: [
          XFile.fromData(
            Uint8List.fromList(bytes),
            name: fileName,
            mimeType: mimeType,
          ),
        ],
        fileNameOverrides: [fileName],
      ),
    );
  }

  Future<void> shareImages(List<List<int>> pages, String recordId) async {
    final files = [
      for (var index = 0; index < pages.length; index++)
        XFile.fromData(
          Uint8List.fromList(pages[index]),
          name: '$recordId-${index + 1}.png',
          mimeType: 'image/png',
        ),
    ];
    await SharePlus.instance.share(
      ShareParams(
        files: files,
        fileNameOverrides: [
          for (var index = 0; index < files.length; index++)
            '$recordId-${index + 1}.png',
        ],
      ),
    );
  }
}

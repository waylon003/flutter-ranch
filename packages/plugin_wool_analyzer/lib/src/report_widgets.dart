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
import 'photo_service.dart';
import 'providers.dart';
import 'report_export.dart';

String _woolText(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

class WoolReportsPage extends ConsumerStatefulWidget {
  const WoolReportsPage({required this.scope, super.key});
  final RanchScope scope;

  @override
  ConsumerState<WoolReportsPage> createState() => _WoolReportsPageState();
}

class _WoolReportsPageState extends ConsumerState<WoolReportsPage> {
  String? _batch;
  String? _animal;
  String? _device;

  @override
  Widget build(BuildContext context) {
    final database = ref.watch(woolDatabaseProvider);
    final records = database.watchRecords(widget.scope);
    return Scaffold(
      appBar: AppBar(
        title: Text(_woolText(context, '牧场检测报告', 'Ranch reports')),
      ),
      body: StreamBuilder<List<LocalWoolRecord>>(
        stream: records,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return RanchStateView(
              state: RanchViewState.error,
              title: _woolText(
                context,
                '本地报告读取失败',
                'Local reports could not be loaded',
              ),
            );
          }
          if (!snapshot.hasData) {
            return RanchStateView(
              state: RanchViewState.loading,
              title: _woolText(context, '正在读取报告…', 'Loading reports…'),
            );
          }
          final all = snapshot.data!;
          final batches = all.map((record) => record.batchName).toSet().toList()
            ..sort();
          final animals = all.map((record) => record.animalId).toSet().toList()
            ..sort();
          final devices = all.map((record) => record.deviceSn).toSet().toList()
            ..sort();
          final filtered = all
              .where(
                (record) =>
                    (_batch == null || record.batchName == _batch) &&
                    (_animal == null || record.animalId == _animal) &&
                    (_device == null || record.deviceSn == _device),
              )
              .toList(growable: false);
          final width = MediaQuery.sizeOf(context).width;
          return ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 8,
                children: [
                  _filter(
                    _woolText(context, '全部批次', 'All batches'),
                    _batch,
                    batches,
                    (value) => setState(() => _batch = value),
                  ),
                  _filter(
                    _woolText(context, '全部耳标', 'All ear tags'),
                    _animal,
                    animals,
                    (value) => setState(() => _animal = value),
                  ),
                  _filter(
                    _woolText(context, '全部设备', 'All devices'),
                    _device,
                    devices,
                    (value) => setState(() => _device = value),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (filtered.isEmpty)
                RanchEmptyState(
                  title: all.isEmpty
                      ? _woolText(
                          context,
                          '还没有本地检测记录',
                          'No local test records yet',
                        )
                      : _woolText(
                          context,
                          '没有匹配的检测记录',
                          'No tests match these filters',
                        ),
                  description: all.isEmpty
                      ? _woolText(
                          context,
                          '扫描测毛仪并同步结构化数据后，报告会自动出现在这里。',
                          'Scan a wool analyzer and sync its records to see reports here.',
                        )
                      : _woolText(
                          context,
                          '请清除或调整批次、耳标或设备筛选。',
                          'Clear or adjust the batch, ear tag or device filters.',
                        ),
                  level: RanchEmptyLevel.page,
                )
              else ...[
                _summary(context, filtered),
                for (final group in _groupByBatch(filtered).values) ...[
                  const SizedBox(height: 24),
                  _batchReport(
                    context,
                    database,
                    widget.scope,
                    group.first.batchName,
                    group,
                    expanded: width >= 720,
                  ),
                  for (final record in group)
                    _recordRow(context, widget.scope, record),
                ],
              ],
            ],
          );
        },
      ),
    );
  }
}

Map<String, List<LocalWoolRecord>> _groupByBatch(
  List<LocalWoolRecord> records,
) {
  final result = <String, List<LocalWoolRecord>>{};
  for (final record in records) {
    result
        .putIfAbsent('${record.deviceSn}:${record.batchId}', () => [])
        .add(record);
  }
  return result;
}

Widget _filter(
  String label,
  String? selected,
  List<String> values,
  ValueChanged<String?> onChanged,
) => Container(
  constraints: const BoxConstraints(minHeight: 48),
  padding: const EdgeInsetsDirectional.only(start: 12, end: 8),
  decoration: BoxDecoration(
    color: MoxtonColors.surfaceRaised,
    borderRadius: BorderRadius.circular(MoxtonRadius.control),
    border: Border.all(color: MoxtonColors.border),
  ),
  child: DropdownButtonHideUnderline(
    child: DropdownButton<String?>(
      value: selected,
      hint: Text(label),
      dropdownColor: MoxtonColors.surfaceRaised,
      icon: const Icon(Icons.expand_more),
      iconEnabledColor: MoxtonColors.accentBright,
      style: const TextStyle(color: MoxtonColors.textPrimary, fontSize: 15),
      items: [
        DropdownMenuItem<String?>(value: null, child: Text(label)),
        for (final value in values)
          DropdownMenuItem<String?>(value: value, child: Text(value)),
      ],
      onChanged: onChanged,
    ),
  ),
);

Widget _summary(BuildContext context, List<LocalWoolRecord> records) {
  return MoxtonCard(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    child: Row(
      children: [
        Expanded(
          child: _metric(
            _woolText(context, '检测数', 'Tests'),
            '${records.length}',
          ),
        ),
        Expanded(
          child: _metric(
            _woolText(context, '去重耳标数', 'Unique ear tags'),
            '${records.map((record) => record.animalId).toSet().length}',
          ),
        ),
        Expanded(
          child: _metric(
            _woolText(context, '设备数', 'Devices'),
            '${records.map((record) => record.deviceSn).toSet().length}',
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
    const SizedBox(height: 4),
    Text(
      value,
      style: const TextStyle(
        color: MoxtonColors.textPrimary,
        fontSize: 20,
        fontWeight: FontWeight.w600,
        fontFeatures: [FontFeature.tabularFigures()],
      ),
    ),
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
  final count = records.map((record) => record.animalId).toSet().length;
  return MoxtonCard(
    padding: const EdgeInsets.fromLTRB(16, 16, 12, 8),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(batch, style: Theme.of(context).textTheme.titleLarge),
        Text(
          _woolText(
            context,
            '检测数 ${records.length}  ·  去重耳标数 $count',
            'Tests ${records.length}  ·  Unique ear tags $count',
          ),
          style: Theme.of(context).textTheme.bodyMedium,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Icon(
              merged == null ? Icons.info_outline : Icons.bar_chart_rounded,
              size: MoxtonIconSize.regular,
              color: MoxtonColors.accentBright,
            ),
            const SizedBox(width: 7),
            Expanded(
              child: Text(
                merged != null
                    ? _woolText(
                        context,
                        '合并 256 档  ·  ${merged.stepLabel}  ·  基于分箱估算',
                        'Merged 256 bins · ${merged.stepLabel} · Estimated from bins',
                      )
                    : _woolText(
                        context,
                        '各检测步长不同，不能直接合并分布',
                        'Bin widths differ; distributions cannot be merged',
                      ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
          ],
        ),
        if (merged != null)
          SizedBox(
            height: expanded ? 210 : 160,
            child: WoolHistogramChart(
              bins: merged.bins,
              binWidthUm: merged.binWidthUm,
              stepLabel: merged.stepLabel,
            ),
          ),
        Align(
          alignment: AlignmentDirectional.centerEnd,
          child: Wrap(
            children: [
              TextButton.icon(
                onPressed: () => _export(
                  locale: locale,
                  database: database,
                  scope: scope,
                  contextRecords: records,
                  batchName: batch,
                ),
                icon: const Icon(Icons.picture_as_pdf_outlined),
                label: const Text('PDF'),
              ),
              TextButton.icon(
                onPressed: () => _exportLongImage(
                  locale: locale,
                  database: database,
                  scope: scope,
                  records: records,
                  title: batch,
                ),
                icon: const Icon(Icons.image_outlined),
                label: Text(_woolText(context, '长图', 'Long image')),
              ),
            ],
          ),
        ),
      ],
    ),
  );
}

Future<void> _export({
  required String locale,
  required RanchDatabase database,
  required RanchScope scope,
  required List<LocalWoolRecord> contextRecords,
  required String batchName,
}) async {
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
      photosByRecordId: await _cachedPreviews(database, scope, contextRecords),
    ),
  );
  await WoolShareService().share(
    bytes,
    'moxton-wool-report.pdf',
    'application/pdf',
  );
}

Future<void> _exportLongImage({
  required String locale,
  required RanchDatabase database,
  required RanchScope scope,
  required List<LocalWoolRecord> records,
  required String title,
}) async {
  final pages = await const WoolReportExporter().longImages(
    WoolReportDocument(
      title: title,
      locale: locale,
      records: records,
      missingPhotoCount: await _missingPhotoCount(database, scope, records),
      photosByRecordId: await _cachedPreviews(database, scope, records),
    ),
  );
  await WoolShareService().shareImages(pages, 'batch-report');
}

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
  LocalWoolRecord record,
) => ListTile(
  contentPadding: EdgeInsets.zero,
  title: Text(record.animalId),
  subtitle: Text('${record.record['time']}  ·  ${record.deviceSn}'),
  trailing: Text(
    '${record.record['stats']['mean']} μm  ·  ${record.record['stats']['cv']}%',
  ),
  onTap: () => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => WoolRecordPage(recordId: record.recordId, scope: scope),
    ),
  ),
);

Widget _heroMetric(
  BuildContext context,
  String label,
  String value,
  String unit,
  IconData icon,
) => MoxtonCard(
  padding: const EdgeInsets.all(16),
  backgroundColor: MoxtonColors.surfaceRaised,
  child: Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        children: [
          Icon(
            icon,
            size: MoxtonIconSize.regular,
            color: MoxtonColors.accentBright,
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelLarge?.copyWith(
                color: MoxtonColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 10),
      Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Expanded(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.headlineSmall?.copyWith(
                color: MoxtonColors.accentBright,
                fontSize: 27,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          const SizedBox(width: 5),
          Text(
            unit,
            style: Theme.of(
              context,
            ).textTheme.bodyMedium?.copyWith(color: MoxtonColors.textPrimary),
          ),
        ],
      ),
    ],
  ),
);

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
      final record = await database.readRecord(widget.scope, widget.recordId);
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
    setState(() {
      _downloading = true;
      _failure = null;
    });
    try {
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

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(_woolText(context, '单次检测', 'Test details'))),
    body: _loading
        ? const Center(child: CircularProgressIndicator())
        : _failure != null && _record == null
        ? Center(
            child: Text(
              _failure!.code ??
                  _woolText(context, '读取失败', 'Could not load the record'),
            ),
          )
        : _record == null
        ? RanchEmptyState(
            title: _woolText(
              context,
              '本机未找到该检测记录',
              'Record not found on this device',
            ),
            level: RanchEmptyLevel.page,
          )
        : _content(_record!),
  );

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
                    (value.animalId == record.animalId ||
                        record.record['comparison_id'] ==
                            value.record['record_id'] ||
                        value.record['comparison_id'] == record.recordId),
              )
              .toList(),
        );
    return ListView(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      children: [
        MoxtonCard(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _woolText(context, '耳标', 'Ear tag'),
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: MoxtonColors.textSecondary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                record.animalId,
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              const SizedBox(height: 6),
              Text(
                '${record.batchName}  ·  ${record.deviceSn}',
                style: Theme.of(context).textTheme.bodyMedium,
              ),
              const SizedBox(height: 3),
              Text(
                '${record.record['time']}',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: _heroMetric(
                context,
                _woolText(context, '平均细度', 'Mean diameter'),
                '${stats['mean']}',
                'μm',
                Icons.straighten,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: _heroMetric(
                context,
                'CV',
                '${stats['cv']}',
                '%',
                Icons.show_chart,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        MoxtonCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
          child: Text(
            _woolText(
              context,
              '最小 ${stats['minimum']} μm  ·  最大 ${stats['maximum']} μm  ·  中位数 ${stats['median']} μm',
              'Min ${stats['minimum']} μm · Max ${stats['maximum']} μm · Median ${stats['median']} μm',
            ),
            style: Theme.of(context).textTheme.bodyMedium,
          ),
        ),
        const SizedBox(height: 18),
        MoxtonCard(
          padding: const EdgeInsets.fromLTRB(12, 12, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 6, end: 6),
                child: MoxtonSectionTitle(
                  title: _woolText(context, '31 档展示分布', '31-bin overview'),
                  subtitle: _woolText(context, '每档 1 μm', '1 μm per bin'),
                  trailing: const Icon(
                    Icons.bar_chart_rounded,
                    color: MoxtonColors.accentBright,
                    size: MoxtonIconSize.regular,
                  ),
                ),
              ),
              SizedBox(
                height: 184,
                child: WoolHistogramChart(
                  bins: record.statsBins,
                  binWidthUm: 1,
                  stepLabel: _woolText(
                    context,
                    '31 档 · 1 μm',
                    '31 bins · 1 μm',
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        MoxtonCard(
          padding: const EdgeInsets.fromLTRB(12, 12, 8, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsetsDirectional.only(start: 6, end: 6),
                child: MoxtonSectionTitle(
                  title: _woolText(context, '256 档高精度分布', '256-bin detail'),
                  subtitle: _woolText(
                    context,
                    '步长 ${record.binWidthUm} μm',
                    '${record.binWidthUm} μm per bin',
                  ),
                  trailing: const Icon(
                    Icons.multiline_chart,
                    color: MoxtonColors.accentBright,
                    size: MoxtonIconSize.regular,
                  ),
                ),
              ),
              SizedBox(
                height: 220,
                child: WoolHistogramChart(
                  bins: record.distributionBins,
                  binWidthUm: record.binWidthUm,
                  stepLabel: '2^k = ${record.binWidthUm} μm',
                ),
              ),
            ],
          ),
        ),
        StreamBuilder<List<LocalWoolRecord>>(
          stream: comparable,
          builder: (context, snapshot) =>
              snapshot.hasData && snapshot.data!.isNotEmpty
              ? Text(
                  _woolText(
                    context,
                    '复测 / 对比：${snapshot.data!.map((value) => value.animalId).join('、')}',
                    'Retest / comparison: ${snapshot.data!.map((value) => value.animalId).join(', ')}',
                  ),
                )
              : Text(
                  _woolText(
                    context,
                    '复测组 ${record.record['retest_group'] ?? '—'}  ·  序号 ${record.record['retest_number']}  ·  耗时 ${record.record['elapsed_seconds'] ?? '—'} s',
                    'Retest group ${record.record['retest_group'] ?? '—'} · No. ${record.record['retest_number']} · ${record.record['elapsed_seconds'] ?? '—'} s',
                  ),
                ),
        ),
        for (final photo in _photos)
          ListTile(
            leading: photo.downloadState == 'cached' && photo.localPath != null
                ? Image.file(
                    File(photo.localPath!),
                    width: 64,
                    height: 64,
                    fit: BoxFit.cover,
                    errorBuilder: (context, error, stack) =>
                        const Icon(Icons.broken_image_outlined),
                  )
                : const Icon(Icons.photo_outlined),
            title: Text(
              _woolText(
                context,
                photo.downloadState == 'cached'
                    ? '已下载图片'
                    : photo.downloadState == 'unavailable'
                    ? '图片已被设备清理'
                    : '设备图片 ${photo.variant}',
                photo.downloadState == 'cached'
                    ? 'Image downloaded'
                    : photo.downloadState == 'unavailable'
                    ? 'Image removed from device'
                    : 'Device image ${photo.variant}',
              ),
            ),
            subtitle: Text(
              photo.localPath ??
                  (photo.downloadState == 'unavailable'
                      ? 'PHOTO_GONE'
                      : _woolText(
                          context,
                          '图片未下载，不影响检测数据和 ACK',
                          'Image not downloaded; record and ACK are unaffected',
                        )),
            ),
            trailing: photo.downloadState == 'cached'
                ? null
                : IconButton(
                    onPressed:
                        _downloading || photo.downloadState == 'unavailable'
                        ? null
                        : () => _connectAndDownload(photo),
                    tooltip: _woolText(context, '下载图片', 'Download image'),
                    icon: const Icon(Icons.download),
                  ),
          ),
        if (_photos.isEmpty) ...[
          Text(_woolText(context, '未下载图片', 'Images not downloaded')),
          OutlinedButton.icon(
            onPressed: _downloading ? null : _connectAndDownload,
            icon: const Icon(Icons.photo_outlined),
            label: Text(_woolText(context, '查看设备图片', 'View device images')),
          ),
        ],
        if (_downloading) const LinearProgressIndicator(),
        if (_failure != null)
          Text(
            _failure!.code == 'PHOTO_GONE'
                ? _woolText(
                    context,
                    '图片已被设备清理（410 PHOTO_GONE）',
                    'Image removed from device (410 PHOTO_GONE)',
                  )
                : _failure!.code ??
                      _woolText(context, '图片下载失败', 'Image download failed'),
          ),
        Wrap(
          spacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => _export(
                locale: reportLocale,
                database: ref.read(woolDatabaseProvider),
                scope: widget.scope,
                contextRecords: [record],
                batchName: '${record.animalId} · ${record.batchName}',
              ),
              icon: const Icon(Icons.picture_as_pdf_outlined),
              label: Text(_woolText(context, '分享 PDF', 'Share PDF')),
            ),
            OutlinedButton.icon(
              onPressed: () => _exportLongImage(
                locale: reportLocale,
                database: ref.read(woolDatabaseProvider),
                scope: widget.scope,
                records: [record],
                title: '${record.animalId} · ${record.batchName}',
              ),
              icon: const Icon(Icons.image_outlined),
              label: Text(_woolText(context, '分享长图', 'Share long image')),
            ),
          ],
        ),
        FutureBuilder<List<LocalWoolRecord>>(
          future: ref
              .read(woolDatabaseProvider)
              .listRecords(widget.scope, animalId: record.animalId),
          builder: (context, snapshot) => snapshot.hasData
              ? Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Divider(),
                    Text(
                      _woolText(context, '耳标历次检测', 'Ear tag history'),
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    for (final previous in snapshot.data!)
                      if (previous.recordId != record.recordId)
                        Text(
                          '${previous.record['time']}  ·  ${previous.record['stats']['mean']} μm',
                        ),
                  ],
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}

class WoolHistogramChart extends StatelessWidget {
  const WoolHistogramChart({
    required this.bins,
    required this.binWidthUm,
    required this.stepLabel,
    super.key,
  });
  final List<int> bins;
  final double binWidthUm;
  final String stepLabel;

  @override
  Widget build(BuildContext context) {
    final maximum = bins.fold<int>(
      0,
      (value, count) => count > value ? count : value,
    );
    final showInterval = bins.length == 31 ? 5 : 32;
    final style = Theme.of(context).textTheme.labelSmall?.copyWith(
      color: MoxtonColors.textSecondary,
      fontSize: 11,
      fontFeatures: const [FontFeature.tabularFigures()],
    );
    return Semantics(
      label: _woolText(
        context,
        '${bins.length} 档直方图，$stepLabel',
        '${bins.length}-bin histogram, $stepLabel',
      ),
      child: Padding(
        padding: const EdgeInsetsDirectional.only(top: 12, end: 8, bottom: 8),
        child: BarChart(
          BarChartData(
            maxY: maximum == 0 ? 1 : maximum.toDouble(),
            minY: 0,
            alignment: BarChartAlignment.spaceEvenly,
            barTouchData: BarTouchData(
              touchTooltipData: BarTouchTooltipData(
                getTooltipItem: (group, groupIndex, rod, rodIndex) =>
                    BarTooltipItem(
                      '${bins.length == 31 ? '${group.x == 30 ? '≥30' : group.x} μm' : distributionBinLabel(group.x, binWidthUm)}\n${rod.toY.toInt()}',
                      style ??
                          const TextStyle(
                            color: MoxtonColors.textPrimary,
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                          ),
                    ),
              ),
            ),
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
                  reservedSize: 40,
                  interval: maximum == 0
                      ? 1
                      : (maximum / 3).clamp(1, double.infinity),
                  getTitlesWidget: (value, meta) =>
                      Text(value.toInt().toString(), style: style),
                ),
              ),
              bottomTitles: AxisTitles(
                sideTitles: SideTitles(
                  showTitles: true,
                  reservedSize: 32,
                  interval: showInterval.toDouble(),
                  getTitlesWidget: (value, meta) {
                    final index = value.toInt();
                    if (index < 0 ||
                        index >= bins.length ||
                        index % showInterval != 0) {
                      return const SizedBox.shrink();
                    }
                    return Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        bins.length == 31
                            ? (index == 30 ? '≥30' : '$index')
                            : '${(index * binWidthUm).toInt()}',
                        style: style,
                      ),
                    );
                  },
                ),
              ),
            ),
            gridData: FlGridData(
              horizontalInterval: maximum == 0
                  ? 1
                  : (maximum / 3).clamp(1, double.infinity),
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
                      width: bins.length == 31 ? 5 : 2.3,
                      color: bins.length == 31 && index == 30
                          ? MoxtonColors.chartBarSoft
                          : MoxtonColors.chartBar,
                      borderRadius: const BorderRadius.vertical(
                        top: Radius.circular(3),
                      ),
                    ),
                  ],
                ),
            ],
          ),
          duration: const Duration(milliseconds: 140),
        ),
      ),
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

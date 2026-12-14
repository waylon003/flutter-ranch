import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

final ranchDatabaseProvider = Provider<RanchDatabase>(
  (ref) => throw StateError('Override ranchDatabaseProvider in the host app.'),
);

final ranchLocalSummaryProvider = StreamProvider.autoDispose
    .family<LocalSyncSummary, RanchScope>(
      (ref, scope) => ref.watch(ranchDatabaseProvider).watchSyncSummary(scope),
    );

String _text(BuildContext context, String zh, String en) =>
    Localizations.localeOf(context).languageCode == 'zh' ? zh : en;

// 只读呈现既有账号与牧场范围的缓存。
final ranchCachedZonesProvider = StreamProvider.autoDispose
    .family<List<LocalZone>, RanchScope>((ref, scope) {
      final database = ref.watch(ranchDatabaseProvider);
      return (database.select(
        database.localZones,
      )..where((row) => row.accountId.equals(scope.userId))).watch().map(
        (rows) => rows
            .where((row) => row.ranchId == scope.ranchId)
            .toList(growable: false),
      );
    });

final ranchCachedDevicesProvider = StreamProvider.autoDispose
    .family<List<LocalDevice>, RanchScope>((ref, scope) {
      final database = ref.watch(ranchDatabaseProvider);
      return (database.select(
        database.localDevices,
      )..where((row) => row.accountId.equals(scope.userId))).watch().map(
        (rows) => rows
            .where((row) => row.ranchId == scope.ranchId)
            .toList(growable: false),
      );
    });

class RanchHomePage extends ConsumerStatefulWidget {
  const RanchHomePage({required this.scope, required this.onScan, super.key});
  final RanchScope scope;
  final VoidCallback onScan;

  @override
  ConsumerState<RanchHomePage> createState() => _RanchHomePageState();
}

class _RanchHomePageState extends ConsumerState<RanchHomePage> {
  String? _zoneId;
  RanchScope get scope => widget.scope;
  VoidCallback get onScan => widget.onScan;

  @override
  void didUpdateWidget(covariant RanchHomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != scope) _zoneId = null;
  }

  @override
  Widget build(BuildContext context) {
    final zones =
        ref.watch(ranchCachedZonesProvider(scope)).valueOrNull ??
        const <LocalZone>[];
    final devices =
        ref.watch(ranchCachedDevicesProvider(scope)).valueOrNull ??
        const <LocalDevice>[];
    final selectedZone = zones
        .where((zone) => zone.zoneId == _zoneId)
        .firstOrNull;
    return Scaffold(
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Moxton Ranch',
                        style: Theme.of(context).textTheme.labelSmall?.copyWith(
                          color: MoxtonColors.accentBright,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      TextButton(
                        onPressed: () => showModalBottomSheet<void>(
                          context: context,
                          showDragHandle: true,
                          builder: (context) => SafeArea(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    _text(context, '选择牧场', 'Select ranch'),
                                    style: Theme.of(
                                      context,
                                    ).textTheme.titleLarge,
                                  ),
                                  const SizedBox(height: 16),
                                  ListTile(
                                    contentPadding: EdgeInsets.zero,
                                    title: Text(
                                      _text(context, '我的牧场', 'My ranch'),
                                    ),
                                    subtitle: Text(
                                      _text(
                                        context,
                                        '当前本机牧场',
                                        'Current ranch on this phone',
                                      ),
                                    ),
                                    trailing: const Icon(
                                      Icons.check,
                                      size: MoxtonIconSize.regular,
                                    ),
                                    onTap: () => Navigator.pop(context),
                                  ),
                                  Text(
                                    _text(
                                      context,
                                      '其他授权牧场将在端云连接后显示',
                                      'Other authorized ranches appear when cloud access is connected',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                        style: TextButton.styleFrom(
                          padding: EdgeInsets.zero,
                          alignment: AlignmentDirectional.centerStart,
                          foregroundColor: MoxtonColors.textPrimary,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Flexible(
                              child: Text(
                                _text(context, '我的牧场', 'My ranch'),
                                style: Theme.of(context).textTheme.titleLarge,
                              ),
                            ),
                            const SizedBox(width: 8),
                            const Icon(
                              Icons.expand_more,
                              size: MoxtonIconSize.regular,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: onScan,
                  tooltip: _text(context, '扫描测毛仪', 'Scan wool analyzer'),
                  icon: const Icon(
                    Icons.qr_code_scanner,
                    size: MoxtonIconSize.prominent,
                  ),
                  style: IconButton.styleFrom(
                    minimumSize: const Size(52, 52),
                    foregroundColor: MoxtonColors.accentBright,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 20),
            _RanchMapPreview(
              zones: zones,
              selectedZoneId: selectedZone?.zoneId,
            ),
            const SizedBox(height: 24),
            MoxtonSectionTitle(title: _text(context, '分区', 'Zones')),
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _ZoneChip(
                    label: _text(context, '全部分区', 'All zones'),
                    selected: selectedZone == null,
                    onSelected: () => setState(() => _zoneId = null),
                  ),
                  for (final zone in zones) ...[
                    const SizedBox(width: 8),
                    _ZoneChip(
                      label: zone.name,
                      selected: selectedZone?.zoneId == zone.zoneId,
                      onSelected: () => setState(() => _zoneId = zone.zoneId),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 20),
            MoxtonSectionTitle(
              title: _text(context, '测毛仪', 'Wool analyzer'),
              subtitle: _text(
                context,
                '检测记录先保存到本机',
                'Test records are saved on this phone first',
              ),
            ),
            const SizedBox(height: 10),
            ref
                .watch(ranchLocalSummaryProvider(scope))
                .when(
                  loading: () => const _HomeLoadingCard(),
                  error: (error, stack) => MoxtonCard(
                    child: RanchStateView(
                      state: RanchViewState.error,
                      title: _text(
                        context,
                        '无法读取本地摘要',
                        'Could not read local summary',
                      ),
                    ),
                  ),
                  data: (summary) => StreamBuilder<List<LocalWoolRecord>>(
                    stream: ref
                        .watch(ranchDatabaseProvider)
                        .watchRecords(scope),
                    builder: (context, snapshot) => _AnalyzerOverviewCard(
                      summary: summary,
                      records: snapshot.data ?? const [],
                      onScan: onScan,
                    ),
                  ),
                ),
            for (final device in devices.where(
              (device) =>
                  selectedZone == null || device.zoneId == selectedZone.zoneId,
            )) ...[
              const SizedBox(height: 12),
              MoxtonCard(
                child: Row(
                  children: [
                    const Icon(
                      Icons.sensors_outlined,
                      size: MoxtonIconSize.prominent,
                      color: MoxtonColors.accentBright,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            device.name,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _text(
                              context,
                              '本机已缓存 · 扫码检查连接',
                              'Cached on this phone · scan to connect',
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: onScan,
                      tooltip: _text(
                        context,
                        '扫码同步此设备',
                        'Scan to sync this device',
                      ),
                      icon: const Icon(
                        Icons.qr_code_scanner,
                        size: MoxtonIconSize.regular,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _RanchMapPreview extends StatelessWidget {
  const _RanchMapPreview({required this.zones, this.selectedZoneId});
  final List<LocalZone> zones;
  final String? selectedZoneId;

  @override
  Widget build(BuildContext context) {
    final boundaries = <String, List<Offset>>{};
    for (final zone in zones) {
      try {
        final json =
            jsonDecode(zone.boundaryGeoJson ?? '{}') as Map<String, dynamic>;
        if (json['type'] != 'Polygon') continue;
        final ring = (json['coordinates'] as List).first as List;
        final points = ring
            .map(
              (point) => Offset(
                (point[0] as num).toDouble(),
                (point[1] as num).toDouble(),
              ),
            )
            .toList();
        if (points.length >= 4 &&
            points.every((point) => point.dx.isFinite && point.dy.isFinite)) {
          boundaries[zone.zoneId] = points;
        }
      } on Object {
        // 无法解析的缓存几何不进入只读轮廓预览。
      }
    }
    return MoxtonCard(
      padding: const EdgeInsets.all(MoxtonSpace.md),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 160),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MoxtonAdaptiveHeader(
              title: Row(
                children: [
                  const Icon(
                    Icons.satellite_alt_outlined,
                    color: MoxtonColors.accentBright,
                    size: MoxtonIconSize.regular,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _text(context, '牧场地图', 'Ranch map'),
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                ],
              ),
              status: MoxtonStatusBadge(
                label: boundaries.isEmpty
                    ? _text(context, '无离线缓存', 'No offline cache')
                    : _text(context, '离线轮廓', 'Offline outlines'),
                color: MoxtonColors.textSecondary,
                icon: Icons.cloud_off_outlined,
              ),
            ),
            if (boundaries.isNotEmpty)
              SizedBox(
                height: 96,
                width: double.infinity,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Semantics(
                    label: _text(
                      context,
                      '缓存分区边界，非卫星底图',
                      'Cached zone boundaries, not satellite imagery',
                    ),
                    child: CustomPaint(
                      size: Size.infinite,
                      painter: _BoundaryPainter(boundaries, selectedZoneId),
                    ),
                  ),
                ),
              )
            else
              const SizedBox(height: 40),
            if (boundaries.isEmpty)
              Row(
                children: [
                  const Icon(
                    Icons.map_outlined,
                    color: MoxtonColors.textMuted,
                    size: MoxtonIconSize.prominent,
                  ),
                  const SizedBox(width: MoxtonSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          _text(
                            context,
                            '暂无已缓存的分区边界',
                            'No cached zone boundaries',
                          ),
                          style: Theme.of(context).textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          _text(
                            context,
                            '卫星地图接入后可查看牧场边界',
                            'Ranch boundaries appear when maps are connected',
                          ),
                          style: Theme.of(context).textTheme.bodyMedium,
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            if (boundaries.isNotEmpty)
              Text(
                _text(
                  context,
                  '离线轮廓，非卫星底图',
                  'Offline outlines, not satellite imagery',
                ),
                style: Theme.of(context).textTheme.bodySmall,
              ),
          ],
        ),
      ),
    );
  }
}

class _BoundaryPainter extends CustomPainter {
  const _BoundaryPainter(this.boundaries, this.selectedZoneId);
  final Map<String, List<Offset>> boundaries;
  final String? selectedZoneId;

  @override
  void paint(Canvas canvas, Size size) {
    final all = boundaries.values.expand((points) => points);
    final minX = all.map((point) => point.dx).reduce(math.min);
    final maxX = all.map((point) => point.dx).reduce(math.max);
    final minY = all.map((point) => point.dy).reduce(math.min);
    final maxY = all.map((point) => point.dy).reduce(math.max);
    // 局部投影保持牧场附近经纬度方向的比例。
    final longitudeScale = math
        .cos((minY + maxY) / 2 * math.pi / 180)
        .abs()
        .clamp(.01, 1.0);
    final width = math.max((maxX - minX) * longitudeScale, 1e-8);
    final height = math.max(maxY - minY, 1e-8);
    final scale = math.min(
      (size.width - 16) / width,
      (size.height - 16) / height,
    );
    final origin = Offset(
      (size.width - width * scale) / 2,
      (size.height - height * scale) / 2,
    );
    for (final entry in boundaries.entries) {
      final path = Path();
      for (var i = 0; i < entry.value.length; i++) {
        final point = entry.value[i];
        final x = origin.dx + (point.dx - minX) * longitudeScale * scale;
        final y = origin.dy + (maxY - point.dy) * scale;
        if (i == 0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      path.close();
      final color = entry.key == selectedZoneId || selectedZoneId == null
          ? MoxtonColors.accentBright
          : MoxtonColors.textSecondary;
      canvas.drawPath(path, Paint()..color = color.withValues(alpha: .10));
      canvas.drawPath(
        path,
        Paint()
          ..color = color
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.5,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _BoundaryPainter oldDelegate) =>
      oldDelegate.boundaries != boundaries ||
      oldDelegate.selectedZoneId != selectedZoneId;
}

class _ZoneChip extends StatelessWidget {
  const _ZoneChip({
    required this.label,
    required this.selected,
    required this.onSelected,
  });
  final String label;
  final bool selected;
  final VoidCallback onSelected;

  @override
  Widget build(BuildContext context) => ChoiceChip(
    label: Text(label),
    selected: selected,
    onSelected: (_) => onSelected(),
    showCheckmark: false,
    labelStyle: Theme.of(context).textTheme.labelLarge?.copyWith(
      color: selected ? MoxtonColors.accentBright : MoxtonColors.textSecondary,
    ),
    side: BorderSide(
      color: selected ? MoxtonColors.accent : MoxtonColors.border,
    ),
  );
}

class _HomeLoadingCard extends StatelessWidget {
  const _HomeLoadingCard();

  @override
  Widget build(BuildContext context) => const MoxtonCard(
    child: Padding(
      padding: EdgeInsets.symmetric(vertical: 20),
      child: Center(child: CircularProgressIndicator()),
    ),
  );
}

class _AnalyzerOverviewCard extends StatelessWidget {
  const _AnalyzerOverviewCard({
    required this.summary,
    required this.records,
    required this.onScan,
  });

  final LocalSyncSummary summary;
  final List<LocalWoolRecord> records;
  final VoidCallback onScan;

  LocalWoolRecord? _latestRecord() {
    if (records.isEmpty) return null;
    final sorted = [...records]
      ..sort((a, b) => _recordDate(b).compareTo(_recordDate(a)));
    return sorted.first;
  }

  DateTime _recordDate(LocalWoolRecord record) {
    final value = record.record['measured_at'] ?? record.record['time'];
    if (value is String) return DateTime.tryParse(value) ?? DateTime(0);
    return DateTime(0);
  }

  @override
  Widget build(BuildContext context) {
    final latest = _latestRecord();
    final hasDevices = summary.deviceCount > 0;
    return MoxtonCard(
      padding: const EdgeInsets.all(MoxtonSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MoxtonAdaptiveHeader(
            title: Row(
              children: [
                const SizedBox(
                  width: 44,
                  height: 44,
                  child: Icon(
                    Icons.sensors_outlined,
                    color: MoxtonColors.accentBright,
                    size: MoxtonIconSize.prominent,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _text(context, '设备与同步', 'Device and sync'),
                        style: Theme.of(context).textTheme.titleMedium,
                      ),
                      const SizedBox(height: 3),
                      Text(
                        hasDevices
                            ? _text(
                                context,
                                '本机已记录 ${summary.deviceCount} 台测毛仪',
                                '${summary.deviceCount} analyzer(s) recorded on this phone',
                              )
                            : _text(
                                context,
                                '尚未同步测毛仪',
                                'No analyzer synced yet',
                              ),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
              ],
            ),
            status: MoxtonStatusBadge(
              label: hasDevices
                  ? _text(context, '本机可用', 'On this phone')
                  : _text(context, '待扫码', 'Ready to scan'),
              color: hasDevices ? MoxtonColors.success : MoxtonColors.warning,
              icon: hasDevices ? Icons.check_circle_outline : Icons.qr_code_2,
            ),
          ),
          const SizedBox(height: 14),
          const Divider(),
          const SizedBox(height: 13),
          if (latest == null)
            Text(
              _text(context, '暂无本机检测记录', 'No local test records yet'),
              style: Theme.of(context).textTheme.bodyMedium,
            )
          else ...[
            Text(
              _text(context, '最近检测', 'Latest test'),
              style: Theme.of(context).textTheme.labelMedium?.copyWith(
                color: MoxtonColors.textSecondary,
              ),
            ),
            const SizedBox(height: 5),
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${latest.animalId}  ·  ${latest.deviceSn}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                ),
                const SizedBox(width: 8),
                Text(
                  '${latest.record['stats']['mean']} μm',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    color: MoxtonColors.accentBright,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: _homeMetric(
                  context,
                  _text(context, '检测记录', 'Tests'),
                  summary.recordCount,
                ),
              ),
              Expanded(
                child: _homeMetric(
                  context,
                  _text(context, '不同耳标', 'Ear tags'),
                  summary.uniqueAnimalCount,
                ),
              ),
              Expanded(
                child: _homeMetric(
                  context,
                  _text(context, '待上云', 'Waiting for cloud'),
                  summary.pendingCloudCount,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: onScan,
              icon: const Icon(Icons.qr_code_scanner),
              label: Text(_text(context, '扫码同步测毛仪', 'Scan and sync analyzer')),
            ),
          ),
          if (summary.pendingAckCount > 0 || summary.failedAckCount > 0) ...[
            const SizedBox(height: 6),
            Text(
              _text(
                context,
                '设备确认待处理 ${summary.pendingAckCount} 条 · 失败 ${summary.failedAckCount} 条',
                '${summary.pendingAckCount} device ACK pending · ${summary.failedAckCount} failed',
              ),
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ],
        ],
      ),
    );
  }

  Widget _homeMetric(BuildContext context, String label, int value) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 3),
      Text(
        '$value',
        style: Theme.of(context).textTheme.titleMedium?.copyWith(
          fontFeatures: const [FontFeature.tabularFigures()],
        ),
      ),
    ],
  );
}

class RanchProfilePage extends ConsumerWidget {
  const RanchProfilePage({
    required this.scope,
    required this.onLocaleChanged,
    required this.developmentBootstrap,
    super.key,
  });

  final RanchScope scope;
  final ValueChanged<Locale> onLocaleChanged;
  final bool developmentBootstrap;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
        children: [
          Text(
            _text(context, '我的', 'Profile'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 16),
          MoxtonCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: Row(
              children: [
                const SizedBox(
                  width: 64,
                  height: 64,
                  child: Center(
                    child: Icon(
                      Icons.person_outline,
                      color: MoxtonColors.accentBright,
                      size: MoxtonIconSize.prominent,
                    ),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        _text(context, '牧场成员', 'Ranch member'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        developmentBootstrap
                            ? _text(
                                context,
                                '本机开发账号',
                                'Local development account',
                              )
                            : _text(
                                context,
                                'Moxton 牧场账号',
                                'Moxton ranch account',
                              ),
                        style: Theme.of(context).textTheme.bodyMedium,
                      ),
                    ],
                  ),
                ),
                if (developmentBootstrap)
                  const MoxtonStatusBadge(
                    label: 'DEV',
                    color: MoxtonColors.warning,
                  )
                else
                  const Icon(
                    Icons.chevron_right,
                    color: MoxtonColors.textMuted,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          _ProfileMenuGroup(
            children: [
              _ProfileMenuRow(
                icon: Icons.person_outline,
                label: _text(context, '个人资料与账号', 'Profile and account'),
              ),
              const Divider(indent: 54, endIndent: 12),
              _ProfileMenuRow(
                icon: Icons.location_on_outlined,
                label: _text(context, '牧场与成员', 'Ranch and members'),
              ),
            ],
          ),
          const SizedBox(height: 16),
          MoxtonCard(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MoxtonSectionTitle(
                  title: _text(context, '语言', 'Language'),
                  trailing: const Icon(
                    Icons.translate,
                    color: MoxtonColors.accent,
                    size: 20,
                  ),
                ),
                const SizedBox(height: 12),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<String>(
                    segments: const [
                      ButtonSegment(value: 'zh', label: Text('简体中文')),
                      ButtonSegment(value: 'en', label: Text('English')),
                    ],
                    selected: {Localizations.localeOf(context).languageCode},
                    onSelectionChanged: (selection) => onLocaleChanged(
                      selection.first == 'zh'
                          ? const Locale('zh', 'CN')
                          : const Locale('en', 'AU'),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          ref
              .watch(ranchLocalSummaryProvider(scope))
              .when(
                loading: () => const _HomeLoadingCard(),
                error: (error, stack) => MoxtonCard(
                  child: RanchStateView(
                    state: RanchViewState.error,
                    title: _text(
                      context,
                      '无法读取本机状态',
                      'Could not read local status',
                    ),
                  ),
                ),
                data: (value) => _LocalSyncCard(value: value),
              ),
          const SizedBox(height: 16),
          _ProfileMenuGroup(
            children: [
              _ProfileMenuRow(
                icon: Icons.privacy_tip_outlined,
                label: _text(context, '隐私与数据', 'Privacy and data'),
              ),
              const Divider(indent: 54, endIndent: 12),
              _ProfileMenuRow(
                icon: Icons.chat_bubble_outline,
                label: _text(context, '反馈与帮助', 'Feedback and help'),
              ),
            ],
          ),
        ],
      ),
    ),
  );
}

class _LocalSyncCard extends StatelessWidget {
  const _LocalSyncCard({required this.value});
  final LocalSyncSummary value;

  @override
  Widget build(BuildContext context) => MoxtonCard(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        MoxtonSectionTitle(
          title: _text(context, '本机同步摘要', 'On-device sync summary'),
          trailing: const Icon(
            Icons.sync,
            color: MoxtonColors.accent,
            size: 20,
          ),
        ),
        const SizedBox(height: 10),
        Wrap(
          spacing: 18,
          runSpacing: 8,
          children: [
            _syncCount(
              context,
              _text(context, '记录', 'Records'),
              value.recordCount,
            ),
            _syncCount(
              context,
              _text(context, '耳标', 'Ear tags'),
              value.uniqueAnimalCount,
            ),
            _syncCount(
              context,
              _text(context, '待 ACK', 'ACK pending'),
              value.pendingAckCount,
            ),
            _syncCount(
              context,
              _text(context, '待上云', 'Cloud pending'),
              value.pendingCloudCount,
            ),
          ],
        ),
      ],
    ),
  );

  Widget _syncCount(BuildContext context, String label, int count) => RichText(
    text: TextSpan(
      style: Theme.of(context).textTheme.bodyMedium,
      children: [
        TextSpan(text: '$label  '),
        TextSpan(
          text: '$count',
          style: const TextStyle(
            color: MoxtonColors.textPrimary,
            fontWeight: FontWeight.w600,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );
}

class _ProfileMenuGroup extends StatelessWidget {
  const _ProfileMenuGroup({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => MoxtonCard(
    padding: EdgeInsets.zero,
    child: Column(children: children),
  );
}

class _ProfileMenuRow extends StatelessWidget {
  const _ProfileMenuRow({required this.icon, required this.label});
  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 64,
    child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Row(
        children: [
          Icon(icon, color: MoxtonColors.accent, size: MoxtonIconSize.regular),
          const SizedBox(width: 12),
          Expanded(
            child: Text(label, style: Theme.of(context).textTheme.bodyLarge),
          ),
          const Icon(
            Icons.chevron_right,
            color: MoxtonColors.textMuted,
            size: MoxtonIconSize.regular,
          ),
        ],
      ),
    ),
  );
}

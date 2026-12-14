import 'package:drift/drift.dart' show BooleanExpressionOperators;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';
import 'identity_pages.dart';
import 'system_pages.dart';
import 'device_management.dart';
import 'ranch_maps.dart';
import 'zone_repository.dart';

final ranchDatabaseProvider = Provider<RanchDatabase>(
  (ref) => throw StateError('Override ranchDatabaseProvider in the host app.'),
);

final ranchLocalSummaryProvider = StreamProvider.autoDispose
    .family<LocalSyncSummary, RanchScope>(
      (ref, scope) => ref.watch(ranchDatabaseProvider).watchSyncSummary(scope),
    );

// 只读呈现既有账号与牧场范围的缓存。
final ranchCachedZonesProvider = StreamProvider.autoDispose
    .family<List<LocalZone>, RanchScope>((ref, scope) {
      final database = ref.watch(ranchDatabaseProvider);
      return (database.select(database.localZones)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId),
          ))
          .watch();
    });

final ranchCachedDevicesProvider = StreamProvider.autoDispose
    .family<List<LocalDevice>, RanchScope>((ref, scope) {
      final database = ref.watch(ranchDatabaseProvider);
      return (database.select(database.localDevices)..where(
            (row) =>
                row.accountId.equals(scope.userId) &
                row.ranchId.equals(scope.ranchId),
          ))
          .watch();
    });

class RanchHomePage extends ConsumerStatefulWidget {
  const RanchHomePage({
    required this.scope,
    required this.onScan,
    this.onSelectRanch,
    this.onDeviceTap,
    super.key,
  });
  final RanchScope scope;
  final VoidCallback onScan;
  final VoidCallback? onSelectRanch;
  final ValueChanged<LocalDevice>? onDeviceTap;

  @override
  ConsumerState<RanchHomePage> createState() => _RanchHomePageState();
}

class _RanchHomePageState extends ConsumerState<RanchHomePage> {
  String? _zoneId;
  RanchScope get scope => widget.scope;
  VoidCallback? get onScan =>
      ref.read(activeRanchRoleProvider)?.canImport == true
      ? widget.onScan
      : null;
  @override
  void didUpdateWidget(covariant RanchHomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != scope) _zoneId = null;
  }

  Future<void> _newZone() async {
    final canDraw = ref.read(ranchMapsConfiguredProvider).valueOrNull == true;
    final draw = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.draw_outlined),
              title: Text(RanchStrings.of(context).text('mapDrawZone')),
              enabled: canDraw,
              onTap: canDraw ? () => Navigator.pop(context, true) : null,
            ),
            ListTile(
              leading: const Icon(Icons.add),
              title: Text(RanchStrings.of(context).text('mapQuickZone')),
              onTap: () => Navigator.pop(context, false),
            ),
          ],
        ),
      ),
    );
    if (draw == null || !mounted) return;
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        builder: (_) => RanchZoneEditorPage(scope: scope, startDrawing: draw),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    final zones =
        ref.watch(ranchCachedZonesProvider(scope)).valueOrNull ?? <LocalZone>[];
    final devices =
        ref.watch(ranchCachedDevicesProvider(scope)).valueOrNull ??
        <LocalDevice>[];
    final selected = zones.where((z) => z.zoneId == _zoneId).firstOrNull;
    final visible = devices
        .where((d) => selected == null || d.zoneId == selected.zoneId)
        .toList();
    final manager =
        ref.watch(activeRanchRoleProvider)?.canManageDevices == true;
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final textScale = MediaQuery.textScalerOf(context).scale(14) / 14;
            final columns = constraints.maxWidth >= 700
                ? 3
                : constraints.maxWidth >= 350 && textScale < 1.4
                ? 2
                : 1;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 8, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          onPressed:
                              widget.onSelectRanch ??
                              () => Navigator.push(
                                context,
                                MaterialPageRoute<void>(
                                  builder: (_) => const RanchSelectionPage(),
                                ),
                              ),
                          style: TextButton.styleFrom(
                            alignment: Alignment.centerLeft,
                            padding: EdgeInsets.zero,
                            foregroundColor: MoxtonColors.textPrimary,
                          ),
                          child: Row(
                            children: [
                              Flexible(
                                child: Text(
                                  ref
                                          .watch(activeRanchMembershipProvider)
                                          ?.name ??
                                      scope.ranchId,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: Theme.of(context).textTheme.titleLarge,
                                ),
                              ),
                              const SizedBox(width: 6),
                              const Icon(Icons.expand_more, size: 22),
                            ],
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: strings.text('cloudQueue'),
                        onPressed: () => Navigator.push(
                          context,
                          MaterialPageRoute<void>(
                            builder: (_) => RanchCloudQueuePage(scope: scope),
                          ),
                        ),
                        icon: const Icon(Icons.cloud_sync_outlined),
                      ),
                      IconButton(
                        tooltip: strings.text('uiScanWoolAnalyzera9a2ce'),
                        onPressed: onScan,
                        icon: const Icon(
                          Icons.add_circle_outline,
                          color: MoxtonColors.accentBright,
                        ),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: RanchMapCard(
                    scope: scope,
                    zones: zones,
                    height: (constraints.maxHeight * .35).clamp(150, 240),
                    selectedZoneId: selected?.zoneId,
                    onSelected: (id) => setState(() => _zoneId = id),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.only(left: 16),
                        child: Row(
                          children: [
                            _HomeZoneTab(
                              label: strings.text('uiAllZonesc6f34d'),
                              selected: selected == null,
                              onTap: () => setState(() => _zoneId = null),
                            ),
                            for (final zone in zones)
                              _HomeZoneTab(
                                label: zone.name,
                                selected: zone.zoneId == selected?.zoneId,
                                onTap: () =>
                                    setState(() => _zoneId = zone.zoneId),
                              ),
                          ],
                        ),
                      ),
                    ),
                    if (manager)
                      IconButton(
                        tooltip: strings.text('zoneNew'),
                        onPressed: _newZone,
                        icon: const Icon(Icons.add),
                      )
                    else
                      const SizedBox(width: 8),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
                  child: ref
                      .watch(ranchLocalSummaryProvider(scope))
                      .when(
                        loading: () => const LinearProgressIndicator(),
                        error: (_, _) => const SizedBox.shrink(),
                        data: (summary) => Row(
                          children: [
                            Expanded(
                              child: Text(
                                strings.text('homeDetectionSummary', {
                                  'records': summary.recordCount,
                                  'pending': summary.pendingCloudCount,
                                }),
                                style: Theme.of(context).textTheme.bodySmall,
                                maxLines: 2,
                              ),
                            ),
                            Text(
                              strings.text('homeDeviceCount', {
                                'count': visible.length,
                              }),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                ),
                Expanded(
                  child: visible.isEmpty
                      ? Center(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.sensors_outlined,
                                  size: 36,
                                  color: MoxtonColors.textMuted,
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  strings.text('homeNoDevices'),
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: 8),
                                if (onScan != null)
                                  FilledButton.icon(
                                    onPressed: onScan,
                                    icon: const Icon(Icons.qr_code_scanner),
                                    label: Text(
                                      strings.text('homeAddAnalyzer'),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        )
                      : GridView.builder(
                          key: PageStorageKey(
                            'devices-${scope.userId}-${scope.ranchId}-${selected?.zoneId}',
                          ),
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                          gridDelegate:
                              SliverGridDelegateWithFixedCrossAxisCount(
                                crossAxisCount: columns,
                                mainAxisSpacing: 12,
                                crossAxisSpacing: 12,
                                mainAxisExtent: columns == 1
                                    ? 116 * textScale
                                    : 164 * textScale,
                              ),
                          itemCount: visible.length,
                          itemBuilder: (context, index) {
                            final device = visible[index];
                            final zone = zones
                                .where((z) => z.zoneId == device.zoneId)
                                .firstOrNull;
                            return Material(
                              color: MoxtonColors.surface,
                              borderRadius: BorderRadius.circular(
                                MoxtonRadius.card,
                              ),
                              clipBehavior: Clip.antiAlias,
                              child: InkWell(
                                onTap: widget.onDeviceTap != null
                                    ? () => widget.onDeviceTap!(device)
                                    : onScan,
                                onLongPress: manager
                                    ? () => Navigator.push(
                                        context,
                                        MaterialPageRoute<void>(
                                          builder: (_) =>
                                              RanchDeviceManagementPage(
                                                scope: scope,
                                                sn: device.deviceSn,
                                              ),
                                        ),
                                      )
                                    : null,
                                child: Padding(
                                  padding: const EdgeInsets.all(16),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          const Icon(
                                            Icons.sensors_outlined,
                                            color: MoxtonColors.accentBright,
                                            size: 30,
                                          ),
                                          const Spacer(),
                                          Flexible(
                                            child: Text(
                                              zone?.name ??
                                                  strings.text('noZone'),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: Theme.of(
                                                context,
                                              ).textTheme.labelSmall,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const Spacer(),
                                      Text(
                                        device.name,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.titleMedium,
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        device.deviceSn,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: Theme.of(
                                          context,
                                        ).textTheme.bodySmall,
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _HomeZoneTab extends StatelessWidget {
  const _HomeZoneTab({
    required this.label,
    required this.selected,
    required this.onTap,
  });
  final String label;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    selected: selected,
    button: true,
    child: InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          border: Border(
            bottom: BorderSide(
              color: selected ? MoxtonColors.accentBright : Colors.transparent,
              width: 3,
            ),
          ),
        ),
        child: Text(
          label,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
            color: selected
                ? MoxtonColors.accentBright
                : MoxtonColors.textSecondary,
          ),
        ),
      ),
    ),
  );
}

class _HomeLoadingCard extends StatelessWidget {
  const _HomeLoadingCard();
  @override
  Widget build(BuildContext context) => const MoxtonCard(
    child: Padding(
      padding: EdgeInsets.all(16),
      child: Center(child: CircularProgressIndicator()),
    ),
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
            RanchStrings.of(context).text('uiProfilea4cea4'),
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
                        ref.watch(ranchUserProvider)?['display_name']
                                as String? ??
                            identityText(context, 'currentAccount'),
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      const SizedBox(height: 4),
                      Text(
                        developmentBootstrap
                            ? RanchStrings.of(
                                context,
                              ).text('uiLocalDevelopmentAccount4bcddd')
                            : RanchStrings.of(
                                context,
                              ).text('uiMoxtonRanchAccounte05140'),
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
                label: identityText(context, 'account'),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const RanchAccountPage(),
                  ),
                ),
              ),
              const Divider(indent: 54, endIndent: 12),
              _ProfileMenuRow(
                icon: Icons.location_on_outlined,
                label: identityText(context, 'ranchManagement'),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const RanchManagementPage(),
                  ),
                ),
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
                  title: RanchStrings.of(context).text('uiLanguage3572fe'),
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
                    title: RanchStrings.of(
                      context,
                    ).text('uiCouldNotReadLocalStatuse9f2a4'),
                  ),
                ),
                data: (value) => _LocalSyncCard(value: value),
              ),
          const SizedBox(height: 16),
          _ProfileMenuGroup(
            children: [
              _ProfileMenuRow(
                icon: Icons.privacy_tip_outlined,
                label: identityText(context, 'legal'),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const RanchLegalPage(),
                  ),
                ),
              ),
              const Divider(indent: 54, endIndent: 12),
              _ProfileMenuRow(
                icon: Icons.chat_bubble_outline,
                label: identityText(context, 'feedback'),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const RanchFeedbackPage(),
                  ),
                ),
              ),
              const Divider(indent: 54, endIndent: 12),
              _ProfileMenuRow(
                icon: Icons.system_update_outlined,
                label: identityText(context, 'version'),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) => const RanchVersionPage(),
                  ),
                ),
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
          title: RanchStrings.of(context).text('uiOnDeviceSyncSummary9835a6'),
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
              RanchStrings.of(context).text('uiRecordsd9d4fb'),
              value.recordCount,
            ),
            _syncCount(
              context,
              RanchStrings.of(context).text('uiEarTags892cab'),
              value.uniqueAnimalCount,
            ),
            _syncCount(
              context,
              RanchStrings.of(context).text('uiACKPendingbd4cdb'),
              value.pendingAckCount,
            ),
            _syncCount(
              context,
              RanchStrings.of(context).text('uiCloudPendingb171b2'),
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
  const _ProfileMenuRow({required this.icon, required this.label, this.onTap});
  final IconData icon;
  final String label;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: onTap,
    child: SizedBox(
      height: 64,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Row(
          children: [
            Icon(
              icon,
              color: MoxtonColors.accent,
              size: MoxtonIconSize.regular,
            ),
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
    ),
  );
}

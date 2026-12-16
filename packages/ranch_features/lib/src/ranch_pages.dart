import 'dart:async';

import 'package:drift/drift.dart' show BooleanExpressionOperators;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';
import 'identity_pages.dart';
import 'system_pages.dart';
import 'device_management.dart';
import 'home_device_cards.dart';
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

enum _HomeAddAction { add, scan }

class RanchHomePage extends ConsumerStatefulWidget {
  const RanchHomePage({
    required this.scope,
    required this.onScan,
    this.onSelectRanch,
    this.onAdd,
    this.onAddInZone,
    this.products = const {},
    super.key,
  });
  final RanchScope scope;
  final VoidCallback onScan;
  final VoidCallback? onSelectRanch;
  final VoidCallback? onAdd;
  final ValueChanged<String?>? onAddInZone;
  final Map<String, HomeProduct> products;

  @override
  ConsumerState<RanchHomePage> createState() => _RanchHomePageState();
}

class _RanchHomePageState extends ConsumerState<RanchHomePage>
    with WidgetsBindingObserver {
  String? _zoneId;
  bool _mapCollapsed = false;
  int _mapPreferenceGeneration = 0;
  Future<void> _mapPreferenceWrite = Future<void>.value();
  RanchScope get scope => widget.scope;
  VoidCallback? get onScan =>
      ref.read(activeRanchRoleProvider)?.canImport == true
      ? widget.onScan
      : null;
  bool get _hasAddAction => widget.onAddInZone != null || widget.onAdd != null;
  VoidCallback? _resolveAdd(String? zoneId) {
    if (ref.read(activeRanchRoleProvider)?.canImport != true) return null;
    if (widget.onAddInZone != null) return () => widget.onAddInZone!(zoneId);
    return widget.onAdd;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_restoreMapPreference(scope));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      ref.invalidate(ranchInternetProvider);
    }
  }

  Future<void> _restoreMapPreference(RanchScope target) async {
    final generation = ++_mapPreferenceGeneration;
    try {
      final value = await ref
          .read(ranchSecureTokenStoreProvider)
          .readCachedJson(target.userId, 'home.map.v1.${target.ranchId}');
      if (!mounted ||
          generation != _mapPreferenceGeneration ||
          scope != target) {
        return;
      }
      final collapsed = value is Map && value['collapsed'] == true;
      if (_mapCollapsed != collapsed) {
        setState(() => _mapCollapsed = collapsed);
      }
    } on Object {
      // 首次进入或测试环境无安全存储时默认展开地图。
    }
  }

  Future<void> _toggleMap() async {
    final target = scope;
    final next = !_mapCollapsed;
    _mapPreferenceGeneration++;
    setState(() => _mapCollapsed = next);
    final write = _mapPreferenceWrite.catchError((Object _) {}).then((_) async {
      if (!mounted || target != scope) return;
      await ref.read(ranchSecureTokenStoreProvider).cacheJson(
        target.userId,
        'home.map.v1.${target.ranchId}',
        {'collapsed': next},
      );
    });
    _mapPreferenceWrite = write;
    try {
      await write;
    } on Object {
      if (mounted && target == scope) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(RanchStrings.of(context).text('homeLayoutError')),
          ),
        );
      }
    }
  }

  Future<void> _openFullscreenMap(String? selectedZoneId) async {
    final target = scope;
    final returned = await Navigator.of(context, rootNavigator: true)
        .push<String>(
          MaterialPageRoute(
            builder: (_) => RanchMapWorkspacePage(
              scope: target,
              selectedZoneId: selectedZoneId,
            ),
          ),
        );
    if (!mounted || scope != target || returned == null) return;
    setState(() => _zoneId = returned.isEmpty ? null : returned);
  }

  @override
  void didUpdateWidget(covariant RanchHomePage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != scope) {
      _zoneId = null;
      _mapCollapsed = false;
      unawaited(_restoreMapPreference(scope));
    }
  }

  Future<void> _openZoneManagement(String? selectedZoneId) async {
    await Navigator.of(context, rootNavigator: true).push<void>(
      MaterialPageRoute<void>(
        builder: (_) => RanchZoneManagementPage(
          scope: scope,
          selectedZoneId: selectedZoneId,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    ref.watch(ranchHomeZoneRefreshProvider(scope));
    final rawZones =
        ref.watch(ranchCachedZonesProvider(scope)).valueOrNull ?? <LocalZone>[];
    final zones = orderLocalZones(
      rawZones,
      ref.watch(ranchZoneOrderProvider(scope)),
    );
    final devices =
        ref.watch(ranchCachedDevicesProvider(scope)).valueOrNull ??
        <LocalDevice>[];
    final selected = zones.where((z) => z.zoneId == _zoneId).firstOrNull;
    final visible = devices
        .where((d) => selected == null || d.zoneId == selected.zoneId)
        .toList();
    final manager =
        ref.watch(activeRanchRoleProvider)?.canManageDevices == true;
    final canImport = ref.watch(activeRanchRoleProvider)?.canImport == true;
    final nativeMap =
        ref.watch(ranchInternetProvider).valueOrNull == true &&
        ref.watch(ranchMapsConfiguredProvider).valueOrNull == true;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Scaffold(
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    MoxtonSpacing.page,
                    MoxtonSpacing.tight,
                    MoxtonSpacing.page,
                    MoxtonSpacing.tight,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: TextButton(
                          onPressed:
                              widget.onSelectRanch ??
                              () => showRanchSwitcherSheet(context),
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
                              const SizedBox(width: MoxtonSpacing.iconGap),
                              const Icon(
                                Icons.expand_more,
                                size: MoxtonIconSize.regular,
                              ),
                            ],
                          ),
                        ),
                      ),
                      Builder(
                        builder: (context) {
                          final pending =
                              ref
                                  .watch(ranchLocalSummaryProvider(scope))
                                  .valueOrNull
                                  ?.pendingCloudCount ??
                              0;
                          return IconButton(
                            tooltip: strings.text('cloudQueue'),
                            onPressed: () =>
                                Navigator.of(context, rootNavigator: true).push(
                                  MaterialPageRoute<void>(
                                    builder: (_) =>
                                        RanchCloudQueuePage(scope: scope),
                                  ),
                                ),
                            icon: Badge(
                              isLabelVisible: pending > 0,
                              label: Text(pending > 99 ? '99+' : '$pending'),
                              backgroundColor: MoxtonColors.accentBright,
                              textColor: MoxtonColors.accentOn,
                              child: const Icon(
                                Icons.cloud_queue_outlined,
                                size: MoxtonIconSize.prominent,
                              ),
                            ),
                          );
                        },
                      ),
                      if (_hasAddAction)
                        PopupMenuButton<_HomeAddAction>(
                          tooltip: strings.text('deviceActions'),
                          enabled: canImport,
                          useRootNavigator: true,
                          position: PopupMenuPosition.under,
                          icon: Icon(
                            Icons.add,
                            size: MoxtonIconSize.navigation,
                            color: canImport
                                ? MoxtonColors.accentBright
                                : MoxtonColors.textMuted,
                          ),
                          onSelected: (action) {
                            if (!mounted || !canImport) return;
                            switch (action) {
                              case _HomeAddAction.add:
                                _resolveAdd(selected?.zoneId)?.call();
                              case _HomeAddAction.scan:
                                onScan?.call();
                            }
                          },
                          itemBuilder: (context) => [
                            PopupMenuItem(
                              value: _HomeAddAction.add,
                              child: MoxtonMenuItem(
                                Icons.devices_outlined,
                                strings.text('addDevice'),
                              ),
                            ),
                            PopupMenuItem(
                              value: _HomeAddAction.scan,
                              child: MoxtonMenuItem(
                                Icons.qr_code_scanner,
                                strings.text('quickScan'),
                              ),
                            ),
                          ],
                        )
                      else
                        IconButton(
                          tooltip: strings.text('uiScanWoolAnalyzera9a2ce'),
                          onPressed: onScan,
                          icon: const Icon(
                            Icons.qr_code_scanner,
                            size: MoxtonIconSize.prominent,
                            color: MoxtonColors.accentBright,
                          ),
                        ),
                    ],
                  ),
                ),
                Padding(
                  padding: MoxtonSpacing.pageSides,
                  child: AnimatedSize(
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 200),
                    curve: Curves.easeOutCubic,
                    alignment: Alignment.topCenter,
                    child: _mapCollapsed
                        ? MoxtonCard(
                            borderRadius: MoxtonRadius.control,
                            padding: EdgeInsets.zero,
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                minHeight: kMinInteractiveDimension,
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: InkWell(
                                      onTap: _toggleMap,
                                      child: ConstrainedBox(
                                        constraints: const BoxConstraints(
                                          minHeight: kMinInteractiveDimension,
                                        ),
                                        child: Padding(
                                          padding:
                                              const EdgeInsetsDirectional.only(
                                                start: MoxtonSpacing.regular,
                                                end: MoxtonSpacing.tight,
                                              ),
                                          child: Row(
                                            children: [
                                              const Icon(
                                                Icons.map_outlined,
                                                size: MoxtonIconSize.regular,
                                                color: MoxtonColors.textPrimary,
                                              ),
                                              const SizedBox(
                                                width: MoxtonSpacing.iconGap,
                                              ),
                                              Expanded(
                                                child: Text.rich(
                                                  TextSpan(
                                                    children: [
                                                      TextSpan(
                                                        text: strings.text(
                                                          'homeExpandMap',
                                                        ),
                                                        style: Theme.of(
                                                          context,
                                                        ).textTheme.labelLarge,
                                                      ),
                                                      if (!nativeMap)
                                                        TextSpan(
                                                          text:
                                                              ' · ${strings.text('homeMapOfflineShort')}',
                                                          style:
                                                              Theme.of(context)
                                                                  .textTheme
                                                                  .labelSmall,
                                                        ),
                                                    ],
                                                  ),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ),
                                              const SizedBox(
                                                width: MoxtonSpacing.inline,
                                              ),
                                              const Icon(
                                                Icons.expand_more,
                                                size: MoxtonIconSize.small,
                                                color:
                                                    MoxtonColors.textSecondary,
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    tooltip: strings.text('mapExpand'),
                                    onPressed: () =>
                                        _openFullscreenMap(selected?.zoneId),
                                    icon: const Icon(Icons.fullscreen),
                                  ),
                                ],
                              ),
                            ),
                          )
                        : RanchMapCard(
                            scope: scope,
                            zones: zones,
                            height: (constraints.maxHeight * .35).clamp(
                              150,
                              240,
                            ),
                            selectedZoneId: selected?.zoneId,
                            onSelected: (id) => setState(
                              () => _zoneId = id.isEmpty ? null : id,
                            ),
                            onCollapse: _toggleMap,
                          ),
                  ),
                ),
                const SizedBox(height: MoxtonSpacing.tight),
                Padding(
                  padding: MoxtonSpacing.pageSides,
                  child: Row(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            spacing: MoxtonSpacing.iconGap,
                            children: [
                              MoxtonZoneTab(
                                label: strings.text('uiAllZonesc6f34d'),
                                selected: selected == null,
                                onTap: () => setState(() => _zoneId = null),
                              ),
                              for (final zone in zones)
                                MoxtonZoneTab(
                                  label: zone.name,
                                  selected: zone.zoneId == selected?.zoneId,
                                  onTap: () =>
                                      setState(() => _zoneId = zone.zoneId),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: MoxtonSpacing.inline),
                      const SizedBox(
                        height: 22,
                        child: VerticalDivider(width: 1),
                      ),
                      IconButton(
                        tooltip: strings.text('zoneManage'),
                        onPressed: () => _openZoneManagement(selected?.zoneId),
                        icon: const Icon(Icons.format_list_bulleted_rounded),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    MoxtonSpacing.page,
                    MoxtonSpacing.tight,
                    MoxtonSpacing.page,
                    MoxtonSpacing.tight,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          selected?.name ?? strings.text('homeAllDevicesTitle'),
                          style: Theme.of(context).textTheme.bodySmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: MoxtonSpacing.tight),
                      Text(
                        strings.text(
                          visible.length == 1
                              ? 'homeSingleDevice'
                              : 'homeDeviceCount',
                          {'count': visible.length},
                        ),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: visible.isEmpty
                      ? Center(
                          child: SingleChildScrollView(
                            padding: MoxtonSpacing.pageSides,
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(
                                  Icons.sensors_outlined,
                                  size: MoxtonIconSize.empty,
                                  color: MoxtonColors.textMuted,
                                ),
                                const SizedBox(height: MoxtonSpacing.tight),
                                Text(
                                  strings.text(
                                    selected != null && devices.isNotEmpty
                                        ? 'homeNoDevices'
                                        : 'homeRanchNoDevices',
                                  ),
                                  style: Theme.of(
                                    context,
                                  ).textTheme.titleMedium,
                                  textAlign: TextAlign.center,
                                ),
                                const SizedBox(height: MoxtonSpacing.tight),
                                if (selected != null && devices.isNotEmpty)
                                  FilledButton(
                                    onPressed: () =>
                                        setState(() => _zoneId = null),
                                    child: Text(
                                      strings.text('homeViewAllZones'),
                                    ),
                                  )
                                else if (onScan != null)
                                  FilledButton.icon(
                                    onPressed:
                                        _resolveAdd(selected?.zoneId) ?? onScan,
                                    icon: const Icon(Icons.add),
                                    label: Text(
                                      strings.text(
                                        !_hasAddAction
                                            ? 'homeAddAnalyzer'
                                            : 'addDevice',
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        )
                      : HomeDeviceCards(
                          key: ValueKey(scope),
                          scope: scope,
                          products: widget.products,
                          zones: zones,
                          selectedZone: selected?.zoneId,
                          devices: devices,
                          canManage: manager,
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

class _HomeLoadingCard extends StatelessWidget {
  const _HomeLoadingCard();
  @override
  Widget build(BuildContext context) =>
      const MoxtonCard(child: Center(child: CircularProgressIndicator()));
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
        padding: const EdgeInsets.symmetric(
          horizontal: MoxtonSpacing.page,
          vertical: MoxtonSpacing.regular,
        ),
        children: [
          Text(
            RanchStrings.of(context).text('uiProfilea4cea4'),
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: MoxtonSpacing.regular),
          Builder(
            builder: (context) {
              final user = ref.watch(ranchUserProvider);
              final membership = ref.watch(activeRanchMembershipProvider);
              final rawName = (user?['display_name'] as String?)?.trim() ?? '';
              final email = (user?['email'] as String?)?.trim() ?? '';
              final phone = (user?['phone_e164'] as String?)?.trim() ?? '';
              final displayTitle = rawName.isNotEmpty
                  ? rawName
                  : email.isNotEmpty
                  ? email
                  : phone.isNotEmpty
                  ? phone
                  : identityText(context, 'currentAccount');
              final subtitle = developmentBootstrap
                  ? RanchStrings.of(
                      context,
                    ).text('uiLocalDevelopmentAccount4bcddd')
                  : membership != null
                  ? '${membership.name} · ${identityText(context, membership.role.name)}'
                  : RanchStrings.of(context).text('uiMoxtonRanchAccounte05140');
              return MoxtonCard(
                onTap: developmentBootstrap
                    ? null
                    : () => Navigator.of(context, rootNavigator: true).push(
                        MaterialPageRoute<void>(
                          builder: (_) => const RanchAccountPage(),
                        ),
                      ),
                child: Row(
                  children: [
                    Container(
                      width: 52,
                      height: 52,
                      decoration: BoxDecoration(
                        color: MoxtonColors.surfaceSelected,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: MoxtonColors.accent.withValues(alpha: 0.45),
                        ),
                      ),
                      child: const Center(
                        child: Icon(
                          Icons.person_outline,
                          color: MoxtonColors.accentBright,
                          size: MoxtonIconSize.prominent,
                        ),
                      ),
                    ),
                    const SizedBox(width: MoxtonSpacing.regular),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            displayTitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.titleLarge,
                          ),
                          const SizedBox(height: MoxtonSpacing.inline),
                          Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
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
              );
            },
          ),
          const SizedBox(height: MoxtonSpacing.regular),
          _ProfileMenuGroup(
            children: [
              _ProfileMenuRow(
                icon: Icons.location_on_outlined,
                label: identityText(context, 'ranchManagement'),
                onTap: () => Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RanchManagementPage(),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: MoxtonSpacing.regular),
          MoxtonCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                MoxtonSectionTitle(
                  title: RanchStrings.of(context).text('uiLanguage3572fe'),
                  trailing: const Icon(
                    Icons.translate,
                    color: MoxtonColors.textSecondary,
                    size: MoxtonIconSize.regular,
                  ),
                ),
                const SizedBox(height: MoxtonSpacing.tight),
                SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<String>(
                    showSelectedIcon: false,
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
          const SizedBox(height: MoxtonSpacing.regular),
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
                data: (value) => _LocalSyncCard(
                  value: value,
                  onTap: () => Navigator.of(context, rootNavigator: true).push(
                    MaterialPageRoute<void>(
                      builder: (_) => RanchCloudQueuePage(scope: scope),
                    ),
                  ),
                ),
              ),
          const SizedBox(height: MoxtonSpacing.regular),
          _ProfileMenuGroup(
            children: [
              _ProfileMenuRow(
                icon: Icons.privacy_tip_outlined,
                label: identityText(context, 'legal'),
                onTap: () => Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RanchLegalPage(),
                  ),
                ),
              ),
              const Divider(
                indent:
                    MoxtonSpacing.card +
                    MoxtonIconSize.regular +
                    MoxtonSpacing.tight,
                endIndent: MoxtonSpacing.card,
              ),
              _ProfileMenuRow(
                icon: Icons.chat_bubble_outline,
                label: identityText(context, 'feedback'),
                onTap: () => Navigator.of(context, rootNavigator: true).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const RanchFeedbackPage(),
                  ),
                ),
              ),
              const Divider(
                indent:
                    MoxtonSpacing.card +
                    MoxtonIconSize.regular +
                    MoxtonSpacing.tight,
                endIndent: MoxtonSpacing.card,
              ),
              _ProfileMenuRow(
                icon: Icons.system_update_outlined,
                label: identityText(context, 'version'),
                onTap: () => Navigator.of(context, rootNavigator: true).push(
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
  const _LocalSyncCard({required this.value, this.onTap});
  final LocalSyncSummary value;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    return MoxtonCard(
      onTap: onTap,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          MoxtonSectionTitle(
            title: strings.text('uiOnDeviceSyncSummary9835a6'),
            trailing: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.sync,
                  color: MoxtonColors.textSecondary,
                  size: MoxtonIconSize.regular,
                ),
                SizedBox(width: MoxtonSpacing.inline),
                Icon(
                  Icons.chevron_right,
                  color: MoxtonColors.textMuted,
                  size: MoxtonIconSize.regular,
                ),
              ],
            ),
          ),
          const SizedBox(height: MoxtonSpacing.regular),
          Row(
            children: [
              Expanded(
                child: _syncMetric(
                  context,
                  strings.text('profileSyncLocalRecords'),
                  value.recordCount,
                ),
              ),
              const SizedBox(width: MoxtonSpacing.tight),
              Expanded(
                child: _syncMetric(
                  context,
                  strings.text('profileSyncEarTags'),
                  value.uniqueAnimalCount,
                ),
              ),
            ],
          ),
          const SizedBox(height: MoxtonSpacing.tight),
          Row(
            children: [
              Expanded(
                child: _syncMetric(
                  context,
                  strings.text('profileSyncDeviceConfirm'),
                  value.pendingAckCount,
                  highlight: value.pendingAckCount > 0,
                ),
              ),
              const SizedBox(width: MoxtonSpacing.tight),
              Expanded(
                child: _syncMetric(
                  context,
                  strings.text('profileSyncCloudPending'),
                  value.pendingCloudCount,
                  highlight: value.pendingCloudCount > 0,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _syncMetric(
    BuildContext context,
    String label,
    int count, {
    bool highlight = false,
  }) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(
        label,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: Theme.of(context).textTheme.bodySmall,
      ),
      const SizedBox(height: MoxtonSpacing.inline),
      Text(
        '$count',
        style: MoxtonType.count.copyWith(
          color: highlight
              ? MoxtonColors.accentBright
              : MoxtonColors.textPrimary,
        ),
      ),
    ],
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
    child: ConstrainedBox(
      constraints: const BoxConstraints(minHeight: 64),
      child: Padding(
        padding: MoxtonSpacing.cardPadding,
        child: Row(
          children: [
            Icon(
              icon,
              color: MoxtonColors.textSecondary,
              size: MoxtonIconSize.regular,
            ),
            const SizedBox(width: MoxtonSpacing.tight),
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

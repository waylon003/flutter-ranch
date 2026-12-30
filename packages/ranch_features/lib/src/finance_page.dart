import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'external_data_widgets.dart';
import 'field_mutation_sync.dart';
import 'field_photo.dart';
import 'ranch_database_provider.dart';

bool canWriteFinance(Map<String, dynamic> perms) =>
    const {'operate', 'admin'}.contains(perms['level']);

Map<String, dynamic> redactFinanceReport(
  Map<String, dynamic> source, {
  required bool sensitive,
}) {
  if (sensitive) return Map<String, dynamic>.from(source);
  final result = Map<String, dynamic>.from(source)..remove('operating_net');
  for (final key in ['budget', 'actual']) {
    if (result[key] is Map) {
      result[key] = Map<String, dynamic>.from(result[key] as Map)
        ..remove('LABOUR');
    }
  }
  if (result['months'] is List) {
    result['months'] = (result['months'] as List).map((month) {
      if (month is! Map) return month;
      final item = Map<String, dynamic>.from(month)..remove('operating_net');
      for (final key in ['budget', 'actual']) {
        if (item[key] is Map) {
          item[key] = Map<String, dynamic>.from(item[key] as Map)
            ..remove('LABOUR');
        }
      }
      return item;
    }).toList();
  }
  return result;
}

/// 移动端轻量收支与预算看板。接口数据始终由服务端权限裁剪。
class FinancePage extends ConsumerStatefulWidget {
  const FinancePage({required this.scope, super.key});
  final RanchScope scope;

  @override
  ConsumerState<FinancePage> createState() => _FinancePageState();
}

class _FinancePageState extends ConsumerState<FinancePage> {
  RanchScope get scope => widget.scope;
  RanchStrings get strings => RanchStrings.of(context);
  String tr(String key, [Map<String, Object> args = const {}]) =>
      strings.text(key, args);

  List<Map<String, dynamic>> _plans = [];
  List<Map<String, dynamic>> _accounts = [];
  List<Map<String, dynamic>> _enterprises = [];
  Map<String, dynamic> _report = {};
  String? _planId;
  int _selectedMonthIndex = 0;
  bool _cashOnly = false, _loading = true;
  bool? _pendingBasis;
  int _requestId = 0;
  String? _error;
  final _topToast = MoxtonTopToastController();

  @override
  void dispose() {
    _topToast.dispose();
    super.dispose();
  }

  Map<String, dynamic> get _finance =>
      (ref.watch(activeRanchMembershipProvider)?.effectivePerms['finance']
              as Map?)
          ?.cast<String, dynamic>() ??
      const {};
  bool get _canRead =>
      const {'read', 'operate', 'admin'}.contains(_finance['level']);
  bool get _canWrite => canWriteFinance(_finance);
  bool get _sensitive => _finance['sensitive'] == true;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  Future<List<Map<String, dynamic>>> _list(String path) async {
    final result = await ref
        .read(cloudHttpClientProvider)
        .request(
          'GET',
          '/ranches/${Uri.encodeComponent(scope.ranchId)}$path',
          scope: scope,
        );
    return (jsonDecode(result.body) as List)
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>())
        .toList();
  }

  List<Map<String, dynamic>> _sortedMonths(Map<String, dynamic> report) {
    final months = (report['months'] as List? ?? const [])
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>())
        .toList();
    months.sort(
      (a, b) => (a['month_date'] as String? ?? '').compareTo(
        b['month_date'] as String? ?? '',
      ),
    );
    return months;
  }

  int _resolveDefaultMonthIndex(List<Map<String, dynamic>> months) {
    if (months.isEmpty) return 0;
    final now = DateTime.now();
    final prefix = '${now.year}-${now.month.toString().padLeft(2, '0')}';
    final match = months.indexWhere(
      (item) => (item['month_date'] as String? ?? '').startsWith(prefix),
    );
    if (match >= 0) return match;
    return months.length - 1;
  }

  Future<Map<String, dynamic>> _fetchReport(
    String planId,
    bool cashOnly,
  ) async {
    final query = Uri(
      queryParameters: {'plan_id': planId, 'cash_only': '$cashOnly'},
    ).query;
    final result = await ref
        .read(cloudHttpClientProvider)
        .request(
          'GET',
          '/ranches/${Uri.encodeComponent(scope.ranchId)}/finance/reports/operating-bva?$query',
          scope: scope,
        );
    return jsonDecode(result.body) as Map<String, dynamic>;
  }

  Future<void> _toggleBasis() async {
    final planId = _planId;
    if (planId == null || !_canRead) return;
    MoxtonHaptics.selection();
    final request = ++_requestId;
    final next = !(_pendingBasis ?? _cashOnly);
    setState(() => _pendingBasis = next);
    try {
      final report = await _fetchReport(planId, next);
      if (!mounted || request != _requestId) return;
      final redacted = redactFinanceReport(report, sensitive: _sensitive);
      final months = _sortedMonths(redacted);
      setState(() {
        _report = redacted;
        _cashOnly = next;
        _pendingBasis = null;
        _selectedMonthIndex = months.isEmpty
            ? 0
            : _selectedMonthIndex.clamp(0, months.length - 1);
        _error = null;
      });
      _topToast.show(
        tr(next ? 'financeCashApplied' : 'financeAllApplied'),
        type: MoxtonToastType.info,
      );
    } on Object {
      if (!mounted || request != _requestId) return;
      setState(() => _pendingBasis = null);
      _topToast.show(tr('financeBasisFailed'), type: MoxtonToastType.error);
    }
  }

  Future<void> _load() async {
    if (!_canRead) return;
    final request = ++_requestId;
    if (_pendingBasis != null) setState(() => _pendingBasis = null);
    ref.invalidate(mlaMarketIndicatorsProvider(scope));
    try {
      final plans = await _list('/finance/plans');
      if (!mounted || request != _requestId) return;
      final accounts = _canWrite
          ? await _list('/finance/accounts')
          : <Map<String, dynamic>>[];
      if (!mounted || request != _requestId) return;
      final enterprises = _canWrite
          ? await _list('/enterprises')
          : <Map<String, dynamic>>[];
      if (!mounted || request != _requestId) return;
      final plan =
          plans.where((item) => item['id'] == _planId).firstOrNull ??
          plans.firstOrNull;
      final report = plan == null
          ? <String, dynamic>{}
          : await _fetchReport(plan['id'] as String, _cashOnly);
      if (!mounted || request != _requestId) return;
      final redacted = redactFinanceReport(report, sensitive: _sensitive);
      final months = _sortedMonths(redacted);
      setState(() {
        _plans = plans;
        _accounts = accounts
            .where((a) => _sensitive || a['section'] != 'LABOUR')
            .toList();
        _enterprises = enterprises;
        _planId = plan?['id'] as String?;
        _report = redacted;
        _selectedMonthIndex = _resolveDefaultMonthIndex(months);
        _loading = false;
        _error = null;
      });
    } on RanchFailure catch (failure) {
      if (mounted && request == _requestId) {
        setState(() {
          _error = failure.code ?? 'loadError';
          _loading = false;
        });
      }
    }
  }

  Future<void> _addTransaction() async {
    if (!_canWrite) return;
    if (_accounts.isEmpty) {
      showMoxtonToast(
        context,
        tr('financeConfigureAccounts'),
        type: MoxtonToastType.warning,
      );
      return;
    }
    final submission = await Navigator.of(context, rootNavigator: true)
        .push<Map<String, dynamic>>(
          MaterialPageRoute<Map<String, dynamic>>(
            builder: (_) => FinanceQuickEntryPage(
              scope: scope,
              accounts: _accounts,
              enterprises: _enterprises,
            ),
          ),
        );
    if (submission == null || !mounted) return;
    final clientUuid = newFieldUuid();
    final photo = submission['photo'] as String?;
    final payload = <String, dynamic>{
      'client_uuid': clientUuid,
      'tx_date': submission['tx_date'],
      'direction': submission['direction'],
      'amount': submission['amount'],
      'account_id': submission['account_id'],
      'enterprise_id': submission['enterprise_id'],
      'description': submission['description'],
      'is_cash': true,
      'receipt_photos': <String>[],
    };
    await ref
        .read(ranchDatabaseProvider)
        .queueFieldMutation(
          scope,
          mutationId: clientUuid,
          kind: 'finance_transaction',
          targetId: clientUuid,
          clientUuid: clientUuid,
          payload: payload,
          photoPaths: photo == null ? const [] : [photo],
        );
    await ref.read(ranchFieldMutationSyncProvider).sync(scope);
    if (!mounted) return;
    showMoxtonToast(
      context,
      tr('financeQuickSaved'),
      type: MoxtonToastType.success,
    );
    await _load();
  }

  String _formatMonthLabel(String raw, String languageCode) {
    final match = RegExp(r'^(\d{4})-(\d{2})').firstMatch(raw);
    if (match == null) return raw.isEmpty ? tr('financeThisMonth') : raw;
    final year = match.group(1)!;
    final month = match.group(2)!;
    return languageCode == 'zh' ? '$year-$month' : '$month/$year';
  }

  @override
  Widget build(BuildContext context) {
    if (!_canRead) return const SizedBox.shrink();
    final language = Localizations.localeOf(context).languageCode;
    final months = _sortedMonths(_report);
    final monthPages = <MoxtonMonthlyBudgetPage>[
      for (final month in months) _buildMonthPage(month, language),
    ];
    final safeMonthIndex = monthPages.isEmpty
        ? 0
        : _selectedMonthIndex.clamp(0, monthPages.length - 1);

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('financeTitle')),
        bottom: _pendingBasis == null
            ? null
            : const PreferredSize(
                preferredSize: Size.fromHeight(MoxtonSpacing.inline),
                child: LinearProgressIndicator(
                  key: ValueKey('finance-basis-loading'),
                ),
              ),
        actions: [
          if (!_loading && _plans.isNotEmpty)
            Padding(
              padding: const EdgeInsetsDirectional.only(
                end: MoxtonSpacing.tight,
              ),
              child: Tooltip(
                message: tr('financeToggleBasisTooltip'),
                child: MoxtonFilterPill(
                  key: const ValueKey('finance-cash-basis-pill'),
                  label: tr(_cashOnly ? 'financeCashOnly' : 'financeAllBasis'),
                  active: _cashOnly,
                  leadingIcon: _cashOnly
                      ? Icons.payments_outlined
                      : Icons.account_balance_outlined,
                  trailingIcon: null,
                  onTap: _toggleBasis,
                ),
              ),
            ),
        ],
      ),
      floatingActionButton: _canWrite
          ? FloatingActionButton.extended(
              onPressed: _addTransaction,
              icon: const Icon(Icons.add),
              label: Text(tr('financeAddTransaction')),
            )
          : null,
      body: MoxtonTopToastHost(
        controller: _topToast,
        child: _loading
            ? Padding(
                padding: MoxtonSpacing.pageInsets(context),
                child: const MoxtonSkeletonList(count: 3),
              )
            : _error != null
            ? RanchStateView(
                state: RanchViewState.error,
                title: tr(_error!),
                actionLabel: tr('retry'),
                onAction: () {
                  setState(() {
                    _loading = true;
                    _error = null;
                  });
                  _load();
                },
              )
            : RefreshIndicator(
                onRefresh: _load,
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    MoxtonSpacing.page,
                    MoxtonSpacing.tight,
                    MoxtonSpacing.page,
                    math.max(
                      104.0,
                      MediaQuery.paddingOf(context).bottom + 96.0,
                    ),
                  ),
                  children: [
                    if (_plans.isNotEmpty)
                      MoxtonSelectField<String>(
                        label: tr('financePlan'),
                        value: _planId,
                        items: [
                          for (final plan in _plans) plan['id'] as String,
                        ],
                        itemLabel: (id) =>
                            _plans
                                    .where((p) => p['id'] == id)
                                    .firstOrNull?['name']
                                as String? ??
                            '',
                        onChanged: (value) {
                          if (value == null) return;
                          setState(() => _planId = value);
                          _load();
                        },
                      ),
                    const SizedBox(height: MoxtonSpacing.tight),
                    MoxtonMonthlySwipeCard(
                      title: tr('financeThisMonth'),
                      pages: monthPages,
                      selectedIndex: safeMonthIndex,
                      onSelectedIndexChanged: (next) =>
                          setState(() => _selectedMonthIndex = next),
                      prevTooltip: tr('financePrevMonth'),
                      nextTooltip: tr('financeNextMonth'),
                      emptyText: tr('financeMonthEmpty'),
                    ),
                    if (_plans.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(MoxtonSpacing.section),
                        child: Text(tr('financeNoPlan')),
                      ),
                    if (_report.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(
                          top: MoxtonSpacing.tight,
                        ),
                        child: MoxtonCard(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              MoxtonSectionTitle(
                                title: tr('financeFiscalYear'),
                              ),
                              for (final section in [
                                'INCOME',
                                'DIRECT_COST',
                                if (_sensitive) 'LABOUR',
                                'OVERHEAD',
                              ])
                                _sectionLine(
                                  switch (section) {
                                    'INCOME' => tr('financeIncome'),
                                    'DIRECT_COST' => tr('financeDirectCost'),
                                    'LABOUR' => tr('financeLabour'),
                                    _ => tr('financeOverhead'),
                                  },
                                  (_report['budget'] as Map?)?[section],
                                  (_report['actual'] as Map?)?[section],
                                  isIncome: section == 'INCOME',
                                ),
                              if (_sensitive &&
                                  _report['operating_net'] != null)
                                Padding(
                                  padding: const EdgeInsets.only(
                                    top: MoxtonSpacing.tight,
                                  ),
                                  child: Text(
                                    '${tr('financeFiscalYearNet')}  ${_money(_report['operating_net'])}',
                                    style: MoxtonType.count,
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                    MlaMarketSection(
                      scope: scope,
                      topSpacing: MoxtonSpacing.tight,
                      bottomSpacing: 0,
                    ),
                  ],
                ),
              ),
      ),
    );
  }

  MoxtonMonthlyBudgetPage _buildMonthPage(
    Map<String, dynamic> month,
    String languageCode,
  ) {
    final budget =
        (month['budget'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    final actual =
        (month['actual'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    final sections = <String>[
      'INCOME',
      'DIRECT_COST',
      if (_sensitive) 'LABOUR',
      'OVERHEAD',
    ];
    final metrics = <MoxtonMonthlyBudgetMetric>[
      for (final section in sections)
        () {
          final planned = _number(budget[section]);
          final spent = _number(actual[section]);
          final isIncome = section == 'INCOME';
          String? statusLabel;
          if (!isIncome && planned > 0) {
            final diff = spent - planned;
            statusLabel = diff > 0
                ? tr('financeOverBudget', {'amount': _money(diff)})
                : tr('financeUnderBudget', {'amount': _money(-diff)});
          }
          return MoxtonMonthlyBudgetMetric(
            label: switch (section) {
              'INCOME' => tr('financeIncome'),
              'DIRECT_COST' => tr('financeDirectCost'),
              'LABOUR' => tr('financeLabour'),
              _ => tr('financeOverhead'),
            },
            actual: spent,
            budget: planned,
            actualText: _money(spent),
            budgetText: _money(planned),
            isIncome: isIncome,
            statusLabel: statusLabel,
          );
        }(),
    ];

    final hasOperatingNet = _sensitive && month['operating_net'] != null;
    final visibleActualTotal = metrics.fold<double>(
      0,
      (sum, item) => sum + item.actual,
    );
    final visibleBudgetTotal = metrics.fold<double>(
      0,
      (sum, item) => sum + item.budget,
    );

    final summaryLabel = hasOperatingNet
        ? tr('financeOperatingNet')
        : tr('financeBudgetTotal', {'amount': _money(visibleBudgetTotal)});
    final summaryValue = hasOperatingNet
        ? _money(month['operating_net'])
        : _money(visibleActualTotal);
    final summarySecondary = hasOperatingNet
        ? tr('financeBudgetTotal', {'amount': _money(visibleBudgetTotal)})
        : null;

    final rawDate = month['month_date'] as String? ?? '';
    return MoxtonMonthlyBudgetPage(
      monthKey: rawDate,
      monthLabel: _formatMonthLabel(rawDate, languageCode),
      summaryLabel: summaryLabel,
      summaryValue: summaryValue,
      summarySecondary: summarySecondary,
      metrics: metrics,
      footer: _report['excludes_stock_valuation'] == true
          ? Text(
              tr('financeExcludesStock'),
              style: Theme.of(context).textTheme.bodySmall,
            )
          : null,
    );
  }

  Widget _sectionLine(
    String title,
    dynamic budget,
    dynamic actual, {
    bool isIncome = false,
  }) {
    final planned = _number(budget), spent = _number(actual);
    final progress = planned <= 0 ? 0.0 : (spent / planned).clamp(0.0, 1.0);
    final over = !isIncome && planned > 0 && spent > planned;
    final favorable = isIncome && planned > 0 && spent >= planned;
    return Padding(
      padding: const EdgeInsets.only(top: MoxtonSpacing.tight),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(child: Text(title)),
              Text(
                '${_money(spent)} / ${_money(planned)}',
                style: MoxtonType.tooltip.copyWith(
                  color: over ? MoxtonColors.error : MoxtonColors.textPrimary,
                ),
              ),
            ],
          ),
          const SizedBox(height: MoxtonSpacing.inline),
          ClipRRect(
            borderRadius: BorderRadius.circular(MoxtonRadius.pill),
            child: MoxtonMeter(
              value: progress,
              color: over
                  ? MoxtonColors.error
                  : favorable
                  ? MoxtonColors.success
                  : MoxtonColors.accentBright,
            ),
          ),
        ],
      ),
    );
  }

  double _number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
  String _money(Object? value) => _number(value).toStringAsFixed(2);
}

/// M3-C 现场财务快速记账独立全屏页（Shots 1760 骨架 + Moxton 深炭黑/语义微调皮肤）。
class FinanceQuickEntryPage extends StatefulWidget {
  const FinanceQuickEntryPage({
    required this.scope,
    required this.accounts,
    required this.enterprises,
    super.key,
  });

  final RanchScope scope;
  final List<Map<String, dynamic>> accounts;
  final List<Map<String, dynamic>> enterprises;

  @override
  State<FinanceQuickEntryPage> createState() => _FinanceQuickEntryPageState();
}

class _FinanceQuickEntryPageState extends State<FinanceQuickEntryPage> {
  final _amount = TextEditingController();
  final _note = TextEditingController();
  String _direction = 'OUT';
  String? _accountId;
  String? _lastExpenseAccountId;
  String? _lastIncomeAccountId;
  String? _enterpriseId;
  DateTime _date = DateTime.now();
  String? _photo;
  String? _amountError;

  @override
  void initState() {
    super.initState();
    _enterpriseId = widget.enterprises.firstOrNull?['id'] as String?;
    _syncAccountForDirection(_direction);
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  ({List<Map<String, dynamic>> items, bool fallbackAll}) _accountsFor(
    String direction,
  ) {
    final matched = widget.accounts.where((a) {
      final section = (a['section'] as String? ?? '').toUpperCase();
      return direction == 'IN' ? section == 'INCOME' : section != 'INCOME';
    }).toList();
    if (matched.isNotEmpty) return (items: matched, fallbackAll: false);
    return (items: widget.accounts, fallbackAll: true);
  }

  void _syncAccountForDirection(String direction) {
    final resolved = _accountsFor(direction).items;
    if (resolved.isEmpty) {
      _accountId = null;
      return;
    }
    final preferred = direction == 'IN'
        ? _lastIncomeAccountId
        : _lastExpenseAccountId;
    if (preferred != null && resolved.any((a) => a['id'] == preferred)) {
      _accountId = preferred;
      return;
    }
    _accountId = resolved.first['id'] as String;
  }

  void _setDirection(bool isIncome) {
    final next = isIncome ? 'IN' : 'OUT';
    if (next == _direction) return;
    if (_direction == 'IN') {
      _lastIncomeAccountId = _accountId;
    } else {
      _lastExpenseAccountId = _accountId;
    }
    setState(() {
      _direction = next;
      _syncAccountForDirection(next);
    });
  }

  IconData _iconForAccount(Map<String, dynamic> account) {
    final section = (account['section'] as String? ?? '').toUpperCase();
    return switch (section) {
      'INCOME' => Icons.payments_outlined,
      'DIRECT_COST' => Icons.agriculture_outlined,
      'LABOUR' => Icons.groups_outlined,
      'OVERHEAD' => Icons.receipt_long_outlined,
      _ => Icons.account_balance_wallet_outlined,
    };
  }

  String _isoDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  String _displayDate(DateTime date, String languageCode) =>
      languageCode == 'zh'
      ? _isoDate(date)
      : '${date.day.toString().padLeft(2, '0')}/${date.month.toString().padLeft(2, '0')}/${date.year}';

  void _submit() {
    final value = double.tryParse(_amount.text.trim());
    if (value == null || value <= 0 || !value.isFinite) {
      setState(
        () => _amountError = RanchStrings.of(
          context,
        ).text('financeInvalidAmount'),
      );
      return;
    }
    if (_accountId == null) return;
    Navigator.pop<Map<String, dynamic>>(context, {
      'tx_date': _isoDate(_date),
      'direction': _direction,
      'amount': value,
      'account_id': _accountId,
      'enterprise_id': _enterpriseId,
      'description': _note.text.trim(),
      'photo': _photo,
    });
  }

  @override
  Widget build(BuildContext context) {
    final strings = RanchStrings.of(context);
    String tr(String key) => strings.text(key);
    final isIncome = _direction == 'IN';
    final accent = isIncome ? MoxtonColors.success : MoxtonColors.accentBright;
    final resolved = _accountsFor(_direction);
    final options = [
      for (final a in resolved.items)
        MoxtonCategoryOption(
          id: a['id'] as String,
          label: a['name'] as String? ?? a['account_code'] as String? ?? '',
          icon: _iconForAccount(a),
        ),
    ];
    final language = Localizations.localeOf(context).languageCode;

    return Scaffold(
      backgroundColor: MoxtonColors.canvas,
      appBar: AppBar(title: Text(tr('financeAddTransaction'))),
      body: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(
          MoxtonSpacing.page,
          MoxtonSpacing.tight,
          MoxtonSpacing.page,
          MoxtonSpacing.section,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            MoxtonDirectionPillToggle(
              isIncome: isIncome,
              expenseLabel: tr('financeExpense'),
              incomeLabel: tr('financeIncome'),
              onChanged: _setDirection,
            ),
            const SizedBox(height: MoxtonSpacing.tight),
            MoxtonSemanticAmountField(
              controller: _amount,
              isIncome: isIncome,
              labelText: tr('financeAmount'),
              directionHint: tr(
                isIncome
                    ? 'financeDirectionIncomeHint'
                    : 'financeDirectionExpenseHint',
              ),
              errorText: _amountError,
              onChanged: (_) {
                if (_amountError != null) setState(() => _amountError = null);
              },
            ),
            const SizedBox(height: MoxtonSpacing.tight),
            MoxtonCategoryStripPicker(
              label: tr('financeAccount'),
              helperText: resolved.fallbackAll
                  ? tr('financeNoAccountForType')
                  : null,
              prevTooltip: tr('financePrevCategory'),
              nextTooltip: tr('financeNextCategory'),
              accentColor: accent,
              options: options,
              selectedId: _accountId,
              onSelected: (id) => setState(() {
                _accountId = id;
                if (isIncome) {
                  _lastIncomeAccountId = id;
                } else {
                  _lastExpenseAccountId = id;
                }
              }),
            ),
            if (widget.enterprises.isNotEmpty) ...[
              const SizedBox(height: MoxtonSpacing.tight),
              MoxtonSelectField<String>(
                label: tr('financeEnterprise'),
                hint: tr('financeNoEnterprise'),
                value: _enterpriseId,
                items: [for (final e in widget.enterprises) e['id'] as String],
                itemLabel: (id) =>
                    widget.enterprises
                            .where((e) => e['id'] == id)
                            .firstOrNull?['name']
                        as String? ??
                    '',
                allowClear: true,
                clearLabel: tr('financeNoEnterprise'),
                onChanged: (value) => setState(() => _enterpriseId = value),
              ),
            ],
            const SizedBox(height: MoxtonSpacing.tight),
            TextField(
              controller: _note,
              decoration: InputDecoration(labelText: tr('financeNote')),
            ),
            const SizedBox(height: MoxtonSpacing.tight),
            Wrap(
              spacing: MoxtonSpacing.iconGap,
              runSpacing: MoxtonSpacing.iconGap,
              children: [
                OutlinedButton.icon(
                  onPressed: () async {
                    final chosen = await showMoxtonDatePicker(
                      context,
                      initialDate: _date,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (chosen != null) setState(() => _date = chosen);
                  },
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text(_displayDate(_date, language)),
                ),
                OutlinedButton.icon(
                  onPressed: () async {
                    final path = await captureFieldPhoto(widget.scope);
                    if (path != null && mounted) setState(() => _photo = path);
                  },
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: Text(
                    _photo == null
                        ? tr('financeTakeReceipt')
                        : tr('financeReceiptAttached'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
      bottomNavigationBar: Material(
        color: MoxtonColors.surface,
        shape: const Border(top: BorderSide(color: MoxtonColors.border)),
        child: SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              MoxtonSpacing.page,
              MoxtonSpacing.tight,
              MoxtonSpacing.page,
              MoxtonSpacing.tight,
            ),
            child: Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(tr('cancel')),
                  ),
                ),
                const SizedBox(width: MoxtonSpacing.tight),
                Expanded(
                  flex: 2,
                  child: FilledButton(
                    onPressed: _submit,
                    child: Text(tr('save')),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 离线同步入口也可由无界面测试和恢复任务直接调用。
Future<void> syncFinanceTransactions({
  required RanchDatabase database,
  required CloudHttpClient client,
  required SignedMediaTransport media,
  required RanchScope scope,
}) async {
  final pending = await database.pendingFieldMutations(scope);
  for (final item in pending.where(
    (item) => item.kind == 'finance_transaction',
  )) {
    try {
      final payload = (jsonDecode(item.payloadJson) as Map)
          .cast<String, dynamic>();
      final paths = (jsonDecode(item.photoPathsJson) as List).cast<String>();
      final keys = List<String>.from(
        payload['receipt_photos'] as List? ?? const [],
      );
      for (var index = keys.length; index < paths.length; index++) {
        final file = File(paths[index]);
        final extension = file.path.split('.').last.toLowerCase();
        final contentType = switch (extension) {
          'png' => 'image/png',
          'webp' => 'image/webp',
          _ => 'image/jpeg',
        };
        final digest = await sha256.bind(file.openRead()).first;
        final ticketResponse = await client.request(
          'POST',
          '/ranches/${Uri.encodeComponent(scope.ranchId)}/finance/receipts/sign-upload',
          scope: scope,
          body: {
            'content_type': contentType,
            'byte_size': await file.length(),
            'sha256': digest.toString(),
          },
        );
        final ticket = (jsonDecode(ticketResponse.body) as Map)
            .cast<String, dynamic>();
        await media.put(ticket, file);
        final photoId = ticket['upload_id'] as String;
        final complete = await client.request(
          'POST',
          '/ranches/${Uri.encodeComponent(scope.ranchId)}/finance/receipts/${Uri.encodeComponent(photoId)}/complete',
          scope: scope,
          body: {'completion_token': ticket['completion_token']},
        );
        final verified = (jsonDecode(complete.body) as Map)
            .cast<String, dynamic>();
        keys.add(verified['object_key'] as String);
        payload['receipt_photos'] = keys;
        await database.updateFieldPayload(
          scope,
          item.mutationId,
          payload: payload,
          photoPaths: paths,
        );
      }
      payload['receipt_photos'] = keys;
      await client.request(
        'POST',
        '/ranches/${Uri.encodeComponent(scope.ranchId)}/finance/transactions',
        scope: scope,
        body: payload,
      );
      await database.finishFieldMutation(
        scope,
        item.mutationId,
        status: 'synced',
      );
      for (final path in paths) {
        final file = File(path);
        if (await file.exists()) await file.delete();
      }
    } on RanchFailure catch (failure) {
      if (failure.kind == FailureKind.network ||
          failure.kind == FailureKind.server ||
          failure.kind == FailureKind.rateLimited) {
        await database.recordFieldRetry(
          scope,
          item.mutationId,
          failure.code ?? 'FINANCE_SYNC_RETRY',
        );
        return;
      }
      await database.finishFieldMutation(
        scope,
        item.mutationId,
        status: 'failed',
        errorCode: failure.code,
      );
    } on Object {
      await database.recordFieldRetry(
        scope,
        item.mutationId,
        'FINANCE_SYNC_RETRY',
      );
      return;
    }
  }
}

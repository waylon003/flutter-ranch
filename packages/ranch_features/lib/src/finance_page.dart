import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_data/ranch_data.dart';
import 'package:ranch_ui/ranch_ui.dart';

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
  String tr(String key) => strings.text(key);

  List<Map<String, dynamic>> _plans = [];
  List<Map<String, dynamic>> _accounts = [];
  List<Map<String, dynamic>> _enterprises = [];
  Map<String, dynamic> _report = {};
  String? _planId;
  bool _cashOnly = false, _loading = true;
  String? _error;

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
        .requestV2(
          'GET',
          '/ranches/${Uri.encodeComponent(scope.ranchId)}$path',
          scope: scope,
        );
    return (jsonDecode(result.body) as List)
        .whereType<Map>()
        .map((item) => item.cast<String, dynamic>())
        .toList();
  }

  Future<void> _load() async {
    if (!_canRead) return;
    try {
      final plans = await _list('/finance/plans');
      final accounts = _canWrite
          ? await _list('/finance/accounts')
          : <Map<String, dynamic>>[];
      final enterprises = _canWrite
          ? await _list('/enterprises')
          : <Map<String, dynamic>>[];
      final plan =
          plans.where((item) => item['id'] == _planId).firstOrNull ??
          plans.firstOrNull;
      Map<String, dynamic> report = {};
      if (plan != null) {
        final result = await ref
            .read(cloudHttpClientProvider)
            .requestV2(
              'GET',
              '/ranches/${Uri.encodeComponent(scope.ranchId)}/finance/reports/operating-bva?${Uri(queryParameters: {'plan_id': plan['id'].toString(), 'cash_only': '$_cashOnly'}).query}',
              scope: scope,
            );
        report = (jsonDecode(result.body) as Map).cast<String, dynamic>();
      }
      if (!mounted) return;
      setState(() {
        _plans = plans;
        _accounts = accounts
            .where((a) => _sensitive || a['section'] != 'LABOUR')
            .toList();
        _enterprises = enterprises;
        _planId = plan?['id'] as String?;
        _report = redactFinanceReport(report, sensitive: _sensitive);
        _loading = false;
        _error = null;
      });
    } on RanchFailure catch (failure) {
      if (mounted) {
        setState(() {
          _error = failure.code;
          _loading = false;
        });
      }
    }
  }

  Future<void> _addTransaction() async {
    if (!_canWrite || _accounts.isEmpty) return;
    final amount = TextEditingController();
    final note = TextEditingController();
    var direction = 'OUT';
    var account = _accounts.first['id'] as String;
    String? enterprise = _enterprises.firstOrNull?['id'] as String?;
    var date = DateTime.now();
    String? photo;
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialog) => AlertDialog(
          title: Text(tr('financeAddTransaction')),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SegmentedButton<String>(
                  segments: [
                    ButtonSegment(
                      value: 'IN',
                      label: Text(tr('financeIncome')),
                    ),
                    ButtonSegment(
                      value: 'OUT',
                      label: Text(tr('financeExpense')),
                    ),
                  ],
                  selected: {direction},
                  onSelectionChanged: (value) =>
                      setDialog(() => direction = value.first),
                ),
                const SizedBox(height: MoxtonSpacing.tight),
                TextField(
                  controller: amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: InputDecoration(labelText: tr('financeAmount')),
                ),
                const SizedBox(height: MoxtonSpacing.tight),
                DropdownButtonFormField<String>(
                  initialValue: account,
                  decoration: InputDecoration(labelText: tr('financeAccount')),
                  items: [
                    for (final a in _accounts)
                      DropdownMenuItem(
                        value: a['id'] as String,
                        child: Text(
                          a['name'] as String? ??
                              a['account_code'] as String? ??
                              '',
                        ),
                      ),
                  ],
                  onChanged: (value) => setDialog(() {
                    if (value != null) account = value;
                  }),
                ),
                if (_enterprises.isNotEmpty)
                  DropdownButtonFormField<String?>(
                    initialValue: enterprise,
                    decoration: InputDecoration(
                      labelText: tr('financeEnterprise'),
                    ),
                    items: [
                      DropdownMenuItem(
                        value: null,
                        child: Text(tr('financeNoEnterprise')),
                      ),
                      for (final e in _enterprises)
                        DropdownMenuItem(
                          value: e['id'] as String,
                          child: Text(e['name'] as String? ?? ''),
                        ),
                    ],
                    onChanged: (value) => setDialog(() => enterprise = value),
                  ),
                TextField(
                  controller: note,
                  decoration: InputDecoration(labelText: tr('financeNote')),
                ),
                TextButton.icon(
                  onPressed: () async {
                    final chosen = await showDatePicker(
                      context: context,
                      initialDate: date,
                      firstDate: DateTime(2000),
                      lastDate: DateTime(2100),
                    );
                    if (chosen != null) setDialog(() => date = chosen);
                  },
                  icon: const Icon(Icons.calendar_today_outlined),
                  label: Text(
                    '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
                  ),
                ),
                TextButton.icon(
                  onPressed: () async {
                    final path = await captureFieldPhoto(scope);
                    if (path != null) setDialog(() => photo = path);
                  },
                  icon: const Icon(Icons.camera_alt_outlined),
                  label: Text(
                    photo == null
                        ? tr('financeTakeReceipt')
                        : tr('financeReceiptAttached'),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(tr('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(tr('save')),
            ),
          ],
        ),
      ),
    );
    if (result != true || !mounted) return;
    final value = double.tryParse(amount.text.trim());
    if (value == null || value <= 0) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('financeInvalidAmount'))));
      return;
    }
    final clientUuid = newFieldUuid();
    final payload = <String, dynamic>{
      'client_uuid': clientUuid,
      'tx_date':
          '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}',
      'direction': direction,
      'amount': value,
      'account_id': account,
      'enterprise_id': enterprise,
      'description': note.text.trim(),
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
          photoPaths: photo == null ? const [] : [photo!],
        );
    await ref.read(ranchFieldMutationSyncProvider).sync(scope);
    if (mounted) await _load();
  }

  @override
  Widget build(BuildContext context) {
    if (!_canRead) return const SizedBox.shrink();
    final months = (_report['months'] as List? ?? const [])
        .whereType<Map>()
        .toList();
    final currentMonth = DateTime.now();
    final month = months
        .where(
          (item) => (item['month_date'] as String? ?? '').startsWith(
            '${currentMonth.year}-${currentMonth.month.toString().padLeft(2, '0')}',
          ),
        )
        .firstOrNull;
    final budget =
        (month?['budget'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    final actual =
        (month?['actual'] as Map?)?.cast<String, dynamic>() ??
        const <String, dynamic>{};
    return Scaffold(
      appBar: AppBar(
        title: Text(tr('financeTitle')),
        actions: [
          if (_canRead && _plans.isNotEmpty)
            IconButton(
              tooltip: tr('financeCashOnly'),
              onPressed: () {
                setState(() => _cashOnly = !_cashOnly);
                _load();
              },
              icon: Icon(_cashOnly ? Icons.payments : Icons.account_balance),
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
      body: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
          ? Center(child: Text(_error!))
          : RefreshIndicator(
              onRefresh: _load,
              child: ListView(
                padding: MoxtonSpacing.pageSides.copyWith(
                  top: MoxtonSpacing.tight,
                  bottom: 100,
                ),
                children: [
                  if (_plans.isNotEmpty)
                    DropdownButtonFormField<String>(
                      initialValue: _planId,
                      decoration: InputDecoration(labelText: tr('financePlan')),
                      items: [
                        for (final plan in _plans)
                          DropdownMenuItem(
                            value: plan['id'] as String,
                            child: Text(plan['name'] as String? ?? ''),
                          ),
                      ],
                      onChanged: (value) {
                        setState(() => _planId = value);
                        _load();
                      },
                    ),
                  const SizedBox(height: MoxtonSpacing.tight),
                  MoxtonCard(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        MoxtonSectionTitle(title: tr('financeThisMonth')),
                        const SizedBox(height: MoxtonSpacing.tight),
                        _sectionLine(
                          tr('financeIncome'),
                          budget['INCOME'],
                          actual['INCOME'],
                        ),
                        _sectionLine(
                          tr('financeDirectCost'),
                          budget['DIRECT_COST'],
                          actual['DIRECT_COST'],
                        ),
                        if (_sensitive)
                          _sectionLine(
                            tr('financeLabour'),
                            budget['LABOUR'],
                            actual['LABOUR'],
                          ),
                        _sectionLine(
                          tr('financeOverhead'),
                          budget['OVERHEAD'],
                          actual['OVERHEAD'],
                        ),
                        if (_sensitive && month?['operating_net'] != null)
                          Padding(
                            padding: const EdgeInsets.only(
                              top: MoxtonSpacing.tight,
                            ),
                            child: Text(
                              '${tr('financeOperatingNet')}  ${_money(month?['operating_net'])}',
                              style: MoxtonType.count,
                            ),
                          ),
                        if (_report['excludes_stock_valuation'] == true)
                          Padding(
                            padding: const EdgeInsets.only(
                              top: MoxtonSpacing.tight,
                            ),
                            child: Text(
                              tr('financeExcludesStock'),
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (_plans.isEmpty)
                    Padding(
                      padding: const EdgeInsets.all(MoxtonSpacing.section),
                      child: Text(tr('financeNoPlan')),
                    ),
                  if (_report.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: MoxtonSpacing.tight),
                      child: MoxtonCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            MoxtonSectionTitle(title: tr('financeFiscalYear')),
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
                              ),
                            if (_sensitive && _report['operating_net'] != null)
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
                ],
              ),
            ),
    );
  }

  Widget _sectionLine(String title, dynamic budget, dynamic actual) {
    final planned = _number(budget), spent = _number(actual);
    final progress = planned <= 0 ? 0.0 : (spent / planned).clamp(0.0, 1.0);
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
                style: MoxtonType.tooltip,
              ),
            ],
          ),
          const SizedBox(height: MoxtonSpacing.inline),
          LinearProgressIndicator(value: progress),
        ],
      ),
    );
  }

  double _number(Object? value) =>
      value is num ? value.toDouble() : double.tryParse('$value') ?? 0;
  String _money(Object? value) => _number(value).toStringAsFixed(2);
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
        final ticketResponse = await client.requestV2(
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
        final complete = await client.requestV2(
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
      await client.requestV2(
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

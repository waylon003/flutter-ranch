import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'field_mutation_feedback.dart';
import 'calendar_repository.dart';
import 'farm_tasks_page.dart';

enum RanchCalendarType { task, movement, note, leave, rainfall }

List<Map<String, dynamic>> parseRanchCalendarResponse(Object? response) {
  if (response is! List) {
    throw const FormatException('Invalid calendar response');
  }
  return response.map((value) {
    if (value is! Map ||
        value['type'] is! String ||
        value['date'] is! String ||
        value['item'] is! Map) {
      throw const FormatException('Invalid calendar event');
    }
    return value.cast<String, dynamic>();
  }).toList();
}

bool canCreateRanchCalendarEntry(RanchMembership? member) =>
    member != null &&
    (member.canOperateTasks ||
        const {
          'operate',
          'admin',
        }.contains((member.effectivePerms['asset'] as Map?)?['level']));

String _isoDate(DateTime date) =>
    '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

String ranchCalendarDate(DateTime date, String languageCode) {
  final day = date.day.toString().padLeft(2, '0');
  final month = date.month.toString().padLeft(2, '0');
  final year = date.year.toString().padLeft(4, '0');
  return languageCode == 'en' ? '$day/$month/$year' : '$year-$month-$day';
}

List<Map<String, dynamic>> filterCalendarEvents(
  List<Map<String, dynamic>> events,
  RanchCalendarType? type,
) => type == null
    ? events
    : events
          .where((event) => event['type'] == type.name.toUpperCase())
          .toList();

class RanchCalendarPage extends ConsumerStatefulWidget {
  const RanchCalendarPage({
    required this.scope,
    this.embedded = false,
    this.addToken = 0,
    this.onOpenTasks,
    super.key,
  });
  final RanchScope scope;
  final bool embedded;
  final int addToken;
  final VoidCallback? onOpenTasks;
  @override
  ConsumerState<RanchCalendarPage> createState() => _RanchCalendarPageState();
}

class _RanchCalendarPageState extends ConsumerState<RanchCalendarPage> {
  List<Map<String, dynamic>> _events = [];
  RanchCalendarType? _filter;
  MoxtonCalendarViewMode _viewMode = MoxtonCalendarViewMode.timeline;
  DateTime _focusedMonth = DateTime(DateTime.now().year, DateTime.now().month);
  DateTime? _selectedDate;
  final Map<String, GlobalKey> _dayBlockKeys = {};
  bool _loading = true;
  bool _error = false;

  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

  @override
  void didUpdateWidget(covariant RanchCalendarPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope) {
      _events = [];
      Future.microtask(_load);
    }
    if (oldWidget.addToken != widget.addToken) {
      final member = ref.read(activeRanchMembershipProvider);
      if (member != null && canCreateRanchCalendarEntry(member)) {
        Future.microtask(_editLog);
      }
    }
  }

  GlobalKey _keyForDay(String iso) =>
      _dayBlockKeys.putIfAbsent(iso, () => GlobalKey(debugLabel: 'day-$iso'));

  Future<void> _load() async {
    if (!mounted) return;
    final scope = widget.scope;
    setState(() {
      _loading = true;
      _error = false;
    });
    try {
      final now = DateTime.now();
      final rows = await ref
          .read(ranchCalendarRepositoryProvider)
          .load(
            widget.scope,
            DateTime(
              now.year,
              now.month,
              now.day,
            ).subtract(const Duration(days: 30)),
            DateTime(
              now.year,
              now.month,
              now.day,
            ).add(const Duration(days: 90)),
          );
      if (mounted && widget.scope == scope) {
        setState(() {
          _events = rows;
          _loading = false;
        });
      }
    } on Object {
      if (mounted && widget.scope == scope) {
        setState(() {
          _error = true;
          _loading = false;
        });
      }
    }
  }

  Future<void> _editLog([_CalendarEvent? entry]) async {
    if (!canCreateRanchCalendarEntry(ref.read(activeRanchMembershipProvider))) {
      return;
    }
    final scope = widget.scope;
    final tr = RanchStrings.of(context).text;
    final repository = ref.read(ranchCalendarRepositoryProvider);
    await showMoxtonSheet<void>(
      context,
      (sheet) => _CalendarEntryForm(
        entry: entry,
        onSave: (body) async {
          if (!mounted ||
              widget.scope != scope ||
              !canCreateRanchCalendarEntry(
                ref.read(activeRanchMembershipProvider),
              )) {
            return;
          }
          if (entry == null) {
            final result = await repository.add(scope, body);
            if (mounted && widget.scope == scope) {
              showFieldMutationToast(context, result);
            }
          } else {
            await repository.update(scope, entry.id, body);
          }
          if (sheet.mounted) Navigator.of(sheet).pop();
          if (mounted && widget.scope == scope) await _load();
        },
      ),
      title: tr(entry == null ? 'calendarAdd' : 'calendarEdit'),
    );
  }

  Future<void> _showDetails(_CalendarEvent entry) async {
    final scope = widget.scope;
    final member = ref.read(activeRanchMembershipProvider);
    final tr = entry.strings.text;
    final edit =
        entry.isLog &&
        entry.id.isNotEmpty &&
        canCreateRanchCalendarEntry(member);
    final tasks =
        entry.type == RanchCalendarType.task && member?.canReadTasks == true;
    final action = await showMoxtonSheet<_CalendarAction>(
      context,
      (sheet) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          MoxtonSheetTitle(entry.title),
          const SizedBox(height: MoxtonSpacing.regular),
          for (final field in entry.fields.entries)
            if (field.value.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 2,
                      child: Text(
                        tr(field.key),
                        style: Theme.of(sheet).textTheme.bodyMedium,
                      ),
                    ),
                    const SizedBox(width: MoxtonSpacing.tight),
                    Expanded(
                      flex: 3,
                      child: Text(
                        field.value,
                        textAlign: TextAlign.end,
                        style: Theme.of(sheet).textTheme.bodyLarge,
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
      footer: tasks
          ? (sheet) => FilledButton(
              onPressed: () => Navigator.pop(sheet, _CalendarAction.tasks),
              child: Text(tr('calendarOpenTasks')),
            )
          : edit
          ? (sheet) => Row(
              children: [
                Expanded(
                  child: TextButton.icon(
                    onPressed: () =>
                        Navigator.pop(sheet, _CalendarAction.delete),
                    style: TextButton.styleFrom(
                      foregroundColor: MoxtonColors.error,
                    ),
                    icon: const Icon(Icons.delete_outline),
                    label: Text(tr('delete')),
                  ),
                ),
                const SizedBox(width: MoxtonSpacing.tight),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: () => Navigator.pop(sheet, _CalendarAction.edit),
                    icon: const Icon(Icons.edit_outlined),
                    label: Text(tr('edit')),
                  ),
                ),
              ],
            )
          : null,
    );
    if (!mounted || scope != widget.scope || action == null) return;
    if (action == _CalendarAction.tasks) {
      if (ref.read(activeRanchMembershipProvider)?.canReadTasks != true) return;
      if (widget.onOpenTasks != null) {
        widget.onOpenTasks!();
      } else {
        await Navigator.of(context).push<void>(
          MaterialPageRoute(builder: (_) => FarmTasksPage(scope: scope)),
        );
        if (mounted) await _load();
      }
    } else if (action == _CalendarAction.edit) {
      await _editLog(entry);
    } else if (canCreateRanchCalendarEntry(
      ref.read(activeRanchMembershipProvider),
    )) {
      final repository = ref.read(ranchCalendarRepositoryProvider);
      final deleted = await showMoxtonConfirmDialog(
        context,
        title: tr('calendarDeleteConfirm'),
        message: entry.title,
        confirmLabel: tr('delete'),
        destructive: true,
        onConfirm: () => repository.delete(scope, entry.id),
      );
      if (deleted && mounted) await _load();
    }
  }

  void _selectDayFromMonth(DateTime date) {
    final iso = _isoDate(date);
    setState(() {
      _selectedDate = date;
      _focusedMonth = DateTime(date.year, date.month);
      _viewMode = MoxtonCalendarViewMode.timeline;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _dayBlockKeys[iso]?.currentContext;
      if (ctx == null) return;
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.08,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 200),
        curve: Curves.easeOutCubic,
      );
    });
  }

  String _formatMonthHeading(
    DateTime month,
    String Function(String, [Map<String, Object>]) tr,
  ) {
    final monthName = tr('reportFilterMonth${month.month}');
    return tr('calendarMonthHeading', {'year': month.year, 'month': monthName});
  }

  @override
  Widget build(BuildContext context) {
    final tr = RanchStrings.of(context).text;
    final member = ref.watch(activeRanchMembershipProvider);
    final language = Localizations.localeOf(context).languageCode;
    final filtered = filterCalendarEvents(_events, _filter)
      ..sort((a, b) => (b['date'] as String).compareTo(a['date'] as String));
    final grouped = <String, List<Map<String, dynamic>>>{};
    final dayMarkers = <String, List<Color>>{};
    for (final event in filtered) {
      final dateKey = event['date'] as String;
      (grouped[dateKey] ??= []).add(event);
      final type = _parseType(event['type'] as String?);
      final color = _color(type);
      final colors = dayMarkers.putIfAbsent(dateKey, () => <Color>[]);
      if (!colors.contains(color)) colors.add(color);
    }
    final selectedIso = _selectedDate == null ? null : _isoDate(_selectedDate!);
    final canAdd = canCreateRanchCalendarEntry(member);
    final weekdayLabels = [
      tr('calendarWeekdayMon'),
      tr('calendarWeekdayTue'),
      tr('calendarWeekdayWed'),
      tr('calendarWeekdayThu'),
      tr('calendarWeekdayFri'),
      tr('calendarWeekdaySat'),
      tr('calendarWeekdaySun'),
    ];

    final bottomInset = math.max(
      96.0,
      MediaQuery.paddingOf(context).bottom + 84.0,
    );
    final listPadding = EdgeInsets.fromLTRB(
      MoxtonSpacing.page,
      MoxtonSpacing.inline,
      MoxtonSpacing.page,
      bottomInset,
    );

    final timelineView = _loading && _events.isEmpty
        ? Padding(
            padding: listPadding,
            child: const MoxtonSkeletonList(count: 3),
          )
        : _error && _events.isEmpty
        ? RanchStateView(
            state: RanchViewState.error,
            title: tr('calendarError'),
            actionLabel: tr('retry'),
            onAction: _load,
          )
        : RefreshIndicator(
            onRefresh: _load,
            child: ListView(
              physics: const AlwaysScrollableScrollPhysics(),
              padding: listPadding,
              children: [
                if (_error) ...[
                  MoxtonInlineAlert(
                    type: MoxtonAlertType.error,
                    message: tr('calendarError'),
                    actionLabel: tr('retry'),
                    onRetry: _load,
                  ),
                  const SizedBox(height: MoxtonSpacing.tight),
                ],
                if (!_loading &&
                    !_error &&
                    selectedIso != null &&
                    !grouped.containsKey(selectedIso)) ...[
                  MoxtonCard(
                    borderColor: MoxtonColors.accentBright,
                    backgroundColor: MoxtonColors.surfaceSelected,
                    child: Text(
                      tr('calendarNoEventsOnDay', {
                        'date': ranchCalendarDate(_selectedDate!, language),
                      }),
                      style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                        color: MoxtonColors.textPrimary,
                        fontFeatures: MoxtonType.figures,
                      ),
                    ),
                  ),
                  const SizedBox(height: MoxtonSpacing.tight),
                ],
                if (!_loading && !_error && grouped.isEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: MoxtonSpacing.section),
                    child: RanchEmptyState(
                      title: tr('calendarEmpty'),
                      icon: Icons.event_note_outlined,
                    ),
                  ),
                for (final entry in grouped.entries) ...[
                  Padding(
                    padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
                    child: MoxtonCalendarDayBlock(
                      key: _keyForDay(entry.key),
                      dateLabel: ranchCalendarDate(
                        DateTime.parse(entry.key),
                        language,
                      ),
                      countLabel: tr('calendarDayEventCount', {
                        'count': entry.value.length,
                      }),
                      highlighted: selectedIso == entry.key,
                      accentDots: dayMarkers[entry.key] ?? const [],
                      children: [
                        for (final event in entry.value) _eventTile(event),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          );

    final monthView = SingleChildScrollView(
      padding: listPadding,
      child: MoxtonMonthGridCard(
        month: _focusedMonth,
        monthLabel: _formatMonthHeading(_focusedMonth, tr),
        weekdayLabels: weekdayLabels,
        dayMarkers: dayMarkers,
        selectedDate: _selectedDate,
        today: DateTime.now(),
        prevTooltip: tr('calendarPrevMonth'),
        nextTooltip: tr('calendarNextMonth'),
        onPrevMonth: () => setState(
          () => _focusedMonth = DateTime(
            _focusedMonth.year,
            _focusedMonth.month - 1,
          ),
        ),
        onNextMonth: () => setState(
          () => _focusedMonth = DateTime(
            _focusedMonth.year,
            _focusedMonth.month + 1,
          ),
        ),
        onSelectDate: _selectDayFromMonth,
      ),
    );

    return Scaffold(
      backgroundColor: widget.embedded ? Colors.transparent : null,
      appBar: widget.embedded
          ? null
          : AppBar(
              title: Text(tr('calendarTitle')),
              actions: [
                if (canAdd)
                  IconButton(
                    tooltip: tr('calendarAdd'),
                    onPressed: _editLog,
                    icon: const Icon(Icons.add),
                  ),
              ],
            ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(
              MoxtonSpacing.page,
              MoxtonSpacing.iconGap,
              MoxtonSpacing.page,
              0,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                MoxtonCalendarViewToggle(
                  mode: _viewMode,
                  timelineLabel: tr('calendarViewTimeline'),
                  monthLabel: tr('calendarViewMonth'),
                  onChanged: (next) => setState(() => _viewMode = next),
                ),
                const SizedBox(height: MoxtonSpacing.iconGap),
                MoxtonEdgeFadeScroll(
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsetsDirectional.only(
                      end: MoxtonSpacing.regular,
                    ),
                    child: Row(
                      children: [
                        _chip(tr('calendarAll'), null),
                        for (final type in RanchCalendarType.values)
                          _chip(
                            tr(
                              'calendar${type.name[0].toUpperCase()}${type.name.substring(1)}',
                            ),
                            type,
                          ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: MoxtonSpacing.iconGap),
          Expanded(
            child: MoxtonCalendarSlideView(
              mode: _viewMode,
              onModeChanged: (next) => setState(() => _viewMode = next),
              timelineChild: timelineView,
              monthChild: monthView,
            ),
          ),
        ],
      ),
    );
  }

  RanchCalendarType _parseType(String? raw) =>
      RanchCalendarType.values.firstWhere(
        (t) => t.name.toUpperCase() == raw,
        orElse: () => RanchCalendarType.note,
      );

  Widget _chip(String label, RanchCalendarType? type) => Padding(
    padding: const EdgeInsetsDirectional.only(end: MoxtonSpacing.iconGap),
    child: MoxtonZoneTab(
      label: label,
      selected: _filter == type,
      onTap: () => setState(() => _filter = type),
      indicatorColor: type == null ? null : _color(type),
    ),
  );

  Widget _eventTile(Map<String, dynamic> event) {
    final type = _parseType(event['type'] as String?);
    final entry = _CalendarEvent(
      type,
      event,
      RanchStrings.of(context),
      Localizations.localeOf(context).languageCode,
    );
    final text = Theme.of(context).textTheme;
    final summary = entry.summary;
    final description = entry.description;
    final status = entry.status;
    final title = Text(
      entry.title,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: text.titleSmall?.copyWith(color: MoxtonColors.textPrimary),
    );
    return InkWell(
      onTap: () => _showDetails(entry),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: kMinInteractiveDimension),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            horizontal: MoxtonSpacing.card,
            vertical: MoxtonSpacing.tight,
          ),
          child: Row(
            children: [
              Icon(
                _icon(type),
                size: MoxtonIconSize.regular,
                color: _color(type),
              ),
              const SizedBox(width: MoxtonSpacing.tight),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (type == RanchCalendarType.rainfall &&
                        entry.rain.isNotEmpty)
                      MoxtonMeasurement(
                        entry.rain,
                        unit: entry.strings.text('calendarRainUnit'),
                      )
                    else if (status.isNotEmpty)
                      Row(
                        children: [
                          Expanded(child: title),
                          const SizedBox(width: MoxtonSpacing.iconGap),
                          if (entry.value('status') == 'DONE')
                            Text(
                              status,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: text.labelSmall?.copyWith(
                                color: MoxtonColors.textMuted,
                                fontWeight: FontWeight.w600,
                              ),
                            )
                          else
                            MoxtonStatusBadge(
                              label: status,
                              color: entry.statusColor,
                            ),
                        ],
                      )
                    else
                      title,
                    for (final line in [summary, description])
                      if (line.isNotEmpty) ...[
                        const SizedBox(height: MoxtonSpacing.inline),
                        Text(
                          line,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: text.bodySmall,
                        ),
                      ],
                  ],
                ),
              ),
              const SizedBox(width: MoxtonSpacing.inline),
              const Icon(Icons.chevron_right, color: MoxtonColors.textMuted),
            ],
          ),
        ),
      ),
    );
  }

  Color _color(RanchCalendarType type) => switch (type) {
    RanchCalendarType.task => MoxtonColors.accentBright,
    RanchCalendarType.movement => MoxtonColors.zonePalette[4],
    RanchCalendarType.rainfall => MoxtonColors.info,
    RanchCalendarType.leave || RanchCalendarType.note => MoxtonColors.textMuted,
  };
  IconData _icon(RanchCalendarType type) => switch (type) {
    RanchCalendarType.task => Icons.task_alt,
    RanchCalendarType.movement => Icons.pets,
    RanchCalendarType.rainfall => Icons.water_drop,
    RanchCalendarType.leave => Icons.event_busy,
    RanchCalendarType.note => Icons.sticky_note_2_outlined,
  };
}

enum _CalendarAction { edit, delete, tasks }

class _CalendarEvent {
  _CalendarEvent(
    this.type,
    Map<String, dynamic> event,
    this.strings,
    String language,
  ) : item = (event['item'] as Map).cast<String, dynamic>(),
      date = DateTime.parse(event['date'] as String),
      languageCode = language;

  final RanchCalendarType type;
  final RanchStrings strings;
  final Map<String, dynamic> item;
  final DateTime date;
  final String languageCode;

  String value(String key) => item[key]?.toString().trim() ?? '';
  String get id => value('id');
  bool get isLog => const {
    RanchCalendarType.note,
    RanchCalendarType.leave,
    RanchCalendarType.rainfall,
  }.contains(type);
  String get label => strings.text(
    'calendar${type.name[0].toUpperCase()}${type.name.substring(1)}',
  );
  String get rain => value('rainfall_mm');
  String get description => value(isLog ? 'content' : 'notes');
  String get movement => switch (value('event_type')) {
    'RECLASS' => strings.text('calendarReclass'),
    'TRANSFER' ||
    'BIRTH' ||
    'PURCHASE' ||
    'SALE' ||
    'DEATH' ||
    'COUNT_ADJUST' => strings.text('movement_${value('event_type')}'),
    _ => label,
  };

  String get status {
    if (type != RanchCalendarType.task) return '';
    return switch (value('status')) {
      'TODO' => strings.text('calendarTodo'),
      'DONE' => strings.text('calendarDone'),
      'IN_PROGRESS' ||
      'CANCELLED' => strings.text('taskStatus_${value('status')}'),
      _ => '',
    };
  }

  Color get statusColor => switch (value('status')) {
    'DONE' => MoxtonColors.success,
    'IN_PROGRESS' => MoxtonColors.info,
    'TODO' => MoxtonColors.warning,
    _ => MoxtonColors.textSecondary,
  };

  String _join(List<String> parts) =>
      parts.where((v) => v.isNotEmpty).join(' · ');

  String get title {
    if (type == RanchCalendarType.movement) {
      return _join([movement, value('flock_name')]);
    }
    if (value('title').isNotEmpty) return value('title');
    return value('name').isEmpty ? label : value('name');
  }

  String get route {
    final from = value('from_zone_name');
    final to = value('to_zone_name');
    if (from.isEmpty && to.isEmpty) return '';
    final missing = strings.text('unassigned');
    return '${from.isEmpty ? missing : from} → ${to.isEmpty ? missing : to}';
  }

  String _heads(String count) =>
      count.isEmpty ? '' : strings.text('calendarHeadcount', {'count': count});
  String get transferred => _heads(value('transfer_headcount'));
  String get delta {
    final n = int.tryParse(value('headcount_delta'));
    if (n == null) return '';
    return _heads(n > 0 ? '+$n' : '$n');
  }

  String get summary => switch (type) {
    RanchCalendarType.task => _join([
      value('target_name'),
      value('assignee_name'),
    ]),
    RanchCalendarType.movement => _join([
      route,
      transferred,
      if (value('event_type') != 'TRANSFER' || value('headcount_delta') != '0')
        delta,
    ]),
    RanchCalendarType.leave => value('related_user_name'),
    RanchCalendarType.rainfall => rain.isEmpty ? '' : value('title'),
    RanchCalendarType.note => '',
  };

  Map<String, String> get fields {
    final task = type == RanchCalendarType.task;
    return {
      (task ? 'calendarPlannedDate' : 'calendarDate'): ranchCalendarDate(
        date,
        languageCode,
      ),
      if (type == RanchCalendarType.movement) ...{
        'movementType': movement,
        'flockName': value('flock_name'),
        if (route.isNotEmpty) 'calendarRoute': route,
        if (transferred.isNotEmpty) 'mapTransferHeadcount': transferred,
        'headcountDelta': delta,
      } else if (task) ...{
        'status': status,
        'calendarTarget': value('target_name'),
        'calendarAssignee': value('assignee_name'),
        'taskWeatherSensitive': switch (item['weather_sensitive']) {
          true => strings.text('calendarYes'),
          false => strings.text('calendarNo'),
          _ => '',
        },
      } else ...{
        'calendarType': label,
        if (type == RanchCalendarType.rainfall)
          'calendarRainfall': rain.isEmpty
              ? ''
              : '$rain ${strings.text('calendarRainUnit')}',
        'calendarCreator': value('created_by_name'),
        'calendarRelatedUser': value('related_user_name'),
      },
      (isLog ? 'calendarContent' : 'movementNotes'): description,
    };
  }
}

class _CalendarEntryForm extends StatefulWidget {
  const _CalendarEntryForm({required this.onSave, this.entry});
  final _CalendarEvent? entry;
  final Future<void> Function(Map<String, dynamic>) onSave;
  @override
  State<_CalendarEntryForm> createState() => _CalendarEntryFormState();
}

class _CalendarEntryFormState extends State<_CalendarEntryForm> {
  RanchCalendarType _type = RanchCalendarType.note;
  DateTime _date = DateTime.now();
  final _title = TextEditingController();
  final _content = TextEditingController();
  final _rain = TextEditingController();
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final entry = widget.entry;
    if (entry == null) return;
    _type = entry.type;
    _date = entry.date;
    _title.text = entry.value('title');
    _content.text = entry.description;
    _rain.text = entry.rain;
  }

  Future<void> _save() async {
    final tr = RanchStrings.of(context).text;
    final mm = double.tryParse(_rain.text);
    if (_type == RanchCalendarType.rainfall &&
        (mm == null || !mm.isFinite || mm < 0 || mm > 99999.9)) {
      setState(() => _error = tr('calendarInvalidRain'));
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.onSave({
        'note_date': _isoDate(_date),
        'note_type': _type.name.toUpperCase(),
        'title': _title.text.trim(),
        'content': _content.text.trim(),
        'rainfall_mm': _type == RanchCalendarType.rainfall ? mm : null,
      });
    } on Object {
      if (mounted) setState(() => _error = tr('calendarSaveError'));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _content.dispose();
    _rain.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final tr = RanchStrings.of(context).text;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<RanchCalendarType>(
          showSelectedIcon: false,
          segments: [
            for (final t in const [
              RanchCalendarType.note,
              RanchCalendarType.leave,
              RanchCalendarType.rainfall,
            ])
              ButtonSegment<RanchCalendarType>(
                value: t,
                label: Text(
                  tr(
                    'calendar${t.name[0].toUpperCase()}${t.name.substring(1)}',
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          selected: {_type},
          onSelectionChanged: (v) => setState(() {
            _type = v.first;
            _error = null;
          }),
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        OutlinedButton.icon(
          onPressed: () async {
            final picked = await showMoxtonDatePicker(
              context,
              initialDate: _date,
              firstDate: DateTime(2000),
              lastDate: DateTime(2100),
            );
            if (picked != null) setState(() => _date = picked);
          },
          icon: const Icon(Icons.calendar_today),
          label: Text(
            ranchCalendarDate(
              _date,
              Localizations.localeOf(context).languageCode,
            ),
          ),
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        if (_type == RanchCalendarType.rainfall) ...[
          TextField(
            controller: _rain,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: tr('calendarRainMm')),
          ),
          const SizedBox(height: MoxtonSpacing.tight),
        ],
        TextField(
          controller: _title,
          decoration: InputDecoration(
            labelText: tr('calendarTitleField'),
            counterText: '',
          ),
          maxLength: 120,
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        TextField(
          controller: _content,
          decoration: InputDecoration(
            labelText: tr('calendarContent'),
            counterText: '',
          ),
          maxLength: 500,
          maxLines: 3,
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        if (_error != null) MoxtonInlineAlert(message: _error),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: Text(tr('calendarSave')),
        ),
      ],
    );
  }
}

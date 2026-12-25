import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'calendar_repository.dart';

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
    super.key,
  });
  final RanchScope scope;
  final bool embedded;
  final int addToken;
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
      Future.microtask(_load);
    }
    if (oldWidget.addToken != widget.addToken) {
      final member = ref.read(activeRanchMembershipProvider);
      if (member != null && canCreateRanchCalendarEntry(member)) {
        Future.microtask(() => _add(member));
      }
    }
  }

  String _isoDate(DateTime date) =>
      '${date.year.toString().padLeft(4, '0')}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';

  GlobalKey _keyForDay(String iso) =>
      _dayBlockKeys.putIfAbsent(iso, () => GlobalKey(debugLabel: 'day-$iso'));

  Future<void> _load() async {
    if (!mounted) return;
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
      if (mounted) {
        setState(() {
          _events = rows;
          _loading = false;
        });
      }
    } on Object {
      if (mounted) {
        setState(() {
          _error = true;
          _loading = false;
        });
      }
    }
  }

  Future<void> _add(RanchMembership member) async {
    final tr = RanchStrings.of(context).text;
    if (!canCreateRanchCalendarEntry(member)) return;
    final saved = await showMoxtonSheet<bool>(
      context,
      (context) => _CalendarEntryForm(
        onSave: (body) async {
          await ref
              .read(ranchCalendarRepositoryProvider)
              .add(widget.scope, body);
          if (context.mounted) Navigator.of(context).pop(true);
        },
      ),
      title: tr('calendarAdd'),
    );
    if (saved == true) unawaited(_load());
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
    String language,
    String Function(String, [Map<String, Object>]) tr,
  ) {
    final monthName = tr('reportFilterMonth${month.month}');
    if (language == 'zh') {
      return '${month.year} 年 $monthName';
    }
    return '$monthName ${month.year}';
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
                        for (final event in entry.value) _eventTile(event, tr),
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
        monthLabel: _formatMonthHeading(_focusedMonth, language, tr),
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
                    onPressed: () => _add(member!),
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
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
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

  Widget _eventTile(
    Map<String, dynamic> event,
    String Function(String, [Map<String, Object>]) tr,
  ) {
    final type = _parseType(event['type'] as String?);
    final item = event['item'] as Map<String, dynamic>? ?? const {};
    final title =
        (item['title'] ??
                item['name'] ??
                item['event_type'] ??
                tr(
                  'calendar${type.name[0].toUpperCase()}${type.name.substring(1)}',
                ))
            .toString();
    final details = (item['content'] ?? item['notes'])?.toString() ?? '';
    return Container(
      padding: const EdgeInsets.all(MoxtonSpacing.tight),
      decoration: BoxDecoration(
        color: MoxtonColors.surfaceRaised,
        borderRadius: BorderRadius.circular(MoxtonRadius.control),
        border: Border.all(color: MoxtonColors.border),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(
              _icon(type),
              size: MoxtonIconSize.regular,
              color: _color(type),
            ),
          ),
          const SizedBox(width: MoxtonSpacing.tight),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: MoxtonColors.textPrimary,
                  ),
                ),
                if (details.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(
                    details,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: Theme.of(context).textTheme.bodySmall,
                  ),
                ],
                if (type == RanchCalendarType.rainfall) ...[
                  const SizedBox(height: 2),
                  Text(
                    '${item['rainfall_mm'] ?? 0} mm',
                    style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      color: MoxtonColors.info,
                      fontWeight: FontWeight.w600,
                      fontFeatures: MoxtonType.figures,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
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

class _CalendarEntryForm extends StatefulWidget {
  const _CalendarEntryForm({required this.onSave});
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
        MoxtonSelectField<RanchCalendarType>(
          label: tr('calendarType'),
          value: _type,
          items: const [
            RanchCalendarType.note,
            RanchCalendarType.leave,
            RanchCalendarType.rainfall,
          ],
          itemLabel: (t) =>
              tr('calendar${t.name[0].toUpperCase()}${t.name.substring(1)}'),
          onChanged: (v) => setState(() => _type = v ?? _type),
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
        if (_type != RanchCalendarType.rainfall) ...[
          TextField(
            controller: _title,
            decoration: InputDecoration(labelText: tr('calendarTitleField')),
            maxLength: 120,
          ),
          const SizedBox(height: MoxtonSpacing.tight),
          TextField(
            controller: _content,
            decoration: InputDecoration(labelText: tr('calendarContent')),
            maxLength: 500,
            maxLines: 3,
          ),
        ] else
          TextField(
            controller: _rain,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: tr('calendarRainMm')),
          ),
        const SizedBox(height: MoxtonSpacing.tight),
        FilledButton(
          onPressed: _saving
              ? null
              : () async {
                  final mm = double.tryParse(_rain.text);
                  if (_type == RanchCalendarType.rainfall &&
                      (mm == null || mm < 0)) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text(tr('calendarInvalidRain'))),
                    );
                    return;
                  }
                  setState(() => _saving = true);
                  try {
                    await widget.onSave({
                      'note_date':
                          '${_date.year.toString().padLeft(4, '0')}-${_date.month.toString().padLeft(2, '0')}-${_date.day.toString().padLeft(2, '0')}',
                      'note_type': _type.name.toUpperCase(),
                      'title': _type == RanchCalendarType.rainfall
                          ? ''
                          : _title.text.trim(),
                      'content': _content.text.trim(),
                      'rainfall_mm': _type == RanchCalendarType.rainfall
                          ? mm
                          : null,
                    });
                  } finally {
                    if (mounted) setState(() => _saving = false);
                  }
                },
          child: Text(tr('calendarSave')),
        ),
      ],
    );
  }
}

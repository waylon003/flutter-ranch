import 'dart:async';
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
  const RanchCalendarPage({required this.scope, super.key});
  final RanchScope scope;
  @override
  ConsumerState<RanchCalendarPage> createState() => _RanchCalendarPageState();
}

class _RanchCalendarPageState extends ConsumerState<RanchCalendarPage> {
  List<Map<String, dynamic>> _events = [];
  RanchCalendarType? _filter;
  bool _loading = true;
  bool _error = false;
  @override
  void initState() {
    super.initState();
    Future.microtask(_load);
  }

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

  @override
  Widget build(BuildContext context) {
    final tr = RanchStrings.of(context).text;
    final member = ref.watch(activeRanchMembershipProvider);
    final language = Localizations.localeOf(context).languageCode;
    final filtered = filterCalendarEvents(_events, _filter)
      ..sort((a, b) => (b['date'] as String).compareTo(a['date'] as String));
    final grouped = <String, List<Map<String, dynamic>>>{};
    for (final event in filtered) {
      (grouped[event['date'] as String] ??= []).add(event);
    }
    final canAdd = canCreateRanchCalendarEntry(member);
    return Scaffold(
      appBar: AppBar(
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
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: MoxtonSpacing.pageInsets(context),
          children: [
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
            const SizedBox(height: MoxtonSpacing.regular),
            if (_loading) const Center(child: CircularProgressIndicator()),
            if (_error) Center(child: Text(tr('calendarError'))),
            if (!_loading && !_error && grouped.isEmpty)
              Center(child: Text(tr('calendarEmpty'))),
            for (final entry in grouped.entries) ...[
              Padding(
                padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
                child: Text(
                  ranchCalendarDate(DateTime.parse(entry.key), language),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              for (final event in entry.value)
                Padding(
                  padding: const EdgeInsets.only(bottom: MoxtonSpacing.tight),
                  child: _eventCard(event, tr),
                ),
            ],
          ],
        ),
      ),
      floatingActionButton: canAdd
          ? FloatingActionButton(
              onPressed: () => _add(member!),
              child: const Icon(Icons.add),
            )
          : null,
    );
  }

  Widget _chip(String label, RanchCalendarType? type) => Padding(
    padding: const EdgeInsetsDirectional.only(end: MoxtonSpacing.iconGap),
    child: MoxtonZoneTab(
      label: label,
      selected: _filter == type,
      onTap: () => setState(() => _filter = type),
      indicatorColor: type == null ? null : _color(type),
    ),
  );

  Widget _eventCard(
    Map<String, dynamic> event,
    String Function(String, [Map<String, String>]) tr,
  ) {
    final type = RanchCalendarType.values.firstWhere(
      (t) => t.name.toUpperCase() == event['type'],
    );
    final item = event['item'] as Map<String, dynamic>? ?? const {};
    final title =
        (item['title'] ??
                item['name'] ??
                item['event_type'] ??
                tr(
                  'calendar${type.name[0].toUpperCase()}${type.name.substring(1)}',
                ))
            .toString();
    return MoxtonCard(
      child: Row(
        children: [
          Icon(_icon(type), color: _color(type)),
          const SizedBox(width: MoxtonSpacing.tight),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                if ((item['content'] ?? item['notes'])?.toString().isNotEmpty ==
                    true)
                  Text((item['content'] ?? item['notes']).toString()),
                if (type == RanchCalendarType.rainfall)
                  Text('${item['rainfall_mm'] ?? 0} mm'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Color _color(RanchCalendarType type) => switch (type) {
    RanchCalendarType.task => MoxtonColors.accentBright,
    RanchCalendarType.movement => const Color(0xFFB58BFF),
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
        DropdownButtonFormField<RanchCalendarType>(
          initialValue: _type,
          decoration: InputDecoration(labelText: tr('calendarType')),
          items: [
            for (final t in [
              RanchCalendarType.note,
              RanchCalendarType.leave,
              RanchCalendarType.rainfall,
            ])
              DropdownMenuItem(
                value: t,
                child: Text(
                  tr(
                    'calendar${t.name[0].toUpperCase()}${t.name.substring(1)}',
                  ),
                ),
              ),
          ],
          onChanged: (v) => setState(() => _type = v ?? _type),
        ),
        const SizedBox(height: MoxtonSpacing.tight),
        OutlinedButton.icon(
          onPressed: () async {
            final picked = await showDatePicker(
              context: context,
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
        if (_type != RanchCalendarType.rainfall)
          TextField(
            controller: _title,
            decoration: InputDecoration(labelText: tr('calendarTitleField')),
            maxLength: 120,
          ),
        if (_type == RanchCalendarType.rainfall)
          TextField(
            controller: _rain,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            decoration: InputDecoration(labelText: tr('calendarRainMm')),
          ),
        if (_type != RanchCalendarType.rainfall)
          TextField(
            controller: _content,
            decoration: InputDecoration(labelText: tr('calendarContent')),
            maxLength: 500,
            maxLines: 3,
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

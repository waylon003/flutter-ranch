import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:ranch_core/ranch_core.dart';
import 'package:ranch_ui/ranch_ui.dart';

import 'farm_tasks_page.dart';
import 'ranch_calendar_page.dart';
import 'task_templates.dart';

enum RanchOperationsSegment { tasks, calendar }

/// 「作业」轻量容器页：
/// - 具备 task:read 时，顶部以简洁分段在「任务中心 / 牧场日程」间切换；
/// - 无 task:read 时，直接呈现只读牧场日程，不暴露空任务页或无权占位页。
class RanchOperationsPage extends ConsumerStatefulWidget {
  const RanchOperationsPage({
    required this.scope,
    this.initialSegment = RanchOperationsSegment.tasks,
    super.key,
  });

  final RanchScope scope;
  final RanchOperationsSegment initialSegment;

  @override
  ConsumerState<RanchOperationsPage> createState() =>
      _RanchOperationsPageState();
}

class _RanchOperationsPageState extends ConsumerState<RanchOperationsPage> {
  late RanchOperationsSegment _segment = widget.initialSegment;
  late bool _tasksVisited =
      widget.initialSegment == RanchOperationsSegment.tasks;
  late bool _calendarVisited =
      widget.initialSegment == RanchOperationsSegment.calendar;
  int _taskRefreshToken = 0;
  int _taskAddToken = 0;
  int _calendarAddToken = 0;

  @override
  void didUpdateWidget(covariant RanchOperationsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.scope != widget.scope) {
      _segment = widget.initialSegment;
      _tasksVisited = _segment == RanchOperationsSegment.tasks;
      _calendarVisited = _segment == RanchOperationsSegment.calendar;
    } else if (oldWidget.initialSegment != widget.initialSegment) {
      _selectSegment(widget.initialSegment);
    }
  }

  void _selectSegment(RanchOperationsSegment next) {
    setState(() {
      _segment = next;
      if (next == RanchOperationsSegment.tasks) {
        _tasksVisited = true;
      } else {
        _calendarVisited = true;
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final member = ref.watch(activeRanchMembershipProvider);
    if (member?.canReadTasks != true) {
      return RanchCalendarPage(
        key: ValueKey(('calendar-only', widget.scope)),
        scope: widget.scope,
      );
    }

    final tr = RanchStrings.of(context).text;
    final canAddTask = canCreateFarmTask(member);
    final canAddCalendar = canCreateRanchCalendarEntry(member);

    return Scaffold(
      appBar: AppBar(
        title: Text(tr('operationsTabTitle')),
        actions: [
          if (_segment == RanchOperationsSegment.tasks) ...[
            if (canAddTask)
              IconButton(
                key: const ValueKey('task-create-btn'),
                tooltip: tr('taskCreate'),
                onPressed: () => setState(() => _taskAddToken++),
                icon: const Icon(Icons.add),
              ),
            IconButton(
              tooltip: tr('refresh'),
              onPressed: () => setState(() => _taskRefreshToken++),
              icon: const Icon(Icons.refresh),
            ),
          ] else if (canAddCalendar)
            IconButton(
              tooltip: tr('calendarAdd'),
              onPressed: () => setState(() => _calendarAddToken++),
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
              MoxtonSpacing.inline,
              MoxtonSpacing.page,
              MoxtonSpacing.tight,
            ),
            child: SegmentedButton<RanchOperationsSegment>(
              key: const ValueKey('operations-segment-control'),
              showSelectedIcon: false,
              segments: [
                ButtonSegment<RanchOperationsSegment>(
                  value: RanchOperationsSegment.tasks,
                  icon: const Icon(
                    Icons.assignment_outlined,
                    size: MoxtonIconSize.regular,
                  ),
                  label: Text(
                    tr('operationsSegmentTasks'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                ButtonSegment<RanchOperationsSegment>(
                  value: RanchOperationsSegment.calendar,
                  icon: const Icon(
                    Icons.calendar_month_outlined,
                    size: MoxtonIconSize.regular,
                  ),
                  label: Text(
                    tr('operationsSegmentCalendar'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
              selected: {_segment},
              onSelectionChanged: (next) {
                if (next.first != _segment) {
                  MoxtonHaptics.selection();
                  _selectSegment(next.first);
                }
              },
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _segment == RanchOperationsSegment.tasks ? 0 : 1,
              children: [
                if (_tasksVisited)
                  FarmTasksPage(
                    key: ValueKey(('tasks', widget.scope)),
                    scope: widget.scope,
                    embedded: true,
                    refreshToken: _taskRefreshToken,
                    addToken: _taskAddToken,
                  )
                else
                  const SizedBox.shrink(),
                if (_calendarVisited)
                  RanchCalendarPage(
                    key: ValueKey(('calendar', widget.scope)),
                    scope: widget.scope,
                    embedded: true,
                    addToken: _calendarAddToken,
                    onOpenTasks: () =>
                        _selectSegment(RanchOperationsSegment.tasks),
                  )
                else
                  const SizedBox.shrink(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

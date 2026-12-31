<script setup lang="ts">
import { computed, onMounted, reactive, ref, watch } from 'vue'
import {
  NButton,
  NDatePicker,
  NForm,
  NFormItem,
  NInput,
  NInputNumber,
  NSelect,
  NSkeleton,
  NTag,
  useMessage,
} from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { useRouter } from 'vue-router'
import {
  MConfirmModal,
  MFormDrawer,
  MPageShell,
  MStatusTag,
  inputTestAttrs,
  type PageKpiItem,
} from '../components/ui'
import { useSession } from '../session'
import IconGlyph from './IconGlyph.vue'
import RanchWeatherBar from './RanchWeatherBar.vue'
import {
  addDaysIso,
  addMonthsIso,
  buildMonthGrid,
  buildWeekGrid,
  datePickerFormat,
  formatDisplayDate,
  formatDisplayDateRange,
  formatMonthHeading,
  normalizeIsoDate,
  todayIso,
} from './date'
import { byId, query, useAction, useRead, useRanch, type Flock, type Zone } from './workspace'

type CalendarEventType = 'TASK' | 'MOVEMENT' | 'NOTE' | 'LEAVE' | 'RAINFALL'
type NoteType = 'NOTE' | 'LEAVE' | 'RAINFALL'
type FilterGroupKey = 'MOVEMENT' | 'TASK' | 'RAINFALL' | 'NOTE_LEAVE'

interface CalendarEvent {
  type: CalendarEventType
  date: string
  item: Record<string, unknown>
}

interface Member {
  id: string
  user_id: string | null
  display_name: string
  identifier_hint?: string
  role: string
  status: 'active' | 'invited'
}

interface CurrentUser {
  id: string
  display_name?: string
  email?: string
}

const FILTER_GROUPS: readonly { key: FilterGroupKey; types: readonly CalendarEventType[]; colorClass: string }[] = [
  { key: 'MOVEMENT', types: ['MOVEMENT'], colorClass: 'is-movement' },
  { key: 'TASK', types: ['TASK'], colorClass: 'is-task' },
  { key: 'RAINFALL', types: ['RAINFALL'], colorClass: 'is-rainfall' },
  { key: 'NOTE_LEAVE', types: ['LEAVE', 'NOTE'], colorClass: 'is-note' },
]

const NOTE_TYPES: readonly NoteType[] = ['NOTE', 'LEAVE', 'RAINFALL']
const EVENT_SORT_ORDER: Record<CalendarEventType, number> = {
  RAINFALL: 0,
  MOVEMENT: 1,
  TASK: 2,
  LEAVE: 3,
  NOTE: 4,
}

const { t, locale } = useI18n()
const router = useRouter()
const session = useSession()
const toast = useMessage()
const { api, maintain, canOperateTasks, canOperateAssets } = useRanch()

const canOperateNotes = computed(() => canOperateTasks || canOperateAssets)

const readState = useRead()
const saveAction = useAction()
const deleteAction = useAction()

const today = ref(todayIso())
const viewMode = ref<'month' | 'week'>('month')
const anchorDate = ref(today.value)
const activeGroups = ref<FilterGroupKey[]>(['MOVEMENT', 'TASK', 'RAINFALL', 'NOTE_LEAVE'])
const selectedUserId = ref<string | null>(null)

const events = ref<CalendarEvent[]>([])
const flocks = ref<Flock[]>([])
const zones = ref<Zone[]>([])
const members = ref<Member[]>([])
const currentUser = ref<CurrentUser | null>(null)
const expandedDays = ref<Record<string, boolean>>({})

const grid = computed(() =>
  viewMode.value === 'month'
    ? buildMonthGrid(anchorDate.value, today.value)
    : buildWeekGrid(anchorDate.value, today.value),
)

const periodHeading = computed(() =>
  viewMode.value === 'month'
    ? formatMonthHeading(anchorDate.value, locale.value)
    : formatDisplayDateRange(grid.value.from, grid.value.to, locale.value),
)

const periodSubRange = computed(() =>
  viewMode.value === 'month' ? formatDisplayDateRange(grid.value.from, grid.value.to, locale.value) : '',
)

const activeMembers = computed(() => members.value.filter(m => m.status === 'active' && m.user_id))

const memberOptions = computed(() => {
  if (activeMembers.value.length) {
    return activeMembers.value.map(m => ({
      label: m.display_name || m.identifier_hint || t('role_' + m.role),
      value: m.user_id!,
    }))
  }
  if (currentUser.value?.id) {
    return [{ label: currentUser.value.display_name || currentUser.value.email || t('taskMe'), value: currentUser.value.id }]
  }
  return []
})

const hasCustomFilters = computed(
  () => activeGroups.value.length < FILTER_GROUPS.length || !!selectedUserId.value,
)

const maxEventsPerDay = computed(() => (viewMode.value === 'month' ? 3 : 5))

function strField(item: Record<string, unknown>, key: string): string {
  const val = item[key]
  return typeof val === 'string' ? val : val == null ? '' : String(val)
}

function numField(item: Record<string, unknown>, key: string): number | null {
  const val = item[key]
  if (val === null || val === undefined || val === '') return null
  const num = typeof val === 'number' ? val : Number(val)
  return Number.isFinite(num) ? num : null
}

function memberLabel(userId: string | null | undefined): string {
  if (!userId) return '—'
  const found = activeMembers.value.find(m => m.user_id === userId)
  if (found) return found.display_name || found.identifier_hint || t('role_' + found.role)
  if (currentUser.value?.id === userId) return currentUser.value.display_name || t('taskMe')
  return userId.slice(0, 8)
}

function eventId(ev: CalendarEvent): string {
  return strField(ev.item, 'id') || `${ev.type}-${ev.date}`
}

function eventColorClass(type: CalendarEventType): string {
  if (type === 'MOVEMENT') return 'is-movement'
  if (type === 'TASK') return 'is-task'
  if (type === 'RAINFALL') return 'is-rainfall'
  return 'is-note'
}

function movementLabel(type: string) {
  if (type === 'TRANSFER') return t('mapTransferFlock')
  return type ? t('movement_' + type) : t('calendarType_MOVEMENT')
}

function movementFlock(item: CalendarEvent['item']) {
  return strField(item, 'flock_name') || byId(flocks.value, strField(item, 'flock_id') || null)
}

function movementRoute(item: CalendarEvent['item']) {
  const zone = (side: 'from' | 'to') => {
    const id = strField(item, side + '_zone_id')
    return strField(item, side + '_zone_name') || (id ? byId(zones.value, id) : '')
  }
  const from = zone('from')
  const to = zone('to')
  if (!from && !to) return ''
  return [from || t('unassigned'), to || t('unassigned')].join(' → ')
}

function eventTitle(ev: CalendarEvent): string {
  if (ev.type === 'TASK') {
    return strField(ev.item, 'title') || t('calendarType_TASK')
  }
  if (ev.type === 'MOVEMENT') {
    const moveType = strField(ev.item, 'event_type')
    const flockName = movementFlock(ev.item)
    const delta = numField(ev.item, 'headcount_delta') ?? 0
    const typeLabel = movementLabel(moveType)
    if (moveType === 'TRANSFER') {
      const count = numField(ev.item, 'transfer_headcount')
      return [typeLabel, flockName, count === null ? '' : `${count} ${t('headUnit')}`].filter(Boolean).join(' · ')
    }
    const signed = delta > 0 ? `+${delta}` : String(delta)
    return `${typeLabel} ${signed} · ${flockName}`
  }
  if (ev.type === 'RAINFALL') {
    const mm = numField(ev.item, 'rainfall_mm')
    const title = strField(ev.item, 'title')
    const mmText = mm !== null ? `${mm} ${t('calendarRainfallUnit')}` : t('calendarDefaultRainfallTitle')
    return title ? `${mmText} · ${title}` : mmText
  }
  if (ev.type === 'LEAVE') {
    const title = strField(ev.item, 'title')
    const userId = strField(ev.item, 'related_user_id')
    if (title) return title
    const name = strField(ev.item, 'related_user_name') || (userId ? memberLabel(userId) : '')
    return [t('calendarDefaultLeaveTitle'), name].filter(Boolean).join(' · ')
  }
  return strField(ev.item, 'title') || strField(ev.item, 'content') || t('calendarDefaultNoteTitle')
}

function eventSubtitle(ev: CalendarEvent): string {
  if (ev.type === 'TASK') {
    const status = strField(ev.item, 'status')
    const assignee = strField(ev.item, 'assignee_user_id')
    return [
      status ? t('taskStatus_' + status) : '',
      strField(ev.item, 'target_name'),
      strField(ev.item, 'assignee_name') || (assignee ? memberLabel(assignee) : ''),
    ].filter(Boolean).join(' · ')
  }
  if (ev.type === 'MOVEMENT') {
    return movementRoute(ev.item) || strField(ev.item, 'notes')
  }
  if (ev.type === 'RAINFALL') {
    return strField(ev.item, 'content')
  }
  const userId = strField(ev.item, 'related_user_id')
  return strField(ev.item, 'related_user_name') || (userId ? memberLabel(userId) : strField(ev.item, 'content'))
}

const eventsByDate = computed(() => {
  const map: Record<string, CalendarEvent[]> = {}
  for (const ev of events.value) {
    const d = normalizeIsoDate(ev.date)
    if (!d) continue
    ;(map[d] ??= []).push(ev)
  }
  for (const list of Object.values(map)) {
    list.sort((a, b) => {
      const diff = EVENT_SORT_ORDER[a.type] - EVENT_SORT_ORDER[b.type]
      if (diff !== 0) return diff
      return eventTitle(a).localeCompare(eventTitle(b))
    })
  }
  return map
})

function dayEvents(iso: string): CalendarEvent[] {
  return eventsByDate.value[iso] ?? []
}

function visibleDayEvents(iso: string): CalendarEvent[] {
  const list = dayEvents(iso)
  if (expandedDays.value[iso] || list.length <= maxEventsPerDay.value) return list
  return list.slice(0, maxEventsPerDay.value)
}

function hiddenDayCount(iso: string): number {
  const list = dayEvents(iso)
  if (expandedDays.value[iso] || list.length <= maxEventsPerDay.value) return 0
  return list.length - maxEventsPerDay.value
}

function dayRainfallTotal(iso: string): number | null {
  const rain = dayEvents(iso).filter(e => e.type === 'RAINFALL')
  if (!rain.length) return null
  const sum = rain.reduce((acc, e) => acc + (numField(e.item, 'rainfall_mm') ?? 0), 0)
  return Math.round(sum * 10) / 10
}

function toggleExpandDay(iso: string) {
  expandedDays.value = { ...expandedDays.value, [iso]: !expandedDays.value[iso] }
}

const kpis = computed<PageKpiItem[]>(() => {
  const movementCount = events.value.filter(e => e.type === 'MOVEMENT').length
  const taskCount = events.value.filter(e => e.type === 'TASK').length
  const rainfallSum = events.value
    .filter(e => e.type === 'RAINFALL')
    .reduce((sum, e) => sum + (numField(e.item, 'rainfall_mm') ?? 0), 0)
  const noteLeaveCount = events.value.filter(e => e.type === 'NOTE' || e.type === 'LEAVE').length

  return [
    {
      key: 'MOVEMENT',
      label: t('calendarKpiMovements'),
      value: movementCount,
      tone: 'default',
      active: activeGroups.value.length === 1 && activeGroups.value[0] === 'MOVEMENT',
      testId: 'calendar-kpi-movements',
    },
    {
      key: 'TASK',
      label: t('calendarKpiTasks'),
      value: taskCount,
      tone: 'accent',
      active: activeGroups.value.length === 1 && activeGroups.value[0] === 'TASK',
      testId: 'calendar-kpi-tasks',
    },
    {
      key: 'RAINFALL',
      label: t('calendarKpiRainfall'),
      value: `${(Math.round(rainfallSum * 10) / 10).toLocaleString(locale.value, { maximumFractionDigits: 1 })} ${t('calendarRainfallUnit')}`,
      tone: 'info',
      active: activeGroups.value.length === 1 && activeGroups.value[0] === 'RAINFALL',
      testId: 'calendar-kpi-rainfall',
    },
    {
      key: 'NOTE_LEAVE',
      label: t('calendarKpiNotes'),
      value: noteLeaveCount,
      tone: 'default',
      active: activeGroups.value.length === 1 && activeGroups.value[0] === 'NOTE_LEAVE',
      testId: 'calendar-kpi-notes',
    },
  ]
})

function handleKpiClick(item: PageKpiItem) {
  const group = item.key as FilterGroupKey
  if (activeGroups.value.length === 1 && activeGroups.value[0] === group) {
    activeGroups.value = FILTER_GROUPS.map(g => g.key)
  } else {
    activeGroups.value = [group]
  }
}

function toggleFilterGroup(key: FilterGroupKey) {
  if (activeGroups.value.includes(key)) {
    activeGroups.value = activeGroups.value.filter(k => k !== key)
  } else {
    activeGroups.value = [...activeGroups.value, key]
  }
}

function clearFilters() {
  activeGroups.value = FILTER_GROUPS.map(g => g.key)
  selectedUserId.value = null
}

function prevPeriod() {
  anchorDate.value = viewMode.value === 'month' ? addMonthsIso(anchorDate.value, -1) : addDaysIso(anchorDate.value, -7)
}

function nextPeriod() {
  anchorDate.value = viewMode.value === 'month' ? addMonthsIso(anchorDate.value, 1) : addDaysIso(anchorDate.value, 7)
}

function goToday() {
  today.value = todayIso()
  anchorDate.value = today.value
}

async function loadCalendar() {
  const apiTypes = activeGroups.value.flatMap(key => FILTER_GROUPS.find(g => g.key === key)?.types ?? [])
  if (!apiTypes.length) {
    events.value = []
    return
  }
  const params: Record<string, string> = {
    from: grid.value.from,
    to: grid.value.to,
  }
  if (apiTypes.length < 5) {
    params.types = apiTypes.join(',')
  }
  if (selectedUserId.value) {
    params.user_id = selectedUserId.value
  }
  await readState.run(async signal => {
    const result = await api<CalendarEvent[]>(query('/calendar', params), 'GET', undefined, signal)
    if (signal.aborted) return
    events.value = result.map(ev => ({ ...ev, date: normalizeIsoDate(ev.date) }))
  })
}

async function loadRefs() {
  const [flockList, zoneList, memberList, me] = await Promise.all([
    api<Flock[]>('/flocks').catch(() => [] as Flock[]),
    api<Zone[]>('/zones').catch(() => [] as Zone[]),
    maintain ? api<Member[]>('/members').catch(() => [] as Member[]) : [],
    session.api<CurrentUser>('ranch', '/me').catch(() => null),
  ])
  flocks.value = flockList
  zones.value = zoneList
  members.value = memberList
  currentUser.value = me
}

async function refreshAll() {
  await Promise.all([loadRefs(), loadCalendar()])
}

watch(
  [() => grid.value.from, () => grid.value.to, activeGroups, selectedUserId],
  () => {
    expandedDays.value = {}
    void loadCalendar()
  },
)

// Event Detail & Note Create/Edit Drawer
const drawerMode = ref<'' | 'detail' | 'create' | 'edit'>('')
const selectedEvent = ref<CalendarEvent | null>(null)
const editingNoteId = ref('')
const deleteModalOpen = ref(false)

const noteForm = reactive<{
  note_type: NoteType
  note_date: string
  title: string
  content: string
  rainfall_mm: number | null
  related_user_id: string | null
}>({
  note_type: 'NOTE',
  note_date: todayIso(),
  title: '',
  content: '',
  rainfall_mm: null,
  related_user_id: null,
})

const isEditableNoteEvent = computed(
  () => !!selectedEvent.value && ['NOTE', 'LEAVE', 'RAINFALL'].includes(selectedEvent.value.type),
)

const rainfallInvalid = computed(() => {
  if (noteForm.note_type !== 'RAINFALL') return false
  if (noteForm.rainfall_mm === null) return false
  return !Number.isFinite(noteForm.rainfall_mm) || noteForm.rainfall_mm < 0 || noteForm.rainfall_mm > 99999.9
})

const canSubmitNote = computed(() => {
  if (!noteForm.note_date) return false
  if (noteForm.note_type === 'RAINFALL') {
    return (
      noteForm.rainfall_mm !== null &&
      Number.isFinite(noteForm.rainfall_mm) &&
      noteForm.rainfall_mm >= 0 &&
      noteForm.rainfall_mm <= 99999.9
    )
  }
  return true
})

function openEventDetail(ev: CalendarEvent) {
  saveAction.error.value = ''
  deleteAction.error.value = ''
  selectedEvent.value = ev
  drawerMode.value = 'detail'
}

function openCreateNote(presetDate?: string) {
  saveAction.error.value = ''
  editingNoteId.value = ''
  selectedEvent.value = null
  noteForm.note_type = 'NOTE'
  noteForm.note_date = presetDate || todayIso()
  noteForm.title = ''
  noteForm.content = ''
  noteForm.rainfall_mm = null
  noteForm.related_user_id = null
  drawerMode.value = 'create'
}

function openEditSelectedNote() {
  if (!selectedEvent.value || !isEditableNoteEvent.value) return
  saveAction.error.value = ''
  const item = selectedEvent.value.item
  editingNoteId.value = strField(item, 'id')
  noteForm.note_type = (strField(item, 'note_type') || selectedEvent.value.type) as NoteType
  noteForm.note_date = normalizeIsoDate(strField(item, 'note_date') || selectedEvent.value.date) || todayIso()
  noteForm.title = strField(item, 'title')
  noteForm.content = strField(item, 'content')
  noteForm.rainfall_mm = numField(item, 'rainfall_mm')
  noteForm.related_user_id = strField(item, 'related_user_id') || null
  drawerMode.value = 'edit'
}

function selectNoteType(next: NoteType) {
  noteForm.note_type = next
  if (next !== 'RAINFALL') {
    noteForm.rainfall_mm = null
  }
}

function submitNote() {
  if (!canSubmitNote.value || rainfallInvalid.value) return
  void saveAction.run(async () => {
    const payload: Record<string, unknown> = {
      note_date: noteForm.note_date,
      note_type: noteForm.note_type,
      title: noteForm.title.trim(),
      content: noteForm.content.trim(),
      rainfall_mm: noteForm.note_type === 'RAINFALL' ? Number(noteForm.rainfall_mm) : null,
      related_user_id: noteForm.related_user_id || null,
    }
    if (drawerMode.value === 'edit' && editingNoteId.value) {
      await api('/notes/' + editingNoteId.value, 'PATCH', payload)
    } else {
      await api('/notes', 'POST', payload)
    }
    drawerMode.value = ''
    selectedEvent.value = null
    toast.success(t('calendarRecordSaved'))
    await loadCalendar()
  })
}

function requestDeleteSelectedNote() {
  deleteAction.error.value = ''
  deleteModalOpen.value = true
}

function confirmDeleteNote() {
  if (!selectedEvent.value || !isEditableNoteEvent.value) return
  const noteId = strField(selectedEvent.value.item, 'id')
  if (!noteId) return
  void deleteAction.run(async () => {
    await api('/notes/' + noteId, 'DELETE')
    deleteModalOpen.value = false
    drawerMode.value = ''
    selectedEvent.value = null
    toast.success(t('calendarRecordDeleted'))
    await loadCalendar()
  })
}

function gotoTask(taskId: string) {
  drawerMode.value = ''
  void router.push({ path: '/ranch/tasks', query: taskId ? { task_id: taskId } : {} })
}

function gotoLivestock(flockId?: string) {
  drawerMode.value = ''
  void router.push({
    path: '/ranch/livestock',
    query: { tab: 'flocks', ...(flockId ? { flock_id: flockId } : {}) },
  })
}

onMounted(() => {
  void refreshAll()
})
</script>

<template>
  <MPageShell
    :subtitle="t('calendarGuide')"
    :busy="readState.busy.value || saveAction.busy.value"
    :error="!drawerMode ? readState.error.value : ''"
    :kpis="kpis"
    refresh-test-id="calendar-refresh-btn"
    @refresh="refreshAll"
    @kpi-click="handleKpiClick"
  >
    <template #actions>
      <NButton
        v-if="canOperateNotes"
        type="primary"
        data-testid="calendar-add-note-btn"
        :disabled="saveAction.busy.value"
        @click="openCreateNote()"
      >
        <template #icon><IconGlyph name="plus" /></template>
        {{ t('calendarAddRecord') }}
      </NButton>
    </template>

    <template #filters>
      <div class="cal-nav-group">
        <div class="view-toggle" role="group" :aria-label="t('calendarViewMonth')">
          <button
            type="button"
            class="view-toggle__btn"
            :class="{ 'is-active': viewMode === 'month' }"
            :aria-pressed="viewMode === 'month'"
            data-testid="calendar-view-month-btn"
            @click="viewMode = 'month'"
          >
            {{ t('calendarViewMonth') }}
          </button>
          <button
            type="button"
            class="view-toggle__btn"
            :class="{ 'is-active': viewMode === 'week' }"
            :aria-pressed="viewMode === 'week'"
            data-testid="calendar-view-week-btn"
            @click="viewMode = 'week'"
          >
            {{ t('calendarViewWeek') }}
          </button>
        </div>

        <div class="cal-pager">
          <NButton
            size="small"
            data-testid="calendar-prev-btn"
            :aria-label="t('calendarPrev')"
            @click="prevPeriod"
          >
            <template #icon><IconGlyph name="chevronLeft" :size="15" /></template>
          </NButton>
          <NButton
            size="small"
            data-testid="calendar-today-btn"
            @click="goToday"
          >
            {{ t('calendarToday') }}
          </NButton>
          <NButton
            size="small"
            data-testid="calendar-next-btn"
            :aria-label="t('calendarNext')"
            @click="nextPeriod"
          >
            <template #icon><IconGlyph name="chevronRight" :size="15" /></template>
          </NButton>
        </div>

        <div class="cal-heading-block">
          <h2 class="cal-heading" data-testid="calendar-period-label">{{ periodHeading }}</h2>
          <span v-if="periodSubRange" class="cal-subrange" data-testid="calendar-period-range">
            {{ periodSubRange }}
          </span>
        </div>
      </div>
    </template>

    <template #toolbar-end>
      <NSelect
        v-model:value="selectedUserId"
        clearable
        filterable
        class="cal-member-select"
        :options="memberOptions"
        :placeholder="t('calendarAllMembers')"
        :aria-label="t('calendarMemberFilter')"
        data-testid="calendar-member-filter"
      />
      <NButton
        v-if="hasCustomFilters"
        size="small"
        quaternary
        data-testid="calendar-clear-filters-btn"
        @click="clearFilters"
      >
        {{ t('clearFilters') }}
      </NButton>
    </template>

    <!-- Compact Ranch Weather Strip (auto-hides when available=false) -->
    <RanchWeatherBar variant="bar" />

    <!-- Color-Coded Type Filter Bar -->
    <div class="cal-type-bar" role="group" :aria-label="t('allTypes')">
      <button
        v-for="group in FILTER_GROUPS"
        :key="group.key"
        type="button"
        class="cal-type-pill"
        :class="[group.colorClass, { 'is-active': activeGroups.includes(group.key) }]"
        :aria-pressed="activeGroups.includes(group.key)"
        :data-testid="'calendar-filter-' + group.key"
        @click="toggleFilterGroup(group.key)"
      >
        <span class="cal-type-pill__dot" aria-hidden="true" />
        <span>{{ t('calendarType_' + group.key) }}</span>
      </button>
    </div>

    <!-- Loading Skeleton on First Paint -->
    <div v-if="readState.busy.value && !events.length" class="cal-skeleton">
      <NSkeleton v-for="idx in 7" :key="idx" height="104px" :sharp="false" />
    </div>

    <!-- Month View Grid -->
    <div v-else-if="viewMode === 'month'" class="cal-month" data-testid="calendar-month-grid">
      <div class="cal-weekdays" role="row">
        <div v-for="idx in 7" :key="idx" class="cal-weekday" role="columnheader">
          {{ t('calendarWeekday_' + (idx - 1)) }}
        </div>
      </div>

      <div class="cal-month-grid">
        <section
          v-for="cell in grid.days"
          :key="cell.iso"
          class="cal-day-cell"
          :class="{ 'is-outside': !cell.inMonth, 'is-today': cell.isToday }"
          :data-testid="'calendar-day-' + cell.iso"
        >
          <header class="cal-day-head">
            <span class="cal-day-num" :class="{ 'is-today': cell.isToday }">{{ cell.day }}</span>
            <div class="cal-day-head-end">
              <span v-if="dayRainfallTotal(cell.iso) !== null" class="cal-rain-badge">
                {{ dayRainfallTotal(cell.iso) }} {{ t('calendarRainfallUnit') }}
              </span>
              <button
                v-if="canOperateNotes"
                type="button"
                class="cal-day-add-btn"
                :title="t('calendarQuickAddOnDay')"
                :aria-label="t('calendarQuickAddOnDay')"
                :data-testid="'calendar-day-add-' + cell.iso"
                @click.stop="openCreateNote(cell.iso)"
              >
                <IconGlyph name="plus" :size="13" />
              </button>
            </div>
          </header>

          <div class="cal-day-events">
            <button
              v-for="ev in visibleDayEvents(cell.iso)"
              :key="ev.type + '-' + eventId(ev)"
              type="button"
              class="cal-event-chip"
              :title="[eventTitle(ev), eventSubtitle(ev)].filter(Boolean).join(' · ')"
              :class="eventColorClass(ev.type)"
              :data-testid="'calendar-event-' + ev.type + '-' + eventId(ev)"
              :data-event-type="ev.type"
              :data-event-date="cell.iso"
              @click="openEventDetail(ev)"
            >
              <span class="cal-event-chip__dot" aria-hidden="true" />
              <span class="cal-event-chip__text">
                {{ eventTitle(ev) }}
                <small v-if="ev.type === 'MOVEMENT' && movementRoute(ev.item)">{{ movementRoute(ev.item) }}</small>
              </span>
            </button>

            <button
              v-if="hiddenDayCount(cell.iso) > 0"
              type="button"
              class="cal-more-btn"
              :data-testid="'calendar-day-expand-' + cell.iso"
              @click="toggleExpandDay(cell.iso)"
            >
              {{ t('calendarMoreEvents', { n: hiddenDayCount(cell.iso) }) }}
            </button>
            <button
              v-else-if="expandedDays[cell.iso] && dayEvents(cell.iso).length > maxEventsPerDay"
              type="button"
              class="cal-more-btn"
              :data-testid="'calendar-day-collapse-' + cell.iso"
              @click="toggleExpandDay(cell.iso)"
            >
              {{ t('calendarCollapseEvents') }}
            </button>
          </div>
        </section>
      </div>
    </div>

    <!-- Week View Grid -->
    <div v-else class="cal-week" data-testid="calendar-week-grid">
      <section
        v-for="cell in grid.days"
        :key="cell.iso"
        class="cal-week-col"
        :class="{ 'is-today': cell.isToday }"
        :data-testid="'calendar-day-' + cell.iso"
      >
        <header class="cal-week-head">
          <div class="cal-week-head__titles">
            <span class="cal-week-head__weekday">{{ t('calendarWeekday_' + cell.weekdayIndex) }}</span>
            <strong
              class="cal-week-head__date"
              :class="{ 'is-today': cell.isToday }"
              :data-testid="'calendar-week-date-' + cell.iso"
            >
              {{ formatDisplayDate(cell.iso, locale) }}
            </strong>
          </div>
          <button
            v-if="canOperateNotes"
            type="button"
            class="cal-day-add-btn is-visible"
            :title="t('calendarQuickAddOnDay')"
            :aria-label="t('calendarQuickAddOnDay')"
            :data-testid="'calendar-day-add-' + cell.iso"
            @click="openCreateNote(cell.iso)"
          >
            <IconGlyph name="plus" :size="13" />
          </button>
        </header>

        <div class="cal-week-events">
          <button
            v-for="ev in visibleDayEvents(cell.iso)"
            :key="ev.type + '-' + eventId(ev)"
            type="button"
            class="cal-week-card"
            :class="eventColorClass(ev.type)"
            :data-testid="'calendar-event-' + ev.type + '-' + eventId(ev)"
            :data-event-type="ev.type"
            :data-event-date="cell.iso"
            @click="openEventDetail(ev)"
          >
            <span class="cal-week-card__type">
              {{
                ev.type === 'MOVEMENT'
                  ? t('calendarType_MOVEMENT')
                  : ev.type === 'TASK'
                    ? t('calendarType_TASK')
                    : t('calendarNoteType_' + ev.type)
              }}
            </span>
            <strong class="cal-week-card__title">{{ eventTitle(ev) }}</strong>
            <span v-if="eventSubtitle(ev)" class="cal-week-card__sub">{{ eventSubtitle(ev) }}</span>
          </button>

          <button
            v-if="hiddenDayCount(cell.iso) > 0"
            type="button"
            class="cal-more-btn"
            :data-testid="'calendar-day-expand-' + cell.iso"
            @click="toggleExpandDay(cell.iso)"
          >
            {{ t('calendarMoreEvents', { n: hiddenDayCount(cell.iso) }) }}
          </button>
          <button
            v-else-if="expandedDays[cell.iso] && dayEvents(cell.iso).length > maxEventsPerDay"
            type="button"
            class="cal-more-btn"
            :data-testid="'calendar-day-collapse-' + cell.iso"
            @click="toggleExpandDay(cell.iso)"
          >
            {{ t('calendarCollapseEvents') }}
          </button>

          <p v-if="!dayEvents(cell.iso).length" class="cal-week-empty">{{ t('calendarNoEventsInDay') }}</p>
        </div>
      </section>
    </div>
  </MPageShell>

  <!-- Event Detail Right Drawer -->
  <MFormDrawer
    :show="drawerMode === 'detail' && !!selectedEvent"
    :title="selectedEvent ? eventTitle(selectedEvent) : t('calendarEventDetail')"
    :subtitle="selectedEvent ? formatDisplayDate(selectedEvent.date, locale) : undefined"
    close-test-id="calendar-detail-close-btn"
    @cancel="drawerMode = ''"
  >
    <template v-if="selectedEvent" #header-extra>
      <MStatusTag
        v-if="selectedEvent.type === 'TASK'"
        :status="strField(selectedEvent.item, 'status') || 'TODO'"
        domain="task"
        dot
      />
      <NTag
        v-else
        size="small"
        round
        :bordered="false"
        class="cal-detail-badge"
        :class="eventColorClass(selectedEvent.type)"
      >
        {{
          selectedEvent.type === 'MOVEMENT'
            ? t('calendarType_MOVEMENT')
            : t('calendarNoteType_' + selectedEvent.type)
        }}
      </NTag>
    </template>

    <div v-if="selectedEvent" class="cal-drawer-stack" data-testid="calendar-event-detail-body">
      <!-- TASK Detail -->
      <template v-if="selectedEvent.type === 'TASK'">
        <div class="detail-kv-grid">
          <div>
            <span>{{ t('plannedDate') }}</span>
            <b class="m-cell-num" data-testid="calendar-detail-date">
              {{ formatDisplayDate(selectedEvent.date, locale) }}
            </b>
          </div>
          <div>
            <span>{{ t('taskCategory') }}</span>
            <b>{{ t('taskCategory_' + (strField(selectedEvent.item, 'task_category') || 'GENERAL')) }}</b>
          </div>
          <div>
            <span>{{ t('taskAssignee') }}</span>
            <b>{{ strField(selectedEvent.item, 'assignee_name') || memberLabel(strField(selectedEvent.item, 'assignee_user_id') || null) }}</b>
          </div>
          <div v-if="strField(selectedEvent.item, 'target_name')">
            <span>{{ t('taskTarget') }}</span>
            <b>{{ strField(selectedEvent.item, 'target_name') }}</b>
          </div>
          <div>
            <span>{{ t('plannedQuantity') }}</span>
            <b class="m-cell-num">
              {{
                numField(selectedEvent.item, 'planned_qty') !== null
                  ? `${numField(selectedEvent.item, 'planned_qty')} ${strField(selectedEvent.item, 'qty_unit')}`.trim()
                  : '—'
              }}
            </b>
          </div>
        </div>
        <div v-if="strField(selectedEvent.item, 'notes')" class="detail-note-box">
          <span>{{ t('notes') }}</span>
          <p>{{ strField(selectedEvent.item, 'notes') }}</p>
        </div>
      </template>

      <!-- MOVEMENT Detail -->
      <template v-else-if="selectedEvent.type === 'MOVEMENT'">
        <div class="detail-kv-grid">
          <div>
            <span>{{ t('eventDate') }}</span>
            <b class="m-cell-num" data-testid="calendar-detail-date">
              {{ formatDisplayDate(selectedEvent.date, locale) }}
            </b>
          </div>
          <div>
            <span>{{ t('movementType') }}</span>
            <b>{{ movementLabel(strField(selectedEvent.item, 'event_type')) }}</b>
          </div>
          <div>
            <span>{{ t('flockName') }}</span>
            <b>{{ movementFlock(selectedEvent.item) }}</b>
          </div>
          <div>
            <span>{{ t('headcountDelta') }}</span>
            <b
              class="m-cell-num"
              :class="
                (numField(selectedEvent.item, 'headcount_delta') ?? 0) > 0
                  ? 'is-success'
                  : (numField(selectedEvent.item, 'headcount_delta') ?? 0) < 0
                    ? 'is-danger'
                    : ''
              "
            >
              {{
                (numField(selectedEvent.item, 'headcount_delta') ?? 0) > 0
                  ? '+' + numField(selectedEvent.item, 'headcount_delta')
                  : String(numField(selectedEvent.item, 'headcount_delta') ?? 0)
              }}
            </b>
          </div>
          <div v-if="numField(selectedEvent.item, 'transfer_headcount') !== null">
            <span>{{ t('calendarTransferCount') }}</span>
            <b>{{ numField(selectedEvent.item, 'transfer_headcount') }} {{ t('headUnit') }}</b>
          </div>
          <div v-if="movementRoute(selectedEvent.item)" class="span-all">
            <span>{{ t('calendarMovementRoute') }}</span>
            <b>{{ movementRoute(selectedEvent.item) }}</b>
          </div>
          <div v-if="numField(selectedEvent.item, 'total_amount') !== null">
            <span>{{ t('totalAmount') }}</span>
            <b class="m-cell-num">{{ numField(selectedEvent.item, 'total_amount') }}</b>
          </div>
        </div>
        <div v-if="strField(selectedEvent.item, 'notes')" class="detail-note-box">
          <span>{{ t('notes') }}</span>
          <p>{{ strField(selectedEvent.item, 'notes') }}</p>
        </div>
      </template>

      <!-- NOTE / LEAVE / RAINFALL Detail -->
      <template v-else>
        <div class="detail-kv-grid">
          <div>
            <span>{{ t('calendarNoteDate') }}</span>
            <b class="m-cell-num" data-testid="calendar-detail-date">
              {{ formatDisplayDate(selectedEvent.date, locale) }}
            </b>
          </div>
          <div>
            <span>{{ t('calendarNoteType') }}</span>
            <b>{{ t('calendarNoteType_' + selectedEvent.type) }}</b>
          </div>
          <div v-if="selectedEvent.type === 'RAINFALL'">
            <span>{{ t('calendarRainfallMm') }}</span>
            <b class="m-cell-num" data-testid="calendar-detail-rainfall">
              {{ numField(selectedEvent.item, 'rainfall_mm') ?? '—' }} {{ t('calendarRainfallUnit') }}
            </b>
          </div>
          <div>
            <span>{{ t('calendarRelatedMember') }}</span>
            <b>{{ strField(selectedEvent.item, 'related_user_name') || memberLabel(strField(selectedEvent.item, 'related_user_id') || null) }}</b>
          </div>
          <div v-if="strField(selectedEvent.item, 'created_by_name')">
            <span>{{ t('calendarCreator') }}</span>
            <b>{{ strField(selectedEvent.item, 'created_by_name') }}</b>
          </div>
        </div>
        <div v-if="strField(selectedEvent.item, 'content')" class="detail-note-box">
          <span>{{ t('calendarNoteContent') }}</span>
          <p>{{ strField(selectedEvent.item, 'content') }}</p>
        </div>
      </template>
    </div>

    <template v-if="selectedEvent" #footer>
      <NButton data-testid="calendar-detail-footer-close-btn" @click="drawerMode = ''">
        {{ t('close') }}
      </NButton>
      <NButton
        v-if="selectedEvent.type === 'TASK'"
        type="primary"
        data-testid="calendar-goto-task-btn"
        @click="gotoTask(strField(selectedEvent.item, 'id'))"
      >
        {{ t('calendarGotoTask') }}
      </NButton>
      <NButton
        v-else-if="selectedEvent.type === 'MOVEMENT'"
        type="primary"
        data-testid="calendar-goto-livestock-btn"
        @click="gotoLivestock(strField(selectedEvent.item, 'flock_id') || undefined)"
      >
        {{ t('calendarGotoLivestock') }}
      </NButton>
      <template v-else-if="isEditableNoteEvent && canOperateNotes">
        <NButton
          type="error"
          ghost
          data-testid="calendar-note-delete-btn"
          @click="requestDeleteSelectedNote"
        >
          {{ t('remove') }}
        </NButton>
        <NButton
          type="primary"
          data-testid="calendar-note-edit-btn"
          @click="openEditSelectedNote"
        >
          {{ t('edit') }}
        </NButton>
      </template>
    </template>
  </MFormDrawer>

  <!-- Create / Edit Note Drawer -->
  <MFormDrawer
    :show="drawerMode === 'create' || drawerMode === 'edit'"
    :title="t(drawerMode === 'edit' ? 'calendarEditRecord' : 'calendarAddRecord')"
    :busy="saveAction.busy.value"
    :error="saveAction.error.value"
    action="save"
    :disabled="!canSubmitNote || rainfallInvalid"
    submit-test-id="calendar-note-submit-btn"
    cancel-test-id="calendar-note-cancel-btn"
    @cancel="drawerMode = ''"
    @submit="submitNote"
  >
    <NForm label-placement="top" :show-feedback="false" class="cal-drawer-stack" @submit.prevent="submitNote">
      <NFormItem :label="t('calendarNoteType')" required>
        <div class="note-type-toggle" role="group" :aria-label="t('calendarNoteType')">
          <button
            v-for="nt in NOTE_TYPES"
            :key="nt"
            type="button"
            class="note-type-toggle__btn"
            :class="{ 'is-active': noteForm.note_type === nt }"
            :aria-pressed="noteForm.note_type === nt"
            :data-testid="'calendar-note-type-' + nt"
            @click="selectNoteType(nt)"
          >
            {{ t('calendarNoteType_' + nt) }}
          </button>
        </div>
      </NFormItem>

      <NFormItem :label="t('calendarNoteDate')" required>
        <NDatePicker
          :key="'cal-note-date-' + locale"
          :formatted-value="noteForm.note_date || null"
          type="date"
          value-format="yyyy-MM-dd"
          :format="datePickerFormat(locale)"
          class="w-full"
          data-testid="calendar-note-date-input"
          @update:formatted-value="v => { noteForm.note_date = v ?? '' }"
        />
      </NFormItem>

      <NFormItem v-if="noteForm.note_type === 'RAINFALL'" :label="t('calendarRainfallMm')" required>
        <div class="w-full">
          <NInputNumber
            v-model:value="noteForm.rainfall_mm"
            :show-button="false"
            :step="0.5"
            :precision="1"
            :status="rainfallInvalid ? 'error' : undefined"
            placeholder="0.0"
            class="w-full"
            :input-props="inputTestAttrs('calendar-note-rainfall-input', { 'aria-label': t('calendarRainfallMm') })"
          />
          <p v-if="rainfallInvalid" class="field-error" role="alert" data-testid="calendar-note-rainfall-error">
            {{ t('calendarRainfallInvalid') }}
          </p>
        </div>
      </NFormItem>

      <NFormItem :label="t('calendarNoteTitle')">
        <NInput
          v-model:value="noteForm.title"
          clearable
          :maxlength="120"
          :placeholder="t('calendarNoteTitlePlaceholder')"
          :input-props="inputTestAttrs('calendar-note-title-input', { 'aria-label': t('calendarNoteTitle') })"
        />
      </NFormItem>

      <NFormItem :label="t('calendarRelatedMember')">
        <NSelect
          v-model:value="noteForm.related_user_id"
          clearable
          filterable
          :options="memberOptions"
          :placeholder="t('calendarNoMember')"
          data-testid="calendar-note-user-select"
        />
      </NFormItem>

      <NFormItem :label="t('calendarNoteContent')">
        <NInput
          v-model:value="noteForm.content"
          type="textarea"
          :rows="4"
          :maxlength="500"
          :placeholder="t('calendarNoteContentPlaceholder')"
          :input-props="inputTestAttrs('calendar-note-content-input', { 'aria-label': t('calendarNoteContent') })"
        />
      </NFormItem>
    </NForm>
  </MFormDrawer>

  <!-- Delete Note Confirm Modal -->
  <MConfirmModal
    :show="deleteModalOpen"
    :title="t('calendarDeleteRecord')"
    :subject="selectedEvent ? eventTitle(selectedEvent) : ''"
    :description="t('calendarDeleteConfirm')"
    action="remove"
    danger
    :busy="deleteAction.busy.value"
    :error="deleteAction.error.value"
    confirm-test-id="calendar-note-delete-confirm-btn"
    @cancel="deleteModalOpen = false"
    @confirm="confirmDeleteNote"
  />
</template>

<style scoped>
.cal-nav-group {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 12px;
}
.view-toggle {
  display: inline-flex;
  padding: 3px;
  border-radius: 9px;
  background: var(--bg-subtle);
  border: 1px solid var(--border-hairline);
}
.view-toggle__btn {
  border: 0;
  background: transparent;
  color: var(--text-secondary);
  font-size: 13px;
  font-weight: 550;
  padding: 5px 12px;
  border-radius: 6px;
  cursor: pointer;
  transition: background-color 0.14s ease, color 0.14s ease;
}
.view-toggle__btn.is-active {
  background: var(--bg-surface);
  color: var(--ink);
  box-shadow: var(--shadow-control);
}
.cal-pager {
  display: inline-flex;
  align-items: center;
  gap: 6px;
}
.cal-heading-block {
  display: flex;
  align-items: baseline;
  gap: 10px;
  flex-wrap: wrap;
}
.cal-heading {
  margin: 0;
  font-size: 17px;
  font-weight: 650;
  color: var(--ink);
  font-variant-numeric: tabular-nums;
}
.cal-subrange {
  font-size: 12.5px;
  color: var(--text-muted);
  font-variant-numeric: tabular-nums;
}
.cal-member-select {
  width: 200px;
  max-width: 100%;
}

.cal-type-bar {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 8px;
  margin-bottom: 14px;
}
.cal-type-pill {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  padding: 5px 12px;
  border-radius: 999px;
  border: 1px solid var(--border-default);
  background: var(--bg-surface);
  color: var(--text-muted);
  font-size: 12.5px;
  font-weight: 550;
  cursor: pointer;
  opacity: 0.62;
  transition: all 0.14s ease;
}
.cal-type-pill:hover {
  opacity: 0.9;
}
.cal-type-pill.is-active {
  opacity: 1;
}
.cal-type-pill__dot {
  width: 8px;
  height: 8px;
  border-radius: 50%;
  flex: none;
}

/* Color tokens for the 4 calendar event categories */
.is-movement .cal-type-pill__dot,
.cal-event-chip.is-movement .cal-event-chip__dot {
  background: var(--cal-move-dot);
}
.cal-type-pill.is-movement.is-active,
.cal-event-chip.is-movement,
.cal-week-card.is-movement,
.cal-detail-badge.is-movement {
  background: var(--cal-move-bg);
  border-color: var(--cal-move-border);
  color: var(--cal-move-text);
}

.is-task .cal-type-pill__dot,
.cal-event-chip.is-task .cal-event-chip__dot {
  background: var(--cal-task-dot);
}
.cal-type-pill.is-task.is-active,
.cal-event-chip.is-task,
.cal-week-card.is-task,
.cal-detail-badge.is-task {
  background: var(--cal-task-bg);
  border-color: var(--cal-task-border);
  color: var(--cal-task-text);
}

.is-rainfall .cal-type-pill__dot,
.cal-event-chip.is-rainfall .cal-event-chip__dot {
  background: var(--cal-rain-dot);
}
.cal-type-pill.is-rainfall.is-active,
.cal-event-chip.is-rainfall,
.cal-week-card.is-rainfall,
.cal-detail-badge.is-rainfall {
  background: var(--cal-rain-bg);
  border-color: var(--cal-rain-border);
  color: var(--cal-rain-text);
}

.is-note .cal-type-pill__dot,
.cal-event-chip.is-note .cal-event-chip__dot {
  background: var(--cal-note-dot);
}
.cal-type-pill.is-note.is-active,
.cal-event-chip.is-note,
.cal-week-card.is-note,
.cal-detail-badge.is-note {
  background: var(--cal-note-bg);
  border-color: var(--cal-note-border);
  color: var(--cal-note-text);
}

.cal-skeleton {
  display: grid;
  grid-template-columns: repeat(7, minmax(0, 1fr));
  gap: 8px;
}

/* Month Grid */
.cal-month {
  border: 1px solid var(--border-hairline);
  border-radius: 10px;
  overflow: hidden;
  background: var(--border-hairline);
}
.cal-weekdays {
  display: grid;
  grid-template-columns: repeat(7, minmax(0, 1fr));
  gap: 1px;
  background: var(--border-hairline);
  border-bottom: 1px solid var(--border-hairline);
}
.cal-weekday {
  padding: 9px 10px;
  text-align: center;
  font-size: 12px;
  font-weight: 600;
  color: var(--text-secondary);
  background: var(--nav);
}
.cal-month-grid {
  display: grid;
  grid-template-columns: repeat(7, minmax(0, 1fr));
  gap: 1px;
}
.cal-day-cell {
  min-height: 118px;
  padding: 8px;
  background: var(--bg-surface);
  display: flex;
  flex-direction: column;
  gap: 6px;
  min-width: 0;
}
.cal-day-cell.is-outside {
  background: var(--nav);
}
.cal-day-cell.is-outside .cal-day-num {
  color: var(--text-muted);
  opacity: 0.65;
}
.cal-day-cell.is-today {
  background: var(--brand-accent-soft);
}
.cal-day-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 4px;
}
.cal-day-head-end {
  display: inline-flex;
  align-items: center;
  gap: 4px;
}
.cal-day-num {
  display: inline-grid;
  place-items: center;
  min-width: 24px;
  height: 24px;
  padding: 0 5px;
  border-radius: 999px;
  font-size: 12.5px;
  font-weight: 600;
  color: var(--ink);
  font-variant-numeric: tabular-nums;
}
.cal-day-num.is-today {
  background: var(--action-primary);
  color: var(--action-text);
}
.cal-rain-badge {
  font-size: 11px;
  font-weight: 600;
  padding: 1px 6px;
  border-radius: 999px;
  background: var(--cal-rain-bg);
  color: var(--cal-rain-text);
  font-variant-numeric: tabular-nums;
}
.cal-day-add-btn {
  width: 22px;
  height: 22px;
  border: 1px solid transparent;
  border-radius: 6px;
  background: transparent;
  color: var(--text-muted);
  font-size: 15px;
  line-height: 1;
  display: inline-grid;
  place-items: center;
  cursor: pointer;
  opacity: 0;
  transition: opacity 0.14s ease, background-color 0.14s ease, color 0.14s ease;
}
.cal-day-cell:hover .cal-day-add-btn,
.cal-day-add-btn:focus-visible,
.cal-day-add-btn.is-visible {
  opacity: 1;
}
.cal-day-add-btn:hover {
  background: var(--bg-subtle);
  border-color: var(--border-default);
  color: var(--ink);
}
.cal-day-events {
  display: flex;
  flex-direction: column;
  gap: 4px;
  min-width: 0;
}
.cal-event-chip {
  display: flex;
  align-items: center;
  gap: 6px;
  width: 100%;
  padding: 4px 7px;
  border-radius: 6px;
  border: 1px solid transparent;
  font-size: 12px;
  font-weight: 550;
  line-height: 1.3;
  text-align: left;
  cursor: pointer;
  min-width: 0;
  transition: filter 0.12s ease, transform 0.12s ease;
}
.cal-event-chip:hover {
  filter: brightness(0.96);
}
.cal-event-chip__dot {
  width: 6px;
  height: 6px;
  border-radius: 50%;
  flex: none;
}
.cal-event-chip__text {
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.is-movement .cal-event-chip__text,
.is-movement .cal-week-card__sub {
  white-space: normal;
  text-wrap: balance;
  overflow-wrap: anywhere;
}
.cal-event-chip__text small {
  display: block;
  margin-top: 2px;
}
.cal-more-btn {
  border: 0;
  background: transparent;
  color: var(--text-secondary);
  font-size: 11.5px;
  font-weight: 600;
  text-align: left;
  padding: 2px 6px;
  border-radius: 5px;
  cursor: pointer;
}
.cal-more-btn:hover {
  background: var(--bg-subtle);
  color: var(--ink);
}

/* Week Grid */
.cal-week {
  display: grid;
  grid-template-columns: repeat(7, minmax(0, 1fr));
  gap: 10px;
}
.cal-week-col {
  border: 1px solid var(--border-hairline);
  border-radius: 10px;
  background: var(--bg-surface);
  min-height: 360px;
  display: flex;
  flex-direction: column;
  min-width: 0;
  overflow: hidden;
}
.cal-week-col.is-today {
  border-color: var(--brand-accent);
  box-shadow: 0 0 0 1px var(--brand-accent-border);
}
.cal-week-head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 6px;
  padding: 10px 12px;
  background: var(--nav);
  border-bottom: 1px solid var(--border-hairline);
}
.cal-week-head__titles {
  display: flex;
  flex-direction: column;
  gap: 2px;
  min-width: 0;
}
.cal-week-head__weekday {
  font-size: 11.5px;
  font-weight: 600;
  color: var(--text-muted);
}
.cal-week-head__date {
  font-size: 13px;
  font-weight: 650;
  color: var(--ink);
  font-variant-numeric: tabular-nums;
}
.cal-week-head__date.is-today {
  color: var(--accent-text);
}
.cal-week-events {
  padding: 10px;
  display: flex;
  flex-direction: column;
  gap: 8px;
  flex: 1;
}
.cal-week-card {
  display: flex;
  flex-direction: column;
  gap: 3px;
  width: 100%;
  padding: 8px 10px;
  border-radius: 8px;
  border: 1px solid transparent;
  text-align: left;
  cursor: pointer;
  min-width: 0;
  transition: filter 0.12s ease;
}
.cal-week-card:hover {
  filter: brightness(0.96);
}
.cal-week-card__type {
  font-size: 11px;
  font-weight: 650;
  opacity: 0.85;
}
.cal-week-card__title {
  font-size: 12.5px;
  font-weight: 600;
  line-height: 1.35;
  overflow-wrap: anywhere;
}
.cal-week-card__sub {
  font-size: 11.5px;
  opacity: 0.85;
  overflow: hidden;
  text-overflow: ellipsis;
  white-space: nowrap;
}
.cal-week-empty {
  margin: auto 0;
  text-align: center;
  font-size: 12px;
  color: var(--text-muted);
}

/* Drawer Content */
.cal-drawer-stack {
  display: grid;
  gap: 16px;
}
.detail-kv-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
}
.detail-kv-grid > div {
  padding: 11px 14px;
  border-radius: 9px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
}
.detail-kv-grid > div.span-all {
  grid-column: 1 / -1;
}
.detail-kv-grid span {
  display: block;
  font-size: 12px;
  color: var(--text-muted);
  margin-bottom: 4px;
}
.detail-kv-grid b {
  font-size: 14px;
  color: var(--ink);
  overflow-wrap: anywhere;
}
.detail-kv-grid b.is-success { color: var(--success); }
.detail-kv-grid b.is-danger { color: var(--danger); }

.detail-note-box {
  padding: 12px 14px;
  border-radius: 9px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
}
.detail-note-box span {
  display: block;
  font-size: 12px;
  color: var(--text-muted);
  margin-bottom: 6px;
}
.detail-note-box p {
  margin: 0;
  font-size: 13.5px;
  color: var(--ink);
  line-height: 1.6;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
}

.note-type-toggle {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 6px;
  width: 100%;
  padding: 4px;
  border-radius: 9px;
  background: var(--bg-subtle);
  border: 1px solid var(--border-hairline);
}
.note-type-toggle__btn {
  border: 0;
  background: transparent;
  color: var(--text-secondary);
  font-size: 13px;
  font-weight: 550;
  padding: 7px 10px;
  border-radius: 6px;
  cursor: pointer;
  transition: background-color 0.14s ease, color 0.14s ease;
}
.note-type-toggle__btn.is-active {
  background: var(--bg-surface);
  color: var(--ink);
  font-weight: 650;
  box-shadow: var(--shadow-control);
}
.field-error {
  margin: 6px 0 0;
  font-size: 12px;
  color: var(--danger);
}
.w-full {
  width: 100%;
}

@media (max-width: 1080px) {
  .cal-week {
    grid-template-columns: repeat(2, minmax(0, 1fr));
  }
  .cal-week-col {
    min-height: 200px;
  }
}
@media (max-width: 760px) {
  .cal-month {
    overflow-x: auto;
  }
  .cal-weekdays,
  .cal-month-grid {
    min-width: 680px;
  }
  .cal-week,
  .detail-kv-grid {
    grid-template-columns: minmax(0, 1fr);
  }
}
</style>

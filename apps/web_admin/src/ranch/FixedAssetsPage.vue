<script setup lang="ts">
import { computed, h, onMounted, ref } from 'vue'
import {
  NButton,
  NDatePicker,
  NForm,
  NFormItem,
  NInput,
  NInputNumber,
  NSkeleton,
  type DataTableColumns,
} from 'naive-ui'
import { useI18n } from 'vue-i18n'
import Choice from '../Choice.vue'
import EmptyState from '../EmptyState.vue'
import RowActions from '../RowActions.vue'
import {
  MConfirmModal,
  MDataTable,
  MFormDrawer,
  MPageShell,
  MStatusTag,
  inputTestAttrs,
  renderCellStack,
  renderNumCell,
  type PageKpiItem,
} from '../components/ui'
import IconGlyph from './IconGlyph.vue'
import { datePickerFormat, formatDisplayDate } from './date'
import { zoneColorMap } from './zoneColors'
import { useAction, useRanch, type Zone } from './workspace'

interface FixedAsset {
  id: string
  client_uuid: string | null
  asset_group: string
  sub_type: string
  name: string
  identifier: string
  zone_id: string | null
  status: string
  purchase_date: string | null
  purchase_cost?: number | null
  meter_type: string
  meter_reading: number | null
  photos: unknown[]
  extra_json: Record<string, unknown>
  version: number
}

interface AssetInput {
  asset_group: string
  sub_type: string
  name: string
  identifier: string
  zone_id: string | null
  status: string
  purchase_date: string | null
  purchase_cost: number | null
  meter_type: string
  meter_reading: number | null
  photos: unknown[]
  extra_json: Record<string, unknown>
}

const { t, locale } = useI18n()
const { api, canAdminAssets, canOperateAssets, canReadAssets, effectivePerms } = useRanch()
const canSeeCost = computed(() => effectivePerms?.finance?.sensitive === true)
const { busy, error, run } = useAction()

const assets = ref<FixedAsset[]>([])
const zones = ref<Zone[]>([])
const q = ref('')
const groupFilter = ref('')
const statusFilter = ref('')
const viewMode = ref<'cards' | 'table'>('cards')
const modal = ref('')
const selected = ref<FixedAsset>()
const brokenThumbIds = ref<Record<string, boolean>>({})

const zoneColors = computed(() => zoneColorMap(zones.value))
const hasFilters = computed(() => !!(q.value.trim() || groupFilter.value || statusFilter.value))

const filtered = computed(() =>
  assets.value.filter(a => {
    if (groupFilter.value && a.asset_group !== groupFilter.value) return false
    if (statusFilter.value && a.status !== statusFilter.value) return false
    const term = q.value.trim().toLowerCase()
    if (!term) return true
    return [a.name, a.identifier, a.sub_type].some(v => (v ?? '').toLowerCase().includes(term))
  }),
)

const blank = (): AssetInput => ({
  asset_group: 'EQUIPMENT',
  sub_type: '',
  name: '',
  identifier: '',
  zone_id: null,
  status: 'ACTIVE',
  purchase_date: null,
  purchase_cost: null,
  meter_type: 'NONE',
  meter_reading: null,
  photos: [],
  extra_json: {},
})
const form = ref<AssetInput>(blank())
const issue = ref({ notes: '', photos: [] as string[] })

async function loadData() {
  ;[assets.value, zones.value] = await Promise.all([api<FixedAsset[]>('/fixed-assets'), api<Zone[]>('/zones')])
  if (selected.value) {
    selected.value = assets.value.find(a => a.id === selected.value!.id)
  }
}

async function refresh() {
  await run(loadData)
}

function openDetail(asset: FixedAsset) {
  selected.value = asset
  error.value = ''
  modal.value = 'detail'
}

function edit(asset?: FixedAsset) {
  selected.value = asset
  form.value = asset
    ? {
        asset_group: asset.asset_group,
        sub_type: asset.sub_type,
        name: asset.name,
        identifier: asset.identifier,
        zone_id: asset.zone_id,
        status: asset.status,
        purchase_date: asset.purchase_date,
        purchase_cost: asset.purchase_cost ?? null,
        meter_type: asset.meter_type,
        meter_reading: asset.meter_reading,
        photos: asset.photos,
        extra_json: asset.extra_json,
      }
    : { ...blank() }
  error.value = ''
  modal.value = asset ? 'edit' : 'create'
}

async function save() {
  const payload = {
    ...form.value,
    name: form.value.name.trim(),
    sub_type: form.value.sub_type.trim(),
    identifier: form.value.identifier.trim(),
    ...(canSeeCost.value ? {} : { purchase_cost: undefined }),
  }
  await run(async () => {
    if (selected.value && modal.value === 'edit') {
      await api('/fixed-assets/' + selected.value.id, 'PATCH', { ...payload, version: selected.value.version })
    } else {
      await api('/fixed-assets', 'POST', { ...payload, client_uuid: crypto.randomUUID() })
    }
    modal.value = ''
    await loadData()
  })
}

function remove(asset: FixedAsset) {
  selected.value = asset
  error.value = ''
  modal.value = 'delete'
}

async function confirmRemove() {
  await run(async () => {
    await api('/fixed-assets/' + selected.value!.id + '?version=' + selected.value!.version, 'DELETE')
    modal.value = ''
    selected.value = undefined
    await loadData()
  })
}

function report(asset: FixedAsset) {
  selected.value = asset
  issue.value = { notes: '', photos: [] }
  error.value = ''
  modal.value = 'issue'
}

async function submitIssue() {
  await run(async () => {
    await api('/fixed-assets/' + selected.value!.id + '/report-issue', 'POST', {
      version: selected.value!.version,
      notes: issue.value.notes,
      photos: issue.value.photos,
    })
    modal.value = ''
    await loadData()
  })
}

function clearFilters() {
  q.value = ''
  groupFilter.value = ''
  statusFilter.value = ''
}

const kpis = computed<PageKpiItem[]>(() => {
  const activeCount = assets.value.filter(a => a.status === 'ACTIVE').length
  const maintenanceCount = assets.value.filter(a => a.status === 'MAINTENANCE').length
  const brokenCount = assets.value.filter(a => a.status === 'BROKEN').length
  return [
    {
      key: 'ALL',
      label: t('allAssets'),
      value: assets.value.length,
      tone: 'default',
      active: !statusFilter.value,
      testId: 'asset-kpi-all',
    },
    {
      key: 'ACTIVE',
      label: t('assetStatus_ACTIVE'),
      value: activeCount,
      tone: 'success',
      active: statusFilter.value === 'ACTIVE',
      testId: 'asset-kpi-active',
    },
    {
      key: 'MAINTENANCE',
      label: t('assetStatus_MAINTENANCE'),
      value: maintenanceCount,
      tone: 'warning',
      active: statusFilter.value === 'MAINTENANCE',
      testId: 'asset-kpi-maintenance',
    },
    {
      key: 'BROKEN',
      label: t('assetStatus_BROKEN'),
      value: brokenCount,
      tone: 'danger',
      active: statusFilter.value === 'BROKEN',
      testId: 'asset-kpi-broken',
    },
  ]
})

function handleKpiClick(item: PageKpiItem) {
  if (item.key === 'ALL') {
    statusFilter.value = ''
  } else {
    statusFilter.value = statusFilter.value === item.key ? '' : item.key
  }
}

function zoneName(zoneId: string | null) {
  return zoneId ? zones.value.find(z => z.id === zoneId)?.name ?? '—' : '—'
}

function formatCost(cost: number | null | undefined) {
  if (cost == null) return '—'
  return cost.toLocaleString(locale.value, { style: 'currency', currency: 'AUD' })
}

function formatMeter(asset: FixedAsset) {
  if (asset.meter_reading == null) return '—'
  const val = asset.meter_reading.toLocaleString(locale.value, { maximumFractionDigits: 2 })
  return asset.meter_type === 'NONE' ? val : `${val} ${asset.meter_type}`
}

function assetThumbUrl(asset: FixedAsset): string | null {
  if (brokenThumbIds.value[asset.id] || !Array.isArray(asset.photos) || !asset.photos.length) return null
  const first = asset.photos[0]
  if (typeof first === 'string' && /^(https?:\/\/|\/|data:image\/)/.test(first)) return first
  if (first && typeof first === 'object') {
    const record = first as Record<string, unknown>
    const candidate = record.preview_url ?? record.url
    if (typeof candidate === 'string' && /^(https?:\/\/|\/|data:image\/)/.test(candidate)) return candidate
  }
  return null
}

function latestIssueNote(asset: FixedAsset): string {
  const extra = asset.extra_json
  if (!extra) return ''
  const raw = extra.last_issue_notes ?? extra.issue_notes ?? extra.notes
  return typeof raw === 'string' ? raw.trim() : ''
}

const GROUP_PATHS: Record<string, string> = {
  BUILDING: 'M4 20V9l8-5 8 5v11H4Z M9 20v-6h6v6 M9 11h2 M13 11h2',
  VEHICLE: 'M3 14l2-5h10l3 5v4h-2 M3 14v4h2 M5 18a2 2 0 1 0 4 0a2 2 0 1 0-4 0 M15 18a2 2 0 1 0 4 0a2 2 0 1 0-4 0 M9 18h6',
  STRUCTURE: 'M3 20h18 M5 20V7 M12 20V7 M19 20V7 M3 10h18 M3 15h18',
  PLANT: 'M4 15h9l2-5h4v5 M7 17a3 3 0 1 0 0 .01 M17 18a2 2 0 1 0 0 .01 M10 10V6h4',
  EQUIPMENT: 'M14.7 6.3a3.5 3.5 0 0 0-4.9 4.9L5 16a1.4 1.4 0 1 0 2 2l4.8-4.8a3.5 3.5 0 0 0 4.9-4.9l-2 2-2-2 2-2Z',
}

const columns = computed<DataTableColumns<FixedAsset>>(() => {
  const cols: DataTableColumns<FixedAsset> = [
    {
      key: 'name',
      title: t('assetName'),
      minWidth: 220,
      render: asset =>
        renderCellStack(
          asset.name,
          [t('assetGroup_' + asset.asset_group), asset.sub_type, asset.identifier].filter(Boolean).join(' · '),
          {
            onClick: () => openDetail(asset),
            testId: 'asset-detail-' + asset.id,
          },
        ),
    },
    {
      key: 'zone',
      title: t('zones'),
      minWidth: 136,
      render: asset => {
        if (!asset.zone_id) return h('span', { class: 'm-cell-secondary' }, '—')
        return h('span', { class: 'zone-label-inline' }, [
          h('span', { class: 'zone-dot', style: { background: zoneColors.value[asset.zone_id] ?? '#F39A50' } }),
          h('span', zoneName(asset.zone_id)),
        ])
      },
    },
    {
      key: 'status',
      title: t('status'),
      width: 120,
      render: asset => h(MStatusTag, { status: asset.status, domain: 'asset', dot: true }),
    },
    {
      key: 'meter',
      title: t('meterReading'),
      align: 'right',
      width: 128,
      render: asset => renderNumCell(formatMeter(asset)),
    },
  ]

  if (canSeeCost.value) {
    cols.push({
      key: 'cost',
      title: t('purchaseCost'),
      align: 'right',
      width: 136,
      render: asset => renderNumCell(formatCost(asset.purchase_cost)),
    })
  }

  cols.push({
    key: 'actions',
    title: t('actions'),
    align: 'right',
    width: 176,
    render: asset =>
      h('div', { class: 'asset-actions-cell' }, [
        canOperateAssets && asset.status !== 'DISPOSED'
          ? h(
              'button',
              {
                type: 'button',
                class: 'text-btn',
                'data-testid': 'asset-report-' + asset.id,
                disabled: busy.value,
                onClick: () => report(asset),
              },
              t('reportIssue'),
            )
          : null,
        canAdminAssets
          ? h(RowActions, {
              testId: 'asset-actions-' + asset.id,
              items: ['edit', 'remove'],
              danger: ['remove'],
              disabled: busy.value,
              onSelect: (key: string) => (key === 'edit' ? edit(asset) : remove(asset)),
            })
          : null,
      ]),
  })

  return cols
})

onMounted(refresh)
</script>

<template>
  <MPageShell
    v-if="canReadAssets"
    :busy="busy"
    :error="!modal ? error : ''"
    :kpis="kpis"
    :frameless="viewMode === 'cards'"
    refresh-test-id="asset-refresh-btn"
    @refresh="refresh"
    @kpi-click="handleKpiClick"
  >
    <template #actions>
      <NButton
        v-if="canAdminAssets"
        type="primary"
        data-testid="asset-create-btn"
        :disabled="busy"
        @click="edit()"
      >
        <template #icon><IconGlyph name="plus" /></template>
        {{ t('assetCreate') }}
      </NButton>
    </template>

    <template #filters>
      <NInput
        v-model:value="q"
        clearable
        class="asset-search"
        :placeholder="t('searchAsset')"
        :input-props="inputTestAttrs('asset-search-input', { type: 'search', 'aria-label': t('assetName') })"
      />
      <Choice
        v-model="groupFilter"
        :items="['BUILDING', 'VEHICLE', 'STRUCTURE', 'PLANT', 'EQUIPMENT']"
        prefix="assetGroup_"
        empty="allAssetGroups"
        data-testid="asset-group-filter"
        :aria-label="t('assetGroup')"
      />
      <Choice
        v-model="statusFilter"
        :items="['ACTIVE', 'MAINTENANCE', 'BROKEN', 'DISPOSED']"
        prefix="assetStatus_"
        empty="allStatus"
        data-testid="asset-status-filter"
        :aria-label="t('status')"
      />
    </template>

    <template #toolbar-end>
      <NButton
        v-if="hasFilters"
        size="small"
        quaternary
        data-testid="asset-clear-filters-btn"
        @click="clearFilters"
      >
        {{ t('clearFilters') }}
      </NButton>
      <div class="view-toggle" role="group" :aria-label="t('viewCardGrid')">
        <button
          type="button"
          class="view-toggle__btn"
          :class="{ 'is-active': viewMode === 'cards' }"
          :aria-pressed="viewMode === 'cards'"
          data-testid="asset-view-cards-btn"
          @click="viewMode = 'cards'"
        >
          {{ t('viewCardGrid') }}
        </button>
        <button
          type="button"
          class="view-toggle__btn"
          :class="{ 'is-active': viewMode === 'table' }"
          :aria-pressed="viewMode === 'table'"
          data-testid="asset-view-table-btn"
          @click="viewMode = 'table'"
        >
          {{ t('viewCompactTable') }}
        </button>
      </div>
    </template>

    <!-- Visual Card Grid View -->
    <template v-if="viewMode === 'cards'">
      <div v-if="busy && !filtered.length" class="asset-grid">
        <div v-for="idx in 4" :key="idx" class="asset-card asset-card--skeleton">
          <NSkeleton height="148px" width="100%" :sharp="false" />
          <div class="asset-card__body">
            <NSkeleton height="18px" width="60%" :sharp="false" />
            <NSkeleton height="14px" width="42%" :sharp="false" />
          </div>
        </div>
      </div>

      <div v-else-if="filtered.length" class="asset-grid">
        <article
          v-for="asset in filtered"
          :key="asset.id"
          class="asset-card"
          :data-testid="'asset-card-' + asset.id"
        >
          <div class="asset-card__media" role="button" tabindex="0" @click="openDetail(asset)" @keydown.enter.prevent="openDetail(asset)">
            <img
              v-if="assetThumbUrl(asset)"
              :src="assetThumbUrl(asset)!"
              :alt="asset.name"
              loading="lazy"
              @error="brokenThumbIds[asset.id] = true"
            >
            <div v-else class="asset-placeholder" aria-hidden="true">
              <svg viewBox="0 0 24 24" width="38" height="38" fill="none" stroke="currentColor" stroke-width="1.35" stroke-linecap="round" stroke-linejoin="round">
                <path :d="GROUP_PATHS[asset.asset_group] || GROUP_PATHS.EQUIPMENT" />
              </svg>
              <span>{{ t('assetGroup_' + asset.asset_group) }}</span>
            </div>
            <div class="asset-card__badge">
              <MStatusTag :status="asset.status" domain="asset" dot />
            </div>
          </div>

          <div class="asset-card__body">
            <div class="asset-card__head">
              <button
                type="button"
                class="m-cell-link asset-card__title"
                :data-testid="'asset-detail-' + asset.id"
                @click="openDetail(asset)"
              >
                {{ asset.name }}
              </button>
              <div class="asset-card__sub">
                <span>{{ t('assetGroup_' + asset.asset_group) }}</span>
                <span v-if="asset.sub_type">· {{ asset.sub_type }}</span>
                <span v-if="asset.identifier" class="mono">· {{ asset.identifier }}</span>
              </div>
            </div>

            <div
              v-if="asset.status === 'MAINTENANCE' || asset.status === 'BROKEN'"
              class="asset-alert-strip"
              :class="asset.status === 'BROKEN' ? 'is-danger' : 'is-warning'"
            >
              <span>{{ t(asset.status === 'BROKEN' ? 'brokenAlert' : 'maintenanceReminder') }}</span>
            </div>

            <dl class="asset-meta">
              <div>
                <dt>{{ t('zones') }}</dt>
                <dd>
                  <span v-if="asset.zone_id" class="zone-label-inline">
                    <span class="zone-dot" :style="{ background: zoneColors[asset.zone_id] ?? '#F39A50' }" />
                    <span>{{ zoneName(asset.zone_id) }}</span>
                  </span>
                  <span v-else class="muted">—</span>
                </dd>
              </div>
              <div>
                <dt>{{ t('meterReading') }}</dt>
                <dd class="m-cell-num">{{ formatMeter(asset) }}</dd>
              </div>
              <div v-if="canSeeCost">
                <dt>{{ t('purchaseCost') }}</dt>
                <dd class="m-cell-num">{{ formatCost(asset.purchase_cost) }}</dd>
              </div>
            </dl>
          </div>

          <footer class="asset-card__foot">
            <button type="button" class="text-btn" @click="openDetail(asset)">{{ t('viewDetail') }}</button>
            <div class="asset-card__foot-right">
              <button
                v-if="canOperateAssets && asset.status !== 'DISPOSED'"
                type="button"
                class="text-btn"
                :data-testid="'asset-report-' + asset.id"
                :disabled="busy"
                @click="report(asset)"
              >
                {{ t('reportIssue') }}
              </button>
              <RowActions
                v-if="canAdminAssets"
                :test-id="'asset-actions-' + asset.id"
                :items="['edit', 'remove']"
                :danger="['remove']"
                :disabled="busy"
                @select="key => (key === 'edit' ? edit(asset) : remove(asset))"
              />
            </div>
          </footer>
        </article>
      </div>

      <section v-else class="m-surface-card">
        <EmptyState :filtered="hasFilters" :busy="busy" @clear="clearFilters">
          <NButton v-if="canAdminAssets" size="small" type="primary" @click="edit()">{{ t('assetCreate') }}</NButton>
        </EmptyState>
      </section>
    </template>

    <!-- Compact Table View -->
    <template v-else>
      <MDataTable
        :columns="columns"
        :data="filtered"
        :row-key="row => row.id"
        :row-props="row => ({ 'data-testid': 'asset-row-' + row.id })"
        :loading="busy"
        :filtered="hasFilters"
        :scroll-x="canSeeCost ? 820 : 700"
        @clear="clearFilters"
      >
        <template #empty-action>
          <NButton v-if="canAdminAssets" size="small" type="primary" @click="edit()">{{ t('assetCreate') }}</NButton>
        </template>
      </MDataTable>
    </template>
  </MPageShell>

  <p v-else class="hint">{{ t('denied') }}</p>

  <!-- Asset Detail Drawer -->
  <MFormDrawer
    :show="modal === 'detail' && !!selected"
    :title="selected?.name || t('assetDetail')"
    :subtitle="selected ? [t('assetGroup_' + selected.asset_group), selected.sub_type, selected.identifier].filter(Boolean).join(' · ') : undefined"
    wide
    @cancel="modal = ''"
  >
    <template v-if="selected" #header-extra>
      <MStatusTag :status="selected.status" domain="asset" dot />
    </template>

    <div v-if="selected" class="asset-detail-body">
      <div class="asset-detail-hero">
        <img
          v-if="assetThumbUrl(selected)"
          :src="assetThumbUrl(selected)!"
          :alt="selected.name"
          @error="brokenThumbIds[selected.id] = true"
        >
        <div v-else class="asset-placeholder asset-placeholder--lg" aria-hidden="true">
          <svg viewBox="0 0 24 24" width="44" height="44" fill="none" stroke="currentColor" stroke-width="1.3" stroke-linecap="round" stroke-linejoin="round">
            <path :d="GROUP_PATHS[selected.asset_group] || GROUP_PATHS.EQUIPMENT" />
          </svg>
          <span>{{ t('noAssetPhoto') }}</span>
        </div>
      </div>

      <section class="detail-group">
        <h3>{{ t('basicInfo') }}</h3>
        <div class="detail-kv-grid">
          <div><span>{{ t('assetGroup') }}</span><b>{{ t('assetGroup_' + selected.asset_group) }}</b></div>
          <div><span>{{ t('assetSubType') }}</span><b>{{ selected.sub_type || '—' }}</b></div>
          <div><span>{{ t('identifier') }}</span><b class="mono">{{ selected.identifier || '—' }}</b></div>
          <div><span>{{ t('zones') }}</span><b>{{ zoneName(selected.zone_id) }}</b></div>
        </div>
      </section>

      <section class="detail-group">
        <h3>{{ t('operationInfo') }}</h3>
        <div class="detail-kv-grid">
          <div><span>{{ t('meterType') }}</span><b>{{ selected.meter_type }}</b></div>
          <div><span>{{ t('meterReading') }}</span><b class="m-cell-num">{{ formatMeter(selected) }}</b></div>
          <div><span>{{ t('purchaseDate') }}</span><b class="m-cell-num">{{ formatDisplayDate(selected.purchase_date, locale) }}</b></div>
          <div v-if="canSeeCost">
            <span>{{ t('purchaseCost') }}</span>
            <b class="m-cell-num">{{ formatCost(selected.purchase_cost) }}</b>
          </div>
          <div v-else class="detail-restricted">
            <span>{{ t('purchaseCost') }}</span>
            <b class="detail-restricted__lock"><IconGlyph name="lock" :size="14" /><span>{{ t('costRestricted') }}</span></b>
          </div>
        </div>
      </section>

      <section v-if="latestIssueNote(selected)" class="detail-group">
        <h3>{{ t('repairHistoryHint') }}</h3>
        <p class="drawer-note-box">{{ latestIssueNote(selected) }}</p>
      </section>
    </div>

    <template v-if="selected" #footer>
      <NButton
        v-if="canOperateAssets && selected.status !== 'DISPOSED'"
        @click="report(selected)"
      >
        {{ t('reportIssue') }}
      </NButton>
      <NButton
        v-if="canAdminAssets"
        type="primary"
        @click="edit(selected)"
      >
        {{ t('edit') }}
      </NButton>
    </template>
  </MFormDrawer>

  <!-- Create / Edit Asset Drawer -->
  <MFormDrawer
    :show="modal === 'create' || modal === 'edit'"
    :title="t(modal === 'create' ? 'assetCreate' : 'assetEdit')"
    wide
    :busy="busy"
    :error="error"
    action="save"
    submit-test-id="asset-drawer-submit-btn"
    @cancel="modal = ''"
    @submit="save"
  >
    <NForm label-placement="top" :show-feedback="false" class="m-form-grid" @submit.prevent="save">
      <NFormItem :label="t('assetName')" required>
        <NInput
          v-model:value="form.name"
          clearable
          :maxlength="100"
          :input-props="inputTestAttrs('asset-name-input', { required: true, 'aria-label': t('assetName') })"
        />
      </NFormItem>
      <NFormItem :label="t('assetGroup')">
        <Choice
          v-model="form.asset_group"
          data-testid="asset-group-select"
          :items="['BUILDING', 'VEHICLE', 'STRUCTURE', 'PLANT', 'EQUIPMENT']"
          prefix="assetGroup_"
        />
      </NFormItem>
      <NFormItem :label="t('assetSubType')">
        <NInput
          v-model:value="form.sub_type"
          clearable
          :maxlength="40"
          :input-props="inputTestAttrs('asset-subtype-input', { 'aria-label': t('assetSubType') })"
        />
      </NFormItem>
      <NFormItem :label="t('identifier')">
        <NInput
          v-model:value="form.identifier"
          clearable
          :maxlength="64"
          :input-props="inputTestAttrs('asset-identifier-input', { 'aria-label': t('identifier') })"
        />
      </NFormItem>
      <NFormItem :label="t('zones')">
        <Choice v-model="form.zone_id" data-testid="asset-zone-select" :items="zones" empty="unassigned" nullable />
      </NFormItem>
      <NFormItem :label="t('status')">
        <Choice
          v-model="form.status"
          data-testid="asset-status-select"
          :items="['ACTIVE', 'MAINTENANCE', 'BROKEN', 'DISPOSED']"
          prefix="assetStatus_"
        />
      </NFormItem>
      <NFormItem :label="t('purchaseDate')">
        <NDatePicker
          :key="'asset-purchase-date-' + locale"
          v-model:formatted-value="form.purchase_date"
          type="date"
          value-format="yyyy-MM-dd"
          :format="datePickerFormat(locale)"
          clearable
          data-testid="asset-purchase-date-input"
        />
      </NFormItem>
      <NFormItem v-if="canSeeCost" :label="t('purchaseCost')">
        <NInputNumber
          v-model:value="form.purchase_cost"
          :show-button="false"
          :min="0"
          :step="0.01"
          :input-props="inputTestAttrs('asset-purchase-cost-input', { 'aria-label': t('purchaseCost') })"
        />
      </NFormItem>
      <NFormItem :label="t('meterType')">
        <Choice v-model="form.meter_type" data-testid="asset-meter-type-select" :items="['NONE', 'KM', 'HOURS']" raw />
      </NFormItem>
      <NFormItem :label="t('meterReading')">
        <NInputNumber
          v-model:value="form.meter_reading"
          :show-button="false"
          :min="0"
          :step="0.01"
          :input-props="inputTestAttrs('asset-meter-reading-input', { 'aria-label': t('meterReading') })"
        />
      </NFormItem>
    </NForm>
  </MFormDrawer>

  <!-- Report Issue Drawer -->
  <MFormDrawer
    :show="modal === 'issue'"
    :title="t('reportIssue')"
    :subtitle="selected?.name"
    :busy="busy"
    :error="error"
    action="reportIssue"
    submit-test-id="asset-issue-submit-btn"
    @cancel="modal = ''"
    @submit="submitIssue"
  >
    <NForm label-placement="top" :show-feedback="false" class="issue-stack" @submit.prevent="submitIssue">
      <div v-if="selected" class="issue-subject">
        <b>{{ selected.name }}</b>
        <MStatusTag :status="selected.status" domain="asset" size="small" />
      </div>
      <NFormItem :label="t('issueNotes')" required>
        <NInput
          v-model:value="issue.notes"
          type="textarea"
          :rows="4"
          :maxlength="2000"
          :input-props="inputTestAttrs('asset-issue-notes-input', { required: true, 'aria-label': t('issueNotes') })"
        />
      </NFormItem>
      <p class="hint">{{ t('issuePhotoWebHint') }}</p>
    </NForm>
  </MFormDrawer>

  <!-- Delete Confirm Modal -->
  <MConfirmModal
    :show="modal === 'delete'"
    :title="t('assetDelete')"
    :subject="selected?.name"
    :description="t('assetDeleteHint', { name: selected?.name })"
    action="remove"
    danger
    :busy="busy"
    :error="error"
    confirm-test-id="asset-delete-confirm-btn"
    @cancel="modal = ''"
    @confirm="confirmRemove"
  />
</template>

<style scoped>
.asset-search {
  width: min(260px, 100%);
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
  padding: 6px 12px;
  border-radius: 6px;
  transition: background-color 0.14s ease, color 0.14s ease;
}
.view-toggle__btn.is-active {
  background: var(--bg-surface);
  color: var(--ink);
  box-shadow: 0 1px 2px rgba(28, 25, 23, 0.08);
}

.asset-grid {
  display: grid;
  grid-template-columns: repeat(auto-fill, minmax(292px, 1fr));
  gap: 16px;
}
.asset-card {
  display: flex;
  flex-direction: column;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
  overflow: hidden;
  transition: border-color 0.16s ease, box-shadow 0.16s ease, transform 0.16s ease;
}
.asset-card:hover {
  border-color: var(--border-strong);
  box-shadow: 0 6px 18px rgba(28, 25, 23, 0.06);
  transform: translateY(-1px);
}
.asset-card__media {
  position: relative;
  aspect-ratio: 16 / 9;
  background: var(--bg-subtle);
  overflow: hidden;
  cursor: pointer;
}
.asset-card__media img {
  width: 100%;
  height: 100%;
  object-fit: cover;
  display: block;
}
.asset-placeholder {
  width: 100%;
  height: 100%;
  display: flex;
  flex-direction: column;
  align-items: center;
  justify-content: center;
  gap: 8px;
  color: var(--text-muted);
  background:
    radial-gradient(circle at 1px 1px, rgba(28, 25, 23, 0.06) 1px, transparent 0) 0 0 / 18px 18px,
    var(--nav);
}
.asset-placeholder span {
  font-size: 12px;
  font-weight: 550;
  color: var(--text-muted);
}
.asset-placeholder--lg {
  min-height: 180px;
}
.asset-card__badge {
  position: absolute;
  top: 10px;
  right: 10px;
}
.asset-card__body {
  padding: 15px 16px 12px;
  display: grid;
  gap: 12px;
  flex: 1;
}
.asset-card__head {
  display: grid;
  gap: 4px;
}
.asset-card__title {
  font-size: 15.5px;
  font-weight: 650;
  color: var(--ink);
  text-align: left;
  padding: 0;
  border: 0;
  background: transparent;
  cursor: pointer;
}
.asset-card__title:hover {
  color: var(--accent-text);
  text-decoration: underline;
  text-underline-offset: 3px;
}
.asset-card__sub {
  display: flex;
  flex-wrap: wrap;
  gap: 5px;
  font-size: 12.5px;
  color: var(--text-muted);
}

.asset-alert-strip {
  padding: 7px 10px;
  border-radius: 8px;
  font-size: 12.5px;
  font-weight: 550;
}
.asset-alert-strip.is-warning {
  background: var(--warning-bg);
  color: var(--warning);
}
.asset-alert-strip.is-danger {
  background: var(--danger-bg);
  color: var(--danger);
}

.asset-meta {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
  margin: 0;
  padding-top: 8px;
  border-top: 1px solid var(--border-hairline);
}
.asset-meta dt {
  font-size: 11.5px;
  color: var(--text-muted);
  margin-bottom: 2px;
}
.asset-meta dd {
  margin: 0;
  font-size: 13.5px;
  font-weight: 550;
  color: var(--ink);
}

.asset-card__foot {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 10px 16px;
  border-top: 1px solid var(--border-hairline);
  background: var(--nav);
}
.asset-card__foot-right {
  display: inline-flex;
  align-items: center;
  gap: 4px;
}
.asset-card__foot .text-btn {
  margin-left: 0;
  font-size: 13px;
}

:deep(.zone-label-inline) {
  display: inline-flex;
  align-items: center;
  gap: 7px;
}
:deep(.asset-actions-cell) {
  display: inline-flex;
  align-items: center;
  justify-content: flex-end;
  gap: 6px;
}

.asset-detail-body {
  display: grid;
  gap: 20px;
}
.asset-detail-hero {
  border-radius: 10px;
  overflow: hidden;
  border: 1px solid var(--border-hairline);
  background: var(--nav);
}
.asset-detail-hero img {
  display: block;
  width: 100%;
  max-height: 240px;
  object-fit: cover;
}
.detail-group {
  display: grid;
  gap: 10px;
}
.detail-group h3 {
  margin: 0;
  font-size: 14px;
  font-weight: 650;
  color: var(--ink);
}
.detail-kv-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 10px;
}
.detail-kv-grid > div {
  padding: 12px 14px;
  border-radius: 9px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
}
.detail-kv-grid span {
  display: block;
  font-size: 12px;
  color: var(--text-muted);
  margin-bottom: 4px;
}
.detail-kv-grid b {
  font-size: 14.5px;
  color: var(--ink);
}
.detail-restricted__lock {
  display: inline-flex;
  align-items: center;
  gap: 5px;
  font-size: 13px !important;
  font-weight: 500;
  color: var(--text-secondary) !important;
}
.drawer-note-box {
  margin: 0;
  padding: 12px 14px;
  border-radius: 9px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
  color: var(--text-secondary);
  font-size: 13.5px;
  line-height: 1.6;
  white-space: pre-wrap;
}

.issue-stack {
  display: grid;
  gap: 16px;
}
.issue-subject {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 10px;
  padding: 12px 14px;
  border-radius: 9px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
}
.issue-notes {
  display: grid;
  gap: 7px;
  font-size: 13.5px;
  font-weight: 600;
  color: var(--ink);
}
.drawer-textarea {
  width: 100%;
  min-height: 112px;
  padding: 10px 12px;
  font: inherit;
  font-weight: 400;
  border: 1px solid var(--border-strong);
  border-radius: 8px;
  background: var(--bg-surface);
  color: var(--ink);
  resize: vertical;
}
.drawer-textarea:focus {
  outline: none;
  border-color: var(--brand-accent);
  box-shadow: var(--focus);
}

@media (max-width: 600px) {
  .detail-kv-grid {
    grid-template-columns: minmax(0, 1fr);
  }
}
</style>

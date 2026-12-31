<script setup lang="ts">
import { computed, h, onMounted, ref } from 'vue'
import {
  NButton,
  NDatePicker,
  NForm,
  NFormItem,
  NInput,
  NInputNumber,
  NSelect,
  NSkeleton,
  type DataTableColumns,
} from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { useRoute } from 'vue-router'
import PhotoImage from './PhotoImage.vue'
import PhotoField from './PhotoField.vue'
import { createPhotoStore, photoKeys } from './ossPhoto'
import { assetSubTypes, presetLabel, filterPreset, selectOptions } from './formPresets'
import Choice from '../Choice.vue'
import EmptyState from '../EmptyState.vue'
import RowActions from '../RowActions.vue'
import IconGlyph from './IconGlyph.vue'
import ZoneBadge from './ZoneBadge.vue'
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
  photos: string[]
  extra_json: Record<string, unknown>
}

const { t, locale } = useI18n()
const { api, ranch, canAdminAssets, canOperateAssets, canReadAssets, effectivePerms } = useRanch()
const canSeeCost = computed(() => effectivePerms?.finance?.sensitive === true)
const { busy, error, run } = useAction()

const assets = ref<FixedAsset[]>([])
const zones = ref<Zone[]>([])
const q = ref('')
const groupFilter = ref('')
const statusFilter = ref(useRoute().query.status === 'BROKEN' ? 'BROKEN' : '')
const viewMode = ref<'cards' | 'table'>('cards')
const modal = ref('')
const selected = ref<FixedAsset>()
const store = createPhotoStore(api, 'fixed-assets', ranch.id)
const assetField = ref<InstanceType<typeof PhotoField>>()
const issueField = ref<InstanceType<typeof PhotoField>>()
const savedWithPending = ref(false)

const zoneColors = computed(() => zoneColorMap(zones.value))
const hasFilters = computed(() => !!(q.value.trim() || groupFilter.value || statusFilter.value))

const filtered = computed(() =>
  assets.value.filter(a => {
    if (groupFilter.value && a.asset_group !== groupFilter.value) return false
    if (statusFilter.value && a.status !== statusFilter.value) return false
    const term = q.value.trim().toLowerCase()
    if (!term) return true
    return [a.name, a.identifier, a.sub_type, presetLabel(a.sub_type, locale.value, assetSubTypes[a.asset_group])].some(v => (v ?? '').toLowerCase().includes(term))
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
  savedWithPending.value = false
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
        meter_reading: asset.meter_type === 'NONE' ? null : asset.meter_reading,
        photos: photoKeys(asset.photos),
        extra_json: asset.extra_json,
      }
    : { ...blank() }
  error.value = ''
  modal.value = asset ? 'edit' : 'create'
}

async function save() {
  const { photos, ...fields } = form.value
  const payload = {
    ...fields,
    name: form.value.name.trim(),
    sub_type: form.value.sub_type.trim(),
    identifier: form.value.identifier.trim(),
    ...(canSeeCost.value ? {} : { purchase_cost: undefined }),
  }
  await run(async () => {
    const current = selected.value
    const removed = current ? photoKeys(current.photos).filter(key => !photos.includes(key)) : []
    const legacy = current && removed.some(key => !store.photoId(current.id, key))
    const asset = current
      ? await api<FixedAsset>('/fixed-assets/' + current.id, 'PATCH', {
          ...payload, version: current.version, ...(legacy ? { photos } : {}),
        })
      : await api<FixedAsset>('/fixed-assets', 'POST', { ...payload, client_uuid: crypto.randomUUID() })
    selected.value = asset
    modal.value = 'edit'
    if (current) assets.value = assets.value.map(a => a.id === asset.id ? asset : a)
    else assets.value.unshift(asset)
    if (!legacy) {
      for (const key of removed) {
        const id = store.photoId(asset.id, key)
        const updated = await api<FixedAsset>('/fixed-assets/' + asset.id + '/photos/' + id, 'DELETE')
        Object.assign(selected.value, updated)
      }
    }
    form.value.photos = photoKeys(asset.photos)
    try {
      await assetField.value?.upload(asset.id, key => {
        selected.value!.photos.push(key)
        form.value.photos.push(key)
      })
    } catch (err) {
      savedWithPending.value = true
      throw err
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
    await issueField.value?.upload(selected.value!.id, key => {
      issue.value.photos.push(key)
      selected.value!.photos.push(key)
    })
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
  return asset.meter_type === 'NONE' ? val : `${val} ${asset.meter_type === 'KM' ? 'km' : 'h'}`
}

function latestIssueNote(asset: FixedAsset): string {
  const extra = asset.extra_json
  if (!extra) return ''
  const latest = extra.last_issue as { notes?: string } | undefined
  const raw = latest?.notes ?? extra.last_issue_notes ?? extra.issue_notes ?? extra.notes
  return typeof raw === 'string' ? raw.trim() : ''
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
          [t('assetGroup_' + asset.asset_group), presetLabel(asset.sub_type, locale.value, assetSubTypes[asset.asset_group]), asset.identifier].filter(Boolean).join(' · '),
          {
            badge: h(IconGlyph, { name: asset.asset_group, size: 16 }),
            onClick: () => openDetail(asset),
            testId: 'asset-detail-' + asset.id,
          },
        ),
    },
    {
      key: 'zone',
      title: t('paddockLabel'),
      minWidth: 136,
      render: asset => {
        return h(ZoneBadge, { zoneId: asset.zone_id, label: zoneName(asset.zone_id), color: asset.zone_id ? zoneColors.value[asset.zone_id] : undefined })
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
    :frameless="viewMode === 'cards' && filtered.length > 0"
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
          <div class="asset-card__media" :data-testid="'asset-media-' + asset.id" role="button" tabindex="0" @click="openDetail(asset)" @keydown.enter.prevent="openDetail(asset)">
            <PhotoImage :store="store" :owner="asset.id" :object-key="photoKeys(asset.photos)[0] || ''"
              :alt="asset.name" :data-testid="'asset-thumb-' + asset.id">
              <div class="asset-placeholder" aria-hidden="true">
                <IconGlyph :name="asset.asset_group" :size="38" :stroke-width="1.35" />
                <span>{{ t('assetGroup_' + asset.asset_group) }}</span>
              </div>
            </PhotoImage>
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
                <span><IconGlyph :name="asset.asset_group" :size="15" /> {{ t('assetGroup_' + asset.asset_group) }}</span>
                <span v-if="asset.sub_type">· {{ presetLabel(asset.sub_type, locale, assetSubTypes[asset.asset_group]) }}</span>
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
                <dt>{{ t('paddockLabel') }}</dt>
                <dd>
                  <ZoneBadge :zone-id="asset.zone_id" :label="zoneName(asset.zone_id)" :color="asset.zone_id ? zoneColors[asset.zone_id] : undefined" />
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
            <button type="button" class="text-btn" :data-testid="'asset-footer-detail-' + asset.id" @click="openDetail(asset)">{{ t('viewDetail') }}</button>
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

      <EmptyState v-else :filtered="hasFilters" :busy="busy" @clear="clearFilters">
        <NButton v-if="canAdminAssets" size="small" type="primary" @click="edit()">{{ t('assetCreate') }}</NButton>
      </EmptyState>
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
    :subtitle="selected ? [t('assetGroup_' + selected.asset_group), presetLabel(selected.sub_type, locale, assetSubTypes[selected.asset_group]), selected.identifier].filter(Boolean).join(' · ') : undefined"
    wide
    @cancel="modal = ''"
  >
    <template v-if="selected" #header-extra>
      <MStatusTag :status="selected.status" domain="asset" dot />
    </template>

    <div v-if="selected" class="asset-detail-body">
      <div class="asset-detail-hero">
        <PhotoImage :store="store" :owner="selected.id" :object-key="photoKeys(selected.photos)[0] || ''" :alt="selected.name">
          <div class="asset-placeholder asset-placeholder--lg" aria-hidden="true">
            <IconGlyph :name="selected.asset_group" :size="44" :stroke-width="1.35" />
            <span>{{ t('noAssetPhoto') }}</span>
          </div>
        </PhotoImage>
      </div>
      <PhotoField v-if="selected.photos.length" readonly prefix="asset-detail-photo" :label="t('assetPhotos')"
        :owner="selected.id" :store="store" :photos="photoKeys(selected.photos)" />

      <section class="detail-group">
        <h3>{{ t('basicInfo') }}</h3>
        <div class="detail-kv-grid">
          <div><span>{{ t('assetGroup') }}</span><b><IconGlyph :name="selected.asset_group" :size="16" /> {{ t('assetGroup_' + selected.asset_group) }}</b></div>
          <div><span>{{ t('assetSubType') }}</span><b>{{ presetLabel(selected.sub_type, locale, assetSubTypes[selected.asset_group]) || '—' }}</b></div>
          <div><span>{{ t('identifier') }}</span><b class="mono">{{ selected.identifier || '—' }}</b></div>
          <div><span>{{ t('paddockLabel') }}</span><b><ZoneBadge :zone-id="selected.zone_id" :label="zoneName(selected.zone_id)" :color="selected.zone_id ? zoneColors[selected.zone_id] : undefined" /></b></div>
        </div>
      </section>

      <section class="detail-group">
        <h3>{{ t('operationInfo') }}</h3>
        <div class="detail-kv-grid">
          <div><span>{{ t('meterType') }}</span><b>{{ t('meterType_' + selected.meter_type) }}</b></div>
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
        data-testid="asset-detail-report-btn" @click="report(selected)"
      >
        {{ t('reportIssue') }}
      </NButton>
      <NButton
        v-if="canAdminAssets"
        type="primary"
        data-testid="asset-detail-edit-btn" @click="edit(selected)"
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
        <NSelect
          :value="form.sub_type || null"
          filterable tag clearable
          :filter="filterPreset"
          :options="selectOptions(assetSubTypes[form.asset_group], locale)"
          data-testid="asset-subtype-select"
          :node-props="option => ({ 'data-testid': 'asset-subtype-option-' + option.value })"
          :input-props="inputTestAttrs('asset-subtype-input', { maxlength: 40, 'aria-label': t('assetSubType') })"
          @update:value="value => { form.sub_type = value ?? '' }"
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
      <NFormItem :label="t('paddockLabel')">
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
        <Choice
          v-model="form.meter_type"
          data-testid="asset-meter-type-select"
          :items="['NONE', 'KM', 'HOURS']"
          prefix="meterType_"
          @change="value => { if (value === 'NONE') form.meter_reading = null }"
        />
      </NFormItem>
      <NFormItem v-if="form.meter_type !== 'NONE'" :label="t('meterReading')">
        <NInputNumber
          v-model:value="form.meter_reading"
          :show-button="false"
          :min="0"
          :step="0.01"
          :input-props="inputTestAttrs('asset-meter-reading-input', { 'aria-label': t('meterReading') })"
        />
      </NFormItem>
      <NFormItem :label="t('assetPhotos')" class="span-all">
        <PhotoField ref="assetField" prefix="asset-photo" :store="store" :owner="selected?.id" :busy="busy"
          :label="t('assetPhotos')" :photos="form.photos" removable @remove="form.photos.splice($event, 1)" />
      </NFormItem>
      <p v-if="savedWithPending" class="span-all" role="status">{{ t('assetPhotoRetry') }}</p>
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
      <NFormItem :label="t('issuePhotos')">
        <PhotoField ref="issueField" prefix="issue-photo" :store="store" :owner="selected?.id"
          :busy="busy" :label="t('issuePhotos')" :photos="issue.photos" />
      </NFormItem>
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
  box-shadow: var(--shadow-control);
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
  transition: border-color 150ms var(--ease-ui), box-shadow 150ms var(--ease-ui), transform 150ms var(--ease-ui);
}
.asset-card:hover {
  border-color: var(--border-strong);
  box-shadow: var(--shadow-card);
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
    radial-gradient(circle at 1px 1px, var(--dot-grid) 1px, transparent 0) 0 0 / 18px 18px,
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
  transition: color 150ms var(--ease-ui);
}
.asset-card__title:hover {
  color: var(--accent-text);
  text-decoration: none;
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

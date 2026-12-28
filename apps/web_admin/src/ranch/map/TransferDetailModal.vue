<script setup lang="ts">
import { computed } from 'vue'
import { NButton, NModal, NTag } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { useRouter } from 'vue-router'
import IconGlyph from '../IconGlyph.vue'
import { byId, useRanch, type Device, type Flock, type Zone } from '../workspace'
import type { MapSummaryTransfer } from './types'

const props = defineProps<{
  transfer: MapSummaryTransfer | null
  canReplay: boolean
  zones: Zone[]
  flocks: Flock[]
  devices: Device[]
  zoneColors: Record<string, string>
}>()

const emit = defineEmits<{
  close: []
  replay: []
  'focus-zone': [zoneId: string]
}>()

const { t } = useI18n()
const { date } = useRanch()
const router = useRouter()

const isCamera = computed(() => props.transfer?.source_ref_type === 'CAMERA_SESSION')
const flock = computed(() => (props.transfer ? props.flocks.find(f => f.id === props.transfer!.flock_id) ?? null : null))
const cameraDevice = computed(() =>
  props.transfer?.source_ref_id ? props.devices.find(d => d.id === props.transfer!.source_ref_id) ?? null : null,
)
const fromName = computed(() => (props.transfer?.from_zone_id ? byId(props.zones, props.transfer.from_zone_id) : t('unassigned')))
const toName = computed(() => (props.transfer?.to_zone_id ? byId(props.zones, props.transfer.to_zone_id) : '—'))

const deltaDescription = computed(() => {
  if (!props.transfer) return '—'
  const delta = props.transfer.headcount_delta
  const head = flock.value?.quantity != null ? `${flock.value.quantity} ${t('headUnit')}` : '—'
  if (delta === 0) return `${head} · ${t('mapTransferDeltaZero')}`
  return `${head} (${delta > 0 ? '+' : ''}${delta} ${t('headUnit')})`
})

function openCameraSession() {
  if (!props.transfer?.source_ref_id || !props.transfer?.source_ref_key) return
  const query = {
    device_id: props.transfer.source_ref_id,
    session_id: props.transfer.source_ref_key,
  }
  emit('close')
  void router.push({ path: '/ranch/camera', query })
}
</script>

<template>
  <NModal
    :show="!!transfer"
    mask-closable
    :close-on-esc="false"
    @update:show="v => { if (!v) emit('close') }"
  >
    <div
      v-if="transfer"
      role="dialog"
      aria-modal="true"
      class="panel-dialog transfer-modal"
      data-testid="map-transfer-detail-modal"
      :aria-label="t('mapTransferDetailTitle')"
    >
      <header class="transfer-modal__head">
        <div class="transfer-modal__heading">
          <h2>{{ t('mapTransferDetailTitle') }}</h2>
          <NTag size="small" round :bordered="false" :type="isCamera ? 'info' : 'default'">
            {{ isCamera ? t('mapCameraVerified') : t('mapManualTransfer') }}
          </NTag>
        </div>
        <NButton
          quaternary
          circle
          size="small"
          data-testid="transfer-detail-close-btn"
          :aria-label="t('close')"
          @click="emit('close')"
        >
          <template #icon><IconGlyph name="close" :size="15" /></template>
        </NButton>
      </header>

      <div class="transfer-modal__body">
        <!-- Route banner -->
        <div class="route-banner">
          <NButton
            size="small"
            quaternary
            data-testid="transfer-detail-from-btn"
            :disabled="!transfer.from_zone_id"
            @click="transfer.from_zone_id && emit('focus-zone', transfer.from_zone_id)"
          >
            <span
              v-if="transfer.from_zone_id"
              class="zone-dot"
              :style="{ background: zoneColors[transfer.from_zone_id] ?? '#F39A50' }"
            />
            <span>{{ fromName }}</span>
          </NButton>
          <span class="route-banner__arrow"><IconGlyph name="arrowRight" /></span>
          <NButton
            size="small"
            quaternary
            data-testid="transfer-detail-to-btn"
            @click="emit('focus-zone', transfer.to_zone_id)"
          >
            <span class="zone-dot" :style="{ background: zoneColors[transfer.to_zone_id] ?? '#F39A50' }" />
            <span>{{ toName }}</span>
          </NButton>
        </div>

        <dl class="transfer-meta-grid">
          <div>
            <dt>{{ t('mapTransferFlockLabel') }}</dt>
            <dd>
              <b>{{ transfer.flock_name }}</b>
              <span v-if="flock?.number" class="muted mono"> · {{ flock.number }}</span>
            </dd>
          </div>
          <div>
            <dt>{{ t('mapTransferHeadcount') }}</dt>
            <dd class="tabular">{{ deltaDescription }}</dd>
          </div>
          <div>
            <dt>{{ t('eventDate') }}</dt>
            <dd class="tabular">{{ transfer.event_date }}</dd>
          </div>
          <div>
            <dt>{{ t('mapTransferRecordedAt') }}</dt>
            <dd class="tabular">{{ date(transfer.created_at) }}</dd>
          </div>
          <template v-if="isCamera">
            <div>
              <dt>{{ t('mapTransferDevice') }}</dt>
              <dd>{{ cameraDevice ? `${cameraDevice.name} · ${cameraDevice.device_sn}` : (transfer.source_ref_id?.slice(0, 8) ?? '—') }}</dd>
            </div>
            <div>
              <dt>{{ t('mapTransferSessionKey') }}</dt>
              <dd class="mono">{{ transfer.source_ref_key ?? '—' }}</dd>
            </div>
          </template>
        </dl>
      </div>

      <footer class="transfer-modal__foot">
        <NButton v-if="canReplay" data-testid="transfer-detail-replay-btn" @click="emit('replay')">
          <template #icon><IconGlyph name="arrowRight" :size="14" /></template>
          {{ t('mapTransferReplay') }}
        </NButton>
        <NButton data-testid="transfer-detail-done-btn" @click="emit('close')">
          {{ t('close') }}
        </NButton>
        <NButton
          v-if="isCamera && transfer.source_ref_id && transfer.source_ref_key"
          type="primary"
          data-testid="transfer-detail-camera-link"
          @click="openCameraSession"
        >
          <template #icon><IconGlyph name="camera" /></template>
          {{ t('mapTransferViewCamera') }}
        </NButton>
      </footer>
    </div>
  </NModal>
</template>

<style scoped>
.transfer-modal {
  width: min(500px, 94vw);
  border-radius: var(--radius-card);
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  box-shadow: 0 20px 56px rgba(28, 25, 23, 0.16);
  overflow: hidden;
}
.transfer-modal__head {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  padding: 18px 22px 14px;
  border-bottom: 1px solid var(--border-hairline);
}
.transfer-modal__heading {
  display: flex;
  align-items: center;
  flex-wrap: wrap;
  gap: 10px;
}
.transfer-modal__heading h2 {
  margin: 0;
  font-size: 16.5px;
  font-weight: 650;
  color: var(--ink);
}
.transfer-modal__body {
  padding: 18px 22px 20px;
  display: flex;
  flex-direction: column;
  gap: 16px;
}
.route-banner {
  display: flex;
  align-items: center;
  justify-content: center;
  gap: 10px;
  padding: 12px 14px;
  border-radius: 10px;
  background: var(--nav);
  border: 1px solid var(--border-hairline);
}
.route-banner__arrow {
  color: var(--brand-accent);
  display: inline-flex;
  align-items: center;
}
.route-banner :deep(.n-button__content) {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-weight: 600;
}
.transfer-meta-grid {
  display: grid;
  grid-template-columns: repeat(2, minmax(0, 1fr));
  gap: 12px 16px;
  margin: 0;
}
.transfer-meta-grid dt {
  font-size: 11.5px;
  color: var(--text-muted);
  margin-bottom: 3px;
}
.transfer-meta-grid dd {
  margin: 0;
  font-size: 13.5px;
  color: var(--ink);
  overflow-wrap: anywhere;
}
.transfer-modal__foot {
  display: flex;
  flex-wrap: wrap;
  align-items: center;
  justify-content: flex-end;
  gap: 10px;
  padding: 14px 22px;
  border-top: 1px solid var(--border-hairline);
  background: var(--nav);
}
.tabular {
  font-variant-numeric: tabular-nums;
}
@media (max-width: 520px) {
  .transfer-meta-grid {
    grid-template-columns: minmax(0, 1fr);
  }
}
</style>

<script setup lang="ts">
import { ref } from 'vue'
import { NButton, NInput, NInputNumber } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { inputTestAttrs } from '../../components/ui'
import PanelDialog from '../PanelDialog.vue'
import { useAction, useRanch } from '../workspace'
import { pinStyles, type MapPin } from './types'

const props = defineProps<{ pin: MapPin }>()
const emit = defineEmits<{ close: []; saved: [] }>()
const { api, canOperateAssets, canAdminAssets } = useRanch()
const { t } = useI18n()
const { busy, error, run } = useAction()
const draft = ref({ ...props.pin })
const deleting = ref(false)
function save(resolve = false) {
  const { id, zone_id, name, notes, lat, lng, pin_type } = draft.value
  const fields = { name: name.trim(), notes, lat, lng, pin_type }
  void run(async () => {
    if (!id) await api('/map-pins', 'POST', { ...fields, zone_id })
    else if (deleting.value) await api('/map-pins/' + id, 'DELETE')
    else await api('/map-pins/' + id, 'PATCH', { ...fields, status: resolve ? 'RESOLVED' : undefined })
    emit('saved')
  })
}
</script>

<template>
  <PanelDialog :title="t(pin.id ? 'mapPinDetail' : 'mapMark')" :busy="busy" :error="error" @cancel="emit('close')">
    <div class="pin-form" data-testid="pin-form">
      <strong v-if="deleting">{{ t('mapPinConfirm', { name: pin.name }) }}</strong>
      <template v-else>
        <div class="choices">
          <NButton v-for="(style, key) in pinStyles" :key="key" :disabled="!canOperateAssets || busy"
            :type="draft.pin_type === key ? 'primary' : 'default'" :data-testid="'pin-type-' + key"
            :aria-pressed="draft.pin_type === key" @click="draft.pin_type = key">
            {{ style.symbol }} {{ t('mapPin_' + key) }}
          </NButton>
        </div>
        <NInput v-model:value="draft.name" :maxlength="80" :disabled="!canOperateAssets || busy"
          :placeholder="t('mapPinName')" :input-props="inputTestAttrs('pin-name', { 'aria-label': t('mapPinName') })" />
        <NInput v-model:value="draft.notes" type="textarea" :rows="2" :disabled="!canOperateAssets || busy"
          :placeholder="t('notes')" :input-props="inputTestAttrs('pin-notes', { 'aria-label': t('notes') })" />
        <div class="coords">
          <NInputNumber v-for="key in (['lat','lng'] as const)" :key="key" v-model:value="draft[key]"
            :min="key === 'lat' ? -90 : -180" :max="key === 'lat' ? 90 : 180" :show-button="false"
            :disabled="!canOperateAssets || busy" :input-props="inputTestAttrs('pin-' + key, { 'aria-label': t('mapPin_' + key) })">
            <template #prefix>{{ t('mapPin_' + key) }}</template>
          </NInputNumber>
        </div>
      </template>
    </div>
    <template #footer>
      <NButton v-if="pin.id && canAdminAssets" type="error" secondary :disabled="busy" data-testid="pin-delete"
        @click="deleting ? save() : deleting = true">{{ t(deleting ? 'mapPinDeleteNow' : 'mapPinDelete') }}</NButton>
      <NButton v-if="deleting" data-testid="pin-cancel-delete" :disabled="busy" @click="deleting = false">{{ t('cancel') }}</NButton>
      <template v-else-if="canOperateAssets">
        <NButton v-if="pin.id && ['HAZARD','EXCLUSION'].includes(draft.pin_type)" data-testid="pin-resolve"
          :disabled="busy || !draft.name.trim() || draft.lat == null || draft.lng == null" @click="save(true)">{{ t('mapPinResolve') }}</NButton>
        <NButton type="primary" :loading="busy" :disabled="!draft.name.trim() || draft.lat == null || draft.lng == null"
          data-testid="pin-save" @click="save()">{{ t('save') }}</NButton>
      </template>
    </template>
  </PanelDialog>
</template>

<style scoped>
.pin-form { display: grid; gap: 14px; }
.choices { display: flex; flex-wrap: wrap; gap: 6px; }
.coords { display: grid; grid-template-columns: repeat(2, minmax(0, 1fr)); gap: 8px; }
</style>

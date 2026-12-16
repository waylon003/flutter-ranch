<script setup lang="ts">
import { ref } from 'vue'
import { useI18n } from 'vue-i18n'
import { useAdmin, type Binding } from './admin'
import { useAction } from '../ranch/workspace'
import PanelDialog from '../ranch/PanelDialog.vue'

const props = defineProps<{ binding:Binding }>()
const emit = defineEmits<{ cancel:[]; done:[] }>()
const { t } = useI18n()
const { api } = useAdmin()
const { run, busy, error } = useAction()
const reason = ref('')
function save() {
  void run(async () => {
    await api('/devices/'+props.binding.device_id+'/unbind','POST',{reason:reason.value.trim()})
    emit('done')
  })
}
</script>
<template>
  <PanelDialog :title="t('unbind')" :busy="busy" :error="error" danger action="unbind" :disabled="!reason.trim()" @cancel="emit('cancel')" @submit="save">
    <b>{{ binding.ranch_name }} · {{ binding.device_sn }}</b>
    <p>{{ t('unbindHelp') }}</p>
    <div class="fields"><label class="span-all">{{ t('unbindReason') }}<textarea v-model="reason" required maxlength="500" rows="3"></textarea></label></div>
  </PanelDialog>
</template>

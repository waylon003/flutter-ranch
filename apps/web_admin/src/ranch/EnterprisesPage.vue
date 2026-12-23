<script setup lang="ts">
import { computed, onMounted, reactive, ref } from 'vue'
import { useI18n } from 'vue-i18n'
import PageActions from '../PageActions.vue'
import EmptyState from '../EmptyState.vue'
import Choice from '../Choice.vue'
import PanelDialog from './PanelDialog.vue'
import { useAction, useRanch, type Enterprise } from './workspace'

const { t } = useI18n()
const { apiV2, effectivePerms } = useRanch()
const canEdit = computed(() => effectivePerms?.asset.level === 'admin' || effectivePerms?.finance.level === 'admin')
const rows = ref<Enterprise[]>([])
const dialog = ref(false)
const target = ref<Enterprise>()
const form = reactive({ name: '', category: 'SHEEP', unit_basis: 'HEAD', is_active: true })
const categories = ['SHEEP', 'CATTLE', 'CROP', 'FODDER', 'PASTURE', 'OVERHEAD']
const units = ['HEAD', 'DSE', 'HA', 'NONE']
const listAction = useAction()
const saveAction = useAction()

function refresh() {
  void listAction.run(async () => { rows.value = await apiV2('/enterprises') })
}
function open(item?: Enterprise) {
  target.value = item
  Object.assign(form, item ? {
    name: item.name,
    category: item.category,
    unit_basis: item.unit_basis,
    is_active: item.is_active,
  } : { name: '', category: 'SHEEP', unit_basis: 'HEAD', is_active: true })
  dialog.value = true
}
function save() {
  void saveAction.run(async () => {
    const body = { ...form }
    const saved = target.value
      ? await apiV2<Enterprise>('/enterprises/' + target.value.id, 'PATCH', body)
      : await apiV2<Enterprise>('/enterprises', 'POST', body)
    rows.value = [saved, ...rows.value.filter(row => row.id !== saved.id)]
    dialog.value = false
  })
}
onMounted(refresh)
</script>

<template>
  <PageActions :busy="listAction.busy.value || saveAction.busy.value" @refresh="refresh">
    <button v-if="canEdit" class="btn primary" :disabled="saveAction.busy.value" @click="open()">{{ t('enterpriseCreate') }}</button>
  </PageActions>
  <section class="card">
    <p v-if="listAction.error.value" class="alert" role="alert">{{ t(listAction.error.value) }}</p>
    <div class="table-wrap" :aria-busy="listAction.busy.value">
      <table>
        <thead><tr>
          <th>{{ t('enterpriseName') }}</th><th>{{ t('enterpriseCategory') }}</th>
          <th>{{ t('enterpriseUnit') }}</th><th>{{ t('status') }}</th><th v-if="canEdit">{{ t('actions') }}</th>
        </tr></thead>
        <tbody>
          <tr v-for="item in rows" :key="item.id">
            <td><b>{{ item.name }}</b></td>
            <td>{{ t('enterprise_' + item.category) }}</td>
            <td>{{ t('enterprise_unit_' + item.unit_basis) }}</td>
            <td><span class="badge" :class="item.is_active ? 'active' : ''">{{ t(item.is_active ? 'active' : 'inactive') }}</span></td>
            <td v-if="canEdit"><button class="text-btn" @click="open(item)">{{ t('edit') }}</button></td>
          </tr>
        </tbody>
      </table>
    </div>
    <EmptyState v-if="!rows.length" :busy="listAction.busy.value" />
  </section>
  <PanelDialog v-if="dialog" :title="t(target ? 'enterpriseEdit' : 'enterpriseCreate')"
    :busy="saveAction.busy.value" :error="saveAction.error.value" :action="'save'"
    :disabled="!form.name.trim()" @cancel="dialog=false" @submit="save">
    <div class="fields">
      <label class="span-all">{{ t('enterpriseName') }}<input v-model.trim="form.name" class="field" maxlength="80" required></label>
      <label>{{ t('enterpriseCategory') }}<Choice v-model="form.category" :items="categories" prefix="enterprise_" /></label>
      <label>{{ t('enterpriseUnit') }}<Choice v-model="form.unit_basis" :items="units" prefix="enterprise_unit_" /></label>
      <label class="span-all"><input v-model="form.is_active" type="checkbox"> {{ t('active') }}</label>
    </div>
  </PanelDialog>
</template>

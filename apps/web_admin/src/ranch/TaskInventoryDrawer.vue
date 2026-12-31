<script setup lang="ts">
import { computed, reactive } from 'vue'
import { NDatePicker, NForm, NFormItem, NInput, NInputNumber, NSelect } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { changeInventoryCategory, inventoryCategories as categories, inventoryUnits, type InventoryCategory, filterPreset, selectOptions } from './formPresets'
import Choice from '../Choice.vue'
import { MFormDrawer, inputTestAttrs } from '../components/ui'
import { datePickerFormat } from './date'
import { errorKey, useAction, useRanch } from './workspace'

export interface InventoryItem {
  id: string
  name: string
  batch_no: string | null
  remaining_qty: number
  unit: string
  is_active: boolean
}

const emit = defineEmits<{ cancel: []; created: [item: InventoryItem] }>()
const { t, locale } = useI18n()
const { api, canAdminAssets, canReadFinance, canSeeFinanceSensitive } = useRanch()
const canEditCost = canReadFinance && canSeeFinanceSensitive
const { busy, error, run } = useAction(err => {
  const key = errorKey(err)
  return key === 'loadError' || key === 'invalid' ? 'taskQuickInventoryError' : key
})
const form = reactive({
  category: 'LIVESTOCK_TREATMENT' as InventoryCategory,
  name: '',
  batch_no: '',
  expiry_date: null as string | null,
  unit: inventoryUnits.LIVESTOCK_TREATMENT[0] as string,
  remaining_qty: null as number | null,
  meat_whp_days: 0 as number | null,
  esi_days: 0 as number | null,
  cost_per_unit: null as number | null,
})
const disabled = computed(() =>
  !form.name.trim() || !form.unit.trim() || form.unit.length > 16 || (form.remaining_qty ?? 0) <= 0 ||
  (form.cost_per_unit ?? 0) < 0 || (form.meat_whp_days ?? 0) < 0 || (form.esi_days ?? 0) < 0,
)

function save() {
  if (!canAdminAssets || disabled.value) return
  void run(async () => {
    const item = await api<InventoryItem>('/inventories', 'POST', {
      category: form.category,
      name: form.name.trim(),
      batch_no: form.batch_no.trim() || null,
      expiry_date: form.expiry_date,
      unit: form.unit.trim(),
      remaining_qty: form.remaining_qty,
      meat_whp_days: form.meat_whp_days ?? 0,
      esi_days: form.esi_days ?? 0,
      ...(canEditCost && form.cost_per_unit !== null ? { cost_per_unit: form.cost_per_unit } : {}),
    })
    emit('created', item)
  })
}
</script>

<template>
  <MFormDrawer
    show
    :title="t('taskQuickInventory')"
    :subtitle="t('taskQuickInventoryHint')"
    :busy="busy"
    :error="error"
    :disabled="disabled"
    action="save"
    submit-test-id="task-quick-inventory-submit-btn"
    cancel-test-id="task-quick-inventory-cancel-btn"
    close-test-id="task-quick-inventory-close-btn"
    @cancel="emit('cancel')"
    @submit="save"
  >
    <NForm label-placement="top" :show-feedback="false" :disabled="busy" class="m-form-grid"
      data-testid="task-quick-inventory-form" @submit.prevent="save">
      <NFormItem :label="t('taskQuickInventoryCategory')" required>
        <Choice
          :model-value="form.category"
          :items="categories"
          prefix="invCategory_"
          data-testid="task-quick-inventory-category-select"
          @update:model-value="changeInventoryCategory(form, $event)"
        />
      </NFormItem>
      <NFormItem :label="t('invNameLabel')" required>
        <NInput v-model:value="form.name" :maxlength="120"
          :input-props="inputTestAttrs('task-quick-inventory-name-input', { required: true })" />
      </NFormItem>
      <NFormItem :label="t('invBatchNo')">
        <NInput v-model:value="form.batch_no" :maxlength="64"
          :input-props="inputTestAttrs('task-quick-inventory-batch-input')" />
      </NFormItem>
      <NFormItem :label="t('invExpiryDate')">
        <NDatePicker v-model:formatted-value="form.expiry_date" type="date" value-format="yyyy-MM-dd"
          :format="datePickerFormat(locale)" clearable data-testid="task-quick-inventory-expiry-input" />
      </NFormItem>
      <NFormItem :label="t('taskQuickInventoryQty')" required>
        <NInputNumber v-model:value="form.remaining_qty" :min="0" :show-button="false" :precision="4"
          :input-props="inputTestAttrs('task-quick-inventory-qty-input', { required: true })" />
      </NFormItem>
      <NFormItem :label="t('invUnit')" required>
        <NSelect
          :value="form.unit || null"
          filterable tag
          :filter="filterPreset"
          :options="selectOptions(inventoryUnits[form.category], locale)"
          :placeholder="t('invUnitPlaceholder')"
          data-testid="task-quick-inventory-unit-select"
          :node-props="option => ({ 'data-testid': 'task-quick-inventory-unit-option-' + option.value })"
          :input-props="inputTestAttrs('task-quick-inventory-unit-input', { maxlength: 16, 'aria-label': t('invUnit'), 'aria-required': true, required: !form.unit })"
          @update:value="value => { form.unit = value ?? '' }"
        />
      </NFormItem>
      <NFormItem :label="t('invMeatWhpDays')">
        <NInputNumber v-model:value="form.meat_whp_days" :show-button="false" :precision="0" :min="0"
          :input-props="inputTestAttrs('task-quick-inventory-whp-input')" />
      </NFormItem>
      <NFormItem :label="t('invEsiDays')">
        <NInputNumber v-model:value="form.esi_days" :show-button="false" :precision="0" :min="0"
          :input-props="inputTestAttrs('task-quick-inventory-esi-input')" />
      </NFormItem>
      <NFormItem v-if="canEditCost" :label="t('invCostPerUnit')">
        <NInputNumber v-model:value="form.cost_per_unit" :min="0" :show-button="false" :step="0.01"
          :input-props="inputTestAttrs('task-quick-inventory-cost-input')" />
      </NFormItem>
    </NForm>
  </MFormDrawer>
</template>

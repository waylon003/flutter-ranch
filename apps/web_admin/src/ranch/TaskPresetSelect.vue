<script setup lang="ts">
import { computed } from 'vue'
import { NSelect } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { inputTestAttrs } from '../components/ui'
import { filterPreset, selectOptions, taskUnits } from './formPresets'
import { taskTemplates } from './taskTemplates'

const props = defineProps<{ field: 'activity' | 'unit'; testId: string }>()
const value = defineModel<string | null>({ required: true })
const { t, locale } = useI18n()
const activity = computed(() => props.field === 'activity')
const options = computed(() => activity.value
  ? taskTemplates.map(item => ({ label: t(item.titleKey), value: item.activity_code }))
  : selectOptions(taskUnits, locale.value))
</script>

<template>
  <NSelect
    :value="value || null"
    filterable tag clearable
    :filter="filterPreset"
    :options="options"
    :data-testid="testId + '-select'"
    :node-props="option => ({ 'data-testid': testId + '-option-' + option.value })"
    :input-props="inputTestAttrs(testId + '-input', { maxlength: activity ? 40 : 16, 'aria-label': t(activity ? 'taskActivityCode' : 'quantityUnit') })"
    @update:value="next => { value = next ?? '' }"
  />
</template>

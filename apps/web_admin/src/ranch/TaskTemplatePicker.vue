<script setup lang="ts">
import { NButton, NFormItem } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { taskTemplates, type TaskTemplate } from './taskTemplates'

const emit = defineEmits<{ apply: [template: TaskTemplate] }>()
const { t } = useI18n()
</script>

<template>
  <NFormItem class="span-all" :label="t('taskTemplates')">
    <div class="template-options" data-testid="task-templates">
      <NButton
        v-for="item in taskTemplates"
        :key="item.activity_code"
        size="small"
        :data-testid="'task-template-' + item.activity_code"
        @click="emit('apply', item)"
      >
        {{ t(item.titleKey) }}
      </NButton>
    </div>
  </NFormItem>
</template>

<style scoped>
.template-options {
  display: flex;
  flex-wrap: wrap;
  gap: 8px;
}
</style>

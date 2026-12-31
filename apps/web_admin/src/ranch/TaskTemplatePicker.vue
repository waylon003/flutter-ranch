<script setup lang="ts">
import { onMounted, ref } from 'vue'
import { NButton, NCheckbox, NFormItem, NInput, NModal, useMessage } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import Choice from '../Choice.vue'
import { inputTestAttrs } from '../components/ui'
import { taskCategories, taskTemplates, type RanchTemplate, type TaskDraft, type TaskTemplate } from './taskTemplates'
import TaskPresetSelect from './TaskPresetSelect.vue'
import { useAction, useRanch } from './workspace'

const props = defineProps<{ draft: TaskDraft }>()
const emit = defineEmits<{ apply: [template: TaskTemplate | RanchTemplate] }>()
const { t } = useI18n()
const { api, canAdminTasks } = useRanch()
const toast = useMessage()
const path = '/task-templates'
const templates = ref<RanchTemplate[]>([])
const { busy, error, run } = useAction()
const modal = ref<'taskTemplateSave' | 'taskTemplateManage' | 'taskTemplateEdit' | 'taskTemplateDelete'>()
const edit = ref<RanchTemplate>()
const name = ref('')

onMounted(() => run(async () => {
  templates.value = await api<RanchTemplate[]>(path)
}))

function open(mode: NonNullable<typeof modal.value>, item?: RanchTemplate) {
  error.value = ''
  edit.value = item ? { ...item } : undefined
  name.value = (item?.name ?? props.draft.title).trim().slice(0, 80)
  modal.value = mode
}

function close() {
  error.value = ''
  if (edit.value && templates.value.length) open('taskTemplateManage')
  else modal.value = undefined
}

function submit() {
  void run(async () => {
    const item = edit.value
    if (item && modal.value === 'taskTemplateDelete') {
      await api(path + '/' + item.id, 'DELETE')
      templates.value = templates.value.filter(row => row.id !== item.id)
    } else {
      const source = item ?? props.draft
      const body = {
        name: name.value.trim(),
        title: source.title.trim(),
        task_category: source.task_category,
        activity_code: source.activity_code?.trim() || null,
        default_target_type: item ? item.default_target_type : props.draft.target_type,
        default_qty_unit: (item ? item.default_qty_unit : props.draft.qty_unit)?.trim() || null,
        weather_sensitive: source.weather_sensitive,
        notes: source.notes,
      }
      if (item) {
        const saved = await api<RanchTemplate>(path + '/' + item.id, 'PATCH', body)
        templates.value = templates.value.map(row => row.id === saved.id ? saved : row)
      } else {
        const saved = await api<RanchTemplate>(path, 'POST', body)
        templates.value.unshift(saved)
      }
      toast.success(t('saved'))
    }
    close()
  })
}
</script>

<template>
  <section class="span-all templates" data-testid="task-templates">
    <div class="template-options">
      <strong>{{ t('taskTemplates') }}</strong>
      <NButton v-if="canAdminTasks" size="small" secondary type="primary" data-testid="task-template-save-btn"
        :disabled="busy || !draft.title.trim()" @click="open('taskTemplateSave')">
        {{ t('taskTemplateSave') }}
      </NButton>
      <NButton v-if="canAdminTasks && templates.length" size="small" text data-testid="task-template-manage-btn"
        @click="open('taskTemplateManage')">{{ t('taskTemplateManage') }}</NButton>
    </div>
    <p v-if="error && !modal" role="alert" class="alert">{{ t(error) }}</p>
    <template v-if="templates.length">
      <small>{{ t('taskTemplatesCustom') }}</small>
      <div class="template-options custom-templates">
        <NButton v-for="item in templates" :key="item.id" size="small"
          :data-testid="'task-template-custom-' + item.id" @click="emit('apply', item)">
          <span class="template-name" :title="item.name">{{ item.name }}</span>
        </NButton>
      </div>
    </template>
    <small>{{ t('taskTemplatesBuiltIn') }}</small>
    <div class="template-options">
      <NButton v-for="item in taskTemplates" :key="item.activity_code" size="small"
        :data-testid="'task-template-' + item.activity_code" @click="emit('apply', item)">
        {{ t(item.titleKey) }}
      </NButton>
    </div>
  </section>

  <NModal v-if="modal" :show="true" preset="card" :title="t(modal)" :closable="false"
    :mask-closable="false" :close-on-esc="!busy" style="width: min(520px, 94vw)"
    data-testid="task-template-modal" @esc="close">
    <div class="templates template-body">
      <template v-if="modal === 'taskTemplateManage'">
        <div v-for="item in templates" :key="item.id" class="template-options" :data-testid="'task-template-row-' + item.id">
          <span class="template-name" :title="item.name">{{ item.name }}</span>
          <NButton size="small" :data-testid="'task-template-edit-' + item.id" @click="open('taskTemplateEdit', item)">{{ t('edit') }}</NButton>
          <NButton size="small" type="error" text :data-testid="'task-template-delete-' + item.id" @click="open('taskTemplateDelete', item)">{{ t('remove') }}</NButton>
        </div>
      </template>
      <strong v-else-if="modal === 'taskTemplateDelete'">{{ name }}</strong>
      <template v-else>
        <NFormItem :label="t('taskTemplateName')" label-placement="top" :show-feedback="false" required>
          <NInput v-model:value="name" :maxlength="80" :input-props="inputTestAttrs('task-template-name-input')" />
        </NFormItem>
        <div v-if="edit" class="m-form-grid">
          <NFormItem :label="t('taskTitle')" class="span-all" required>
            <NInput v-model:value="edit.title" :maxlength="160" :input-props="inputTestAttrs('task-template-title-input')" />
          </NFormItem>
          <NFormItem :label="t('taskCategory')">
            <Choice v-model="edit.task_category" :items="taskCategories" prefix="taskCategory_" data-testid="task-template-category-select" />
          </NFormItem>
          <NFormItem :label="t('taskActivityCode')">
            <TaskPresetSelect v-model="edit.activity_code" field="activity" test-id="task-template-activity" />
          </NFormItem>
          <NFormItem :label="t('taskTargetType')">
            <Choice v-model="edit.default_target_type" :items="['ZONE','FLOCK','FIXED_ASSET','DEVICE','NONE']" prefix="taskTargetType_" data-testid="task-template-target-select" />
          </NFormItem>
          <NFormItem :label="t('quantityUnit')">
            <TaskPresetSelect v-model="edit.default_qty_unit" field="unit" test-id="task-template-unit" />
          </NFormItem>
          <NCheckbox v-model:checked="edit.weather_sensitive" class="span-all" data-testid="task-template-weather-checkbox">{{ t('taskWeatherSensitive') }}</NCheckbox>
          <NFormItem :label="t('notes')" class="span-all">
            <NInput v-model:value="edit.notes" type="textarea" :input-props="inputTestAttrs('task-template-notes-input')" />
          </NFormItem>
        </div>
      </template>
      <p v-if="error" role="alert" class="alert">{{ t(error) }}</p>
    </div>
    <template #footer>
      <div class="template-options template-actions">
        <NButton :disabled="busy" data-testid="task-template-cancel-btn" @click="close">{{ t(modal === 'taskTemplateManage' ? 'close' : 'cancel') }}</NButton>
        <NButton v-if="modal !== 'taskTemplateManage'" :type="modal === 'taskTemplateDelete' ? 'error' : 'primary'"
          :loading="busy" :disabled="!name.trim() || (edit && !edit.title.trim())" data-testid="task-template-submit-btn" @click="submit">
          {{ t(modal === 'taskTemplateDelete' ? 'remove' : 'save') }}
        </NButton>
      </div>
    </template>
  </NModal>
</template>

<style scoped>
.templates { display: grid; gap: 8px; min-width: 0; }
.templates small { color: var(--text-secondary); }
.template-options { display: flex; align-items: center; flex-wrap: wrap; gap: 8px; min-width: 0; }
.custom-templates { max-height: 136px; overflow-y: auto; }
.template-name { flex: 1; max-width: min(300px, 64vw); overflow: hidden; text-overflow: ellipsis; white-space: nowrap; }
.template-body { max-height: 65vh; overflow: auto; overflow-wrap: anywhere; }
.template-actions { justify-content: flex-end; }
</style>

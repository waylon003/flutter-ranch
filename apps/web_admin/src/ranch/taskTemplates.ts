export const taskCategories = ['LIVESTOCK', 'PADDOCK', 'MAINTENANCE', 'GENERAL'] as const
export type TaskTargetType = 'ZONE' | 'FLOCK' | 'FIXED_ASSET' | 'DEVICE' | 'NONE'

interface TemplateDefaults {
  task_category: typeof taskCategories[number]
  activity_code: string
  defaultTargetType: Exclude<TaskTargetType, 'NONE'>
  weather_sensitive: boolean
}

export const taskTemplates = ([
  { task_category: 'LIVESTOCK', activity_code: 'DRENCHING', defaultTargetType: 'FLOCK', weather_sensitive: false },
  { task_category: 'LIVESTOCK', activity_code: 'SHEARING', defaultTargetType: 'FLOCK', weather_sensitive: true },
  { task_category: 'LIVESTOCK', activity_code: 'VACCINATION', defaultTargetType: 'FLOCK', weather_sensitive: false },
  { task_category: 'LIVESTOCK', activity_code: 'ROTATIONAL_MOVE', defaultTargetType: 'FLOCK', weather_sensitive: false },
  { task_category: 'LIVESTOCK', activity_code: 'FEEDING', defaultTargetType: 'FLOCK', weather_sensitive: false },
  { task_category: 'PADDOCK', activity_code: 'SPRAY_FERTILISE', defaultTargetType: 'ZONE', weather_sensitive: true },
  { task_category: 'MAINTENANCE', activity_code: 'FENCE_WATER_REPAIR', defaultTargetType: 'FIXED_ASSET', weather_sensitive: false },
  { task_category: 'MAINTENANCE', activity_code: 'DEVICE_CHECK', defaultTargetType: 'DEVICE', weather_sensitive: false },
  { task_category: 'GENERAL', activity_code: 'ROUTINE_CHECK', defaultTargetType: 'ZONE', weather_sensitive: false },
] satisfies TemplateDefaults[]).map(item => ({
  ...item,
  titleKey: 'taskTemplateTitle_' + item.activity_code,
  notesKey: 'taskTemplateNotes_' + item.activity_code,
}))

export type TaskTemplate = typeof taskTemplates[number]

interface TaskDraft {
  title: string
  task_category: string
  activity_code: string
  weather_sensitive: boolean
  notes: string
  target_type: TaskTargetType
  target_id: string | null
}

export function applyTaskTemplate(
  form: TaskDraft,
  template: TaskTemplate,
  t: (key: string) => string,
  context: 'tasks' | 'zone',
) {
  form.title = t(template.titleKey)
  form.task_category = template.task_category
  form.activity_code = template.activity_code
  form.weather_sensitive = template.weather_sensitive
  form.notes = t(template.notesKey)
  // 分区派单保留当前分区或手动选定的羊群。
  if (context === 'tasks' && form.target_type !== template.defaultTargetType) {
    form.target_type = template.defaultTargetType
    form.target_id = null
  }
}

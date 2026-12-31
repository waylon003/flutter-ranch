import assert from 'node:assert/strict'
import test from 'node:test'
import { applyTaskTemplate, taskTemplates } from '../taskTemplates.ts'
import { ranchEn, ranchZh } from '../translations.ts'

const expected = [
  ['DRENCHING', 'LIVESTOCK', 'FLOCK', false],
  ['SHEARING', 'LIVESTOCK', 'FLOCK', true],
  ['VACCINATION', 'LIVESTOCK', 'FLOCK', false],
  ['ROTATIONAL_MOVE', 'LIVESTOCK', 'FLOCK', false],
  ['FEEDING', 'LIVESTOCK', 'FLOCK', false],
  ['SPRAY_FERTILISE', 'PADDOCK', 'ZONE', true],
  ['FENCE_WATER_REPAIR', 'MAINTENANCE', 'FIXED_ASSET', false],
  ['DEVICE_CHECK', 'MAINTENANCE', 'DEVICE', false],
  ['ROUTINE_CHECK', 'GENERAL', 'ZONE', false],
]

test('九个模板按当前语言预填任务字段，保留指派人和计划日期', () => {
  assert.equal(taskTemplates.length, expected.length)
  for (const labels of [ranchZh, ranchEn]) {
    for (const [code, category, target, weather] of expected) {
      const template = taskTemplates.find(item => item.activity_code === code)
      const form = { target_type: 'NONE', target_id: null, assignee_user_id: 'user', planned_date: '2027-01-15' }
      applyTaskTemplate(form, template, key => labels[key], 'tasks')
      assert.ok(form.title.trim() && form.notes.trim())
      assert.deepEqual(form, {
        title: labels[template.titleKey], notes: labels[template.notesKey],
        task_category: category, activity_code: code, weather_sensitive: weather,
        target_type: target, target_id: null, assignee_user_id: 'user', planned_date: '2027-01-15',
      })
    }
  }
})

test('补饲模板中英文标题和执行要点与 App 一致', () => {
  assert.equal(ranchZh.taskTemplateTitle_FEEDING, '补饲 / 投料')
  assert.equal(ranchEn.taskTemplateTitle_FEEDING, 'Supplementary Feeding')
  assert.equal(ranchZh.taskTemplateNotes_FEEDING, '核对草料和精料投喂量，检查补饲槽，登记饲料领用量。')
  assert.equal(ranchEn.taskTemplateNotes_FEEDING, 'Check forage and concentrate quantities, inspect feed troughs and record feed issued from stock.')
})

test('新建时同类目标可复用，跨类型切换清空旧 ID，切回不会恢复旧 ID', () => {
  const form = { target_type: 'FLOCK', target_id: 'ewes' }
  const apply = code => applyTaskTemplate(form, taskTemplates.find(item => item.activity_code === code), key => ranchZh[key], 'tasks')
  apply('SHEARING')
  form.title = '手动修改'
  apply('DRENCHING')
  assert.equal(form.target_id, 'ewes')
  assert.equal(form.title, '驱虫 / 药浴')
  assert.equal(form.weather_sensitive, false)
  apply('SPRAY_FERTILISE')
  assert.equal(form.target_id, null)
  form.target_id = 'north'
  apply('DRENCHING')
  assert.equal(form.target_type, 'FLOCK')
  assert.equal(form.target_id, null)
})

test('分区快捷派单反复套用任意模板均保留当前分区或手选畜群', () => {
  for (const [type, id] of [['ZONE', 'north'], ['FLOCK', 'ewes']]) {
    const form = { target_type: type, target_id: id }
    for (const template of taskTemplates) {
      applyTaskTemplate(form, template, key => ranchEn[key], 'zone')
      assert.equal(form.target_type, type)
      assert.equal(form.target_id, id)
      assert.equal(form.activity_code, template.activity_code)
      assert.equal(form.notes, ranchEn[template.notesKey])
    }
  }
})

test('牧场模板保留手工标题和备注，普通任务跨类型清空目标，分区派单保留目标', () => {
  const template = { id: 't', title: 'Check', notes: 'North', task_category: 'GENERAL', activity_code: null,
    default_target_type: 'DEVICE', default_qty_unit: 'hr', weather_sensitive: true }
  for (const context of ['zone','tasks']) {
    const draft = { target_type: 'ZONE', target_id: 'north', qty_unit: 'ha' }
    applyTaskTemplate(draft, template, key => ranchZh[key], context)
    assert.deepEqual(draft, { title: 'Check', notes: 'North', task_category: 'GENERAL', weather_sensitive: true,
      activity_code: '', qty_unit: 'hr', target_type: context === 'tasks' ? 'DEVICE' : 'ZONE',
      target_id: context === 'tasks' ? null : 'north' })
  }
})

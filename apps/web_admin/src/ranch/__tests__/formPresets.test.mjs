import assert from 'node:assert/strict'
import test from 'node:test'
import { assetSubTypes, breeds, changeInventoryCategory, inventoryUnits, livestockClasses, selectOptions, taskUnits, filterPreset } from '../formPresets.ts'

test('三类农资预设按首项默认，保留选定值及自定义单位', () => {
  assert.deepEqual(inventoryUnits, {
    LIVESTOCK_TREATMENT: ['mL', 'L', 'dose', 'g'],
    FEED: ['kg', 't', 'bale', 'bag', 'block'],
    PADDOCK_INPUT: ['L', 'mL', 'kg', 't', 'bag'],
  })
  for (const [category, [previous, selected]] of Object.entries(inventoryUnits)) {
    for (const [next, [expected]] of Object.entries(inventoryUnits)) {
      if (next === category) continue
      for (const unit of ['', previous, selected, 'carton']) {
        const form = { category, unit }
        changeInventoryCategory(form, next)
        assert.deepEqual(form, { category: next, unit: !unit || unit === previous ? expected : unit })
      }
    }
  }
})

test('任务单位、牛羊品种和畜群类别、五种资产组预设', () => {
  assert.deepEqual(taskUnits, ['head', 'ha', 'mL', 'L', 'kg', 't', 'hr', 'm'])
  assert.deepEqual(breeds.SHEEP, ['Merino', 'Poll Dorset', 'Dorper', 'Suffolk', 'Border Leicester', 'White Suffolk', 'Crossbred'])
  assert.deepEqual(breeds.CATTLE, ['Angus', 'Hereford', 'Charolais', 'Wagyu', 'Brahman', 'Shorthorn', 'Crossbred'])
  assert.deepEqual(livestockClasses.SHEEP, ['Ewes', 'Rams', 'Wethers', 'Lambs', 'Hoggets', 'Maiden Ewes'])
  assert.deepEqual(livestockClasses.CATTLE, ['Cows', 'Bulls', 'Steers', 'Heifers', 'Calves', 'Weaners'])
  for (const group of ['BUILDING', 'VEHICLE', 'STRUCTURE', 'PLANT', 'EQUIPMENT']) assert.ok(assetSubTypes[group].length)
})

test('预设只翻译显示标签，中文可按原值检索，符号和自定义值保持原样', () => {
  const values = ['Merino','Ewes','Weaners','Ute','EID reader','bale','bag','block','dose','head','hr','kg','ha','Box']
  const options = selectOptions(values, 'zh-CN')
  assert.deepEqual(options.map(item => item.value), values)
  assert.deepEqual(options.map(item => item.label), ['美利奴','母羊','断奶犊牛','皮卡（Ute）','电子耳标读卡器',
    'bale（捆）','bag（袋）','block（舔砖）','dose（剂）','head（头）','hr（小时）','kg','ha','Box'])
  assert.deepEqual(selectOptions(values, 'en-AU').map(item => item.label), values)
  assert.ok(filterPreset('merino',options[0]) && filterPreset('美利',options[0]))
})

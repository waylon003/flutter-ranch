export const inventoryUnits = {
  LIVESTOCK_TREATMENT: ['mL', 'L', 'dose', 'g'],
  FEED: ['kg', 't', 'bale', 'bag', 'block'],
  PADDOCK_INPUT: ['L', 'mL', 'kg', 't', 'bag'],
} as const

export type InventoryCategory = keyof typeof inventoryUnits
export const inventoryCategories = Object.keys(inventoryUnits) as InventoryCategory[]

// 只响应用户切换，编辑回填时保留记录中原有的单位。
export function changeInventoryCategory(form: { category: InventoryCategory; unit: string }, next: string) {
  const category = inventoryCategories.find(item => item === next)
  if (!category || category === form.category) return
  const current = form.unit.trim()
  if (!current || current === inventoryUnits[form.category][0]) form.unit = inventoryUnits[category][0]
  form.category = category
}

export const taskUnits = ['head', 'ha', 'mL', 'L', 'kg', 't', 'hr', 'm']

export const breeds: Record<string, string[]> = {
  SHEEP: ['Merino', 'Poll Dorset', 'Dorper', 'Suffolk', 'Border Leicester', 'White Suffolk', 'Crossbred'],
  CATTLE: ['Angus', 'Hereford', 'Charolais', 'Wagyu', 'Brahman', 'Shorthorn', 'Crossbred'],
}

export const livestockClasses: Record<string, string[]> = {
  SHEEP: ['Ewes', 'Rams', 'Wethers', 'Lambs', 'Hoggets', 'Maiden Ewes'],
  CATTLE: ['Cows', 'Bulls', 'Steers', 'Heifers', 'Calves', 'Weaners'],
}

export const assetSubTypes: Record<string, string[]> = {
  BUILDING: ['Woolshed', 'Hay shed', 'Machinery shed', 'Homestead', 'Workshop'],
  VEHICLE: ['Ute', 'Truck', 'ATV', 'Side-by-side', 'Trailer'],
  STRUCTURE: ['Fence', 'Gate', 'Stockyards', 'Water tank', 'Trough'],
  PLANT: ['Tractor', 'Harvester', 'Baler', 'Seeder', 'Sprayer'],
  EQUIPMENT: ['Water pump', 'Generator', 'Shearing handpiece', 'Weigh scales', 'EID reader'],
}

const presetZh: Record<string, string> = {
  Merino: '美利奴', 'Poll Dorset': '无角多赛特', Dorper: '杜泊', Suffolk: '萨福克',
  'Border Leicester': '边区莱斯特', 'White Suffolk': '白萨福克', Crossbred: '杂交种',
  Angus: '安格斯', Hereford: '海福特', Charolais: '夏洛莱', Wagyu: '和牛', Brahman: '婆罗门', Shorthorn: '短角牛',
  Ewes: '母羊', Rams: '公羊', Wethers: '羯羊', Lambs: '羔羊', Hoggets: '育成羊', 'Maiden Ewes': '未产母羊',
  Cows: '母牛', Bulls: '公牛', Steers: '阉牛', Heifers: '育成母牛', Calves: '犊牛', Weaners: '断奶犊牛',
  Woolshed: '剪毛棚', 'Hay shed': '干草棚', 'Machinery shed': '农机棚', Homestead: '牧场住宅', Workshop: '维修车间',
  Ute: '皮卡（Ute）', Truck: '卡车', ATV: '全地形车（ATV）', 'Side-by-side': '并排座全地形车', Trailer: '拖车',
  Fence: '围栏', Gate: '牧场门', Stockyards: '分群栏', 'Water tank': '储水罐', Trough: '饮水槽',
  Tractor: '拖拉机', Harvester: '收割机', Baler: '打捆机', Seeder: '播种机', Sprayer: '喷雾机',
  'Water pump': '水泵', Generator: '发电机', 'Shearing handpiece': '剪毛机手柄', 'Weigh scales': '牲畜秤', 'EID reader': '电子耳标读卡器',
  dose: 'dose（剂）', bale: 'bale（捆）', bag: 'bag（袋）', block: 'block（舔砖）', head: 'head（头）', hr: 'hr（小时）',
}

export function presetLabel(value: string, locale: string, values: readonly string[] = []) {
  return locale.startsWith('zh') && values.includes(value) ? presetZh[value] ?? value : value
}

export function selectOptions(values: readonly string[] = [], locale: string) {
  return values.map(value => ({ label: presetLabel(value, locale, values), value }))
}

// 中文标签仍允许按英文原值检索，避免 tag 模式把已有预设当作新标签。
export function filterPreset(pattern: string, option: { label?: unknown; value?: unknown }) {
  const term = pattern.toLowerCase()
  return [option.label, option.value].some(text => typeof text === 'string' && text.toLowerCase().includes(term))
}

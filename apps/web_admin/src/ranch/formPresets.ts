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

export function selectOptions(values: readonly string[] = []) {
  return values.map(value => ({ label: value, value }))
}

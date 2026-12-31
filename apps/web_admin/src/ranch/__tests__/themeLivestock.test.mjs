import assert from 'node:assert/strict'
import test from 'node:test'
import { useThemeMode } from '../../styles/themeMode.ts'
import { createThemeOverrides } from '../../styles/theme.ts'
import { ranchEn, ranchZh } from '../translations.ts'

test('通用畜群、调群和计数文案不限定畜种，保留绵羊类别与测毛术语', () => {
  for (const [key, label] of Object.entries(ranchZh)) {
    if (!['rams', 'wethers', 'lambs'].includes(key)) assert.doesNotMatch(label, /羊群|羊只|数羊|\} 只/, key)
  }
  assert.deepEqual([ranchZh.rams, ranchZh.wethers, ranchZh.lambs, ranchZh.recordsList],
    ['种公羊群', '阉羊群', '羔羊群', '单羊记录'])
  for (const key of ['taggedSheep', 'matchesSheep', 'noTags', 'deactivationHint', 'restoreHint', 'bulkMove', 'changeFlock']) {
    assert.match(ranchEn[key], /livestock/, key)
    assert.doesNotMatch(ranchEn[key], /sheep/i, key)
  }
  assert.equal(ranchEn.overviewWithholding, 'Mobs in withholding')
  assert.equal(ranchZh.mapCameraVerified, 'AI 计数实测')
  assert.match(ranchZh.mapLiveSyncCameraTransfer, /^AI 计数转场已同步/)
})

function luminance(hex) {
  const [r, g, b] = hex.slice(1).match(/../g).map(pair => {
    const c = parseInt(pair, 16) / 255
    return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4
  })
  return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

test('两种外观下自定义色主按钮正常、悬停、按下、聚焦的文字对比度均达到 4.5:1', () => {
  const state = useThemeMode()
  for (const mode of ['light', 'dark']) {
    state.setThemeMode(mode)
    for (const color of ['#000000', '#ffffff', '#777777', '#00FF00', '#FFFF00', '#1122EF', '#CC0066']) {
      state.setCustomColor(color)
      const { common, Button } = createThemeOverrides(state.theme.value)
      assert.equal(common.primaryColor, color.toUpperCase())
      for (const suffix of ['', 'Hover', 'Pressed', 'Focus']) {
        const bg = luminance(common['primaryColor' + (suffix === 'Focus' ? 'Hover' : suffix)])
        const fg = luminance(Button['textColor' + suffix + 'Primary'])
        assert.ok((Math.max(bg, fg) + 0.05) / (Math.min(bg, fg) + 0.05) >= 4.5, color + suffix)
      }
    }
  }
  state.setCustomColor('invalid')
  assert.equal(state.customColor.value, null)
  state.resetTheme()
  assert.ok(state.isDefaultTheme.value)
})

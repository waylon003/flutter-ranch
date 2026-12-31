import { computed, ref, watchEffect } from 'vue'
import { useOsTheme } from 'naive-ui'

export type ThemeMode = 'dark' | 'light' | 'system'
export type AccentPreset = 'orange' | 'emerald' | 'blue' | 'amber'
export type ResolvedTheme = 'dark' | 'light'

export const THEME_MODE_KEY = 'moxton.theme.mode'
export const THEME_ACCENT_KEY = 'moxton.theme.accent'
export const DEFAULT_THEME_MODE: ThemeMode = 'dark'
export const DEFAULT_ACCENT_PRESET: AccentPreset = 'orange'

export interface AccentPalette {
  swatch: string
  button: string
  darkHover: string
  darkPressed: string
  lightHover: string
  lightPressed: string
  darkText: string
  lightText: string
  darkSoft: string
  lightSoft: string
  darkBorder: string
  lightBorder: string
  focusDark: string
  focusLight: string
}

export interface AccentSpec extends AccentPalette {
  id: AccentPreset
}

export const ACCENT_SPECS: Record<AccentPreset, AccentSpec> = {
  orange: {
    id: 'orange',
    swatch: '#F97316',
    button: '#EA580C',
    darkHover: '#F97316',
    darkPressed: '#C2410C',
    lightHover: '#C2410C',
    lightPressed: '#9A3412',
    darkText: '#FB923C',
    lightText: '#C2410C',
    darkSoft: 'rgba(249, 115, 22, 0.14)',
    lightSoft: '#FFF7ED',
    darkBorder: 'rgba(249, 115, 22, 0.30)',
    lightBorder: '#FED7AA',
    focusDark: '0 0 0 2px rgba(249, 115, 22, 0.34)',
    focusLight: '0 0 0 2px rgba(234, 88, 12, 0.24)',
  },
  emerald: {
    id: 'emerald',
    swatch: '#10B981',
    button: '#059669',
    darkHover: '#10B981',
    darkPressed: '#047857',
    lightHover: '#047857',
    lightPressed: '#065F46',
    darkText: '#34D399',
    lightText: '#047857',
    darkSoft: 'rgba(16, 185, 129, 0.14)',
    lightSoft: '#ECFDF5',
    darkBorder: 'rgba(16, 185, 129, 0.30)',
    lightBorder: '#A7F3D0',
    focusDark: '0 0 0 2px rgba(16, 185, 129, 0.34)',
    focusLight: '0 0 0 2px rgba(5, 150, 105, 0.24)',
  },
  blue: {
    id: 'blue',
    swatch: '#3B82F6',
    button: '#2563EB',
    darkHover: '#3B82F6',
    darkPressed: '#1D4ED8',
    lightHover: '#1D4ED8',
    lightPressed: '#1E40AF',
    darkText: '#60A5FA',
    lightText: '#1D4ED8',
    darkSoft: 'rgba(59, 130, 246, 0.15)',
    lightSoft: '#EFF6FF',
    darkBorder: 'rgba(59, 130, 246, 0.32)',
    lightBorder: '#BFDBFE',
    focusDark: '0 0 0 2px rgba(59, 130, 246, 0.34)',
    focusLight: '0 0 0 2px rgba(37, 99, 235, 0.24)',
  },
  amber: {
    id: 'amber',
    swatch: '#F59E0B',
    button: '#D97706',
    darkHover: '#F59E0B',
    darkPressed: '#B45309',
    lightHover: '#B45309',
    lightPressed: '#92400E',
    darkText: '#FBBF24',
    lightText: '#B45309',
    darkSoft: 'rgba(245, 158, 11, 0.14)',
    lightSoft: '#FFFBEB',
    darkBorder: 'rgba(245, 158, 11, 0.30)',
    lightBorder: '#FDE68A',
    focusDark: '0 0 0 2px rgba(245, 158, 11, 0.34)',
    focusLight: '0 0 0 2px rgba(217, 119, 6, 0.24)',
  },
}

export const ACCENT_LIST: AccentSpec[] = [
  ACCENT_SPECS.orange,
  ACCENT_SPECS.emerald,
  ACCENT_SPECS.blue,
  ACCENT_SPECS.amber,
]

export const NEUTRALS = ['zinc', 'slate', 'stone'] as const
export const RADII = { sm: 4, md: 8, lg: 12 } as const
type Radius = keyof typeof RADII
const NEUTRAL_KEY = 'moxton.theme.neutral'
const RADIUS_KEY = 'moxton.theme.radius'
const CUSTOM_COLOR_KEY = 'moxton.theme.customColor'

// 同一组色值供 Naive UI、工作台和地图浮层使用。
const tones = {
  zinc: {
    dark: {
      canvas: '#09090B', sidebar: '#0C0C0F', surface: '#111114', elevated: '#18181B', subtle: '#18181B',
      hairline: 'rgba(255, 255, 255, 0.08)', border: 'rgba(255, 255, 255, 0.10)', strong: 'rgba(255, 255, 255, 0.16)',
      text: '#FAFAFA', secondary: '#A1A1AA', muted: '#71717A',
    },
    light: {
      canvas: '#FAFAFA', sidebar: '#FFFFFF', surface: '#FFFFFF', elevated: '#FFFFFF', subtle: '#F4F4F5',
      hairline: '#E4E4E7', border: '#E4E4E7', strong: '#D4D4D8',
      text: '#09090B', secondary: '#52525B', muted: '#71717A',
    },
  },
  slate: {
    dark: {
      canvas: '#020617', sidebar: '#080F20', surface: '#0F172A', elevated: '#1E293B', subtle: '#172236',
      hairline: '#1E293B', border: '#334155', strong: '#475569',
      text: '#F8FAFC', secondary: '#CBD5E1', muted: '#94A3B8',
    },
    light: {
      canvas: '#F1F5F9', sidebar: '#F8FAFC', surface: '#FCFDFF', elevated: '#F8FAFC', subtle: '#E8EEF5',
      hairline: '#E2E8F0', border: '#CBD5E1', strong: '#94A3B8',
      text: '#0F172A', secondary: '#475569', muted: '#64748B',
    },
  },
  stone: {
    dark: {
      canvas: '#0C0A09', sidebar: '#141210', surface: '#1C1917', elevated: '#292524', subtle: '#24211F',
      hairline: '#302B28', border: '#44403C', strong: '#57534E',
      text: '#FAFAF9', secondary: '#D6D3D1', muted: '#A8A29E',
    },
    light: {
      canvas: '#F5F5F4', sidebar: '#FAFAF9', surface: '#FFFEFC', elevated: '#FAFAF9', subtle: '#F0EEEB',
      hairline: '#E7E5E4', border: '#D6D3D1', strong: '#A8A29E',
      text: '#1C1917', secondary: '#57534E', muted: '#78716C',
    },
  },
}

function normalizeColor(value: string | null) {
  return value && /^#[0-9a-f]{6}$/i.test(value) ? value.toUpperCase() : null
}

function rgb(hex: string) {
  return [1, 3, 5].map(i => parseInt(hex.slice(i, i + 2), 16))
}

// WCAG 相对亮度，黑白前景取对比度较高的一侧。
function luminance(hex: string) {
  const [r, g, b] = rgb(hex).map(n => {
    const c = n / 255
    return c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4
  })
  return 0.2126 * r + 0.7152 * g + 0.0722 * b
}

function onColor(hex: string) {
  return luminance(hex) > 0.179 ? '#000000' : '#FFFFFF'
}

function customPalette(hex: string): AccentPalette {
  const channels = rgb(hex)
  const mix = (target: number, amount: number) => '#' + channels.map(n =>
    Math.round(n + (target - n) * amount).toString(16).padStart(2, '0'),
  ).join('')
  const alpha = (opacity: number) => `rgba(${channels.join(', ')}, ${opacity})`
  const light = onColor(hex) === '#000000'
  const hover = mix(light ? 0 : 255, 0.12)
  const pressed = mix(light ? 0 : 255, 0.23)
  const darkText = luminance(hex) < 0.32 ? mix(255, 0.62) : hex
  const lightText = luminance(hex) > 0.13 ? mix(0, 0.62) : hex
  return {
    swatch: hex, button: hex,
    darkHover: hover, lightHover: hover, darkPressed: pressed, lightPressed: pressed,
    darkText, lightText, darkSoft: alpha(0.16), lightSoft: mix(255, 0.9),
    darkBorder: alpha(0.35), lightBorder: mix(255, 0.65),
    focusDark: `0 0 0 2px ${darkText}66`, focusLight: `0 0 0 2px ${lightText}55`,
  }
}

function stored<T extends string>(key: string, options: readonly T[], fallback: T): T {
  const value = typeof window !== 'undefined' && localStorage.getItem(key)
  return options.find(option => option === value) ?? fallback
}

const themeMode = ref(stored<ThemeMode>(THEME_MODE_KEY, ['dark', 'light', 'system'], DEFAULT_THEME_MODE))
const accentPreset = ref(stored(THEME_ACCENT_KEY, ACCENT_LIST.map(a => a.id), DEFAULT_ACCENT_PRESET))
const neutral = ref(stored(NEUTRAL_KEY, NEUTRALS, 'zinc'))
const radius = ref(stored<Radius>(RADIUS_KEY, ['sm', 'md', 'lg'], 'md'))
const customColor = ref(normalizeColor(typeof window !== 'undefined' ? localStorage.getItem(CUSTOM_COLOR_KEY) : null))
const osTheme = useOsTheme()
const resolvedTheme = computed<ResolvedTheme>(() => themeMode.value === 'system'
  ? (osTheme.value === 'light' ? 'light' : 'dark')
  : themeMode.value)
const isDark = computed(() => resolvedTheme.value === 'dark')
const isDefaultTheme = computed(() => themeMode.value === DEFAULT_THEME_MODE &&
  accentPreset.value === DEFAULT_ACCENT_PRESET && !customColor.value && neutral.value === 'zinc' && radius.value === 'md')

const theme = computed(() => {
  const dark = isDark.value
  const palette = customColor.value ? customPalette(customColor.value) : ACCENT_SPECS[accentPreset.value]
  const hover = dark ? palette.darkHover : palette.lightHover
  const pressed = dark ? palette.darkPressed : palette.lightPressed
  const foreground = (bg: string) => customColor.value ? onColor(bg) : '#FFFFFF'
  const px = RADII[radius.value]
  return {
    dark, tones: tones[neutral.value][resolvedTheme.value],
    radius: px + 'px', small: px - 2 + 'px', popover: px + 2 + 'px',
    primary: palette.button, swatch: palette.swatch, hover, pressed,
    onPrimary: foreground(palette.button), onHover: foreground(hover), onPressed: foreground(pressed),
    text: dark ? palette.darkText : palette.lightText,
    soft: dark ? palette.darkSoft : palette.lightSoft,
    border: dark ? palette.darkBorder : palette.lightBorder,
    focus: dark ? palette.focusDark : palette.focusLight,
  }
})
export type ThemeSettings = typeof theme.value

watchEffect(() => {
  const t = theme.value
  const n = t.tones
  if (typeof document !== 'undefined') {
    const root = document.documentElement
    root.dataset.theme = resolvedTheme.value
    root.dataset.accent = customColor.value ? 'custom' : accentPreset.value
    root.dataset.neutral = neutral.value
    root.dataset.radius = radius.value
    root.style.colorScheme = resolvedTheme.value
    const vars = {
      'bg-canvas': n.canvas, 'bg-sidebar': n.sidebar, 'bg-surface': n.surface,
      'bg-elevated': n.elevated, 'bg-subtle': n.subtle,
      'border-hairline': n.hairline, 'border-default': n.border, 'border-strong': n.strong,
      'text-primary': n.text, 'text-secondary': n.secondary, 'text-muted': n.muted,
      'radius-control': t.radius, 'radius-small': t.small, 'radius-popover': t.popover,
      accent: t.dark ? t.swatch : t.primary, 'accent-text': t.text, 'accent-soft': t.soft,
      'accent-border': t.border, 'accent-hover': t.hover, 'accent-pressed': t.pressed,
      'action-primary': t.primary, 'action-text': t.onPrimary, 'action-hover-text': t.onHover,
      'action-pressed-text': t.onPressed, focus: t.focus,
    }
    for (const [key, value] of Object.entries(vars)) root.style.setProperty('--' + key, value)
  }
  if (typeof window !== 'undefined') {
    localStorage.setItem(THEME_MODE_KEY, themeMode.value)
    localStorage.setItem(THEME_ACCENT_KEY, accentPreset.value)
    localStorage.setItem(NEUTRAL_KEY, neutral.value)
    localStorage.setItem(RADIUS_KEY, radius.value)
    if (customColor.value) localStorage.setItem(CUSTOM_COLOR_KEY, customColor.value)
    else localStorage.removeItem(CUSTOM_COLOR_KEY)
  }
})

export function setThemeMode(mode: ThemeMode) {
  themeMode.value = mode
}

export function setAccentPreset(accent: AccentPreset) {
  customColor.value = null
  accentPreset.value = accent
}

function setCustomColor(value: string | null) {
  customColor.value = normalizeColor(value)
}

export function toggleLightDark() {
  themeMode.value = isDark.value ? 'light' : 'dark'
}

export function resetTheme() {
  themeMode.value = DEFAULT_THEME_MODE
  setAccentPreset(DEFAULT_ACCENT_PRESET)
  neutral.value = 'zinc'
  radius.value = 'md'
}

export function useThemeMode() {
  return {
    theme, themeMode, accentPreset, customColor, neutral, radius, resolvedTheme, isDark, isDefaultTheme,
    setThemeMode, setAccentPreset, setCustomColor, toggleLightDark, resetTheme,
  }
}

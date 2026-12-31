import { computed, ref, watchEffect } from 'vue'
import { useOsTheme } from 'naive-ui'

export type ThemeMode = 'dark' | 'light' | 'system'
export type AccentPreset = 'orange' | 'emerald' | 'blue' | 'amber'
export type ResolvedTheme = 'dark' | 'light'

export const THEME_MODE_KEY = 'moxton.theme.mode'
export const THEME_ACCENT_KEY = 'moxton.theme.accent'
export const DEFAULT_THEME_MODE: ThemeMode = 'dark'
export const DEFAULT_ACCENT_PRESET: AccentPreset = 'orange'

export interface AccentSpec {
  id: AccentPreset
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
  focusDark: string
  focusLight: string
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

function readStoredMode(): ThemeMode {
  if (typeof localStorage === 'undefined') return DEFAULT_THEME_MODE
  const raw = localStorage.getItem(THEME_MODE_KEY)
  return raw === 'dark' || raw === 'light' || raw === 'system' ? raw : DEFAULT_THEME_MODE
}

function readStoredAccent(): AccentPreset {
  if (typeof localStorage === 'undefined') return DEFAULT_ACCENT_PRESET
  const raw = localStorage.getItem(THEME_ACCENT_KEY)
  return raw === 'orange' || raw === 'emerald' || raw === 'blue' || raw === 'amber'
    ? raw
    : DEFAULT_ACCENT_PRESET
}

const themeMode = ref<ThemeMode>(readStoredMode())
const accentPreset = ref<AccentPreset>(readStoredAccent())
const osTheme = useOsTheme()

const resolvedTheme = computed<ResolvedTheme>(() => {
  if (themeMode.value === 'system') {
    return osTheme.value === 'light' ? 'light' : 'dark'
  }
  return themeMode.value
})

const isDark = computed(() => resolvedTheme.value === 'dark')
const isDefaultTheme = computed(
  () => themeMode.value === DEFAULT_THEME_MODE && accentPreset.value === DEFAULT_ACCENT_PRESET,
)

function applyThemeToDom(theme: ResolvedTheme, accent: AccentPreset) {
  if (typeof document === 'undefined') return
  const root = document.documentElement
  root.dataset.theme = theme
  root.dataset.accent = accent
  root.style.colorScheme = theme
}

watchEffect(() => {
  applyThemeToDom(resolvedTheme.value, accentPreset.value)
  if (typeof localStorage !== 'undefined') {
    localStorage.setItem(THEME_MODE_KEY, themeMode.value)
    localStorage.setItem(THEME_ACCENT_KEY, accentPreset.value)
  }
})

export function setThemeMode(mode: ThemeMode) {
  themeMode.value = mode
}

export function setAccentPreset(accent: AccentPreset) {
  accentPreset.value = accent
}

export function toggleLightDark() {
  themeMode.value = isDark.value ? 'light' : 'dark'
}

export function resetTheme() {
  themeMode.value = DEFAULT_THEME_MODE
  accentPreset.value = DEFAULT_ACCENT_PRESET
}

export function useThemeMode() {
  return {
    themeMode,
    accentPreset,
    resolvedTheme,
    isDark,
    isDefaultTheme,
    setThemeMode,
    setAccentPreset,
    toggleLightDark,
    resetTheme,
  }
}

<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { NButton, NPopover, NTag } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import IconGlyph from './IconGlyph.vue'
import { formatDisplayDate, normalizeIsoDate } from './date'
import {
  formatTemp,
  formatTempRange,
  weatherConditionKey,
  weatherIconName,
  type ForecastDay,
  type WeatherResponse,
} from './externalData'
import { useRanch } from './workspace'

const props = withDefaults(
  defineProps<{
    variant?: 'bar' | 'pill'
  }>(),
  {
    variant: 'bar',
  },
)

const { t, locale } = useI18n()
const { apiV2 } = useRanch()

const data = ref<WeatherResponse | null>(null)
const loading = ref(false)
const popoverOpen = ref(false)
const pinned = ref(false)
let hoverTimer: number | null = null
let activeAbort: AbortController | null = null

const visible = computed(() => {
  const res = data.value
  if (!res || !res.available) return false
  return Boolean(res.current || (res.forecast && res.forecast.length > 0))
})

const forecastDays = computed<ForecastDay[]>(() => data.value?.forecast ?? [])

const warningDays = computed(() => forecastDays.value.filter(day => day.rain_warning))

const primaryWarning = computed(() => warningDays.value[0] ?? null)

const conditionLabel = computed(() => {
  const current = data.value?.current
  if (!current) return ''
  const key = weatherConditionKey(current.condition_code)
  if (key) return t(key)
  return current.description || ''
})

const iconName = computed(() =>
  weatherIconName(data.value?.current?.condition_code, Boolean(primaryWarning.value)),
)

const previewDays = computed(() => forecastDays.value.slice(0, props.variant === 'pill' ? 1 : 3))

function formatShortDay(isoRaw: string): string {
  const iso = normalizeIsoDate(isoRaw)
  if (!iso) return '—'
  return formatDisplayDate(iso, locale.value)
}

function formatRainBrief(day: ForecastDay): string {
  const parts: string[] = []
  if (day.precipitation_probability != null && Number.isFinite(day.precipitation_probability)) {
    parts.push(`${Math.round(day.precipitation_probability)}%`)
  }
  if (day.rain_mm != null && Number.isFinite(day.rain_mm) && day.rain_mm > 0) {
    parts.push(`${day.rain_mm.toFixed(1)} mm`)
  }
  return parts.join(' · ')
}

function clearHoverTimer() {
  if (hoverTimer !== null) {
    window.clearTimeout(hoverTimer)
    hoverTimer = null
  }
}

function handleMouseEnter() {
  clearHoverTimer()
  popoverOpen.value = true
}

function handleMouseLeave() {
  if (pinned.value) return
  clearHoverTimer()
  hoverTimer = window.setTimeout(() => {
    if (!pinned.value) popoverOpen.value = false
  }, 180)
}

function handleTriggerClick() {
  clearHoverTimer()
  if (pinned.value && popoverOpen.value) {
    pinned.value = false
    popoverOpen.value = false
  } else {
    pinned.value = true
    popoverOpen.value = true
  }
}

function handleClickOutside() {
  clearHoverTimer()
  pinned.value = false
  popoverOpen.value = false
}

async function fetchWeather(forceRefresh = false) {
  if (loading.value) return
  activeAbort?.abort()
  const controller = new AbortController()
  activeAbort = controller
  loading.value = true
  try {
    const path = forceRefresh ? '/weather?refresh=true' : '/weather'
    const res = await apiV2<WeatherResponse>(path, 'GET', undefined, controller.signal)
    if (controller.signal.aborted) return
    if (res && typeof res.available === 'boolean') {
      data.value = res
    } else {
      data.value = null
    }
  } catch {
    if (!controller.signal.aborted && !forceRefresh) {
      data.value = null
    }
  } finally {
    if (activeAbort === controller) {
      loading.value = false
    }
  }
}

onMounted(() => {
  void fetchWeather(false)
})

onUnmounted(() => {
  clearHoverTimer()
  activeAbort?.abort()
})
</script>

<template>
  <div
    v-if="visible"
    class="ranch-weather"
    :class="'ranch-weather--' + variant"
    data-testid="ranch-weather-bar"
    @mouseenter="handleMouseEnter"
    @mouseleave="handleMouseLeave"
  >
    <NPopover
      :show="popoverOpen"
      trigger="manual"
      :placement="variant === 'pill' ? 'bottom-end' : 'bottom-start'"
      :show-arrow="false"
      @clickoutside="handleClickOutside"
    >
      <template #trigger>
        <NButton
          v-if="variant === 'pill'"
          size="small"
          quaternary
          class="weather-pill-trigger"
          data-testid="weather-forecast-trigger"
          @click="handleTriggerClick"
        >
          <span class="weather-pill-content">
            <IconGlyph :name="iconName" class="weather-glyph" />
            <strong class="weather-temp tabular">
              {{ formatTemp(data?.current?.temperature_c) }}
            </strong>
            <span v-if="conditionLabel" class="weather-cond">{{ conditionLabel }}</span>
            <NTag
              v-if="primaryWarning"
              size="tiny"
              round
              :bordered="false"
              type="warning"
              data-testid="weather-rain-warning-badge"
            >
              {{ t('weatherRainWarningShort') }}
            </NTag>
          </span>
        </NButton>

        <div
          v-else
          class="weather-bar-surface"
          role="button"
          tabindex="0"
          data-testid="weather-forecast-trigger"
          @click="handleTriggerClick"
          @keydown.enter.prevent="handleTriggerClick"
          @keydown.space.prevent="handleTriggerClick"
        >
          <div class="weather-bar-current">
            <span class="weather-bar-icon" :class="{ 'is-rain': Boolean(primaryWarning) }">
              <IconGlyph :name="iconName" />
            </span>
            <strong class="weather-temp tabular" data-testid="weather-current-temp">
              {{ formatTemp(data?.current?.temperature_c) }}
            </strong>
            <span v-if="conditionLabel" class="weather-cond" data-testid="weather-current-desc">
              {{ conditionLabel }}
            </span>
            <span v-if="data?.current?.wind_speed_kph != null" class="weather-meta tabular">
              {{ t('weatherWindShort', { n: Math.round(data.current.wind_speed_kph) }) }}
            </span>
          </div>

          <div v-if="previewDays.length" class="weather-bar-preview">
            <span
              v-for="day in previewDays"
              :key="day.date"
              class="weather-preview-chip"
              :class="{ 'is-warning': day.rain_warning }"
            >
              <span class="weather-preview-chip__date">{{ formatShortDay(day.date) }}</span>
              <span class="weather-preview-chip__range tabular">{{ formatTempRange(day.low_c, day.high_c) }}</span>
              <span v-if="day.precipitation_probability != null" class="weather-preview-chip__rain tabular">
                {{ Math.round(day.precipitation_probability) }}%
              </span>
            </span>
          </div>

          <div class="weather-bar-end">
            <NTag
              v-if="primaryWarning"
              size="small"
              round
              :bordered="false"
              type="warning"
              data-testid="weather-rain-warning-badge"
            >
              {{ t('weatherRainWarningLabel', { date: formatShortDay(primaryWarning.date) }) }}
            </NTag>
            <NButton
              size="tiny"
              quaternary
              data-testid="weather-expand-btn"
              @click.stop="handleTriggerClick"
            >
              {{ t('weatherForecastDetail') }}
            </NButton>
          </div>
        </div>
      </template>

      <div
        class="weather-popover"
        data-testid="weather-forecast-popover"
        @mouseenter="handleMouseEnter"
        @mouseleave="handleMouseLeave"
      >
        <header class="weather-popover__head">
          <div class="weather-popover__title-wrap">
            <strong>{{ t('weatherTitle') }}</strong>
            <span v-if="data?.current" class="weather-popover__sub tabular">
              {{ formatTemp(data.current.temperature_c) }}
              <template v-if="conditionLabel"> · {{ conditionLabel }}</template>
              <template v-if="data.current.humidity_percent != null">
                · {{ t('weatherHumidityShort', { n: Math.round(data.current.humidity_percent) }) }}
              </template>
              <template v-if="data.current.wind_speed_kph != null">
                · {{ t('weatherWindShort', { n: Math.round(data.current.wind_speed_kph) }) }}
              </template>
            </span>
          </div>
          <NButton
            size="tiny"
            quaternary
            :loading="loading"
            data-testid="weather-refresh-btn"
            @click="fetchWeather(true)"
          >
            <template #icon><IconGlyph name="refresh" /></template>
          </NButton>
        </header>

        <div v-if="warningDays.length" class="weather-popover__alert" data-testid="weather-popover-warning">
          <NTag size="small" round :bordered="false" type="warning">
            {{ t('weatherRainWarningBanner', { n: warningDays.length }) }}
          </NTag>
        </div>

        <div v-if="forecastDays.length" class="weather-forecast-list">
          <div
            v-for="day in forecastDays"
            :key="day.date"
            class="weather-forecast-row"
            :class="{ 'is-warning': day.rain_warning }"
            :data-testid="'weather-forecast-day-' + normalizeIsoDate(day.date)"
          >
            <span class="weather-forecast-row__date tabular">{{ formatShortDay(day.date) }}</span>
            <span class="weather-forecast-row__temp tabular">{{ formatTempRange(day.low_c, day.high_c) }}</span>
            <span class="weather-forecast-row__rain tabular">{{ formatRainBrief(day) || '—' }}</span>
            <NTag
              v-if="day.rain_warning"
              size="tiny"
              round
              :bordered="false"
              type="warning"
            >
              {{ t('weatherRainWarningShort') }}
            </NTag>
          </div>
        </div>
      </div>
    </NPopover>
  </div>
</template>

<style scoped>
.ranch-weather--bar {
  margin-bottom: 12px;
}
.ranch-weather--pill {
  display: inline-flex;
  align-items: center;
}
.weather-pill-trigger {
  padding: 0 8px;
}
.weather-pill-content {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  font-size: 12.5px;
  color: var(--ink);
}
.weather-glyph {
  width: 15px;
  height: 15px;
  color: var(--text-secondary);
}
.weather-bar-surface {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
  padding: 8px 14px;
  background: var(--bg-subtle);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-control);
  cursor: pointer;
  transition: border-color 0.15s ease, background-color 0.15s ease;
}
.weather-bar-surface:hover {
  border-color: var(--border-strong);
}
.weather-bar-current {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  min-width: 0;
}
.weather-bar-icon {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  width: 24px;
  height: 24px;
  border-radius: 6px;
  background: var(--bg-surface);
  color: var(--text-secondary);
  border: 1px solid var(--border-hairline);
}
.weather-bar-icon.is-rain {
  color: var(--warning);
  border-color: rgba(180, 83, 9, 0.25);
  background: var(--warning-bg);
}
.weather-temp {
  font-size: 14px;
  font-weight: 650;
  color: var(--ink);
}
.weather-cond {
  font-size: 13px;
  color: var(--text-secondary);
}
.weather-meta {
  font-size: 12px;
  color: var(--text-muted);
}
.weather-bar-preview {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  flex-wrap: wrap;
}
.weather-preview-chip {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 2px 8px;
  border-radius: 999px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  font-size: 12px;
  color: var(--text-secondary);
}
.weather-preview-chip.is-warning {
  border-color: rgba(180, 83, 9, 0.3);
  background: var(--warning-bg);
  color: var(--warning);
}
.weather-preview-chip__date {
  color: var(--text-muted);
}
.weather-preview-chip.is-warning .weather-preview-chip__date {
  color: var(--warning);
}
.weather-preview-chip__range {
  font-weight: 550;
  color: var(--ink);
}
.weather-preview-chip__rain {
  color: var(--info);
  font-weight: 550;
}
.weather-bar-end {
  display: inline-flex;
  align-items: center;
  gap: 8px;
  margin-left: auto;
}
.weather-popover {
  width: 380px;
  max-width: calc(100vw - 32px);
  display: grid;
  gap: 10px;
}
.weather-popover__head {
  display: flex;
  align-items: flex-start;
  justify-content: space-between;
  gap: 10px;
}
.weather-popover__title-wrap {
  display: grid;
  gap: 2px;
}
.weather-popover__title-wrap strong {
  font-size: 13.5px;
  color: var(--ink);
}
.weather-popover__sub {
  font-size: 12px;
  color: var(--text-secondary);
}
.weather-popover__alert {
  display: flex;
  align-items: center;
}
.weather-forecast-list {
  display: grid;
  gap: 4px;
}
.weather-forecast-row {
  display: grid;
  grid-template-columns: 92px 74px 1fr auto;
  align-items: center;
  gap: 8px;
  padding: 6px 8px;
  border-radius: 6px;
  font-size: 12.5px;
  background: var(--bg-subtle);
}
.weather-forecast-row.is-warning {
  background: var(--warning-bg);
}
.weather-forecast-row__date {
  color: var(--ink);
  font-weight: 550;
}
.weather-forecast-row__temp {
  color: var(--ink);
}
.weather-forecast-row__rain {
  color: var(--text-secondary);
  text-align: right;
  white-space: nowrap;
}
.tabular {
  font-variant-numeric: tabular-nums;
}
@media (max-width: 960px) {
  .weather-bar-preview {
    display: none;
  }
}
</style>

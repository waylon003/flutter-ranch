<script setup lang="ts">
import { computed, onMounted, onUnmounted, ref } from 'vue'
import { NTag, NTooltip } from 'naive-ui'
import { useI18n } from 'vue-i18n'
import { useSession } from '../session'
import IconGlyph from './IconGlyph.vue'
import { formatDisplayDate, normalizeIsoDate } from './date'
import {
  formatMarketDelta,
  formatMarketNumber,
  type MarketIndicator,
  type MarketResponse,
} from './externalData'

const props = withDefaults(
  defineProps<{
    species?: 'ALL' | 'SHEEP' | 'CATTLE'
  }>(),
  {
    species: 'ALL',
  },
)

const { t, locale } = useI18n()
const session = useSession()

const data = ref<MarketResponse | null>(null)
let activeAbort: AbortController | null = null

const indicators = computed<MarketIndicator[]>(() =>
  (data.value?.indicators ?? []).filter(item => item.price_c_kg_cwt != null),
)

const visible = computed(() => Boolean(data.value?.available && indicators.value.length > 0))

const latestDate = computed(() => {
  const dates = indicators.value
    .map(item => normalizeIsoDate(item.date))
    .filter(Boolean)
    .sort()
  return dates.at(-1) ?? ''
})

const sourceText = computed(() => data.value?.source || 'Meat & Livestock Australia (MLA)')

function shortLabel(item: MarketIndicator): string {
  switch (item.code) {
    case 'TRADE_LAMB':
      return 'Trade Lamb'
    case 'HEAVY_LAMB':
      return 'Heavy Lamb'
    case 'MUTTON':
      return 'Mutton'
    case 'EYCI':
      return 'EYCI'
    default:
      return item.name
  }
}

function tooltipLabel(item: MarketIndicator): string {
  const key = 'mlaDesc_' + item.code
  const localized = t(key)
  return localized !== key ? localized : item.name
}

function deltaTone(change: number | null | undefined): 'up' | 'down' | 'flat' {
  if (change == null || !Number.isFinite(change)) return 'flat'
  if (change > 0.04) return 'up'
  if (change < -0.04) return 'down'
  return 'flat'
}

async function fetchIndicators() {
  activeAbort?.abort()
  const controller = new AbortController()
  activeAbort = controller
  try {
    const res = await session.api<MarketResponse>(
      'ranch',
      `/api/v2/market/livestock-indicators?species=${props.species}`,
      'GET',
      undefined,
      controller.signal,
    )
    if (controller.signal.aborted) return
    if (res && typeof res.available === 'boolean' && Array.isArray(res.indicators)) {
      data.value = res
    } else {
      data.value = null
    }
  } catch {
    if (!controller.signal.aborted) {
      data.value = null
    }
  }
}

onMounted(() => {
  void fetchIndicators()
})

onUnmounted(() => {
  activeAbort?.abort()
})
</script>

<template>
  <section
    v-if="visible"
    class="mla-ticker"
    role="region"
    :aria-label="t('mlaTickerTitle')"
    data-testid="mla-market-ticker"
  >
    <div class="mla-ticker__brand">
      <IconGlyph name="market" class="mla-ticker__icon" />
      <span class="mla-ticker__title">{{ t('mlaTickerTitle') }}</span>
      <NTag size="tiny" round :bordered="false" data-testid="mla-unit-badge">
        c/kg cwt
      </NTag>
    </div>

    <div class="mla-ticker__items">
      <NTooltip v-for="item in indicators" :key="item.code" trigger="hover">
        <template #trigger>
          <div class="mla-item" :data-testid="'mla-indicator-' + item.code">
            <span class="mla-item__label">{{ shortLabel(item) }}</span>
            <strong class="mla-item__price tabular">
              {{ formatMarketNumber(item.price_c_kg_cwt, locale) }}
            </strong>
            <span
              v-if="item.change_c_kg_cwt != null"
              class="mla-item__delta tabular"
              :class="'is-' + deltaTone(item.change_c_kg_cwt)"
            >
              {{ formatMarketDelta(item.change_c_kg_cwt, locale) }}
            </span>
          </div>
        </template>
        <span>
          {{ tooltipLabel(item) }}
          <template v-if="item.date"> · {{ formatDisplayDate(item.date, locale) }}</template>
        </span>
      </NTooltip>
    </div>

    <div class="mla-ticker__source" data-testid="mla-source-attribution">
      <span>{{ t('mlaSourcePrefix') }}: {{ sourceText }}</span>
      <span v-if="latestDate" class="tabular"> · {{ formatDisplayDate(latestDate, locale) }}</span>
    </div>
  </section>
</template>

<style scoped>
.mla-ticker {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 12px;
  flex-wrap: wrap;
  padding: 9px 14px;
  background: var(--bg-surface);
  border: 1px solid var(--border-hairline);
  border-radius: var(--radius-card);
  font-size: 12.5px;
}
.mla-ticker__brand {
  display: inline-flex;
  align-items: center;
  gap: 7px;
  flex: none;
}
.mla-ticker__icon {
  width: 15px;
  height: 15px;
  color: var(--text-secondary);
}
.mla-ticker__title {
  font-weight: 600;
  color: var(--ink);
}
.mla-ticker__items {
  display: flex;
  align-items: center;
  gap: 14px;
  flex-wrap: wrap;
  min-width: 0;
}
.mla-item {
  display: inline-flex;
  align-items: baseline;
  gap: 6px;
  padding: 2px 8px;
  border-radius: 6px;
  background: var(--bg-subtle);
  cursor: default;
}
.mla-item__label {
  color: var(--text-secondary);
  font-weight: 500;
}
.mla-item__price {
  font-size: 13px;
  font-weight: 650;
  color: var(--ink);
}
.mla-item__delta {
  font-size: 11.5px;
  font-weight: 600;
}
.mla-item__delta.is-up {
  color: var(--success);
}
.mla-item__delta.is-down {
  color: var(--danger);
}
.mla-item__delta.is-flat {
  color: var(--text-muted);
}
.mla-ticker__source {
  margin-left: auto;
  font-size: 11.5px;
  color: var(--text-muted);
  white-space: nowrap;
}
.tabular {
  font-variant-numeric: tabular-nums;
}
@media (max-width: 960px) {
  .mla-ticker__source {
    margin-left: 0;
  }
}
</style>

<script setup lang="ts">
import { computed, ref, watchEffect } from 'vue'
import { useI18n } from 'vue-i18n'
import { useRoute, useRouter } from 'vue-router'
import RanchShell from './ranch/RanchShell.vue'
import IconGlyph from './ranch/IconGlyph.vue'
import { createThemeOverrides } from './styles/theme'
import { useThemeMode } from './styles/themeMode'
import { allowExit } from './guard'
import {
  NConfigProvider,
  NDialogProvider,
  NGlobalStyle,
  NMessageProvider,
  NNotificationProvider,
  darkTheme,
  zhCN,
  enUS,
  dateZhCN,
  dateEnUS,
} from 'naive-ui'
import { loginPath, useSession } from './session'

const route = useRoute()
const router = useRouter()
const { t, locale } = useI18n()
const { isDark, accentPreset, toggleLightDark } = useThemeMode()
const naiveTheme = computed(() => (isDark.value ? darkTheme : null))
const themeOverrides = computed(() => createThemeOverrides(isDark.value, accentPreset.value))

const controls = computed(() => {
  const base = locale.value === 'zh-CN' ? zhCN : enUS
  return {
    ...base,
    Input: { ...base.Input, placeholder: t('inputHint') },
    InputNumber: { ...base.InputNumber, placeholder: t('numberHint') },
    Select: { ...base.Select, placeholder: t('selectHint') },
    Empty: { ...base.Empty, description: t('emptyHint') },
    DatePicker: {
      ...base.DatePicker,
      datePlaceholder: t('dateHint'),
      datetimePlaceholder: t('dateTimeHint'),
      selectDate: t('dateHint'),
      selectTime: t('timeHint'),
      startDatePlaceholder: t('startDateHint'),
      endDatePlaceholder: t('endDateHint'),
      startDatetimePlaceholder: t('startDateTimeHint'),
      endDatetimePlaceholder: t('endDateTimeHint'),
    },
  }
})
const session = useSession()
const signedIn = computed(() => !!session.sessions.ranch)
const notice = ref(false)
watchEffect(() => {
  document.documentElement.lang = locale.value
  if (!signedIn.value) document.title = t('ranch') + ' · Moxton Ranch'
  localStorage.setItem('moxton.locale', locale.value)
})
async function signOut() {
  if (!(await allowExit())) return
  notice.value = false
  try {
    await session.logout()
  } catch {
    notice.value = true
  }
  await router.replace(loginPath)
}
</script>

<template>
  <n-config-provider
    :theme="naiveTheme"
    :theme-overrides="themeOverrides"
    :locale="controls"
    :date-locale="locale === 'zh-CN' ? dateZhCN : dateEnUS"
  >
    <n-global-style />
    <n-dialog-provider>
      <n-notification-provider placement="top-right" :max="3">
        <n-message-provider :max="2" :duration="2200">
          <RanchShell v-if="signedIn && route.path.startsWith('/ranch/')" @logout="signOut" />
          <template v-else-if="route.path === loginPath">
            <header class="floating">
              <img class="brand-logo" src="/moxton-logo.png" width="741" height="178" alt="Moxton Robotics">
              <div class="floating-actions">
                <button
                  type="button"
                  data-testid="theme-toggle-btn"
                  class="top-pill-btn top-pill-btn--icon"
                  :aria-label="t(isDark ? 'themeSwitchToLight' : 'themeSwitchToDark')"
                  :title="t(isDark ? 'themeSwitchToLight' : 'themeSwitchToDark')"
                  @click="toggleLightDark"
                >
                  <IconGlyph :name="isDark ? 'sun' : 'moon'" :size="16" />
                </button>
                <button
                  type="button"
                  data-testid="locale-toggle-btn"
                  class="top-pill-btn"
                  @click="locale = locale === 'zh-CN' ? 'en-AU' : 'zh-CN'"
                >
                  {{ t('switchLanguage') }}
                </button>
              </div>
            </header>
            <div v-if="notice && !signedIn" class="notice" role="alert">{{ t('logoutError') }}</div>
            <router-view :key="route.path" />
          </template>
        </n-message-provider>
      </n-notification-provider>
    </n-dialog-provider>
  </n-config-provider>
</template>

<script setup lang="ts">
import { computed, ref, watchEffect } from 'vue'
import { useI18n } from 'vue-i18n'
import { useRoute, useRouter } from 'vue-router'
import AdminShell from './admin/AdminShell.vue'
import RanchShell from './ranch/RanchShell.vue'
import { theme } from './styles/theme'
import { allowExit } from './guard'
import { NConfigProvider, NDialogProvider, NMessageProvider, NNotificationProvider, zhCN, enUS, dateZhCN, dateEnUS } from 'naive-ui'
import { loginPath, useSession } from './session'

const route = useRoute()
const router = useRouter()
const { t, locale } = useI18n()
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
const scope = computed(() => route.path.startsWith('/admin/') ? 'admin' : 'ranch')
const signedIn = computed(() => !!session.sessions[scope.value])
const notice = ref(false)
watchEffect(() => {
  document.documentElement.lang = locale.value
  if (!signedIn.value) document.title = t(scope.value) + ' · Moxton Ranch'
  localStorage.setItem('moxton.locale', locale.value)
})
async function signOut() {
  if(!await allowExit())return
  const target = scope.value
  notice.value = false
  try { await session.logout(target) }
  catch { notice.value = true }
  await router.replace(loginPath(target))
}
</script>

<template>
  <n-config-provider :theme-overrides="theme" :locale="controls" :date-locale="locale==='zh-CN'?dateZhCN:dateEnUS">
    <n-dialog-provider><n-notification-provider placement="top-right" :max="3"><n-message-provider :max="2" :duration="2200">
    <RanchShell v-if="signedIn && route.path.startsWith('/ranch/')" @logout="signOut" />
    <AdminShell v-else-if="signedIn && route.path.startsWith('/admin/') && route.path !== '/admin/login'" @logout="signOut" />
    <template v-else-if="route.path === '/login' || route.path === '/admin/login'">
    <header class="floating">
      <img class="brand-logo" src="/moxton-logo.png" width="741" height="178" alt="Moxton Robotics">
      <div class="flex items-center gap-5">
        <button class="link" @click="locale = locale === 'zh-CN' ? 'en-AU' : 'zh-CN'">
          {{ t('switchLanguage') }}
        </button>
      </div>
    </header>
    <div v-if="notice && !signedIn" class="notice" role="alert">{{ t('logoutError') }}</div>
    <router-view :key="route.path" />
    </template>
  </n-message-provider></n-notification-provider></n-dialog-provider></n-config-provider>
</template>

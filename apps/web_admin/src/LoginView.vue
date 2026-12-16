<script setup lang="ts">
import { computed, onUnmounted, ref, watch } from 'vue'
import { NButton, NInput, useMessage } from 'naive-ui'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { ApiError, homePath, loginPath, publicApi, useSession, type Credentials } from './session'

import MarkdownText from './MarkdownText.vue'
import PanelDialog from './ranch/PanelDialog.vue'
const toast=useMessage(),reset=ref(false)
interface Legal { version: string; terms_markdown: string; privacy_markdown: string }
const admin = useRoute().path === '/admin/login'
const scope = admin ? 'admin' : 'ranch'
const { t, locale } = useI18n()
const router = useRouter()
const session = useSession()
const account = ref('')
const password = ref('')
const code = ref('')
const codeLogin = ref(false)
const challenge = ref('')
const agreed = ref(false)
const document = ref<Legal>()
const reading = ref(false)
const article = ref<'terms' | 'privacy'>('terms')
const error = ref('')
const loading = ref(false)
const sending = ref(false)
const countdown = ref(0)
const identifier = computed(() => ({
  kind: account.value.trim().startsWith('+') ? 'phone' : 'email', value: account.value.trim(),
}))
const canSubmit = computed(() => reset.value ? challenge.value && code.value.length===6 && password.value.length>=12 && password.value.length<=128 : account.value.trim() && (codeLogin.value ? challenge.value && code.value.length === 6 : password.value)
  && (admin || (document.value && agreed.value)))
let timer: number
onUnmounted(() => window.clearInterval(timer))
function mode(byCode:boolean,recover=false){
 reset.value=recover;codeLogin.value=byCode;challenge.value=code.value=password.value=error.value=''
}
watch(account, () => { challenge.value = ''; code.value = '' })

async function legal() {
  if (admin) return
  const lang = locale.value
  agreed.value = false
  document.value = undefined
  try {
    const result = await publicApi<Legal>('ranch', '/system/legal?locale=' + lang)
    if (lang === locale.value) { document.value = result; error.value = error.value === 'loadError' ? '' : error.value }
  } catch { error.value = 'loadError' }
}
watch(locale, () => { error.value = ''; void legal() }, { immediate: true })

async function send() {
  const value = identifier.value
  sending.value = true
  error.value = ''
  try {
    const result = await publicApi<{ challenge_id: string; retry_after: number }>('ranch', '/auth/challenges', {
      identifier: value, purpose: reset.value?'reset_password':'login', locale: locale.value,
    })
    if (identifier.value.value === value.value) challenge.value = result.challenge_id
    countdown.value = result.retry_after
    timer = window.setInterval(() => {
      if (--countdown.value <= 0) window.clearInterval(timer)
    }, 1000)
  } catch (e) { error.value = e instanceof ApiError && e.status === 429 ? 'limited' : 'loadError' }
  finally { sending.value = false }
}

async function submit() {
  if (loading.value || !canSubmit.value) return
  loading.value = true
  error.value = ''
  try {
    if(reset.value){
      await publicApi('ranch','/auth/password-reset',{challenge_id:challenge.value,code:code.value,new_password:password.value})
      mode(false);toast.success(t('resetOK'));return
    }
    const body = admin ? { email: account.value.trim(), password: password.value } : {
      client_id: crypto.randomUUID(), accepted_legal_version: document.value?.version,
      ...(codeLogin.value ? { method: 'code', challenge_id: challenge.value, code: code.value }
        : { method: 'password', identifier: identifier.value, password: password.value }),
    }
    const result = await publicApi<Credentials>(scope, '/auth/sessions', body)
    session.save(scope, result)
    await router.replace(homePath(scope))
  } catch (e) {
    if (e instanceof ApiError && e.code === 'LEGAL_VERSION_REQUIRED') {
      error.value = 'updated'
      await legal()
    } else if (e instanceof ApiError && e.status === 429) error.value = 'limited'
    else error.value = e instanceof ApiError && e.status < 500 ? (reset.value?'resetFail':'failed') : 'loadError'
  } finally { loading.value = false }
}
</script>

<template>
  <main class="login">
    <aside aria-hidden="true" class="landscape">
      <span>MOXTON &nbsp; / &nbsp; {{ admin ? 'OPERATIONS' : 'RANCH' }}</span>
    </aside>
    <section class="form-pane">
      <form class="login-form" @submit.prevent="submit">
        <h1>{{ t(reset?'resetPass':scope) }}</h1>
        <p v-if="admin" class="muted">{{ t('adminNote') }}</p>
        <div v-else-if="!reset" class="tabs">
          <button v-for="method in [false, true]" :key="String(method)" type="button" :aria-pressed="codeLogin === method"
            @click="mode(method)">{{ t(method ? 'byCode' : 'byPassword') }}</button>
        </div>
        <label for="account">{{ t(admin ? 'email' : 'identifier') }}</label>
        <n-input v-model:value="account" size="large" :input-props="{ id: 'account', autocomplete: 'username' }"
          :placeholder="admin ? 'name@example.com' : 'name@example.com / +61…'" />
        <template v-if="!codeLogin">
          <label for="password">{{ t('password') }}</label>
          <n-input v-model:value="password" size="large" type="password" :placeholder="t('enterPass')"
            show-password-on="click" :input-props="{ id: 'password', autocomplete: 'current-password' }" />
          <button v-if="!admin" class="text-btn mt-2" type="button" @click="mode(true,true)">{{ t('forgot') }}</button>
        </template>
        <template v-else>
          <label for="code">{{ t('code') }}</label>
          <div class="flex gap-2">
            <n-input v-model:value="code" size="large" :maxlength="6" placeholder="000000"
              :input-props="{ id: 'code', inputmode: 'numeric', autocomplete: 'one-time-code' }" />
            <n-button style="min-width:112px;font-variant-numeric:tabular-nums" size="large" :loading="sending" :disabled="!!countdown || !account.trim()" @click="send">
              {{ countdown ? t('resend', { n: countdown }) : t('send') }}
            </n-button>
          </div>
        </template>
        <template v-if="reset">
         <label for="new-password">{{t('newPass')}}</label>
         <n-input v-model:value="password" type="password" size="large" :maxlength="128" show-password-on="click" :placeholder="t('enterPass')" :input-props="{id:'new-password',autocomplete:'new-password'}"/>
         <button class="text-btn mt-2" type="button" @click="mode(false)">{{t('byPassword')}}</button>
        </template>
        <div v-else-if="!admin" class="agreement">
          <input id="accept" v-model="agreed" type="checkbox" :disabled="!document">
          <div>
            <label for="accept">{{ t('accept') }} </label>
            <button type="button" class="link" :disabled="!document" @click="article = 'terms'; reading = true">{{ t('terms') }}</button>
            {{ t('and') }}
            <button type="button" class="link" :disabled="!document" @click="article = 'privacy'; reading = true">{{ t('privacy') }}</button>
          </div>
        </div>
        <p v-if="error" role="alert" class="error">{{ t(error) }}
          <button v-if="!admin && !document" class="link" type="button" @click="error = ''; legal()">{{ t('retry') }}</button>
        </p>
        <n-button attr-type="submit" type="primary" size="large" block :loading="loading" :disabled="!canSubmit">
          {{ t(reset?'resetPass':'signin') }}
        </n-button>
        <router-link class="switch" :to="loginPath(admin ? 'ranch' : 'admin')">{{ t(admin ? 'ranchLink' : 'adminLink') }} ↗</router-link>
      </form>
    </section>
    <PanelDialog v-if="reading" :title="t(article)+' · '+document?.version" @cancel="reading=false">
      <MarkdownText :source="article==='terms'?document?.terms_markdown:document?.privacy_markdown"/>
    </PanelDialog>
  </main>
</template>

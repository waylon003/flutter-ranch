<script setup lang="ts">
import { computed, onUnmounted, ref, watch } from 'vue'
import { NButton, NInput, useMessage } from 'naive-ui'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { inputTestAttrs } from './components/ui'
import { ApiError, homePath, publicApi, useSession, type Credentials } from './session'
import { useSocial,authorize,socialError,type Ticket,type Provider } from './social'
import MarkdownText from './MarkdownText.vue'
import PanelDialog from './ranch/PanelDialog.vue'
import IconGlyph from './ranch/IconGlyph.vue'
const toast=useMessage(),reset=ref(false)
interface Legal { version: string; terms_markdown: string; privacy_markdown: string }
const { t, locale } = useI18n()
const router = useRouter()
const session = useSession()
const account = ref('')
const password = ref('')
const code = ref('')
const sms = import.meta.env.ENABLE_SMS_AUTH === 'true'
const register=ref(false), updated=ref(false)
const showInvite=ref(false), inviteCode=ref('')
function signupOptions(){
  return {
    time_zone: Intl.DateTimeFormat().resolvedOptions().timeZone,
    invitation_code: inviteCode.value.trim().toUpperCase() || undefined,
  }
}
const enabledProviders=useSocial(),ticket=ref<Ticket>()
const linking=ref(false)
const pending=computed(()=>!!ticket.value&&!linking.value)
const consent=computed(()=>register.value||updated.value)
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
  kind: sms && account.value.trim().startsWith('+') ? 'phone' : 'email', value: account.value.trim(),
}))
const validAccount=computed(()=>identifier.value.kind==='phone'?/^\+[1-9]\d{6,14}$/.test(identifier.value.value):/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(identifier.value.value))
const canSubmit = computed(() => pending.value ? consent.value&&document.value&&agreed.value : validAccount.value &&
  (!codeLogin.value || (challenge.value && /^\d{6}$/.test(code.value))) &&
  (codeLogin.value || !!password.value) &&
  (!(reset.value||register.value)|| (password.value.length>=12 && password.value.length<=128)) &&
  (reset.value||!consent.value|| (document.value && agreed.value)))
let timer: number
onUnmounted(() => window.clearInterval(timer))
function mode(byCode:boolean,recover=false,create=false){
 showInvite.value=create;inviteCode.value=''
 register.value=create;agreed.value=false;
 reset.value=recover;codeLogin.value=byCode;challenge.value=code.value=password.value=error.value=''
}
watch(account, () => { challenge.value = ''; code.value = '' })

let legalRequest=0
async function legal() {
  const n=++legalRequest
  const lang = locale.value
  agreed.value = false
  document.value = undefined
  try {
    const result = await publicApi<Legal>('ranch', '/system/legal?locale=' + lang, undefined, AbortSignal.timeout(8000))
    if (n===legalRequest && lang === locale.value) { document.value = result; error.value = error.value === 'loadError' ? '' : error.value }
  } catch { if(n===legalRequest)error.value = 'loadError' }
}
watch(locale, () => { error.value = ''; void legal() }, { immediate: true })

async function send() {
  if(!validAccount.value||sending.value||countdown.value)return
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

function cancelSocial(){
  ticket.value=undefined
  linking.value=updated.value=false
  mode(false)
}
async function social(provider?:Provider){
  if(inviteCode.value.trim()&&!/^[a-f0-9]{8}$/i.test(inviteCode.value.trim())){
    error.value='inviteInvalid'
    return
  }
  loading.value=true
  error.value=''
  try{
    if(provider){
      const invitation=inviteCode.value
      cancelSocial()
      if(invitation){showInvite.value=true;inviteCode.value=invitation}
      ticket.value=await authorize(provider)
    }
    const result=await publicApi<Credentials>('ranch','/auth/social/sessions',{
      identity:ticket.value,client_id:crypto.randomUUID(),locale:locale.value,
      ...signupOptions(),
      action:'login',accepted_legal_version:agreed.value?document.value?.version:undefined,
    })
    session.save('ranch',result)
    await router.replace(homePath)
  }catch(e){
    if(e instanceof ApiError&&e.code==='LEGAL_VERSION_REQUIRED'){
      updated.value=true
      error.value='updated'
      await legal()
    }else if(e instanceof ApiError&&e.code==='ACCOUNT_EXISTS'){
      linking.value=true
      codeLogin.value=false
      challenge.value=code.value=password.value=''
      agreed.value=false
      updated.value=false
      error.value=''
    }else{
      if(!(e instanceof ApiError&&e.status===409))cancelSocial()
      error.value=e instanceof ApiError&&e.code==='INVITATION_INVALID'?'inviteInvalid':socialError(e)
    }
  }finally{loading.value=false}
}
async function submit() {
  if (loading.value || !canSubmit.value) return
  if(register.value&&inviteCode.value.trim()&&!/^[a-f0-9]{8}$/i.test(inviteCode.value.trim())){
    error.value='inviteInvalid'
    return
  }
  if(pending.value)return social()
  loading.value = true
  error.value = ''
  try {
    if(reset.value){
      await publicApi('ranch','/auth/password-reset',{challenge_id:challenge.value,code:code.value,new_password:password.value})
      mode(false);toast.success(t('resetOK'));return
    }
    const body = {
      link_identity:linking.value?ticket.value:undefined,
      client_id: crypto.randomUUID(), accepted_legal_version: consent.value && agreed.value ? document.value?.version : undefined,
      ...(register.value?{...signupOptions(),method:'register',password:password.value,challenge_id:challenge.value,code:code.value}:codeLogin.value ? { method: 'code', sign_in_only:true, challenge_id: challenge.value, code: code.value }
        : { method: 'password', identifier: identifier.value, password: password.value }),
    }
    const result = await publicApi<Credentials>('ranch', '/auth/sessions', body)
    session.save('ranch', result)
    await router.replace(homePath)
  } catch (e) {
    if (e instanceof ApiError && e.code === 'LEGAL_VERSION_REQUIRED') {
      updated.value=true;error.value = 'updated'
      await legal()
    } else if(e instanceof ApiError&&e.code==='IDENTITY_IN_USE') error.value='socialUsed'
    else if(e instanceof ApiError&&e.code==='INVITATION_INVALID') error.value='inviteInvalid'
    else if(e instanceof ApiError&&e.code==='ACCOUNT_EXISTS') error.value='accountExists'
    else if(e instanceof ApiError&&e.code==='REGISTRATION_REQUIRED') error.value='registerFirst'
    else if (e instanceof ApiError && e.status === 429) error.value = 'limited'
    else error.value = e instanceof ApiError && e.status < 500 ? (reset.value?'resetFail':'failed') : 'loadError'
  } finally { loading.value = false }
}
</script>

<template>
  <main class="login">
    <aside aria-hidden="true" class="landscape">
      <span>MOXTON &nbsp; / &nbsp; {{ t('ranch').toUpperCase() }}</span>
    </aside>
    <section class="form-pane">
      <form class="login-form" @submit.prevent="submit">
        <h1>{{ t(ticket&&linking?'socialBindExisting':reset?'resetPass':register?'createAccount':'ranch') }}</h1>
        <template v-if="ticket">
          <p v-if="linking">{{t('socialBindExistingHint')}}</p>
          <p v-else-if="pending&&!updated">{{t('socialSigningIn')}}</p>
          <button data-testid="login-social-cancel-btn" type="button" class="text-btn" :disabled="loading" @click="cancelSocial">{{ t('socialCancel') }}</button>
        </template>
        <button v-else-if="!reset" data-testid="login-register-toggle-btn" type="button" :disabled="loading" class="text-btn mb-4" @click="mode(!register,false,!register)">{{ t(register?'backSignIn':'createAccount') }}</button>
        <template v-if="!pending">
        <div v-if="!reset&&!register" class="tabs">
          <button v-for="method in [false, true]" :key="String(method)" :data-testid="method ? 'login-code-tab' : 'login-password-tab'" type="button" :aria-pressed="codeLogin === method"
            @click="mode(method)">{{ t(method ? 'byCode' : 'byPassword') }}</button>
        </div>
        <label for="account">{{ t(sms ? 'loginIdentifier' : 'loginEmail') }}</label>
        <div data-testid="login-account-field"><n-input v-model:value="account" size="large" :input-props="inputTestAttrs('login-account-input', { id: 'account', autocomplete: 'username' })"
          :placeholder="!sms ? 'name@example.com' : 'name@example.com / +61…'" /></div>
        <template v-if="!codeLogin">
          <label for="password">{{ t('password') }}</label>
          <div data-testid="login-password-field"><n-input v-model:value="password" size="large" type="password" :placeholder="t('enterPass')"
            show-password-on="click" :input-props="inputTestAttrs('login-password-input', { id: 'password', autocomplete: 'current-password' })" /></div>
          <button v-if="!linking" data-testid="login-forgot-btn" class="text-btn mt-2" type="button" @click="mode(true,true)">{{ t('forgot') }}</button>
        </template>
        <template v-else>
          <label for="code">{{ t('code') }}</label>
          <div class="flex gap-2">
            <n-input v-model:value="code" size="large" :maxlength="6" placeholder="000000"
              :input-props="inputTestAttrs('login-code-input', { id: 'code', inputmode: 'numeric', autocomplete: 'one-time-code' })" />
            <n-button data-testid="login-send-code-btn" style="min-width:112px;font-variant-numeric:tabular-nums" size="large" :loading="sending" :disabled="!!countdown || !validAccount" @click="send">
              {{ countdown ? t('resend', { n: countdown }) : t('send') }}
            </n-button>
          </div>
        </template>
        <template v-if="reset||register">
         <label for="new-password">{{t('newPass')}}</label>
         <n-input v-model:value="password" type="password" size="large" :maxlength="128" show-password-on="click" :placeholder="t('enterPass')" :input-props="inputTestAttrs('login-new-password-input', {id:'new-password',autocomplete:'new-password'})" />
         <button v-if="reset" data-testid="login-back-btn" class="text-btn mt-2" type="button" @click="mode(false)">{{t('byPassword')}}</button>
        </template>
        </template>
        <div v-if="register||(enabledProviders.length&&!reset&&!linking)" class="mt-2">
          <button type="button" data-testid="login-invite-toggle-btn" class="text-btn inline-link" :aria-expanded="showInvite" :disabled="loading"
            @click="showInvite=!showInvite;if(!showInvite)inviteCode='';error=''"><IconGlyph :name="showInvite ? 'minus' : 'plus'" :size="14" /><span>{{t(showInvite?'hideInviteCode':'haveInvite')}}</span></button>
          <template v-if="showInvite">
            <n-input v-model:value="inviteCode" size="large" :placeholder="t('inviteCode')" :input-props="inputTestAttrs('login-invite-input', {id:'invitation-code',autocomplete:'off','aria-label':t('inviteCode')})" @input="error=''"/>
            <small>{{t('joinOnSignup')}}</small>
          </template>
        </div>
        <div v-if="!reset" class="agreement">
          <input v-if="consent" id="accept" data-testid="login-legal-accept" v-model="agreed" type="checkbox" :disabled="!document">
          <div>
            <label v-if="consent" for="accept">{{ t('accept') }} </label>
            <button data-testid="login-terms-btn" type="button" class="link" :disabled="!document" @click="article = 'terms'; reading = true">{{ t('terms') }}</button>
            {{ t('and') }}
            <button data-testid="login-privacy-btn" type="button" class="link" :disabled="!document" @click="article = 'privacy'; reading = true">{{ t('privacy') }}</button>
          </div>
        </div>
        <p v-if="error || (consent&&!document)" role="alert" class="error">{{ t(error || 'loading') }}
          <button v-if="!document" data-testid="login-legal-retry-btn" class="link" type="button" @click="error = ''; legal()">{{ t('retry') }}</button>
        </p>
        <n-button v-if="!pending||consent" data-testid="login-submit-btn" attr-type="submit" type="primary" size="large" block :loading="loading" :disabled="!canSubmit">
          {{ t(reset?'resetPass':register?'createAccount':pending?'socialContinue':linking?'socialConfirm':'signin') }}
        </n-button>
        <div v-if="enabledProviders.length&&!ticket&&!reset&&!register" class="social-section">
          <div class="social-divider" data-testid="login-social-divider">
            <span>{{ t('socialDivider') }}</span>
          </div>
          <div class="social-options">
            <n-button v-for="provider in enabledProviders" :key="provider" :data-testid="`login-social-${provider}-btn`" class="social-btn" :disabled="loading" size="large" block @click="social(provider)">
              <span class="social-btn-inner">
                <svg v-if="provider === 'google'" class="social-logo" viewBox="0 0 24 24" width="18" height="18" aria-hidden="true">
                  <path fill="#4285F4" d="M22.56 12.25c0-.78-.07-1.53-.2-2.25H12v4.26h5.92a5.06 5.06 0 0 1-2.2 3.32v2.77h3.57c2.08-1.92 3.28-4.74 3.28-8.1z" />
                  <path fill="#34A853" d="M12 23c2.97 0 5.46-.98 7.28-2.66l-3.57-2.77c-.98.66-2.23 1.06-3.71 1.06-2.86 0-5.29-1.93-6.16-4.53H2.18v2.84C3.99 20.53 7.7 23 12 23z" />
                  <path fill="#FBBC05" d="M5.84 14.09c-.22-.66-.35-1.36-.35-2.09s.13-1.43.35-2.09V7.07H2.18C1.43 8.55 1 10.22 1 12s.43 3.45 1.18 4.93l2.85-2.22.81-.62z" />
                  <path fill="#EA4335" d="M12 5.38c1.62 0 3.06.56 4.21 1.64l3.15-3.15C17.45 2.09 14.97 1 12 1 7.7 1 3.99 3.47 2.18 7.07l3.66 2.84c.87-2.6 3.3-4.53 6.16-4.53z" />
                </svg>
                <svg v-else-if="provider === 'apple'" class="social-logo" viewBox="0 0 24 24" width="18" height="18" fill="currentColor" aria-hidden="true">
                  <path d="M17.05 20.28c-.98.95-2.05.8-3.08.35-1.09-.46-2.09-.48-3.24 0-1.44.62-2.2.44-3.06-.35C2.79 15.25 3.51 7.59 9.05 7.31c1.35.07 2.29.74 3.08.8 1.18-.24 2.31-.93 3.57-.84 1.51.12 2.65.72 3.4 1.8-3.12 1.87-2.38 5.98.48 7.13-.57 1.5-1.31 2.99-2.54 4.09zM12.03 7.25c-.15-2.23 1.66-4.07 3.74-4.25.29 2.58-2.34 4.5-3.74 4.25z" />
                </svg>
                <span>{{ t(provider==='apple'?'socialApple':'socialGoogle') }}</span>
              </span>
            </n-button>
          </div>
        </div>
      </form>
    </section>
    <PanelDialog v-if="reading" :title="t(article)+' · '+document?.version" @cancel="reading=false">
      <MarkdownText :source="article==='terms'?document?.terms_markdown:document?.privacy_markdown"/>
    </PanelDialog>
  </main>
</template>
<style scoped>
.social-section{margin-top:20px}
.social-divider{display:flex;align-items:center;gap:12px;margin-bottom:14px;color:var(--text-muted);font-size:13px}
.social-divider::before,.social-divider::after{content:'';flex:1;height:1px;background:var(--border-default)}
.social-options{display:grid;gap:12px}
.social-btn{height:46px;font-weight:500}
.social-btn-inner{display:inline-flex;align-items:center;justify-content:center;gap:10px}
.social-logo{flex:none;display:block}
</style>

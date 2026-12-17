<script setup lang="ts">
import { computed, onUnmounted, ref } from 'vue'
import { NButton, NInput } from 'naive-ui'
import { useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { ApiError, homePath, publicApi, useSession, type Credentials } from '../session'

type Challenge = {challenge_id:string;step:'enrol'|'verify';otpauth_uri?:string}
type Session = Credentials & {recovery_codes?:string[]}
const {t,locale}=useI18n(), router=useRouter(), session=useSession()
const email=ref(''),password=ref(''),code=ref(''),error=ref(''),qr=ref('')
const challenge=ref<Challenge>(),result=ref<Session>(),busy=ref(false),seconds=ref(0)
const method=ref<'totp'|'recovery'|'email'>('totp')
const valid=computed(()=>challenge.value?(method.value==='recovery'?/^[A-Z2-7]{16}$/i:/^\d{6}$/).test(code.value.trim()):email.value.trim()&&password.value)
let timer:number
onUnmounted(()=>window.clearInterval(timer))
function reset(){
 challenge.value=undefined;result.value=undefined;method.value='totp'
 code.value=qr.value=error.value=password.value=''
}
function finish(data:Session){
 session.save('admin',data)
 reset()
 void router.replace(homePath('admin'))
}
async function submit(send=false){
 if(busy.value)return
 if(result.value)return finish(result.value)
 if(!send&&!valid.value)return
 busy.value=true;error.value=''
 try{
  const challenge_id=challenge.value?.challenge_id
  if(send){
   const data=await publicApi<{retry_after:number}>('admin','/auth/mfa/email',{challenge_id,locale:locale.value})
   seconds.value=data.retry_after
   window.clearInterval(timer)
   timer=window.setInterval(()=>{if(--seconds.value<=0) window.clearInterval(timer)},1000)
   return
  }
  const data=await publicApi<Session|Challenge>('admin',challenge_id?'/auth/mfa/verify':'/auth/sessions',challenge_id?{challenge_id,method:method.value,code:code.value.trim().toUpperCase()}:{email:email.value.trim(),password:password.value})
  reset()
  if('step' in data){
   challenge.value=data
   if(data.otpauth_uri)qr.value=await (await import('qrcode')).toDataURL(data.otpauth_uri,{width:240,margin:4})
  }else if(data.recovery_codes)result.value=data
  else finish(data)
 }catch(e){
  error.value=e instanceof ApiError&&e.status===429?'limited':send?'loadError':challenge.value?'factorError':'failed'
 }finally{busy.value=false}
}
</script>
<template>
 <form class="login-form" @submit.prevent="submit()">
  <h1>{{ t(result?'saveCodes':challenge?(challenge.step==='enrol'?'enrol':'verifyFactor'):'admin') }}</h1>
  <template v-if="result">
   <p>{{ t('codesNote') }}</p>
   <div class="codes"><code v-for="item in result.recovery_codes" :key="item">{{ item }}</code></div>
  </template>
  <template v-else-if="challenge">
   <template v-if="challenge.step==='enrol'">
    <p>{{ t('scanFactor') }}</p>
    <img v-if="qr" :src="qr" :alt="t('enrol')" width="240" height="240">
   </template>
   <template v-else>
    <div class="tabs">
     <button v-for="m in (['totp','recovery','email'] as const)" :key="m" :aria-pressed="method===m" type="button" :disabled="busy" @click="method=m;code=error=''">{{ t(m==='email'?'backup':m) }}</button>
    </div>
    <p v-if="method!=='totp'">{{ t('rebindNote') }}</p>
   </template>
   <label for="factor">{{ t(method==='email'?'backup':method) }}</label>
   <n-input v-model:value="code" size="large" :maxlength="method==='recovery'?16:6" :input-props="{id:'factor',autocomplete:'one-time-code',inputmode:method==='recovery'?'text':'numeric'}" />
   <button v-if="method==='email'" type="button" class="text-btn" :disabled="busy||seconds>0" @click="submit(true)">{{ seconds?t('resend',{n:seconds}):t('send') }}</button>
  </template>
  <template v-else>
   <p class="muted">{{ t('adminNote') }}</p>
   <label for="account">{{ t('email') }}</label>
   <n-input v-model:value="email" size="large" :input-props="{id:'account',autocomplete:'username'}" placeholder="name@example.com"/>
   <label for="password">{{ t('password') }}</label>
   <n-input v-model:value="password" type="password" size="large" show-password-on="click" :input-props="{id:'password',autocomplete:'current-password'}" :placeholder="t('enterPass')"/>
  </template>
  <p v-if="error" role="alert" class="error">{{ t(error) }}</p>
  <n-button attr-type="submit" type="primary" size="large" block :loading="busy" :disabled="!result&&!valid">{{ t(result?'storedCodes':challenge?'verifyFactor':'signin') }}</n-button>
  <button v-if="challenge" type="button" :disabled="busy" class="text-btn mt-2" @click="reset">{{ t('backSignIn') }}</button>
  <router-link v-if="!result" class="switch" to="/login">{{ t('ranchLink') }} ↗</router-link>
 </form>
</template>
<style scoped>
.codes{display:grid;grid-template-columns:repeat(auto-fit,minmax(155px,1fr));gap:12px;margin:20px 0;user-select:all}
.tabs{flex-wrap:wrap;gap:16px}
</style>

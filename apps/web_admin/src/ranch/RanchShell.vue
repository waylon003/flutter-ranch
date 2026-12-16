<script setup lang="ts">
import {NPopover,NDrawer,NSkeleton} from 'naive-ui'
import {allowExit} from '../guard'
import AccountMenu,{type Profile} from './AccountMenu.vue'
import { watchEffect,computed, onMounted, provide, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { useSession } from '../session'
import { membershipKey, useAction, type Membership, type Invitation } from './workspace'
import IconGlyph from './IconGlyph.vue'
import PanelDialog from './PanelDialog.vue'
import RanchEditor from './RanchEditor.vue'

const emit=defineEmits<{ logout: [] }>()
const session = useSession()
const { t, locale } = useI18n()
const route = useRoute()
const router = useRouter()
const { busy, error, run } = useAction()
const profile=ref<Profile>()
const nav=ref(false), picker=ref(false), term=ref('')
const members = ref<Membership[]>([])
const matches=computed(()=>members.value.filter(m=>m.ranch.name.toLowerCase().includes(term.value.toLowerCase())))
const activeId = ref('')
const updatedAt=ref<number>()
const ready = ref(false)
const revision = ref(0)
const invitations = ref<Invitation[]>([])
const modal = ref<'inbox' | 'new' | 'edit' | ''>('')
const current = computed(() => members.value.find(m => m.ranch.id === activeId.value))
provide(membershipKey, current)
const canManage = computed(() => ['admin', 'owner'].includes(current.value?.role ?? ''))
const links = computed(() => ['overview', 'zones', 'devices', 'wool', 'camera', 'livestock', ...(canManage.value ? ['members'] : [])])
const section = computed(() => route.path.split('/').at(-1)!)
const title = computed(() => t('nav_' + section.value))

watchEffect(()=>{document.title=[title.value,current.value?.ranch.name,'Moxton Ranch'].filter(Boolean).join(' · ')})
async function select(id: string) {
  if (id && activeId.value !== id) await session.api('ranch', '/me', 'PATCH', { active_ranch_id: id })
  activeId.value = id
  if (section.value === 'members' && !canManage.value) await router.replace('/ranch/overview')
}

async function reload(preferred?: string) {
  const [user, list, inbox] = await Promise.all([
    session.api<Profile>('ranch', '/me'),
    session.api<Membership[]>('ranch', '/ranches'),
    session.api<Invitation[]>('ranch', '/me/ranch-invitations'),
  ])
  profile.value=user; members.value = list
  invitations.value = inbox
  activeId.value = user.active_ranch_id ?? ''
  const id = preferred ?? activeId.value
  await select(list.find(m => m.ranch.id === id)?.ranch.id ?? list[0]?.ranch.id ?? '')
  ready.value = true
  revision.value++
}
async function refresh() { if(await allowExit())await run(() => reload()) }
async function change(id?:string){
 picker.value=false;term.value=''
 if(!await allowExit())return
 if(!id){modal.value='new';return}
 if(id!==activeId.value)void run(async()=>{await select(id);await router.replace({path:route.path,query:{}})})
}
async function editRanch(){
  picker.value=false
  term.value=''
  if(await allowExit())modal.value='edit'
}
function inbox() {
  modal.value = 'inbox'
  void run(async () => { invitations.value = await session.api('ranch', '/me/ranch-invitations') })
}
async function accept(invitation: Invitation) {
 if(!await allowExit())return
  void run(async () => {
    await session.api('ranch', '/me/ranch-invitations/' + invitation.id + '/accept', 'POST')
    modal.value = ''
    await reload(invitation.ranch_id)
  })
}
onMounted(() => refresh())
</script>

<template>
  <div class="workbench">
    <header class="worktop">
      <button v-if="current" class="icon-btn menu-toggle" :aria-label="t('navMenu')" @click="nav=true">☰</button>
      <router-link class="wordmark" to="/ranch/overview">
        <img class="brand-logo" src="/moxton-logo.png" width="741" height="178" alt="Moxton Robotics">
      </router-link>
      <NPopover v-if="current" v-model:show="picker" trigger="click" placement="bottom-start" :show-arrow="false">
       <template #trigger><button class="ranch-picker split" :aria-label="t('switchRanch')" :disabled="busy"><span>{{current.ranch.name}}</span>⌄</button></template>
       <div class="choices">
        <input v-model="term" class="field" type="search" :placeholder="t('ranchName')">
        <div class="choice-list"><button v-for="m in matches" :key="m.ranch.id" class="zone-choice" :aria-pressed="activeId===m.ranch.id" @click="change(m.ranch.id)">
        <b>{{activeId===m.ranch.id?'✓ ':''}}{{m.ranch.name}}</b><small>{{m.ranch.state_code}} · {{t('role_'+m.role)}}</small></button></div>
        <button v-if="current.role==='owner'" class="zone-choice" @click="editRanch">{{t('editRanch')}}</button>
        <button class="zone-choice" @click="change()">＋ {{t('newRanch')}}</button>
       </div>
      </NPopover>
      <div class="cluster top-actions">
        <button class="icon-btn inbox" :aria-label="t('inbox')" :title="t('inbox')" :disabled="busy" @click="inbox">
          <IconGlyph name="mail" /><b v-if="invitations.length">{{ invitations.length }}</b>
        </button>
        <button class="link" @click="locale = locale === 'zh-CN' ? 'en-AU' : 'zh-CN'">{{ locale === 'zh-CN' ? 'English' : '中文' }}</button>
        <AccountMenu v-if="profile" :user="profile" @updated="profile=$event" @logout="emit('logout')"/>
      </div>
    </header>
    <aside v-if="current" class="work-nav">
      <small>{{ t('ranch') }}</small>
      <nav>
        <router-link v-for="item in links" :key="item" :to="'/ranch/' + item">
          <IconGlyph :name="item" />{{ t('nav_' + item) }}
        </router-link>
      </nav>
      <div class="role-summary">
        <b>{{ t('role_' + current.role) }}</b>
        <div>{{ current.ranch.locality }}, {{ current.ranch.state_code }}</div>
        <div>{{ current.ranch.time_zone }}</div>
      </div>
    </aside>
<NDrawer v-model:show="nav" placement="left" :width="270"><aside v-if="current" class="mobile-nav work-nav">
      <small>{{ t('ranch') }}</small>
      <nav @click="nav=false">
        <router-link v-for="item in links" :key="item" :to="'/ranch/' + item">
          <IconGlyph :name="item" />{{ t('nav_' + item) }}
        </router-link>
      </nav>
      <div class="role-summary">
        <b>{{ t('role_' + current.role) }}</b>
        <div>{{ current.ranch.locality }}, {{ current.ranch.state_code }}</div>
        <div>{{ current.ranch.time_zone }}</div>
      </div>
    </aside></NDrawer>
    <main class="work-main" :class="{ 'no-nav': !current }">
      <div class="heading-row">
        <h1>{{ current ? title : t('ranch') }}</h1>
        <small v-if="updatedAt&&section==='overview'" class="push">{{t('stamp')}} {{new Date(updatedAt).toLocaleTimeString(locale,{hour:'2-digit',minute:'2-digit'})}}</small>
        <button class="btn" :disabled="busy" @click="refresh()"><IconGlyph name="refresh" />{{ t('refresh') }}</button>
      </div>
      <p v-if="error && modal !== 'inbox'" class="alert" role="alert">{{ t(error) }}</p>
      <NSkeleton v-if="!ready && busy" :repeat="4" height="52px"/>
      <template v-else-if="current">
        <p v-if="!links.includes(section)" class="empty">{{ t('denied') }}</p>
        <router-view v-else v-slot="{Component}"><component :is="Component" :key="[activeId,current.role,route.path,revision].join(':')" v-bind="section==='overview'?{modelValue:updatedAt,'onUpdate:modelValue':(v:number)=>updatedAt=v}:{}"/></router-view>
      </template>
      <section v-else-if="ready" class="card empty">
        <h2>{{ t('joinRanch') }}</h2>
        <div class="cluster justify-center mt-5">
          <button class="btn" @click="inbox">{{ t('inbox') }} ({{ invitations.length }})</button>
          <button class="btn primary" @click="modal = 'new'">{{ t('newRanch') }}</button>
        </div>
      </section>
    </main>
    <PanelDialog v-if="modal === 'inbox'" :title="t('inbox')" :error="error" :busy="busy" @cancel="modal = ''">
      <p v-if="!invitations.length" class="muted">{{ t(busy ? 'loading' : 'noInvites') }}</p>
      <div v-for="invite in invitations" :key="invite.id" class="split row-line">
        <div><b>{{ invite.ranch_name }}</b> · {{ t('role_' + invite.role) }}
          <div class="muted">{{ t('expires') }} {{ new Date(invite.expires_at).toLocaleString(locale) }}</div>
        </div>
        <button type="button" class="btn primary" :disabled="busy" @click="accept(invite)">{{ t('acceptInvite') }}</button>
      </div>
    </PanelDialog>
    <RanchEditor v-if="modal === 'new' || modal === 'edit'" :ranch="modal === 'edit' ? current?.ranch : undefined"
      @cancel="modal = ''" @saved="id => { modal = ''; run(()=>reload(id)) }" />
  </div>
</template>

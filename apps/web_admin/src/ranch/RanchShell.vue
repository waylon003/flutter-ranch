<script setup lang="ts">
import { NButton, NColorPicker, NForm, NFormItem, NInput, NPopover, NSkeleton } from 'naive-ui'
import { allowExit } from '../guard'
import { inputTestAttrs } from '../components/ui'
import WorkspaceNav from '../WorkspaceNav.vue'
import AccountMenu,{type Profile} from './AccountMenu.vue'
import { nextTick, watchEffect,computed, onMounted, provide, ref } from 'vue'
import { useRoute, useRouter } from 'vue-router'
import { useI18n } from 'vue-i18n'
import { useSession } from '../session'
import { membershipKey, useAction, type Membership, type Invitation } from './workspace'
import IconGlyph from './IconGlyph.vue'
import PanelDialog from './PanelDialog.vue'
import RanchEditor from './RanchEditor.vue'
import { ACCENT_LIST, NEUTRALS, RADII, useThemeMode, type ThemeMode } from '../styles/themeMode'

const emit=defineEmits<{ logout: [] }>()
const session = useSession()
const { t, locale } = useI18n()
const {
  themeMode, theme, accentPreset, customColor, neutral, radius, isDefaultTheme,
  setThemeMode, setAccentPreset, setCustomColor, resetTheme,
} = useThemeMode()
const colorPicker = ref<HTMLElement>()
const colorOpen = ref(false)
async function showColorPicker(show: boolean) {
  colorOpen.value = show
  if (!show) return
  // 原生取色器没有 input-props，面板挂载后为唯一的 HEX 输入框补上标识。
  await nextTick()
  const input = colorPicker.value?.querySelector('input')
  if (input) {
    input.dataset.testid = 'theme-custom-color-input'
    input.setAttribute('aria-label', t('themeCustomColor') + ' (Hex)')
  }
}
const themeOpen = ref(false)
const themeModes: { id: ThemeMode; icon: string; labelKey: string }[] = [
  { id: 'dark', icon: 'moon', labelKey: 'themeDark' },
  { id: 'light', icon: 'sun', labelKey: 'themeLight' },
  { id: 'system', icon: 'monitor', labelKey: 'themeSystem' },
]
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
const invitations = ref<Invitation[]>([])
const modal = ref<'inbox' | 'new' | 'code' | ''>('')
const inviteCode = ref('')
const current = computed(() => members.value.find(m => m.ranch.id === activeId.value))
provide(membershipKey, current)
const canManage = computed(() => ['admin', 'owner'].includes(current.value?.role ?? ''))
const canManageEnterprises = computed(() => {
  const perms = current.value?.effective_perms
  return perms?.asset.level === 'admin' || perms?.finance.level === 'admin'
})
const assetLevel = computed(() => current.value?.effective_perms?.asset?.level ?? ({ owner: 'admin', admin: 'admin', operator: 'operate', viewer: 'read' } as const)[current.value?.role ?? 'viewer'])
const taskLevel = computed(() => current.value?.effective_perms?.task?.level ?? ({ owner: 'admin', admin: 'admin', operator: 'operate', viewer: 'read' } as const)[current.value?.role ?? 'viewer'])
const financeLevel = computed(() => current.value?.effective_perms?.finance?.level ?? ({ owner: 'admin', admin: 'operate', operator: 'none', viewer: 'none' } as const)[current.value?.role ?? 'viewer'])
const links = computed(() => ['overview', 'zones', 'devices', 'wool', 'camera', 'livestock', ...(['read','operate','admin'].includes(taskLevel.value) ? ['tasks'] : []), 'calendar', ...(['read','operate','admin'].includes(assetLevel.value) ? ['inventory', 'assets'] : []), ...(canManageEnterprises.value ? ['enterprises'] : []), ...(['read','operate','admin'].includes(financeLevel.value) ? ['finance'] : []), ...(canManage.value ? ['members'] : []), 'settings'])
const section = computed(() => route.path.split('/').at(-1)!)
const canvas = computed(() => !!current.value && section.value === 'zones')
const label = (item:string) => t(item === 'settings' ? 'ranchSettings' : 'nav_' + item)
const title = computed(() => label(section.value))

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
  if(!ready.value && !list.length && inbox.length) modal.value='inbox'
  ready.value = true
}
async function refresh() { await run(() => reload()) }
async function change(id?:string){
 picker.value=false;term.value=''
 if(!await allowExit())return
 if(!id){modal.value='new';return}
 if(id!==activeId.value)void run(async()=>{await select(id);await router.replace({path:route.path,query:{}})})
}
function manage(){
  picker.value=false
  term.value=''
  void router.push('/ranch/settings')
}
function inbox() {
  modal.value = 'inbox'
  void run(async () => { invitations.value = await session.api('ranch', '/me/ranch-invitations') })
}
function openCodeClaim() {
  inviteCode.value = ''
  error.value = ''
  modal.value = 'code'
  picker.value = false
}
function claimByCode() {
  const code = inviteCode.value.trim().toUpperCase()
  if (!/^[A-F0-9]{8}$/.test(code)) {
    error.value = 'inviteCodeLength'
    return
  }
  void run(async () => {
    const joined = await session.api<Membership>('ranch', '/me/ranch-invitations/accept-code', 'POST', {invitation_code: code})
    modal.value = ''
    await reload(joined.ranch.id)
  })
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
      <button v-if="current" class="icon-btn menu-toggle" data-testid="mobile-nav-btn" :aria-label="t('navMenu')" @click="nav=true">
        <IconGlyph name="menu" :size="20" />
      </button>
      <router-link class="wordmark" to="/ranch/overview">
        <img class="brand-logo" src="/moxton-logo.png" width="741" height="178" alt="Moxton Robotics">
      </router-link>
      <NPopover v-if="current" v-model:show="picker" trigger="click" placement="bottom-start" :show-arrow="false">
       <template #trigger>
        <button class="ranch-picker split" data-testid="ranch-picker-btn" :aria-label="t('switchRanch')" :aria-expanded="picker" :disabled="busy">
          <span>{{ current.ranch.name }}</span>
          <IconGlyph name="chevronDown" :size="15" class="ranch-picker__chevron" :class="{ 'is-open': picker }" />
        </button>
       </template>
       <div class="choices">
        <NInput
          v-model:value="term"
          clearable
          size="small"
          class="mb-2"
          :placeholder="t('ranchName')"
          :input-props="inputTestAttrs('ranch-picker-search-input', { type: 'search', 'aria-label': t('ranchName') })"
        />
        <div class="choice-list"><button v-for="m in matches" :data-testid="'ranch-option-' + m.ranch.id" :key="m.ranch.id" class="zone-choice" :aria-pressed="activeId===m.ranch.id" @click="change(m.ranch.id)">
        <b class="ranch-choice-title"><IconGlyph v-if="activeId===m.ranch.id" name="check" :size="14" class="ranch-choice-check" /><span>{{ m.ranch.name }}</span></b><small>{{m.ranch.state_code || t('locationPending')}} · {{t('role_'+m.role)}}</small></button></div>
        <button class="zone-choice ranch-choice-action" @click="manage"><span>{{ t('manageRanches') }}</span><IconGlyph name="arrowRight" :size="15" /></button>
        <button class="zone-choice ranch-choice-action" @click="openCodeClaim"><span>{{ t('joinByCode') }}</span><IconGlyph name="arrowRight" :size="15" /></button>
        <button class="zone-choice ranch-choice-action ranch-choice-action--lead" @click="change()"><IconGlyph name="plus" :size="15" /><span>{{ t('newRanch') }}</span></button>
       </div>
      </NPopover>
      <div class="cluster top-actions">
        <button class="icon-btn inbox" :aria-label="t('inbox')" :title="t('inbox')" :disabled="busy" @click="inbox">
          <IconGlyph name="mail" :size="18" /><b v-if="invitations.length">{{ invitations.length }}</b>
        </button>
        <NPopover v-model:show="themeOpen" @update:show="colorOpen = false" trigger="click" placement="bottom-end" :show-arrow="false">
          <template #trigger>
            <button
              type="button"
              class="icon-btn theme-trigger"
              data-testid="theme-picker-btn"
              :aria-label="t('themeSettings')"
              :aria-expanded="themeOpen"
              :title="t('themeSettings')"
            >
              <IconGlyph name="palette" :size="18" />
              <span class="theme-trigger__dot" aria-hidden="true" />
            </button>
          </template>
          <div class="theme-popover" data-testid="theme-picker-popover">
            <div class="theme-popover__group">
              <span class="theme-popover__label">{{ t('themeMode') }}</span>
              <div class="theme-mode-segment" role="group" :aria-label="t('themeMode')">
                <button
                  v-for="modeItem in themeModes"
                  :key="modeItem.id"
                  type="button"
                  class="theme-mode-btn"
                  :class="{ 'is-active': themeMode === modeItem.id }"
                  :aria-pressed="themeMode === modeItem.id"
                  :data-testid="'theme-mode-' + modeItem.id"
                  @click="setThemeMode(modeItem.id)"
                >
                  <IconGlyph :name="modeItem.icon" :size="14" />
                  <span>{{ t(modeItem.labelKey) }}</span>
                </button>
              </div>
            </div>
            <div class="theme-popover__group">
              <span class="theme-popover__label">{{ t('themeAccent') }}</span>
              <div class="theme-accent-row" role="group" :aria-label="t('themeAccent')">
                <button
                  v-for="item in ACCENT_LIST"
                  :key="item.id"
                  type="button"
                  class="theme-swatch"
                  :class="{ 'is-active': !customColor && accentPreset === item.id }"
                  :style="{ '--swatch': item.swatch }"
                  :aria-label="t('themeAccent_' + item.id)"
                  :aria-pressed="!customColor && accentPreset === item.id"
                  :title="t('themeAccent_' + item.id)"
                  :data-testid="'theme-accent-' + item.id"
                  @click="setAccentPreset(item.id)"
                >
                  <span class="theme-swatch__dot">
                    <IconGlyph v-if="!customColor && accentPreset === item.id" name="check" :size="12" :stroke-width="2.5" />
                  </span>
                </button>
                <div ref="colorPicker" class="theme-custom" :class="{ 'is-active': customColor }">
                  <NColorPicker
                    data-testid="theme-custom-color"
                    :value="customColor ?? theme.swatch"
                    :modes="['hex']"
                    :show-alpha="false"
                    :to="false"
                    :show="colorOpen"
                    placement="bottom-end"
                    size="small"
                    :title="t('themeCustomColor')"
                    @update:show="showColorPicker"
                    @update:value="setCustomColor"
                    @keydown.esc.stop="showColorPicker(false)"
                  >
                    <template #label>
                      <button
                        type="button"
                        class="theme-custom__label"
                        data-testid="theme-custom-color-btn"
                        :aria-label="t('themeCustomColor')"
                        :aria-expanded="colorOpen"
                      >{{ customColor ?? t('themeCustomColor') }}</button>
                    </template>
                  </NColorPicker>
                </div>
              </div>
            </div>
            <div class="theme-popover__group">
              <span class="theme-popover__label">{{ t('themeNeutral') }}</span>
              <div class="theme-mode-segment" role="group" :aria-label="t('themeNeutral')">
                <button
                  v-for="id in NEUTRALS"
                  :key="id"
                  type="button"
                  class="theme-mode-btn"
                  :class="{ 'is-active': neutral === id }"
                  :aria-pressed="neutral === id"
                  :data-testid="'theme-neutral-' + id"
                  @click="neutral = id"
                >
                  <span class="theme-neutral-dot" :class="id" aria-hidden="true" />
                  {{ t('themeNeutral_' + id) }}
                </button>
              </div>
            </div>
            <div class="theme-popover__group">
              <span class="theme-popover__label">{{ t('themeRadius') }}</span>
              <div class="theme-mode-segment" role="group" :aria-label="t('themeRadius')">
                <button
                  v-for="(px, id) in RADII"
                  :key="id"
                  type="button"
                  class="theme-mode-btn"
                  :class="{ 'is-active': radius === id }"
                  :aria-pressed="radius === id"
                  :data-testid="'theme-radius-' + id"
                  @click="radius = id"
                >
                  <span class="theme-corner" :style="{ borderTopLeftRadius: px + 'px' }" aria-hidden="true" />
                  {{ px }}px
                </button>
              </div>
            </div>
            <div class="theme-popover__foot">
              <button
                type="button"
                class="theme-reset-btn"
                data-testid="theme-reset-btn"
                :disabled="isDefaultTheme"
                @click="resetTheme"
              >
                <IconGlyph name="rotateCcw" :size="13" />
                <span>{{ t('themeReset') }}</span>
              </button>
            </div>
          </div>
        </NPopover>
        <button type="button" class="top-pill-btn" data-testid="locale-toggle-btn" @click="locale = locale === 'zh-CN' ? 'en-AU' : 'zh-CN'">{{ t('switchLanguage') }}</button>
        <AccountMenu v-if="profile" :user="profile" @updated="profile=$event" @logout="emit('logout')"/>
      </div>
    </header>
    <WorkspaceNav v-if="current" v-model="nav">
      <small>{{ t('ranch') }}</small>
      <nav>
        <router-link v-for="item in links" :key="item" :title="label(item)" :aria-label="label(item)" :data-testid="'nav-' + item" :to="'/ranch/' + item">
          <IconGlyph :name="item" /><span class="nav-label">{{ label(item) }}</span>
        </router-link>
      </nav>
      <div class="role-summary">
        <b>{{ t('role_' + current.role) }}</b>
        <div v-if="current.ranch.locality">{{ current.ranch.locality }}, {{ current.ranch.state_code }}</div>
        <router-link v-else-if="current.role==='owner'" data-testid="ranch-set-location-link" to="/ranch/settings">{{t('setLocation')}}</router-link>
        <div v-else>{{t('locationPending')}}</div>
        <div>{{ current.ranch.time_zone }}</div>
      </div>
    </WorkspaceNav>
    <main class="work-main" :class="{ 'no-nav': !current, 'full-bleed': canvas }">
      <div v-if="!canvas" class="heading-row">
        <h1>{{ current ? title : t('ranch') }}</h1>
        <small v-if="updatedAt&&section==='overview'" class="push">{{t('stamp')}} {{new Date(updatedAt).toLocaleTimeString(locale,{hour:'2-digit',minute:'2-digit'})}}</small>
        <div id="page-actions" class="cluster"/>
        <NButton v-if="error" :disabled="busy" @click="refresh()">{{t('retry')}}</NButton>
      </div>
      <p v-if="error && modal !== 'inbox' && modal !== 'code'" class="alert" role="alert">{{ t(error) }}</p>
      <NSkeleton v-if="!ready && busy" :repeat="4" height="52px"/>
      <template v-else-if="current">
        <p v-if="!links.includes(section)" class="empty">{{ t('denied') }}</p>
        <router-view v-else v-slot="{Component}"><component :is="Component" :key="[activeId,current.role,route.path].join(':')" v-bind="section==='overview'?{modelValue:updatedAt,'onUpdate:modelValue':(v:number)=>updatedAt=v}:section==='settings'?{members,invitations,busy,current,onChange:change,onAccept:accept,onReload:refresh}:{}"/></router-view>
      </template>
      <section v-else-if="ready" class="card empty">
        <h2>{{ t('joinRanch') }}</h2>
        <div class="cluster justify-center mt-5">
          <NButton @click="inbox">{{ t('inbox') }} ({{ invitations.length }})</NButton>
          <NButton @click="openCodeClaim">{{t('joinByCode')}}</NButton>
          <NButton type="primary" @click="modal = 'new'">{{ t('newRanch') }}</NButton>
        </div>
      </section>
    </main>
    <PanelDialog v-if="modal === 'inbox'" :title="t('inbox')" :error="error" :busy="busy" @cancel="modal = ''">
      <p v-if="!invitations.length" class="muted">{{ t(busy ? 'loading' : 'noInvites') }}</p>
      <div v-for="invite in invitations" :key="invite.id" class="split row-line">
        <div><b>{{ invite.ranch_name }}</b> · {{ t('role_' + invite.role) }}
          <div class="muted">{{ t('expires') }} {{ new Date(invite.expires_at).toLocaleString(locale) }}</div>
        </div>
        <NButton type="primary" :disabled="busy" :data-testid="'ranch-accept-' + invite.id" @click="accept(invite)">{{ t('acceptInvite') }}</NButton>
      </div>
    </PanelDialog>
    <PanelDialog v-else-if="modal === 'code'" :title="t('joinByCode')" action="joinByCode" :error="error"
      :busy="busy" :disabled="!/^[a-f0-9]{8}$/i.test(inviteCode)" :dirty="!!inviteCode"
      @cancel="modal = ''; inviteCode = ''; error = ''" @submit="claimByCode">
      <NForm label-placement="top" :show-feedback="false" @submit.prevent="claimByCode">
        <NFormItem :label="t('inviteCode')" required>
          <NInput
            :value="inviteCode"
            clearable
            :maxlength="8"
            :input-props="inputTestAttrs('join-ranch-code-input', { id: 'join-ranch-code', autocapitalize: 'characters', autocomplete: 'off', spellcheck: false, 'aria-label': t('inviteCode') })"
            @update:value="v => { inviteCode = v.replace(/[^a-f0-9]/gi, '').toUpperCase(); error = '' }"
          />
        </NFormItem>
        <small class="muted">{{ t('joinCodeHelp') }}</small>
      </NForm>
    </PanelDialog>
    <RanchEditor v-if="modal === 'new'"
      @cancel="modal = ''" @saved="id => { modal = ''; run(()=>reload(id)) }" />
  </div>
</template>

<style scoped>
.ranch-picker__chevron {
  color: var(--text-secondary);
  transition: transform 0.16s ease;
}
.ranch-picker__chevron.is-open {
  transform: rotate(180deg);
}
.ranch-choice-title {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  min-width: 0;
}
.ranch-choice-title span {
  overflow: hidden;
  text-overflow: ellipsis;
}
.ranch-choice-check {
  color: var(--brand-accent);
}
.ranch-choice-action {
  display: flex;
  align-items: center;
  justify-content: space-between;
  gap: 8px;
}
.ranch-choice-action--lead {
  justify-content: flex-start;
}
.theme-trigger {
  position: relative;
  color: var(--text-secondary);
}
.theme-trigger:hover {
  color: var(--ink);
}
.theme-trigger__dot {
  position: absolute;
  right: 5px;
  bottom: 5px;
  width: 7px;
  height: 7px;
  border-radius: 50%;
  background: var(--brand-accent);
  box-shadow: 0 0 0 1.5px var(--bg-surface);
}
.theme-popover {
  width: min(284px, calc(100vw - 42px));
  display: grid;
  gap: 14px;
  padding: 4px 2px;
}
.theme-popover__group {
  display: grid;
  gap: 8px;
}
.theme-popover__label {
  font-size: 11.5px;
  font-weight: 600;
  letter-spacing: 0.03em;
  color: var(--text-secondary);
}
.theme-mode-segment {
  display: grid;
  grid-template-columns: repeat(3, minmax(0, 1fr));
  gap: 3px;
  padding: 3px;
  border-radius: var(--radius-control);
  background: var(--nav);
  border: 1px solid var(--border-hairline);
}
.theme-mode-btn {
  display: inline-flex;
  align-items: center;
  justify-content: center;
  gap: 5px;
  min-height: 30px;
  padding: 4px 6px;
  border: 1px solid transparent;
  border-radius: var(--radius-small);
  background: transparent;
  color: var(--text-secondary);
  font-size: 12px;
  font-weight: 550;
  white-space: nowrap;
  transition: background-color 150ms var(--ease-ui), color 150ms var(--ease-ui), border-color 150ms var(--ease-ui);
}
.theme-mode-btn:hover {
  color: var(--ink);
  background: var(--bg-hover);
}
.theme-mode-btn.is-active {
  background: var(--bg-elevated);
  border-color: var(--border-strong);
  color: var(--ink);
  box-shadow: var(--shadow-control);
}
.theme-accent-row {
  display: flex;
  align-items: center;
  gap: 8px;
}
.theme-custom {
  flex: 1;
  min-width: 0;
  border-radius: var(--radius-control);
}
.theme-custom :deep(.n-color-picker-trigger__fill) {
  overflow: hidden;
  border-radius: var(--radius-small);
}
.theme-custom.is-active {
  box-shadow: var(--focus);
}
.theme-custom__label {
  padding: 0;
  border: none;
  background: transparent;
  font-size: 12px;
  font-weight: 600;
}
.theme-neutral-dot {
  width: 12px;
  height: 12px;
  border-radius: 50%;
  background: #71717A;
}
.theme-neutral-dot.slate { background: #647D9C; }
.theme-neutral-dot.stone { background: #917C70; }
.theme-corner {
  width: 13px;
  height: 13px;
  border: solid currentColor;
  border-width: 2px 0 0 2px;
}
.theme-swatch {
  display: inline-grid;
  place-items: center;
  width: 32px;
  height: 32px;
  padding: 0;
  border-radius: 999px;
  border: 1.5px solid var(--border-hairline);
  background: transparent;
  transition: border-color 150ms var(--ease-ui), transform 150ms var(--ease-ui), box-shadow 150ms var(--ease-ui);
}
.theme-swatch:hover {
  border-color: var(--swatch);
  transform: scale(1.06);
}
.theme-swatch.is-active {
  border-color: var(--swatch);
  box-shadow: 0 0 0 2px color-mix(in srgb, var(--swatch) 28%, transparent);
}
.theme-swatch__dot {
  display: inline-grid;
  place-items: center;
  width: 22px;
  height: 22px;
  border-radius: 999px;
  background: var(--swatch);
  color: #FFFFFF;
}
.theme-popover__foot {
  padding-top: 10px;
  border-top: 1px solid var(--border-hairline);
  display: flex;
  justify-content: flex-end;
}
.theme-reset-btn {
  display: inline-flex;
  align-items: center;
  gap: 6px;
  padding: 5px 10px;
  border: 0;
  border-radius: var(--radius-small);
  background: transparent;
  color: var(--text-secondary);
  font-size: 12px;
  font-weight: 550;
  transition: background-color 150ms var(--ease-ui), color 150ms var(--ease-ui);
}
.theme-reset-btn:hover:not(:disabled) {
  background: var(--bg-hover);
  color: var(--ink);
}
.theme-reset-btn:disabled {
  opacity: 0.45;
  cursor: default;
}
</style>

import {onScopeDispose} from 'vue'
import {useDialog} from 'naive-ui'
import {useI18n} from 'vue-i18n'
import {onBeforeRouteLeave,onBeforeRouteUpdate} from 'vue-router'
const guards=new Set<()=>Promise<boolean>>()
export async function allowExit(){
 for(const guard of guards)if(!await guard())return false
 return true
}
export function useDirty(dirty:()=>boolean,routeGuard=true){
 const dialog=useDialog(),{t}=useI18n()
 const ask=async()=>!dirty()||new Promise<boolean>(resolve=>{
  dialog.warning({title:t('discard'),positiveText:t('leave'),negativeText:t('cancel'),maskClosable:false,
   positiveButtonProps:{'data-testid':'dirty-guard-confirm-btn'} as Record<string,string>,
   negativeButtonProps:{'data-testid':'dirty-guard-cancel-btn'} as Record<string,string>,
   onPositiveClick:()=>{resolve(true)},onNegativeClick:()=>{resolve(false)},onClose:()=>{resolve(false)},onEsc:()=>{resolve(false)}})
 })
 const unload=(e:BeforeUnloadEvent)=>{if(dirty()){e.preventDefault();e.returnValue=true}}
 if(routeGuard){onBeforeRouteLeave(ask);onBeforeRouteUpdate(ask)}
 window.addEventListener('beforeunload',unload)
 guards.add(ask)
 onScopeDispose(()=>{guards.delete(ask);window.removeEventListener('beforeunload',unload)})
 return ask
}

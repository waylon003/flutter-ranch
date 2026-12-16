import {watch,computed, onMounted, ref, shallowRef} from 'vue'
import {useRead} from '../ranch/workspace'
import {useAdmin, type Listing} from './admin'

export interface Publication {
 published_by_name?:string|null
  id:string; version:string; created_at:string; is_active:boolean; published_at:string|null; published_by:string|null
}
export const publicationStatus=(item:Publication) => item.is_active?'activeDone':item.published_at?'archived':'neverActive'
export const publishAction=(item:Publication) => item.published_at?'rollback':'activation'

// 双语文稿在接口中分为两行，先按版本合并，再分页，避免两个语言版本跨页。
export function useHistory<T extends Publication>(path:string, group:(rows:T[])=>T[]=rows=>rows) {
  const {api}=useAdmin()
  const {busy,error,run}=useRead()
  const items=shallowRef<T[]>([])
  const page=ref(1), notice=ref('')
  const size=15
  const active=shallowRef<T>()
  const total=ref(0)
  const list=computed<Listing<T>>(()=>({items:items.value,page:page.value,page_size:size,total:total.value}))
  function load(n=1){
   if(page.value!==n){page.value=n;return}
   return run(async signal=>{
    const flag=path==='/legal-documents'?'by_version':'active_first'
    const result=await api<Listing<T>>(path+'?'+flag+'=true&page_size='+size+'&page='+n,'GET',undefined,signal)
    if(signal.aborted)return
    items.value=group(result.items);total.value=result.total
    if(n===1)active.value=items.value.find(row=>row.is_active)
    if(!items.value.length&&n>1)page.value--
   })
  }
  watch(page,n=>load(n))
  onMounted(()=>load())
  return {items,active,list,page,notice,busy,error,load}
}

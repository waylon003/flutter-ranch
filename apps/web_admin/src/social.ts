import { onMounted, ref } from 'vue'
import { publicApi,ApiError } from './session'
export const providers=['google','apple'] as const
export type Provider=typeof providers[number]
export type Ticket={proof:string;ticket:string}
export type Identity={provider:Provider;id:string;provider_email:string|null;can_unlink:boolean}

export function useSocial(enabled=true){
  const available=ref<Provider[]>([])
  onMounted(async()=>{
    if(!enabled)return
    try{
      const res=await publicApi<{enabled:boolean;providers?:string[]}>('ranch','/auth/social')
      if(Array.isArray(res.providers))available.value=providers.filter(p=>res.providers!.includes(p))
      else available.value=res.enabled?[...providers]:[]
    }catch{available.value=[]}
  })
  return available
}

export async function authorize(provider:Provider):Promise<Ticket>{
  const popup=window.open('about:blank','_blank','popup,width=520,height=700')
  if(!popup)throw new Error()
  try{
    const {proof,url}=await publicApi<{proof:string;url:string}>('ranch','/auth/social/start',{provider,platform:'web'},AbortSignal.timeout(10000))
    const expected=provider==='apple'?'https://appleid.apple.com':'https://accounts.google.com'
    if(new URL(url).origin!==expected)throw new Error()
    return await new Promise<Ticket>((resolve,reject)=>{
      const start=Date.now()
      const timer=window.setInterval(()=>{if(popup.closed||Date.now()-start>300000)finish()},500)
      function finish(ticket?:string){
        window.clearInterval(timer)
        window.removeEventListener('message',receive)
        if(ticket)resolve({proof,ticket})
        else reject(new Error())
      }
      function receive(e:MessageEvent){
        if(e.origin===location.origin&&e.source===popup&&e.data?.type==='moxton-social')finish(e.data.ticket)
      }
      window.addEventListener('message',receive)
      popup.location.replace(url)
    })
  }finally{popup.close()}
}
export function socialError(e:unknown){
  if(e instanceof ApiError){
    if(e.code==='IDENTITY_VERIFICATION_FAILED')return 'identityVerificationFailed'
    if(e.code==='LAST_LOGIN_METHOD')return 'socialLast'
    if(e.code==='VERIFIED_EMAIL_REQUIRED')return 'socialNoMail'
    if(e.code==='ACCOUNT_EXISTS')return 'accountExists'
    if(e.code==='IDENTITY_IN_USE')return 'socialUsed'
    if(e.status===429)return 'limited'
  }
  return 'socialFailed'
}

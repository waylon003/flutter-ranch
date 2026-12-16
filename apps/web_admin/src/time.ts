export type WallRange=[string,string]|null
const day=86400000
function wall(ms:number,zone:string){
 const parts=new Intl.DateTimeFormat('en-CA',{timeZone:zone,year:'numeric',month:'2-digit',day:'2-digit',hour:'2-digit',minute:'2-digit',second:'2-digit',hourCycle:'h23'}).formatToParts(ms)
 const p=Object.fromEntries(parts.map(x=>[x.type,x.value]))
 return p.year+'-'+p.month+'-'+p.day+'T'+p.hour+':'+p.minute+':'+p.second
}
// 比较切换日前后的偏移量并反向校验。春季跳时拒绝输入，秋季重复时段取首次出现。
export function utc(value:string,zone:string){
 const text=value.replace(' ','T')
 const ms=Date.parse(text+'Z')
 if(!Number.isFinite(ms))return ''
 for(const sample of [ms-day,ms,ms+day]){
  const instant=ms-(Date.parse(wall(sample,zone)+'Z')-sample)
  if(wall(instant,zone)===text)return new Date(instant).toISOString()
 }
 return ''
}
export function interval(range:WallRange,zone:string){
 if(!range)return {from:'',to:''}
 const [from,to]=range.map(v=>utc(v,zone))
 return from&&to&&from<to?{from,to}:null
}
export function preset(days:number,zone:string,now=Date.now()):WallRange{
 if(!days)return null
 const midnight=Date.parse(wall(now,zone).slice(0,10)+'T00:00:00Z')
 const date=(offset:number)=>new Date(midnight+offset*day).toISOString().slice(0,10)+' 00:00:00'
 return [date(1-days),date(1)]
}
export function localHint(value:string|number|null,locale:string){
 if(value==null || value===0)return ''
 const d=new Date(value)
 return d.toLocaleString(locale)+' · '+d.toISOString()
}
export function formatDate(value:string|number|null,zone:string,locale:string){
 return value==null || value===0?'—':new Date(value).toLocaleString(locale,{timeZone:zone,dateStyle:'medium',timeStyle:'short'})
}

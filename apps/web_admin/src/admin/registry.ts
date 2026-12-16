import { products } from './admin'

export const columns = ['device_sn','product_type','public_key_b64','hardware_model','batch_code','notes'] as const
export type Registration = Record<typeof columns[number],string>
export const blankRegistration = (): Registration => ({
  device_sn:'', product_type:products[0], public_key_b64:'', hardware_model:'', batch_code:'', notes:'',
})
export function checkRow(item: Registration): string {
  if (!item.device_sn || item.device_sn.length>128 || /[\s\p{Cc}]/u.test(item.device_sn)) return 'invalidSN'
  if (!products.some(product=>product===item.product_type) || item.hardware_model.length>64
    || item.batch_code.length>64 || item.notes.length>500) return 'invalid'
  try {
    if (atob(item.public_key_b64).length !== 32 || btoa(atob(item.public_key_b64)) !== item.public_key_b64) return 'keyError'
  } catch { return 'keyError' }
  return ''
}

// 兼容 UTF-8 BOM、CRLF、引号内的逗号和换行、双引号转义。严格拒绝列数不一致的记录。
export function readRegistryCSV(input:string) {
  const rows:{fields:string[];line:number;invalid:boolean}[]=[]
 const csv=input.replace(/^\uFEFF/,'').replace(/\r\n?/g,'\n')+'\n'
 let row:string[]=[],field='',quoted=false,closed=false,invalid=false,line=1,start=1
 for(let i=0;i<csv.length;i++){
  const c=csv[i]
  if(quoted){
    if(c!=='"')field+=c
    else if(csv[i+1]==='"'){field+='"';i++}
    else{quoted=false;closed=true}
  }else if(c===','||c==='\n'){
    row.push(field.trim());field='';closed=false
    if(c==='\n'){
     if(row.length>1||row.some(Boolean)||invalid)rows.push({fields:row,line:start,invalid})
     start=line+1;row=[];invalid=false
    }
  }else if(closed||(c==='"'&&field)){invalid=true}
  else if(c==='"')quoted=true
  else field+=c
  if(c==='\n')line++
 }
 if(quoted)rows.push({fields:[...row,field],line:start,invalid:true})
 const header=rows.shift(),names=header?.fields??[]
 const validRows:Registration[]=[],errors:{row:number;sn:string;reason:string}[]=[]
 const badHeader=!header||header.invalid||new Set(names).size!==names.length||!columns.slice(0,3).every(k=>names.includes(k))||names.some(k=>!columns.some(c=>c===k))
 if(!rows.length)errors.push({row:1,sn:'',reason:'csvError'})
 const seen=new Set<string>()
 for(const [index,{fields,line,invalid}] of rows.entries()){
 const item=blankRegistration()
 for(const col of columns)item[col]=fields[names.indexOf(col)]??''
 const sn=item.device_sn.toUpperCase()
 const reason=badHeader||invalid||fields.length!==names.length||index>=500?'csvError':
 seen.has(sn)?'csvDuplicate':!products.some(p=>p===item.product_type)?'csvType':checkRow(item)
 if(reason)errors.push({row:line,sn:item.device_sn,reason})
 else{validRows.push(item);seen.add(sn)}
 }
 return {validRows,errors}
}

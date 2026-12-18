export interface Batch {
  device_sn?: string; device_unbound?: boolean
 mean_um:number|null;latest_received_at:string|null
  id: string; device_id: string; source_batch_id: number | string; name: string
  zone_id: string | null; flock_id: string | null; record_count: number; animal_count: number; temporary_count:number
}
export interface Photo {
  photo_index: number; variant: 'preview' | 'original'; content_type: string; sha256: string; byte_size: number
}
export interface Measurement {
 batch_name?:string
 batch_flock_id?:string|null
 batch_zone_id?:string|null
 current_flock_id?:string|null
  record_id: string; device_id: string; batch_id: string; received_at: string; photos: Photo[]
  record: {
    source?:number;record_id?:string;retest_group?:string|number|null;comparison_id?:string;retest_number?:number;animal_id: string; time: string; measured_at: string | null; batch_id: number | string
    stats: { mean: number; stddev: number; cv: number; median: number; minimum: number; maximum: number; points: number; bins: number[] }
    distribution: { bin_width_um: number; bins: number[] }
  }
}
export function sourceKey(row:Measurement) {
 const r=row.record
 if(r.record_id!==row.record_id)return 'review'
 return r.source===0?'scanTag':r.source===1?'manualTag':r.source===2?'temporary':'review'
}
export function tagged(row:Measurement){
 const key=sourceKey(row)
 return key==='scanTag'||key==='manualTag'
}
export function relatedTemporary(a:Measurement,b:Measurement) {
 if(sourceKey(a)!=='temporary'||sourceKey(b)!=='temporary'||a.record_id===b.record_id||a.device_id!==b.device_id||a.record.batch_id!==b.record.batch_id)return false
 const av=[a.record.retest_group,a.record.comparison_id],bv=[b.record.retest_group,b.record.comparison_id]
 return av.some((x,i)=>{
  const y=bv[i]
  return x===b.record_id||y===a.record_id||(x===y&&x!==null&&x!==undefined&&x!==''&&x!==0&&x!=='0')
 })
}
export function counts(rows:Measurement[]){
 return [rows.length,new Set(rows.filter(tagged).map(r=>r.record.animal_id)).size,rows.filter(r=>sourceKey(r)==='temporary').length]
}
export const measures = ['mean', 'stddev', 'cv', 'minimum', 'median', 'maximum', 'points'] as const

export function rangeLabel(i: number, step: number, count: number) {
  return count === 31 && i === 30 ? '≥ 30 μm' : '[' + i * step + ', ' + (i+1) * step + ') μm'
}
export function series(m: Measurement, count: number) {
  const { stats, distribution } = m.record
  return count === 31 ? { step: 1, bins: stats.bins } : { step: distribution.bin_width_um, bins: distribution.bins }
}

function csvCell(value: string | number | null) {
  let text = String(value ?? '')
  if (typeof value === 'string' && /^[\s]*[=+@\-\t\r]/.test(text)) text = "'" + text
  return '"' + text.replaceAll('"','""') + '"'
}
export interface ReportInfo {
  name: string; zone: string; locale: string; t: (key:string) => string; date: (value:string | null) => string
  batch: (id:string) => string; device: (id:string) => string
}

export async function csvReport(data: AsyncIterable<Measurement[]>, info: ReportInfo) {
  const { t } = info
  const header = [t('woolId'), t('batch'), t('deviceName'), t('receivedAt'), t('measuredAt'), t('boardTime'),
    ...measures.map(m => t(m) + (m === 'points' ? '' : m === 'cv' ? ' (%)' : ' (μm)')),
    'record_id', 'device_id', 'batch_id', 'source_batch_id', 'bin_width_um','source',t('recordSource'),'retest_group','comparison_id',
    ...Array.from({length:31}, (_,i) => 'stats.bins[' + i + ']'),
    ...Array.from({length:256}, (_,i) => 'distribution.bins[' + i + ']')]
  const parts = ['\ufeff', header.map(csvCell).join(',') + '\r\n']
  for await (const rows of data) {
    for (const row of rows) {
      const { stats, distribution, animal_id, measured_at, time, batch_id } = row.record
      parts.push([animal_id, row.batch_name??info.batch(row.batch_id), info.device(row.device_id), row.received_at, measured_at, time,
        ...measures.map(m => stats[m]), row.record_id, row.device_id, row.batch_id, batch_id, distribution.bin_width_um,row.record.source??null,t(sourceKey(row)),row.record.retest_group??null,row.record.comparison_id??null,
        ...stats.bins, ...distribution.bins].map(csvCell).join(',') + '\r\n')
    }
  }
  return new Blob(parts, { type: 'text/csv;charset=utf-8' })
}

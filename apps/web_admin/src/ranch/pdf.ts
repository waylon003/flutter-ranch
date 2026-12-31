import {token} from '../styles/theme'
import { jsPDF } from 'jspdf'
import { sourceKey,tagged,measures, series, type Measurement, type ReportInfo } from './wool'

// 利用浏览器系统字体排印双语报告，画布仅复用一页，导出不依赖外部字体服务。
export async function pdfReport(data: AsyncIterable<Measurement[]>, info: ReportInfo, detail?: Measurement, photo?: Blob) {
  const { t } = info
  const pdf = new jsPDF({ unit: 'mm', format: 'a4', compress: true })
  const canvas = document.createElement('canvas')
  canvas.width = 1240
  canvas.height = 1754
  const ctx = canvas.getContext('2d')!
  // PDF 打印报告固定采用浅色纸面高对比配色，确保暗夜模式下导出仍清晰可打印。
  const ink = '#09090B', muted = '#52525B', line = '#E4E4E7', paper = '#FFFFFF', card = '#F4F4F5'
  const accent = token('chart-bar', '#EA580C')
  function text(value: string | number, x: number, y: number, size = 23, color = ink, width = 1050, bold = false) {
    ctx.font = (bold ? '600 ' : '') + size + 'px "Segoe UI","Microsoft YaHei",sans-serif'
    ctx.fillStyle = color
    ctx.fillText(String(value), x, y, width)
  }
  function rect(x: number,y: number,w: number,h: number,color: string) {
    ctx.fillStyle = color
    ctx.fillRect(x,y,w,h)
  }
  let pageNo = 0
  function start() {
    rect(0,0,1240,1754,paper)
    rect(0,0,1240,14,accent)
    text('MOXTON   /   RANCH',72,84,24,accent,500,true)
    text(info.name,72,158,44,ink,760,true)
    text(t('report'),884,158,30,ink,280,true)
    text(info.zone + '    ·    ' + new Date().toISOString().slice(0,10) + ' UTC',72,212,22,muted)
    rect(72,245,1096,2,line)
  }
  function finish() {
    if (pageNo++) pdf.addPage()
    rect(72,1640,1096,2,line)
    text('MOXTON RANCH',72,1690,18,muted)
    text(String(pageNo),1100,1690,20,muted)
    pdf.addImage(canvas.toDataURL('image/jpeg',0.94),'JPEG',0,0,210,297)
  }
  start()
  if (detail) {
    const d = detail.record
    text(t(sourceKey(detail)) + '   ' + d.animal_id,72,302,32,ink,1080,true)
    text((detail.batch_name??info.batch(detail.batch_id)) + '    /    ' + info.device(detail.device_id),72,345,24,muted)
    text(t('measuredAt') + '  ' + info.date(d.measured_at) + '     ' + t('receivedAt') + '  ' + info.date(detail.received_at),72,389,20,muted)
    rect(60,415,1120,110,card)
    measures.forEach((m,i) => {
      const x=72+i*157
      text(t(m),x,457,21,muted,148)
      text(m==='points' ? d.stats[m] : d.stats[m].toFixed(2)+(m==='cv'?'%':' μm'),x,500,25,ink,145,true)
    })
    for (const [i,count] of [31,256].entries()) {
      const { bins,step }=series(detail,count)
      const y=565+i*344
      text(t('histogram')+'   /   '+count+'   ·   Δ '+step+' μm',72,y,23,ink,950,true)
      const max=Math.max(...bins,1)
      text(max,72,y+41,18,muted,64)
      rect(136,y+42,1030,1,line)
      rect(136,y+260,1030,2,line)
      const w=1030/count
      bins.forEach((value,k)=>{
        const h=value/max*218
        rect(136+k*w,y+260-h,Math.max(1,w*.85),h,accent)
        if (k%(count===31?5:32)===0) text(k===30?'≥30':k*step,136+k*w,y+288,18,muted,85)
      })
    }
    rect(72,1232,1096,340,card)
    if(!photo)text(t('noPhoto'),110,1400,23,muted)
    if (photo) {
      const bitmap = await createImageBitmap(photo)
      const scale=Math.min(660/bitmap.width,300/bitmap.height)
      ctx.drawImage(bitmap,72,1252,bitmap.width*scale,bitmap.height*scale)
      bitmap.close()
      text(t('photo'),775,1295,24,ink)
    }
    text(detail.record_id,72,1600,18,muted)
  } else {
    const xs=[82,310,570,864,1034]
    const tags=new Set<string>()
    let total=0,temp=0
    function headings() {
      rect(72,272,1096,60,card)
      ;['woolId','batch','receivedAt','meanLabel','cv'].forEach((k,i)=>text(t(k),xs[i],311,20,ink,(xs[i+1]??1168)-xs[i]-12,true))
    }
    headings()
    let i=0
    for await (const rows of data) {
      for (const row of rows) {
        if (i===14) { finish(); start(); headings(); i=0 }
        total++
        if(tagged(row))tags.add(row.record.animal_id)
        if(sourceKey(row)==='temporary')temp++
        const y=372+i++*86
        const values=[t(sourceKey(row)),row.batch_name??info.batch(row.batch_id),info.date(row.received_at),row.record.stats.mean.toFixed(2),row.record.stats.cv.toFixed(2)+'%']
        values.forEach((v,k)=>text(v,xs[k],y,21,ink,(xs[k+1]??1168)-xs[k]-12))
        text(row.record.animal_id,82,y+34,20,ink,1060)
        rect(72,y+48,1096,1,line)
      }
    }
    text(t('recordAnimals')+'   '+[total,tags.size,temp].join(' / '),72,1616,22,ink)
  }
  finish()
  return pdf.output('blob')
}

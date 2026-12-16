// 对象存储 URL 不经过 API 客户端，不附带登录令牌或 Cookie。
export interface SignedDownload { download_url: string; byte_size: number; sha256: string; expires_at: string }
interface SignedUpload {
  upload_url: string; upload_id: string; completion_token: string; headers: Record<string,string>
}
async function digest(content: Blob) {
  const bytes = await crypto.subtle.digest('SHA-256', await content.arrayBuffer())
  return Array.from(new Uint8Array(bytes), b => b.toString(16).padStart(2, '0')).join('')
}
const direct: RequestInit = { credentials: 'omit', redirect: 'error', referrerPolicy: 'no-referrer' }
export async function uploadMedia<T>(
  file: Blob,
  sign: (metadata: { byte_size: number; sha256: string }) => Promise<SignedUpload>,
  complete: (uploadId: string, completionToken: string) => Promise<T>,
  onProgress?:(percent:number,loadedBytes:number,totalBytes:number)=>void,
) {
  const ticket = await sign({ byte_size: file.size, sha256: await digest(file) })
  const headers = new Headers()
  for (const [name, value] of Object.entries(ticket.headers)) {
    if (!['content-length', 'authorization', 'cookie', 'host'].includes(name.toLowerCase())) headers.set(name, value)
  }
  if(onProgress){
   await new Promise<void>((resolve,reject)=>{
    const xhr=new XMLHttpRequest()
    xhr.open('PUT',ticket.upload_url)
    xhr.withCredentials=false
    headers.forEach((value,name)=>xhr.setRequestHeader(name,value))
    const fail=()=>reject(new Error('Upload failed'))
    xhr.upload.onprogress=e=>onProgress(Math.round(e.loaded*100/file.size),e.loaded,file.size)
    xhr.onerror=xhr.onabort=xhr.ontimeout=fail
    xhr.onload=()=>xhr.status>=200&&xhr.status<300?resolve():fail()
    onProgress(0,0,file.size)
    xhr.send(file)
   })
  }else{
  const res = await fetch(ticket.upload_url, { ...direct, method: 'PUT', body: file, headers })
  if (!res.ok) throw new Error('Upload failed')
  }
  return complete(ticket.upload_id, ticket.completion_token)
}
export function saveFile(data: Blob, name: string) {
  const anchor = document.createElement('a')
  anchor.href = URL.createObjectURL(data)
  anchor.download = name.replace(/[\\/:*?"<>|]/g, '_')
  anchor.click()
  window.setTimeout(() => URL.revokeObjectURL(anchor.href), 30000)
}
export async function verifiedBlob(link: SignedDownload, signal?: AbortSignal) {
  const response = await fetch(link.download_url, { ...direct, signal })
  if (!response.ok) throw new Error('Download failed')
  const blob = await response.blob()
  if (blob.size !== link.byte_size || await digest(blob) !== link.sha256) throw new Error('Media mismatch')
  return blob
}
type Picker = (options: {suggestedName: string}) => Promise<{ createWritable(): Promise<WritableStream> }>
export async function saveVideo(name: string, size: number, sign: () => Promise<SignedDownload>, signal: AbortSignal) {
  // 大文件优先流式落盘，避免把整段视频复制到 JS 堆中。
  const picker = (window as Window & {showSaveFilePicker?: Picker}).showSaveFilePicker
  if (picker && size > 64 * 1024 * 1024) {
    const file = await picker.call(window, { suggestedName: name })
    const link = await sign()
    const response = await fetch(link.download_url, { ...direct, signal })
    if (!response.ok || !response.body) throw new Error('Download failed')
    await response.body.pipeTo(await file.createWritable(), { signal })
    return
  }
  saveFile(await verifiedBlob(await sign(), signal), name)
}

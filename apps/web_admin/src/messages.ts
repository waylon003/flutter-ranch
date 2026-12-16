import { adminZh, adminEn } from './admin/translations'
import { ranchZh, ranchEn } from './ranch/translations'
import { createI18n } from 'vue-i18n'

const zh = {
  ranch: '牧场工作台', admin: '内部运营台', signin: '登录', logout: '退出登录', retry: '重试',
  email: '工作邮箱', identifier: '邮箱或国际手机号', password: '密码', code: '验证码',
  byCode: '验证码登录', byPassword: '密码登录', send: '发送验证码', resend: '{n} 秒后重发',
  accept: '我已阅读并同意', and: '和', terms: '服务条款', privacy: '隐私政策', close: '关闭',
  loadError: '暂时无法获取数据，请稍后重试。', failed: '登录失败，请检查账号与登录凭据。',
  updated: '协议版本已更新，请阅读后重新确认。', limited: '操作频繁，请稍后再试。',
  logoutError: '未能确认服务端退出，已清除本机登录信息。', adminNote: '仅限 Moxton 授权员工使用',
  ranchLink: '前往牧场工作台', adminLink: '员工入口', loading: '正在加载…', switchRanch: '切换牧场',
  overview: '牧场总览', refresh: '刷新', noRanch: '暂无已加入的牧场，请在 App 创建牧场或接受邀请。',
  zones: '分区', sheep: '羊只', flocks: '羊群', devices: '在用设备', wool: '测毛概况', days: '近 30 天',
  records: '检测记录', mean: '平均细度', trend: '每日检测数 · UTC', noWool: '近 30 天暂无检测记录',
  camera: '最近数羊场次', noCamera: '暂无数羊场次', start: '开始时间', total: '计数', unknown: '未采集',
  registry: '出厂设备台账', sn: '设备 SN', product: '设备类型', model: '型号', owner: '绑定牧场',
  state: '台账状态', search: '搜索', searchHint: '搜索 SN、型号、批次或牧场', noData: '没有匹配的设备',
  factory: '出厂', active: '启用', revoked: '已吊销', free: '未绑定', previous: '上一页', next: '下一页',
  wool_analyzer: '测毛仪', ai_camera: '数羊仪', rfid_printer: '耳标打印机',
}
const en: Record<keyof typeof zh, string> = {
  ranch: 'Ranch workspace', admin: 'Operations', signin: 'Sign in', logout: 'Sign out', retry: 'Retry',
  email: 'Work email', identifier: 'Email or international mobile', password: 'Password', code: 'Verification code',
  byCode: 'One-time code', byPassword: 'Password', send: 'Send code', resend: 'Resend in {n}s',
  accept: 'I agree to the', and: 'and', terms: 'Terms of service', privacy: 'Privacy policy', close: 'Close',
  loadError: 'Could not load data. Please try again.', failed: 'Sign-in failed. Check your details.',
  updated: 'The terms have changed. Please review them again.', limited: 'Please wait before trying again.',
  logoutError: 'Signed out locally. Server sign-out could not be confirmed.', adminNote: 'For authorised Moxton staff only',
  ranchLink: 'Ranch workspace', adminLink: 'Staff sign-in', loading: 'Loading…', switchRanch: 'Switch ranch',
  overview: 'Ranch overview', refresh: 'Refresh', noRanch: 'Create a ranch or accept an invitation in the app to get started.',
  zones: 'Zones', sheep: 'Sheep', flocks: 'Flocks', devices: 'Active devices', wool: 'Wool measurements', days: 'Last 30 days',
  records: 'Records', mean: 'Mean diameter', trend: 'Daily records · UTC', noWool: 'No records in the last 30 days',
  camera: 'Recent counting sessions', noCamera: 'No sessions yet', start: 'Start time', total: 'Count', unknown: 'Not recorded',
  registry: 'Device registry', sn: 'Device SN', product: 'Device type', model: 'Model', owner: 'Bound ranch',
  state: 'Registry status', search: 'Search', searchHint: 'SN, model, batch or ranch', noData: 'No matching devices',
  factory: 'Factory', active: 'Active', revoked: 'Revoked', free: 'Unbound', previous: 'Previous', next: 'Next',
  wool_analyzer: 'Wool analyser', ai_camera: 'Sheep counter', rfid_printer: 'RFID printer',
}
export const i18n = createI18n({
  legacy: false,
  locale: localStorage.getItem('moxton.locale') === 'en-AU' ? 'en-AU' : 'zh-CN',
  fallbackLocale: 'en-AU',
  messages: { 'zh-CN': { ...zh, ...ranchZh, ...adminZh }, 'en-AU': { ...en, ...ranchEn, ...adminEn } },
})

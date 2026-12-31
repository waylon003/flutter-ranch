import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'
import UnoCSS from 'unocss/vite'
import { presetWind3 } from 'unocss'

export default defineConfig({
  define: {'import.meta.env.ENABLE_SMS_AUTH': JSON.stringify(process.env.ENABLE_SMS_AUTH ?? 'false')},
  plugins: [vue(), UnoCSS({ presets: [presetWind3()] }),{
    name:'moxton-credential-domains',
    apply:'build',
    generateBundle(){
      const team=process.env.APPLE_TEAM_ID
      const fingerprint=process.env.ANDROID_CERT_SHA256
      if(!team&&!fingerprint)return
      if(!team||!/^[A-Z0-9]{10}$/.test(team)||!fingerprint||!/^([A-F0-9]{2}:){31}[A-F0-9]{2}$/i.test(fingerprint)){
        throw new Error('请同时配置 APPLE_TEAM_ID 和 ANDROID_CERT_SHA256')
      }
      this.emitFile({type:'asset',fileName:'.well-known/apple-app-site-association',
        source:JSON.stringify({webcredentials:{apps:[team+'.com.moxton.ranch.ranchApp']}})})
      this.emitFile({type:'asset',fileName:'.well-known/assetlinks.json',
        source:JSON.stringify([{relation:['delegate_permission/common.get_login_creds'],
          target:{namespace:'android_app',package_name:'com.moxton.ranch.ranch_app',sha256_cert_fingerprints:[fingerprint.toUpperCase()]}}])})
    },
  }],
  // 首次按需加载报表模块时避免开发服务器重新预构建并刷新筛选页。
  optimizeDeps: { include: ['jspdf', 'three', 'three/addons/controls/OrbitControls.js', 'three-tile', 'lerc'] },
  build: {
    rollupOptions: {
      output: {
        onlyExplicitManualChunks:true,
        manualChunks(id) {
          if (id.includes('/node_modules/three-tile/') || id.includes('/node_modules/lerc/')) return 'three-tile'
          if (id.includes('/node_modules/three/')) return 'three'
          if (id.includes('/node_modules/naive-ui/es/')) {
            if (/\/(date-picker|time-picker|calendar)\/(?!styles\/)/.test(id)) return 'calendar'
            return 'naive-ui'
          }
          if (id.includes('/node_modules/zrender/')) return 'zrender'
        },
      },
    },
  },
  server: {
    proxy: { '/api': process.env.MOXTON_API_ORIGIN || 'http://127.0.0.1:8080' },
  },
})

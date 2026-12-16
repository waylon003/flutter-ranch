import { defineConfig } from 'vite'
import vue from '@vitejs/plugin-vue'
import UnoCSS from 'unocss/vite'
import { presetWind3 } from 'unocss'

export default defineConfig({
  plugins: [vue(), UnoCSS({ presets: [presetWind3()] })],
  // 首次按需加载报表模块时避免开发服务器重新预构建并刷新筛选页。
  optimizeDeps: { include: ['jspdf'] },
  build: {
    rollupOptions: {
      output: {
        onlyExplicitManualChunks:true,
        manualChunks(id) {
          if (id.includes('/node_modules/naive-ui/es/')) {
            if (/\/(date-picker|time-picker|calendar)\//.test(id)) return 'calendar'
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

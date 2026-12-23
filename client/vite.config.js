import { defineConfig, mergeConfig } from 'vite'
import vue from '@vitejs/plugin-vue'
import vueDevTools from 'vite-plugin-vue-devtools'
import tailwindcss from '@tailwindcss/vite'
import svgLoader from 'vite-svg-loader'
import { shared, svg } from './core/vite.js'

export default defineConfig(({ mode }) => mergeConfig(shared(import.meta.url), {
  base: '/dex/',
  plugins: [vue(), mode !== 'production' && vueDevTools(), tailwindcss(), svgLoader(svg)].filter(Boolean),
  server: {
    port: 5183,
    proxy: {
      // Must precede the '/api' catch-all.
      '/api/pulse': {
        target: process.env.PULSE_TARGET || 'http://localhost:3004',
        changeOrigin: true,
      },
      '/api': {
        target: process.env.API_TARGET || 'http://localhost:3013',
        changeOrigin: true,
      },
      '/uploads': {
        target: process.env.API_TARGET || 'http://localhost:3013',
        changeOrigin: true,
      },
    },
  },
}))

import { defineConfig, loadEnv } from 'vite'
import react from '@vitejs/plugin-react'
import tailwindcss from '@tailwindcss/vite'

export default defineConfig(({ mode }) => {
  // 접두사 없이 주입된 SUPABASE_URL / SUPABASE_ANON_KEY 중 이 두 개만 앱에 전달
  // (SUPABASE_SERVICE_ROLE_KEY 같은 다른 비밀은 절대 번들에 넣지 않음)
  const env = loadEnv(mode, process.cwd(), '')
  const injected = {
    url: env.SUPABASE_URL ?? '',
    anonKey: env.SUPABASE_ANON_KEY ?? '',
  }

  return {
    // Electron·WKWebView(localhost)에서 상대 경로로 열기
    base: './',
    // 관제 앱 개발 서버. OT Manager 대역 43900–43999, 개발 포트 43930
    server: {
      port: 43930,
      strictPort: true,
    },
    plugins: [
      react(),
      tailwindcss(),
      // WKWebView 커스텀 스킴/로컬에서 crossorigin 이 CORS로 막히는 경우 대비
      {
        name: 'ot-strip-crossorigin',
        transformIndexHtml(html) {
          return html.replace(/\s+crossorigin(?:="[^"]*")?/g, '')
        },
      },
    ],
    define: {
      __OT_INJECTED_SUPABASE__: JSON.stringify(injected),
    },
  }
})

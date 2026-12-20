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
    // Electron에서 file:// 로 dist/index.html 을 열기 위해 상대 경로 사용
    base: './',
    plugins: [react(), tailwindcss()],
    define: {
      __OT_INJECTED_SUPABASE__: JSON.stringify(injected),
    },
  }
})

import { StrictMode } from 'react'
import { createRoot } from 'react-dom/client'
import App from './App'
import './index.css'

createRoot(document.getElementById('root')!).render(
  <StrictMode>
    <App />
  </StrictMode>,
)

// WKWebView 부트 문구 제거 (CSS :has 미지원 기기 대비)
document.getElementById('ot-boot')?.remove()

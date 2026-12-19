/**
 * OT Manager — Electron 메인 프로세스 (mac / Windows 공용)
 *
 * - 개발: VITE_DEV_SERVER_URL 이 있으면 그 주소를 띄움 (npm run electron:dev)
 * - 배포: 빌드된 dist/index.html 을 파일로 띄움 (vite base './' 필수)
 * 비밀키는 여기 넣지 않는다. Supabase 접속 정보는 앱 안 [DB 설정] 창에서 입력한다.
 */
const path = require('node:path')
const { app, BrowserWindow, Menu, session, shell } = require('electron')

const DEV_URL = process.env.VITE_DEV_SERVER_URL

// MapLibre는 WebGL이 필수 — 구형 GPU가 차단 목록에 있어도 지도를 그리도록 허용
app.commandLine.appendSwitch('ignore-gpu-blocklist')

function createWindow() {
  const win = new BrowserWindow({
    width: 1440,
    height: 900,
    minWidth: 1024,
    minHeight: 640,
    backgroundColor: '#0f172a',
    autoHideMenuBar: true,
    title: 'OT Manager',
    show: false,
    webPreferences: {
      contextIsolation: true,
      nodeIntegration: false,
      sandbox: true,
    },
  })

  win.setMenuBarVisibility(false)
  win.once('ready-to-show', () => win.show())

  // 외부 링크(지도 저작권 등)는 기본 브라우저로 열기
  win.webContents.setWindowOpenHandler(({ url }) => {
    if (/^https?:/.test(url)) void shell.openExternal(url)
    return { action: 'deny' }
  })

  if (DEV_URL) {
    void win.loadURL(DEV_URL)
  } else {
    void win.loadFile(path.join(__dirname, '..', 'dist', 'index.html'))
  }
}

app.whenReady().then(() => {
  // 윈도우에서 메뉴 바 완전히 숨김 (mac은 시스템 메뉴 유지 필요)
  if (process.platform !== 'darwin') Menu.setApplicationMenu(null)

  // [내 GPS로] 버튼용 위치 권한만 허용
  session.defaultSession.setPermissionRequestHandler((_wc, permission, callback) => {
    callback(permission === 'geolocation')
  })

  createWindow()

  app.on('activate', () => {
    if (BrowserWindow.getAllWindows().length === 0) createWindow()
  })
})

app.on('window-all-closed', () => {
  if (process.platform !== 'darwin') app.quit()
})

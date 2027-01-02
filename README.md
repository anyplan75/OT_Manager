# OT Manager

오리엔티어링 지도·등고선 편집용 관제 앱입니다. 웹(브라우저·태블릿)과 데스크톱(Electron, mac/Windows)에서 실행합니다.

## 기술 스택

- Vite + React + TypeScript + Tailwind CSS
- MapLibre GL JS, Terra Draw (+ MapLibre 어댑터), Turf.js, lucide-react
- Supabase (`@supabase/supabase-js`)
- Electron + electron-builder

## 설치 · 실행 (웹)

```bash
npm install          # 의존성 설치
npm run dev          # 개발 서버 (http://localhost:43930)
npm run build        # 프로덕션 빌드 (dist/)
npm run preview      # 빌드 결과 미리보기
```

## Supabase 접속 정보

세 가지 방법 중 하나를 쓰면 됩니다. 위에 있는 방법이 먼저 적용됩니다.

1. **앱 안 [DB 설정] 버튼** — Project URL과 anon public key를 입력하고 저장합니다. 이 기기에만 저장되며 Electron에서도 됩니다. 키가 없으면 실행할 때 창이 자동으로 뜹니다.
2. **`.env.local` 파일** (로컬 개발):
   ```bash
   cp .env.example .env.local
   # .env.local 을 열어 VITE_SUPABASE_URL, VITE_SUPABASE_ANON_KEY 값을 채움
   ```
3. **빌드 환경 변수** `SUPABASE_URL`, `SUPABASE_ANON_KEY` (Cursor App Secrets 등)

> anon(공개) 키만 넣으세요. service_role 키는 절대 넣지 마세요. `.env.local`은 깃허브에 올라가지 않습니다.

접속 정보가 없거나 DB가 비어 있으면 내장된 제주 샘플 지도로 동작합니다.
필요한 테이블·RPC 형식은 `전체구조안내서.md`의 「6. Supabase 연동」을 참고하세요.

## 데스크톱 (Electron)

```bash
npm run electron:dev     # Vite + Electron 창 동시 실행 (개발)
npm run electron:preview # 빌드 후 Electron으로 실행
npm run build:mac        # macOS 설치 파일 (.dmg) — Mac에서 실행
npm run build:win        # Windows 설치 파일 (.exe) — Windows에서 실행 권장
```

설치 파일은 `release/` 폴더에 생기며 깃허브에 올리지 않습니다.

## 주요 기능

1. **4단 레이어 패널** — 배경(위성+드론 정사 XYZ/로컬 이미지), 등고선, 지형지물, 코스 + 가시성 토글
2. **등고선 정점 편집** — Terra Draw로 드래그, Turf `kinks`·`lineIntersect`로 자기교차·교차 검사
3. **상단 도구** — 선택, 등고선 그리기/편집, 바위·절벽·금지영역, 컨트롤 배치
4. **I/O** — GeoJSON Import/Export, 내 GPS로 이동
5. **DB** — 기본 지도·최신 버전·기본 코스 불러오기, [DB 저장], [새 버전으로 저장], 드론 타일 URL 저장

## 폴더 안내

```
electron/       # Electron 메인 프로세스
src/
  components/   # 툴바·레이어·속성·지도·DB 설정 창
  data/         # 제주 샘플 GeoJSON
  lib/          # Supabase·DB, 교차 검사, 스타일, I/O, 맵 레이어
  state/        # 앱 상태(useOtStore), DB 동기화(useDbSync)
  types/        # 공통 타입
```

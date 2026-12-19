# OT Manager

오리엔티어링 지도·등고선 편집용 웹/태블릿 관제 앱 (Stage 1).

## 기술 스택

- Vite + React + TypeScript + Tailwind CSS
- MapLibre GL JS
- Terra Draw (+ MapLibre 어댑터)
- Turf.js
- lucide-react

## 설치 · 실행

```bash
# 의존성 설치
npm install

# 개발 서버 (기본 http://localhost:5173)
npm run dev

# 프로덕션 빌드
npm run build

# 빌드 결과 미리보기
npm run preview
```

## 주요 기능 (1단계)

1. **4단 레이어 패널** — 배경(위성+드론 정사 XYZ/로컬 이미지), 등고선, 지형지물, 코스 컨트롤 + 가시성 토글
2. **등고선 정점 편집** — Terra Draw로 드래그, 저장 시 Turf `kinks` / `lineIntersect`로 자기교차·교차 검사
3. **상단 도구** — 선택, 등고선 그리기/편집, 바위·절벽·금지영역, 컨트롤 배치
4. **I/O** — 제주 샘플 GeoJSON 자동 로드, GeoJSON Import/Export, 내 GPS로 이동

## 폴더 안내

```
src/
  components/   # 툴바·레이어·속성·지도
  data/         # 제주 샘플 GeoJSON
  lib/          # 교차 검사, 스타일, I/O, 맵 레이어
  state/        # 앱 상태(useOtStore)
  types/        # 공통 타입
```

## 비밀 정보

API 키·토큰은 코드에 넣지 않습니다. 필요 시 `.env`(`.gitignore`에 포함)를 사용하세요.

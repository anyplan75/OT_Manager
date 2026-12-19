# OT Manager — 에이전트 안내

## 시작 순서

1. 이 파일(`AGENTS.md`) 읽기
2. `작업인계.md` 상단만 읽기
3. `작업일지.md` 맨 위 2~3개 항목만 훑기
4. `전체구조안내서.md`는 필요한 절만 grep/부분 읽기

## 금지

- `node_modules/`, `dist/`, EXE, 긴 빌드 로그 전체를 읽지 말 것
- 비밀키·토큰을 코드에 넣지 말 것 (`.env` / `secrets/` 사용, `.gitignore` 확인)

## 데이터·자동화 이름

Firebase / n8n 등 외부 자료·흐름 이름은 반드시 `[OT_Manager]_` 말머리를 붙인다.

## 스택 (1단계)

Vite + React + TypeScript + Tailwind + MapLibre + Terra Draw + Turf + lucide-react

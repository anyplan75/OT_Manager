-- OT Manager — 공개(anon) 키로 지도·코스 목록을 읽을 수 있게 하는 권한
--
-- 증상: 관제 웹·OTRunner 앱이 maps / map_versions / courses 를 읽을 때
--       「permission denied for table ...」(401) → 관제는 내장 샘플, OTRunner 는 코스 목록 실패
-- 원인: anon 역할에 이 테이블들의 SELECT 권한(GRANT)이 없음
--       (get_version_geojson 등 RPC 는 이미 anon 으로 호출됨)
--
-- 적용: Supabase 대시보드 → SQL Editor 에 이 파일 내용을 붙여 넣고 Run (여러 번 실행해도 안전)
-- 읽기 권한만 줍니다. 쓰기(INSERT/UPDATE)는 넣지 않았습니다.

grant usage on schema public to anon, authenticated;

grant select on table public.maps, public.map_versions, public.courses to anon, authenticated;

-- RLS 켜짐/꺼짐 상태는 바꾸지 않음 (켜면 기존 쓰기가 막힐 수 있음).
-- RLS 가 켜져 있을 때만 아래 읽기 정책이 쓰이고, 꺼져 있으면 위 GRANT 만으로 읽힘.
do $$
begin
  -- 지도·지도 버전: 누구나 읽기
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'maps' and policyname = '[OT_Manager]_maps_read') then
    create policy "[OT_Manager]_maps_read" on public.maps for select to anon, authenticated using (true);
  end if;
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'map_versions' and policyname = '[OT_Manager]_map_versions_read') then
    create policy "[OT_Manager]_map_versions_read" on public.map_versions for select to anon, authenticated using (true);
  end if;

  -- 코스: is_public 칸이 있으면 공개 코스만, 없으면 전체
  if not exists (select 1 from pg_policies where schemaname = 'public' and tablename = 'courses' and policyname = '[OT_Manager]_courses_read') then
    if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = 'courses' and column_name = 'is_public') then
      create policy "[OT_Manager]_courses_read" on public.courses for select to anon, authenticated using (is_public is true);
    else
      create policy "[OT_Manager]_courses_read" on public.courses for select to anon, authenticated using (true);
    end if;
  end if;
end $$;

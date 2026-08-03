begin;

alter function public.recipe_review_issues(uuid)
  rename to recipe_review_issues_v1_legacy;

create function public.recipe_review_issues(p_recipe_id uuid)
returns table (code text, severity text, message text)
language sql
stable
security invoker
set search_path = ''
as $$
  with issues as materialized (
    select legacy.code, legacy.severity, legacy.message
    from public.recipe_review_issues_v1_legacy(p_recipe_id) legacy
  )
  select issues.code, issues.severity, issues.message
  from issues
  where issues.code <> 'review_complete'
  union all
  select
    'review_complete'::text,
    'info'::text,
    '未发现阻止发布的严重错误'::text
  where not exists (
    select 1 from issues where issues.severity = 'severe'
  );
$$;

revoke all on function public.recipe_review_issues(uuid)
  from public, anon, authenticated;
grant execute on function public.recipe_review_issues(uuid)
  to authenticated, service_role;

commit;

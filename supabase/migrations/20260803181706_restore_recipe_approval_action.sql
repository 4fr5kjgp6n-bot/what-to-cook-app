begin;

-- PR #3 finalized the public App contract by removing the intermediate
-- approval action. The internal review console still needs a distinct
-- approve-without-publishing transition. Keep the four public statuses and
-- represent approved recipes as review + needs_review=false.
create or replace function public.review_recipe(
  p_recipe_id uuid,
  p_action text,
  p_notes text default null
)
returns public.recipes
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_recipe public.recipes;
  v_status text;
begin
  if not app_private.is_review_admin() then
    raise exception 'administrator access required' using errcode = '42501';
  end if;

  if p_action not in ('approve', 'publish', 'hide', 'review', 'draft') then
    raise exception 'unsupported review action' using errcode = '22023';
  end if;

  v_status := case when p_action = 'approve' then 'review' else p_action end;

  if p_action = 'publish' and exists (
    select 1
    from public.recipe_review_issues(p_recipe_id)
    where severity = 'severe'
  ) then
    raise exception '严重审核错误未解决，不能发布' using errcode = '23514';
  end if;

  if p_action = 'hide'
     and nullif(btrim(coalesce(p_notes, '')), '') is null then
    raise exception '隐藏菜谱必须填写原因' using errcode = '23514';
  end if;

  update public.recipes
  set publication_status = v_status,
      is_featured = case when v_status = 'published' then is_featured else false end,
      needs_review = case
        when p_action in ('approve', 'publish', 'hide') then false
        else true
      end,
      reviewed_at = case
        when p_action in ('approve', 'publish', 'hide') then now()
        else null
      end,
      reviewed_by = case
        when p_action in ('approve', 'publish', 'hide') then (select auth.uid())
        else null
      end,
      review_notes = coalesce(p_notes, review_notes)
  where id = p_recipe_id
  returning * into v_recipe;

  if v_recipe.id is null then
    raise exception 'recipe not found' using errcode = 'P0002';
  end if;

  return v_recipe;
end;
$$;

revoke all on function public.review_recipe(uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.review_recipe(uuid, text, text)
  to authenticated, service_role;

commit;

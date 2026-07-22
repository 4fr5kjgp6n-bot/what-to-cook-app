begin;

-- The consumer app uses four publication states. A passed-but-not-published
-- recipe stays in review with needs_review=false and reviewer fields populated.
update public.recipes
set needs_review = true
where publication_status = 'review' and reviewed_at is null;

alter table public.recipes drop constraint if exists recipes_publication_status_check;
alter table public.recipes add constraint recipes_publication_status_check
  check (publication_status in ('draft', 'review', 'published', 'hidden'));

create or replace function public.review_recipe(
  p_recipe_id uuid, p_action text, p_notes text default null
) returns public.recipes
language plpgsql security invoker set search_path = '' as $$
declare v_recipe public.recipes; v_status text;
begin
  if not app_private.is_review_admin() then
    raise exception 'administrator access required' using errcode = '42501';
  end if;
  if p_action not in ('approve', 'publish', 'hide', 'review', 'draft') then
    raise exception 'unsupported review action' using errcode = '22023';
  end if;
  v_status := case when p_action = 'approve' then 'review' else p_action end;
  if p_action = 'publish' and exists (
    select 1 from public.recipe_review_issues(p_recipe_id) where severity = 'severe'
  ) then
    raise exception '严重审核错误未解决，不能发布' using errcode = '23514';
  end if;
  if p_action = 'hide' and nullif(btrim(coalesce(p_notes, '')), '') is null then
    raise exception '隐藏菜谱必须填写原因' using errcode = '23514';
  end if;
  update public.recipes set
    publication_status = v_status,
    needs_review = case when p_action in ('approve','publish','hide') then false else true end,
    reviewed_at = case when p_action in ('approve','publish','hide') then now() else null end,
    reviewed_by = case when p_action in ('approve','publish','hide') then (select auth.uid()) else null end,
    review_notes = coalesce(p_notes, review_notes)
  where id = p_recipe_id returning * into v_recipe;
  if v_recipe.id is null then raise exception 'recipe not found' using errcode = 'P0002'; end if;
  return v_recipe;
end;
$$;
revoke all on function public.review_recipe(uuid,text,text) from public,anon,authenticated;
grant execute on function public.review_recipe(uuid,text,text) to authenticated,service_role;

create or replace function app_private.log_review_change() returns trigger
language plpgsql security definer set search_path='' as $$
declare v_action text='modify'; v_recipe uuid; v_id uuid; v_before jsonb; v_after jsonb; v_notes text;
begin
  if (select auth.uid()) is null or not app_private.is_review_admin() then
    if tg_op='DELETE' then return old; else return new; end if;
  end if;
  if tg_op='DELETE' then v_before=to_jsonb(old); v_id=old.id;
  elsif tg_op='INSERT' then v_after=to_jsonb(new); v_id=new.id;
    if tg_table_name in ('recipe_ingredients','recipe_steps','step_ingredients','recipe_tools') then v_action='add_relation'; end if;
  else v_before=to_jsonb(old); v_after=to_jsonb(new); v_id=new.id; end if;
  if tg_table_name='recipes' then
    v_recipe=coalesce(new.id,old.id); v_notes=coalesce(new.review_notes,old.review_notes);
    if tg_op='UPDATE' then
      if new.publication_status='published' and old.publication_status is distinct from 'published' then v_action='publish';
      elsif new.publication_status='hidden' and old.publication_status is distinct from 'hidden' then v_action='hide';
      elsif new.publication_status='review' and old.needs_review and not new.needs_review then v_action='approve';
      elsif new.publication_status='review' and new.needs_review and not old.needs_review then v_action='keep_review'; end if;
    end if;
  elsif tg_table_name='step_ingredients' then
    select recipe_id into v_recipe from public.recipe_steps where id=coalesce(new.recipe_step_id,old.recipe_step_id);
  else v_recipe=coalesce(new.recipe_id,old.recipe_id); end if;
  if tg_op='UPDATE' and tg_table_name in ('recipe_ingredients','recipe_steps','step_ingredients','recipe_tools')
    and new.deleted_at is not null and old.deleted_at is null then v_action='delete_relation'; end if;
  insert into public.review_audit_logs(recipe_id,admin_user_id,action,table_name,record_id,before_data,after_data,notes)
  values(v_recipe,(select auth.uid()),v_action,tg_table_name,v_id,v_before,v_after,v_notes);
  if tg_op='DELETE' then return old; else return new; end if;
end;
$$;
revoke all on function app_private.log_review_change() from public,anon,authenticated;

commit;

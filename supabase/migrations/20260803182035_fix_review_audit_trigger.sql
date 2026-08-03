begin;

-- A single trigger function serves recipes and multiple relation tables.
-- Keep relation-only deleted_at access inside a table-specific branch so an
-- update to public.recipes never tries to resolve a nonexistent field.
create or replace function app_private.log_review_change()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_action text := 'modify';
  v_recipe uuid;
  v_id uuid;
  v_before jsonb;
  v_after jsonb;
  v_notes text;
begin
  if (select auth.uid()) is null or not app_private.is_review_admin() then
    if tg_op = 'DELETE' then return old; else return new; end if;
  end if;

  if tg_op = 'DELETE' then
    v_before := to_jsonb(old);
    v_id := old.id;
  elsif tg_op = 'INSERT' then
    v_after := to_jsonb(new);
    v_id := new.id;
    if tg_table_name in (
      'recipe_ingredients', 'recipe_steps', 'step_ingredients', 'recipe_tools'
    ) then
      v_action := 'add_relation';
    end if;
  else
    v_before := to_jsonb(old);
    v_after := to_jsonb(new);
    v_id := new.id;
  end if;

  if tg_table_name = 'recipes' then
    v_recipe := coalesce(new.id, old.id);
    v_notes := coalesce(new.review_notes, old.review_notes);
    if tg_op = 'UPDATE' then
      if new.publication_status = 'published'
         and old.publication_status is distinct from 'published' then
        v_action := 'publish';
      elsif new.publication_status = 'hidden'
            and old.publication_status is distinct from 'hidden' then
        v_action := 'hide';
      elsif new.publication_status = 'review'
            and old.needs_review and not new.needs_review then
        v_action := 'approve';
      elsif new.publication_status = 'review'
            and new.needs_review and not old.needs_review then
        v_action := 'keep_review';
      end if;
    end if;
  elsif tg_table_name = 'step_ingredients' then
    select recipe_id into v_recipe
    from public.recipe_steps
    where id = coalesce(new.recipe_step_id, old.recipe_step_id);
  else
    v_recipe := coalesce(new.recipe_id, old.recipe_id);
  end if;

  if tg_op = 'UPDATE' then
    if tg_table_name in (
      'recipe_ingredients', 'recipe_steps', 'step_ingredients', 'recipe_tools'
    ) then
      if new.deleted_at is not null and old.deleted_at is null then
        v_action := 'delete_relation';
      end if;
    end if;
  end if;

  insert into public.review_audit_logs(
    recipe_id,
    admin_user_id,
    action,
    table_name,
    record_id,
    before_data,
    after_data,
    notes
  ) values (
    v_recipe,
    (select auth.uid()),
    v_action,
    tg_table_name,
    v_id,
    v_before,
    v_after,
    v_notes
  );

  if tg_op = 'DELETE' then return old; else return new; end if;
end;
$$;

revoke all on function app_private.log_review_change()
  from public, anon, authenticated;

commit;

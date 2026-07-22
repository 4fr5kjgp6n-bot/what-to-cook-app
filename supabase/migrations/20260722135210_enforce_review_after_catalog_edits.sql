begin;

create or replace function app_private.reset_published_recipe_on_basic_edit()
returns trigger language plpgsql security invoker set search_path = ''
as $$
begin
  if old.publication_status = 'published'
     and new.publication_status = 'published'
     and (
       new.name_zh is distinct from old.name_zh
       or new.name_normalized is distinct from old.name_normalized
       or new.category is distinct from old.category
       or new.description is distinct from old.description
       or new.difficulty_level is distinct from old.difficulty_level
       or new.prep_time_minutes is distinct from old.prep_time_minutes
       or new.cook_time_minutes is distinct from old.cook_time_minutes
       or new.total_time_minutes is distinct from old.total_time_minutes
       or new.servings is distinct from old.servings
     ) then
    new.publication_status := 'review';
    new.is_featured := false;
    new.reviewed_at := null;
    new.reviewed_by := null;
    new.needs_review := true;
    new.review_notes := concat_ws(E'\n', nullif(new.review_notes, ''),
      '已发布后基础信息发生修改，自动退回审核。');
  end if;
  return new;
end;
$$;

create trigger recipes_reset_publication_on_basic_edit
before update on public.recipes
for each row execute function app_private.reset_published_recipe_on_basic_edit();

create or replace function app_private.reset_published_recipe_on_relation_edit()
returns trigger language plpgsql security invoker set search_path = ''
as $$
declare
  v_recipe_id uuid;
  v_step_id uuid;
begin
  if tg_table_name = 'step_ingredients' then
    v_step_id := case when tg_op = 'DELETE' then old.recipe_step_id else new.recipe_step_id end;
    select rs.recipe_id into v_recipe_id
    from public.recipe_steps rs where rs.id = v_step_id;
  else
    v_recipe_id := case when tg_op = 'DELETE' then old.recipe_id else new.recipe_id end;
  end if;

  update public.recipes r set
    publication_status = 'review',
    is_featured = false,
    reviewed_at = null,
    reviewed_by = null,
    needs_review = true,
    review_notes = concat_ws(E'\n', nullif(r.review_notes, ''),
      '已发布后目录关系发生修改，自动退回审核。')
  where r.id = v_recipe_id and r.publication_status = 'published';

  if tg_op = 'DELETE' then return old; else return new; end if;
end;
$$;

create trigger recipe_ingredients_reset_publication
after insert or update or delete on public.recipe_ingredients
for each row execute function app_private.reset_published_recipe_on_relation_edit();
create trigger recipe_steps_reset_publication
after insert or update or delete on public.recipe_steps
for each row execute function app_private.reset_published_recipe_on_relation_edit();
create trigger step_ingredients_reset_publication
after insert or update or delete on public.step_ingredients
for each row execute function app_private.reset_published_recipe_on_relation_edit();
create trigger recipe_tools_reset_publication
after insert or update or delete on public.recipe_tools
for each row execute function app_private.reset_published_recipe_on_relation_edit();
create trigger recipe_aliases_reset_publication
after insert or update or delete on public.recipe_aliases
for each row execute function app_private.reset_published_recipe_on_relation_edit();

revoke all on function app_private.reset_published_recipe_on_basic_edit()
  from public, anon, authenticated;
revoke all on function app_private.reset_published_recipe_on_relation_edit()
  from public, anon, authenticated;

commit;

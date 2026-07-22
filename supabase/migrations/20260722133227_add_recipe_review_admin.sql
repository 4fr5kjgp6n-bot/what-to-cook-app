begin;

create table app_private.admin_users (
  user_id uuid primary key references auth.users(id) on delete cascade,
  active boolean not null default true,
  created_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
alter table app_private.admin_users enable row level security;
revoke all on table app_private.admin_users from public, anon, authenticated;
create trigger admin_users_set_updated_at before update on app_private.admin_users
for each row execute function app_private.set_updated_at();

create or replace function app_private.is_review_admin()
returns boolean language sql stable security definer set search_path = ''
as $$
  select (select auth.uid()) is not null and exists (
    select 1 from app_private.admin_users au
    where au.user_id = (select auth.uid()) and au.active
  );
$$;
revoke all on function app_private.is_review_admin() from public, anon, authenticated;
grant usage on schema app_private to authenticated;
grant execute on function app_private.is_review_admin() to authenticated, service_role;

alter table app_private.etl_import_runs enable row level security;
alter table app_private.source_records enable row level security;
alter table app_private.recipe_duplicate_candidates enable row level security;
alter table app_private.counterfactual_transformations enable row level security;

alter table public.recipes
  add column publication_status text not null default 'review',
  add column is_featured boolean not null default false,
  add column launch_candidate boolean not null default false,
  add column reviewed_at timestamptz,
  add column reviewed_by uuid references auth.users(id) on delete set null,
  add column review_notes text,
  add constraint recipes_publication_status_check
    check (publication_status in ('draft', 'review', 'approved', 'published', 'hidden'));
create index recipes_review_queue_idx
  on public.recipes (publication_status, needs_review, launch_candidate, updated_at desc);
create index recipes_reviewed_by_idx on public.recipes (reviewed_by);

alter table public.ingredient_aliases add column review_status text;
update public.ingredient_aliases
set review_status = case when needs_review then 'pending' else 'accepted' end;
alter table public.ingredient_aliases
  alter column review_status set default 'pending',
  alter column review_status set not null,
  add constraint ingredient_aliases_review_status_check
    check (review_status in ('pending', 'accepted', 'rejected', 'further_review'));

alter table public.recipe_aliases add column review_status text;
update public.recipe_aliases
set review_status = case when needs_review then 'pending' else 'accepted' end;
alter table public.recipe_aliases
  alter column review_status set default 'pending',
  alter column review_status set not null,
  add constraint recipe_aliases_review_status_check
    check (review_status in ('pending', 'accepted', 'rejected', 'further_review'));

alter table public.ingredient_substitutions add column review_status text;
update public.ingredient_substitutions
set review_status = case when needs_review then 'pending' else 'accepted' end;
alter table public.ingredient_substitutions
  alter column review_status set default 'pending',
  alter column review_status set not null,
  add constraint ingredient_substitutions_review_status_check
    check (review_status in ('pending', 'accepted', 'rejected', 'further_review'));

alter table public.recipe_ingredients
  add column deleted_at timestamptz,
  add column deleted_by uuid references auth.users(id) on delete set null;
alter table public.recipe_steps
  add column deleted_at timestamptz,
  add column deleted_by uuid references auth.users(id) on delete set null;
alter table public.step_ingredients
  add column deleted_at timestamptz,
  add column deleted_by uuid references auth.users(id) on delete set null;
alter table public.recipe_tools
  add column deleted_at timestamptz,
  add column deleted_by uuid references auth.users(id) on delete set null;

alter table public.recipe_ingredients
  drop constraint recipe_ingredients_recipe_id_ingredient_id_key;
create unique index recipe_ingredients_active_unique_idx
  on public.recipe_ingredients (recipe_id, ingredient_id) where deleted_at is null;
alter table public.recipe_steps
  drop constraint recipe_steps_recipe_id_step_number_key;
create unique index recipe_steps_active_order_unique_idx
  on public.recipe_steps (recipe_id, step_number) where deleted_at is null;
alter table public.step_ingredients
  drop constraint step_ingredients_recipe_step_id_ingredient_id_key;
create unique index step_ingredients_active_unique_idx
  on public.step_ingredients (recipe_step_id, ingredient_id) where deleted_at is null;
alter table public.recipe_tools drop constraint recipe_tools_recipe_id_tool_name_key;
create unique index recipe_tools_active_unique_idx
  on public.recipe_tools (recipe_id, tool_name) where deleted_at is null;

create table public.review_audit_logs (
  id uuid primary key default gen_random_uuid(),
  recipe_id uuid references public.recipes(id) on delete set null,
  admin_user_id uuid references auth.users(id) on delete set null,
  action text not null check (action in (
    'modify', 'approve', 'publish', 'hide', 'keep_review',
    'delete_relation', 'add_relation'
  )),
  table_name text not null,
  record_id uuid,
  before_data jsonb,
  after_data jsonb,
  notes text,
  created_at timestamptz not null default now()
);
create index review_audit_logs_recipe_created_idx
  on public.review_audit_logs (recipe_id, created_at desc);
create index review_audit_logs_admin_created_idx
  on public.review_audit_logs (admin_user_id, created_at desc);
alter table public.review_audit_logs enable row level security;
revoke all on table public.review_audit_logs from public, anon, authenticated;
grant select on table public.review_audit_logs to authenticated;
create policy review_audit_logs_admin_read on public.review_audit_logs
for select to authenticated using ((select app_private.is_review_admin()));

do $$
declare table_name text;
begin
  foreach table_name in array array[
    'data_sources', 'recipes', 'ingredients', 'ingredient_aliases',
    'recipe_aliases', 'recipe_ingredients', 'recipe_steps',
    'step_ingredients', 'ingredient_substitutions', 'recipe_tools',
    'ingredient_prices'
  ] loop
    execute format('drop policy if exists %I on public.%I', table_name || '_public_read', table_name);
    execute format('create policy %I on public.%I for select to authenticated using ((select app_private.is_review_admin()))', table_name || '_admin_read', table_name);
  end loop;
end;
$$;

create policy data_sources_public_read on public.data_sources
for select to anon, authenticated using (true);
create policy ingredients_public_read on public.ingredients
for select to anon, authenticated using (true);
create policy ingredient_prices_public_read on public.ingredient_prices
for select to anon, authenticated using (true);
create policy ingredient_aliases_public_read on public.ingredient_aliases
for select to anon, authenticated using (review_status = 'accepted');
create policy ingredient_substitutions_public_read on public.ingredient_substitutions
for select to anon, authenticated using (review_status = 'accepted');
create policy recipes_public_read on public.recipes
for select to anon, authenticated using (publication_status = 'published');
create policy recipe_aliases_public_read on public.recipe_aliases
for select to anon, authenticated using (
  review_status = 'accepted' and exists (
    select 1 from public.recipes r
    where r.id = recipe_aliases.recipe_id and r.publication_status = 'published'
  )
);
create policy recipe_ingredients_public_read on public.recipe_ingredients
for select to anon, authenticated using (
  deleted_at is null and exists (
    select 1 from public.recipes r
    where r.id = recipe_ingredients.recipe_id and r.publication_status = 'published'
  )
);
create policy recipe_steps_public_read on public.recipe_steps
for select to anon, authenticated using (
  deleted_at is null and exists (
    select 1 from public.recipes r
    where r.id = recipe_steps.recipe_id and r.publication_status = 'published'
  )
);
create policy step_ingredients_public_read on public.step_ingredients
for select to anon, authenticated using (
  deleted_at is null and exists (
    select 1 from public.recipe_steps rs join public.recipes r on r.id = rs.recipe_id
    where rs.id = step_ingredients.recipe_step_id and rs.deleted_at is null
      and r.publication_status = 'published'
  )
);
create policy recipe_tools_public_read on public.recipe_tools
for select to anon, authenticated using (
  deleted_at is null and exists (
    select 1 from public.recipes r
    where r.id = recipe_tools.recipe_id and r.publication_status = 'published'
  )
);

do $$
declare table_name text;
begin
  foreach table_name in array array[
    'recipes', 'ingredients', 'ingredient_aliases', 'recipe_aliases',
    'recipe_ingredients', 'recipe_steps', 'step_ingredients',
    'ingredient_substitutions', 'recipe_tools'
  ] loop
    execute format('grant insert, update on table public.%I to authenticated', table_name);
    execute format('create policy %I on public.%I for insert to authenticated with check ((select app_private.is_review_admin()))', table_name || '_admin_insert', table_name);
    execute format('create policy %I on public.%I for update to authenticated using ((select app_private.is_review_admin())) with check ((select app_private.is_review_admin()))', table_name || '_admin_update', table_name);
  end loop;
end;
$$;

CREATE OR REPLACE FUNCTION app_private.log_review_change()
 RETURNS trigger
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  v_action text := 'modify';
  v_recipe_id uuid;
  v_record_id uuid;
  v_before jsonb;
  v_after jsonb;
  v_notes text;
begin
  if (select auth.uid()) is null or not app_private.is_review_admin() then
    if tg_op = 'DELETE' then return old; else return new; end if;
  end if;

  if tg_op = 'DELETE' then
    v_before := to_jsonb(old);
    v_record_id := old.id;
  elsif tg_op = 'INSERT' then
    v_after := to_jsonb(new);
    v_record_id := new.id;
    v_action := case
      when tg_table_name in ('recipe_ingredients', 'recipe_steps', 'step_ingredients', 'recipe_tools')
        then 'add_relation'
      else 'modify'
    end;
  else
    v_before := to_jsonb(old);
    v_after := to_jsonb(new);
    v_record_id := new.id;
  end if;

  if tg_table_name = 'recipes' then
    v_recipe_id := coalesce(new.id, old.id);
    v_notes := coalesce(new.review_notes, old.review_notes);
    if tg_op = 'UPDATE' and new.publication_status is distinct from old.publication_status then
      v_action := case new.publication_status
        when 'approved' then 'approve'
        when 'published' then 'publish'
        when 'hidden' then 'hide'
        when 'review' then 'keep_review'
        else 'modify'
      end;
    end if;
  elsif tg_table_name = 'step_ingredients' then
    select rs.recipe_id into v_recipe_id
    from public.recipe_steps rs
    where rs.id = coalesce(new.recipe_step_id, old.recipe_step_id);
  else
    v_recipe_id := coalesce(new.recipe_id, old.recipe_id);
  end if;

  if tg_op = 'UPDATE'
     and tg_table_name in ('recipe_ingredients', 'recipe_steps', 'step_ingredients', 'recipe_tools')
     and new.deleted_at is not null
     and old.deleted_at is null then
    v_action := 'delete_relation';
  end if;

  insert into public.review_audit_logs (
    recipe_id, admin_user_id, action, table_name, record_id,
    before_data, after_data, notes
  ) values (
    v_recipe_id, (select auth.uid()), v_action, tg_table_name, v_record_id,
    v_before, v_after, v_notes
  );

  if tg_op = 'DELETE' then return old; else return new; end if;
end;
$function$;

CREATE OR REPLACE FUNCTION app_private.recipe_has_duplicate_candidate(p_recipe_id uuid)
 RETURNS boolean
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  if not app_private.is_review_admin() then
    return false;
  end if;
  return exists (
    select 1
    from app_private.recipe_duplicate_candidates c
    where (c.recipe_a_id = p_recipe_id or c.recipe_b_id = p_recipe_id)
      and c.review_status = 'pending'
  );
end;
$function$;

CREATE OR REPLACE FUNCTION public.recipe_review_issues(p_recipe_id uuid)
 RETURNS TABLE(code text, severity text, message text)
 LANGUAGE plpgsql
 STABLE
 SET search_path TO ''
AS $function$
begin
  if not app_private.is_review_admin() then
    raise exception 'administrator access required' using errcode = '42501';
  end if;

  return query
  with target as (
    select r.* from public.recipes r where r.id = p_recipe_id
  ), active_ingredients as (
    select ri.*, i.name_zh, i.name_normalized, i.ingredient_type
    from public.recipe_ingredients ri
    join public.ingredients i on i.id = ri.ingredient_id
    where ri.recipe_id = p_recipe_id and ri.deleted_at is null
  ), active_steps as (
    select rs.* from public.recipe_steps rs
    where rs.recipe_id = p_recipe_id and rs.deleted_at is null
  ), active_tools as (
    select rt.* from public.recipe_tools rt
    where rt.recipe_id = p_recipe_id and rt.deleted_at is null
  )
  select * from (
    select 'missing_name', 'severe', '菜名不能为空'
      where exists (select 1 from target where btrim(name_zh) = '')
    union all
    select 'missing_normalized_name', 'severe', '菜名标准化为空'
      where exists (select 1 from target where btrim(name_normalized) = '')
    union all
    select 'no_core_ingredient', 'severe', '没有核心食材'
      where not exists (
        select 1 from active_ingredients
        where ingredient_role = 'core' and importance_level = 3
      )
    union all
    select 'no_steps', 'severe', '没有步骤'
      where not exists (select 1 from active_steps)
    union all
    select 'duplicate_step_number', 'severe', '步骤编号重复'
      where exists (
        select 1 from active_steps group by step_number having count(*) > 1
      )
    union all
    select 'invalid_time', 'severe', '时间不能为负数'
      where exists (
        select 1 from target
        where prep_time_minutes < 0 or cook_time_minutes < 0 or total_time_minutes < 0
      ) or exists (select 1 from active_steps where estimated_time_minutes < 0)
    union all
    select 'unreviewed_key_relation', 'severe', '存在无法识别的关键食材关系'
      where exists (
        select 1 from active_ingredients
        where needs_review and importance_level >= 2
      )
    union all
    select 'required_and_optional', 'severe', '食材不能同时标记为必需和可选'
      where exists (
        select 1 from active_ingredients where is_required and is_optional
      )
    union all
    select 'missing_total_time', 'check', '总时间为空'
      where exists (select 1 from target where total_time_minutes is null)
    union all
    select 'key_quantity_missing', 'check', '关键食材用量为空'
      where exists (
        select 1 from active_ingredients
        where importance_level >= 2
          and quantity_value is null and quantity_min is null and quantity_max is null
          and nullif(btrim(coalesce(quantity_text, '')), '') is null
      )
    union all
    select 'all_seasoning', 'check', '所有食材都被标记为调料'
      where exists (select 1 from active_ingredients)
        and not exists (select 1 from active_ingredients where ingredient_role <> 'seasoning')
    union all
    select 'all_core', 'check', '所有食材都被标记为核心'
      where exists (select 1 from active_ingredients)
        and not exists (select 1 from active_ingredients where ingredient_role <> 'core')
    union all
    select 'unreviewed_relation', 'check', '存在待审核食材关系'
      where exists (select 1 from active_ingredients where needs_review)
    union all
    select 'unparsed_quantity', 'check', '存在无法解析的原始数量'
      where exists (
        select 1 from active_ingredients
        where nullif(btrim(coalesce(quantity_text, '')), '') is not null
          and quantity_value is null and quantity_min is null and quantity_max is null
      )
    union all
    select 'possible_tool_misclassification', 'check', '食材与厨具疑似混淆'
      where exists (
        select 1 from active_tools t
        join public.ingredients i
          on i.name_normalized = public.normalize_zh_name(t.tool_name)
      )
    union all
    select 'possible_duplicate', 'check', '菜谱有疑似重复项'
      where app_private.recipe_has_duplicate_candidate(p_recipe_id)
    union all
    select 'no_ingredients', 'severe', '没有食材'
      where not exists (select 1 from active_ingredients)
    union all
    select 'review_complete', 'info', '未发现阻止发布的严重错误'
      where exists (select 1 from target)
  ) issues(code, severity, message);
end;
$function$;

revoke all on function app_private.log_review_change() from public, anon, authenticated;
revoke all on function app_private.recipe_has_duplicate_candidate(uuid) from public, anon, authenticated;
grant execute on function app_private.recipe_has_duplicate_candidate(uuid) to authenticated, service_role;
revoke all on function public.recipe_review_issues(uuid) from public, anon, authenticated;
grant execute on function public.recipe_review_issues(uuid) to authenticated, service_role;

create trigger recipes_review_audit after insert or update or delete on public.recipes for each row execute function app_private.log_review_change();
create trigger recipe_ingredients_review_audit after insert or update or delete on public.recipe_ingredients for each row execute function app_private.log_review_change();
create trigger recipe_steps_review_audit after insert or update or delete on public.recipe_steps for each row execute function app_private.log_review_change();
create trigger step_ingredients_review_audit after insert or update or delete on public.step_ingredients for each row execute function app_private.log_review_change();
create trigger recipe_tools_review_audit after insert or update or delete on public.recipe_tools for each row execute function app_private.log_review_change();
create trigger recipe_aliases_review_audit after insert or update or delete on public.recipe_aliases for each row execute function app_private.log_review_change();

create or replace view public.admin_session
with (security_invoker = true)
as
SELECT app_private.is_review_admin() AS is_admin;

revoke all on public.admin_session from public, anon, authenticated;
grant select on public.admin_session to authenticated;

create or replace view public.recipe_review_queue
with (security_invoker = true)
as
SELECT r.id,
    r.name_zh,
    r.name_normalized,
    r.publication_status,
    r.needs_review,
    r.difficulty_level,
    r.total_time_minutes,
    r.launch_candidate,
    r.is_featured,
    r.source_file,
    ds.name AS source_name,
    r.updated_at,
    COALESCE(ri.ingredient_count, 0::bigint) AS ingredient_count,
    COALESCE(rs.step_count, 0::bigint) AS step_count,
        CASE
            WHEN COALESCE(ri.core_count, 0::bigint) = 0 THEN 1
            ELSE 0
        END +
        CASE
            WHEN COALESCE(rs.step_count, 0::bigint) = 0 THEN 1
            ELSE 0
        END +
        CASE
            WHEN r.total_time_minutes IS NULL THEN 1
            ELSE 0
        END + COALESCE(ri.unreviewed_count, 0::bigint) + COALESCE(rt.suspect_count, 0::bigint) +
        CASE
            WHEN app_private.recipe_has_duplicate_candidate(r.id) THEN 1
            ELSE 0
        END AS issue_count,
    COALESCE(ri.unreviewed_count, 0::bigint) > 0 AS has_unreviewed_ingredients,
    COALESCE(rt.suspect_count, 0::bigint) > 0 AS has_suspect_tools,
    concat_ws(' '::text, r.name_zh, r.name_normalized, r.source_file, COALESCE(ra.aliases, ''::text), COALESCE(ri.ingredient_names, ''::text)) AS search_text
   FROM recipes r
     JOIN data_sources ds ON ds.id = r.source_id
     LEFT JOIN LATERAL ( SELECT count(*) AS ingredient_count,
            count(*) FILTER (WHERE x.ingredient_role = 'core'::text AND x.importance_level = 3) AS core_count,
            count(*) FILTER (WHERE x.needs_review) AS unreviewed_count,
            string_agg(i.name_zh, ' '::text) AS ingredient_names
           FROM recipe_ingredients x
             JOIN ingredients i ON i.id = x.ingredient_id
          WHERE x.recipe_id = r.id AND x.deleted_at IS NULL) ri ON true
     LEFT JOIN LATERAL ( SELECT count(*) AS step_count
           FROM recipe_steps x
          WHERE x.recipe_id = r.id AND x.deleted_at IS NULL) rs ON true
     LEFT JOIN LATERAL ( SELECT count(*) AS suspect_count
           FROM recipe_tools x
             JOIN ingredients i ON i.name_normalized = normalize_zh_name(x.tool_name)
          WHERE x.recipe_id = r.id AND x.deleted_at IS NULL) rt ON true
     LEFT JOIN LATERAL ( SELECT string_agg(x.alias_name, ' '::text) AS aliases
           FROM recipe_aliases x
          WHERE x.recipe_id = r.id) ra ON true;

revoke all on public.recipe_review_queue from public, anon, authenticated;
grant select on public.recipe_review_queue to authenticated;

commit;

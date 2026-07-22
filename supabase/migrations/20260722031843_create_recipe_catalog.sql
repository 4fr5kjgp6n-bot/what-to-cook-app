begin;

create schema if not exists app_private;
revoke all on schema app_private from public, anon, authenticated;
grant usage on schema app_private to service_role;

create or replace function app_private.set_updated_at()
returns trigger
language plpgsql
set search_path = ''
as $$
begin
  new.updated_at = now();
  return new;
end;
$$;

revoke all on function app_private.set_updated_at() from public, anon, authenticated;

create table public.data_sources (
  id uuid primary key default gen_random_uuid(),
  name text not null unique,
  repository_url text not null unique,
  license_name text,
  license_status text not null default 'unknown'
    check (license_status in ('verified', 'unknown', 'restricted', 'not_applicable')),
  notes text,
  created_at timestamptz not null default now()
);

create table public.recipes (
  id uuid primary key default gen_random_uuid(),
  name_zh text not null check (btrim(name_zh) <> ''),
  name_normalized text not null check (btrim(name_normalized) <> ''),
  category text,
  description text,
  difficulty_level smallint check (difficulty_level between 1 and 5),
  prep_time_minutes integer check (prep_time_minutes is null or prep_time_minutes >= 0),
  cook_time_minutes integer check (cook_time_minutes is null or cook_time_minutes >= 0),
  total_time_minutes integer check (total_time_minutes is null or total_time_minutes >= 0),
  servings numeric check (servings is null or servings > 0),
  source_id uuid not null references public.data_sources(id),
  source_file text not null check (btrim(source_file) <> ''),
  source_record_id text not null check (btrim(source_record_id) <> ''),
  raw_source_text text not null,
  needs_review boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (source_id, source_record_id)
);

create table public.ingredients (
  id uuid primary key default gen_random_uuid(),
  name_zh text not null check (btrim(name_zh) <> ''),
  name_normalized text not null unique check (btrim(name_normalized) <> ''),
  name_en text,
  ingredient_type text not null default 'other'
    check (ingredient_type in (
      'main_ingredient', 'vegetable', 'protein', 'staple', 'seasoning',
      'sauce', 'oil', 'optional_garnish', 'other'
    )),
  category text,
  is_basic_seasoning boolean not null default false,
  europe_availability text,
  needs_review boolean not null default false,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table public.ingredient_aliases (
  id uuid primary key default gen_random_uuid(),
  ingredient_id uuid not null references public.ingredients(id) on delete restrict,
  alias_name text not null check (btrim(alias_name) <> ''),
  alias_normalized text not null check (btrim(alias_normalized) <> ''),
  source_id uuid references public.data_sources(id),
  confidence numeric(4,3) check (confidence is null or confidence between 0 and 1),
  needs_review boolean not null default false,
  unique (ingredient_id, alias_normalized, source_id)
);

create table public.recipe_aliases (
  id uuid primary key default gen_random_uuid(),
  recipe_id uuid not null references public.recipes(id) on delete restrict,
  alias_name text not null check (btrim(alias_name) <> ''),
  alias_normalized text not null check (btrim(alias_normalized) <> ''),
  source_id uuid references public.data_sources(id),
  confidence numeric(4,3) check (confidence is null or confidence between 0 and 1),
  needs_review boolean not null default false,
  unique (recipe_id, alias_normalized, source_id)
);

create table public.recipe_ingredients (
  id uuid primary key default gen_random_uuid(),
  recipe_id uuid not null references public.recipes(id) on delete restrict,
  ingredient_id uuid not null references public.ingredients(id) on delete restrict,
  quantity_value numeric,
  quantity_min numeric,
  quantity_max numeric,
  unit text,
  quantity_text text,
  ingredient_role text not null default 'supporting'
    check (ingredient_role in ('core', 'supporting', 'seasoning', 'garnish')),
  importance_level smallint not null default 1 check (importance_level between 0 and 3),
  is_required boolean not null default true,
  is_optional boolean not null default false,
  preparation_note text,
  source_text text not null,
  needs_review boolean not null default false,
  created_at timestamptz not null default now(),
  check (not (is_required and is_optional)),
  check (quantity_value is null or quantity_value >= 0),
  check (quantity_min is null or quantity_min >= 0),
  check (quantity_max is null or quantity_max >= 0),
  check (quantity_min is null or quantity_max is null or quantity_min <= quantity_max),
  unique (recipe_id, ingredient_id)
);

create table public.recipe_steps (
  id uuid primary key default gen_random_uuid(),
  recipe_id uuid not null references public.recipes(id) on delete restrict,
  step_number integer not null check (step_number > 0),
  instruction text not null check (btrim(instruction) <> ''),
  estimated_time_minutes integer
    check (estimated_time_minutes is null or estimated_time_minutes >= 0),
  heat_level text,
  source_text text not null,
  needs_review boolean not null default false,
  created_at timestamptz not null default now(),
  unique (recipe_id, step_number)
);

create table public.step_ingredients (
  id uuid primary key default gen_random_uuid(),
  recipe_step_id uuid not null references public.recipe_steps(id) on delete restrict,
  ingredient_id uuid not null references public.ingredients(id) on delete restrict,
  usage_note text,
  confidence numeric(4,3) check (confidence is null or confidence between 0 and 1),
  needs_review boolean not null default false,
  unique (recipe_step_id, ingredient_id)
);

create table public.ingredient_substitutions (
  id uuid primary key default gen_random_uuid(),
  original_ingredient_id uuid not null references public.ingredients(id) on delete restrict,
  substitute_ingredient_id uuid not null references public.ingredients(id) on delete restrict,
  substitution_type text not null,
  confidence numeric(4,3) check (confidence is null or confidence between 0 and 1),
  source_id uuid not null references public.data_sources(id),
  notes text,
  needs_review boolean not null default false,
  check (original_ingredient_id <> substitute_ingredient_id),
  unique (original_ingredient_id, substitute_ingredient_id, substitution_type, source_id)
);

create table public.recipe_tools (
  id uuid primary key default gen_random_uuid(),
  recipe_id uuid not null references public.recipes(id) on delete restrict,
  tool_name text not null check (btrim(tool_name) <> ''),
  is_required boolean not null default true,
  source_text text not null,
  needs_review boolean not null default false,
  unique (recipe_id, tool_name)
);

create table public.ingredient_prices (
  id uuid primary key default gen_random_uuid(),
  ingredient_id uuid not null references public.ingredients(id) on delete restrict,
  store_name text not null,
  country_code text not null check (country_code ~ '^[A-Z]{2}$'),
  product_name text not null,
  package_quantity numeric check (package_quantity is null or package_quantity > 0),
  package_unit text,
  package_price numeric check (package_price is null or package_price >= 0),
  currency text check (currency is null or currency ~ '^[A-Z]{3}$'),
  unit_price numeric check (unit_price is null or unit_price >= 0),
  price_date date,
  source_url text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table app_private.etl_import_runs (
  id uuid primary key default gen_random_uuid(),
  source_id uuid references public.data_sources(id),
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  status text not null default 'running'
    check (status in ('running', 'succeeded', 'failed', 'partial')),
  source_revision text,
  parser_version text,
  stats jsonb not null default '{}'::jsonb,
  error_message text
);

create table app_private.source_records (
  id uuid primary key default gen_random_uuid(),
  source_id uuid not null references public.data_sources(id),
  source_file text not null,
  source_record_id text not null,
  content_hash text not null,
  raw_record_text text not null,
  processing_status text not null
    check (processing_status in ('parsed', 'quarantined', 'skipped', 'failed')),
  recipe_id uuid references public.recipes(id),
  needs_review boolean not null default false,
  last_seen_run_id uuid references app_private.etl_import_runs(id),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (source_id, source_record_id)
);

create table app_private.recipe_duplicate_candidates (
  id uuid primary key default gen_random_uuid(),
  recipe_a_id uuid not null references public.recipes(id),
  recipe_b_id uuid not null references public.recipes(id),
  similarity_score numeric(5,4) not null check (similarity_score between 0 and 1),
  reason text not null,
  review_status text not null default 'pending'
    check (review_status in ('pending', 'same_recipe', 'different_recipe', 'ignored')),
  created_at timestamptz not null default now(),
  check (recipe_a_id <> recipe_b_id),
  unique (recipe_a_id, recipe_b_id, reason)
);

grant select, insert, update on all tables in schema app_private to service_role;
grant usage, select on all sequences in schema app_private to service_role;

create index recipes_name_normalized_idx on public.recipes (name_normalized);
create index recipes_source_idx on public.recipes (source_id, source_file);
create index recipes_review_idx on public.recipes (needs_review) where needs_review;
create index ingredients_type_idx on public.ingredients (ingredient_type, is_basic_seasoning);
create index ingredient_aliases_normalized_idx on public.ingredient_aliases (alias_normalized);
create index recipe_aliases_normalized_idx on public.recipe_aliases (alias_normalized);
create index recipe_ingredients_ingredient_recipe_idx
  on public.recipe_ingredients (ingredient_id, recipe_id);
create index recipe_ingredients_recipe_role_idx
  on public.recipe_ingredients (recipe_id, ingredient_role, importance_level, is_required);
create index recipe_steps_recipe_order_idx on public.recipe_steps (recipe_id, step_number);
create index step_ingredients_ingredient_step_idx
  on public.step_ingredients (ingredient_id, recipe_step_id);
create index ingredient_substitutions_original_idx
  on public.ingredient_substitutions (original_ingredient_id);
create index ingredient_substitutions_substitute_idx
  on public.ingredient_substitutions (substitute_ingredient_id);
create index ingredient_prices_lookup_idx
  on public.ingredient_prices (ingredient_id, country_code, store_name, price_date desc);

create trigger recipes_set_updated_at
before update on public.recipes
for each row execute function app_private.set_updated_at();

create trigger ingredients_set_updated_at
before update on public.ingredients
for each row execute function app_private.set_updated_at();

create trigger ingredient_prices_set_updated_at
before update on public.ingredient_prices
for each row execute function app_private.set_updated_at();

create trigger source_records_set_updated_at
before update on app_private.source_records
for each row execute function app_private.set_updated_at();

create or replace function public.normalize_zh_name(p_value text)
returns text
language sql
immutable
parallel safe
set search_path = ''
as $$
  select regexp_replace(
    translate(lower(btrim(coalesce(p_value, ''))), '·•、，,。;；:：()（）【】[]_-', ''),
    '[[:space:]]+', '', 'g'
  );
$$;

create view public.ingredient_cooccurrences
with (security_invoker = true)
as
select
  least(ri_a.ingredient_id, ri_b.ingredient_id) as ingredient_a_id,
  greatest(ri_a.ingredient_id, ri_b.ingredient_id) as ingredient_b_id,
  count(distinct ri_a.recipe_id)::bigint as shared_recipe_count,
  array_agg(distinct ri_a.recipe_id order by ri_a.recipe_id) as shared_recipe_ids,
  max(greatest(ri_a.created_at, ri_b.created_at)) as last_refreshed_at
from public.recipe_ingredients ri_a
join public.recipe_ingredients ri_b
  on ri_a.recipe_id = ri_b.recipe_id
 and ri_a.ingredient_id < ri_b.ingredient_id
group by least(ri_a.ingredient_id, ri_b.ingredient_id),
         greatest(ri_a.ingredient_id, ri_b.ingredient_id);

create view public.recipe_details
with (security_invoker = true)
as
select
  r.id,
  r.name_zh,
  r.name_normalized,
  r.category,
  r.description,
  r.difficulty_level,
  r.prep_time_minutes,
  r.cook_time_minutes,
  r.total_time_minutes,
  r.servings,
  r.source_id,
  r.source_file,
  r.source_record_id,
  r.needs_review,
  coalesce((
    select jsonb_agg(jsonb_build_object(
      'ingredient_id', i.id,
      'name_zh', i.name_zh,
      'ingredient_type', i.ingredient_type,
      'quantity_value', ri.quantity_value,
      'quantity_min', ri.quantity_min,
      'quantity_max', ri.quantity_max,
      'unit', ri.unit,
      'quantity_text', ri.quantity_text,
      'role', ri.ingredient_role,
      'importance_level', ri.importance_level,
      'is_required', ri.is_required,
      'is_optional', ri.is_optional,
      'preparation_note', ri.preparation_note,
      'needs_review', ri.needs_review
    ) order by ri.importance_level desc, i.name_zh)
    from public.recipe_ingredients ri
    join public.ingredients i on i.id = ri.ingredient_id
    where ri.recipe_id = r.id
  ), '[]'::jsonb) as ingredients,
  coalesce((
    select jsonb_agg(jsonb_build_object(
      'step_number', rs.step_number,
      'instruction', rs.instruction,
      'estimated_time_minutes', rs.estimated_time_minutes,
      'heat_level', rs.heat_level,
      'needs_review', rs.needs_review
    ) order by rs.step_number)
    from public.recipe_steps rs
    where rs.recipe_id = r.id
  ), '[]'::jsonb) as steps
from public.recipes r;

create or replace function public.resolve_ingredient_ids(p_names text[])
returns table (ingredient_id uuid)
language sql
stable
security invoker
set search_path = ''
as $$
  with wanted as (
    select distinct public.normalize_zh_name(value) as normalized
    from unnest(coalesce(p_names, array[]::text[])) as value
    where public.normalize_zh_name(value) <> ''
  )
  select distinct i.id
  from public.ingredients i
  join wanted w on w.normalized = i.name_normalized
  union
  select distinct ia.ingredient_id
  from public.ingredient_aliases ia
  join wanted w on w.normalized = ia.alias_normalized;
$$;

create or replace function public.recipes_for_ingredient(p_ingredient text)
returns table (
  recipe_id uuid,
  recipe_name text,
  difficulty_level smallint,
  total_time_minutes integer,
  core_ingredients text[],
  seasonings text[]
)
language sql
stable
security invoker
set search_path = ''
as $$
  with wanted as (
    select ingredient_id from public.resolve_ingredient_ids(array[p_ingredient])
  )
  select
    r.id,
    r.name_zh,
    r.difficulty_level,
    r.total_time_minutes,
    coalesce(array_agg(distinct i.name_zh order by i.name_zh)
      filter (where ri.ingredient_role in ('core', 'supporting') or ri.importance_level >= 2),
      array[]::text[]) as core_ingredients,
    coalesce(array_agg(distinct i.name_zh order by i.name_zh)
      filter (where ri.ingredient_role = 'seasoning'
        or i.ingredient_type in ('seasoning', 'sauce', 'oil')),
      array[]::text[]) as seasonings
  from public.recipes r
  join public.recipe_ingredients ri on ri.recipe_id = r.id
  join public.ingredients i on i.id = ri.ingredient_id
  where exists (
    select 1 from public.recipe_ingredients matched
    join wanted w on w.ingredient_id = matched.ingredient_id
    where matched.recipe_id = r.id
  )
  group by r.id, r.name_zh, r.difficulty_level, r.total_time_minutes
  order by r.difficulty_level nulls last, r.total_time_minutes nulls last, r.name_zh;
$$;

create or replace function public.match_recipes_by_ingredients(p_available text[])
returns table (
  recipe_id uuid,
  recipe_name text,
  matched_core_count bigint,
  total_core_count bigint,
  missing_core_ingredients text[],
  missing_seasonings text[],
  match_ratio numeric,
  can_make_now boolean,
  difficulty_level smallint,
  total_time_minutes integer
)
language sql
stable
security invoker
set search_path = ''
as $$
  with available as (
    select ingredient_id from public.resolve_ingredient_ids(p_available)
  ), scored as (
    select
      r.id as recipe_id,
      r.name_zh as recipe_name,
      r.difficulty_level,
      r.total_time_minutes,
      count(distinct ri.ingredient_id) filter (
        where (ri.ingredient_role in ('core', 'supporting') or ri.importance_level >= 2)
          and ri.is_required and not ri.is_optional and a.ingredient_id is not null
      ) as matched_core_count,
      count(distinct ri.ingredient_id) filter (
        where (ri.ingredient_role in ('core', 'supporting') or ri.importance_level >= 2)
          and ri.is_required and not ri.is_optional
      ) as total_core_count,
      coalesce(array_agg(distinct i.name_zh order by i.name_zh) filter (
        where (ri.ingredient_role in ('core', 'supporting') or ri.importance_level >= 2)
          and ri.is_required and not ri.is_optional and a.ingredient_id is null
      ), array[]::text[]) as missing_core_ingredients,
      coalesce(array_agg(distinct i.name_zh order by i.name_zh) filter (
        where (ri.ingredient_role = 'seasoning'
            or i.ingredient_type in ('seasoning', 'sauce', 'oil'))
          and ri.is_required and not ri.is_optional and a.ingredient_id is null
      ), array[]::text[]) as missing_seasonings,
      count(distinct ri.ingredient_id) filter (where a.ingredient_id is not null) as any_match_count,
      count(distinct ri.ingredient_id) filter (
        where (ri.ingredient_role in ('core', 'supporting') or ri.importance_level >= 2)
          and ri.is_required and not ri.is_optional and a.ingredient_id is null
      ) as missing_core_count,
      count(distinct ri.ingredient_id) filter (
        where (ri.ingredient_role = 'seasoning'
            or i.ingredient_type in ('seasoning', 'sauce', 'oil'))
          and ri.importance_level >= 2
          and not i.is_basic_seasoning
          and ri.is_required and not ri.is_optional and a.ingredient_id is null
      ) as missing_key_seasoning_count
    from public.recipes r
    join public.recipe_ingredients ri on ri.recipe_id = r.id
    join public.ingredients i on i.id = ri.ingredient_id
    left join available a on a.ingredient_id = ri.ingredient_id
    group by r.id, r.name_zh, r.difficulty_level, r.total_time_minutes
  )
  select
    s.recipe_id,
    s.recipe_name,
    s.matched_core_count,
    s.total_core_count,
    s.missing_core_ingredients,
    s.missing_seasonings,
    case when s.total_core_count = 0 then 0::numeric
      else round(s.matched_core_count::numeric / s.total_core_count, 4)
    end as match_ratio,
    (s.missing_core_count = 0 and s.missing_key_seasoning_count = 0) as can_make_now,
    s.difficulty_level,
    s.total_time_minutes
  from scored s
  where s.any_match_count > 0
  order by s.missing_core_count,
           case when s.total_core_count = 0 then 0::numeric
             else s.matched_core_count::numeric / s.total_core_count end desc,
           s.difficulty_level nulls last,
           s.recipe_name;
$$;

create or replace function public.recipe_missing_ingredients(
  p_recipe_name text,
  p_available text[]
)
returns table (
  recipe_id uuid,
  recipe_name text,
  available_ingredients text[],
  missing_core_ingredients text[],
  missing_key_seasonings text[],
  optional_ingredients text[],
  can_make_now boolean
)
language sql
stable
security invoker
set search_path = ''
as $$
  with target as (
    select r.id, r.name_zh
    from public.recipes r
    where r.name_normalized = public.normalize_zh_name(p_recipe_name)
       or exists (
         select 1 from public.recipe_aliases ra
         where ra.recipe_id = r.id
           and ra.alias_normalized = public.normalize_zh_name(p_recipe_name)
       )
    order by r.needs_review, r.created_at
    limit 1
  ), available as (
    select ingredient_id from public.resolve_ingredient_ids(p_available)
  )
  select
    t.id,
    t.name_zh,
    coalesce((
      select array_agg(distinct i.name_zh order by i.name_zh)
      from public.recipe_ingredients ri
      join public.ingredients i on i.id = ri.ingredient_id
      join available a on a.ingredient_id = ri.ingredient_id
      where ri.recipe_id = t.id
    ), array[]::text[]) as available_ingredients,
    coalesce((
      select array_agg(distinct i.name_zh order by i.name_zh)
      from public.recipe_ingredients ri
      join public.ingredients i on i.id = ri.ingredient_id
      left join available a on a.ingredient_id = ri.ingredient_id
      where ri.recipe_id = t.id and a.ingredient_id is null
        and (ri.ingredient_role in ('core', 'supporting') or ri.importance_level >= 2)
        and ri.is_required and not ri.is_optional
    ), array[]::text[]) as missing_core_ingredients,
    coalesce((
      select array_agg(distinct i.name_zh order by i.name_zh)
      from public.recipe_ingredients ri
      join public.ingredients i on i.id = ri.ingredient_id
      left join available a on a.ingredient_id = ri.ingredient_id
      where ri.recipe_id = t.id and a.ingredient_id is null
        and (ri.ingredient_role = 'seasoning'
          or i.ingredient_type in ('seasoning', 'sauce', 'oil'))
        and ri.importance_level >= 2 and not i.is_basic_seasoning
        and ri.is_required and not ri.is_optional
    ), array[]::text[]) as missing_key_seasonings,
    coalesce((
      select array_agg(distinct i.name_zh order by i.name_zh)
      from public.recipe_ingredients ri
      join public.ingredients i on i.id = ri.ingredient_id
      where ri.recipe_id = t.id and ri.is_optional
    ), array[]::text[]) as optional_ingredients,
    not exists (
      select 1
      from public.recipe_ingredients ri
      join public.ingredients i on i.id = ri.ingredient_id
      left join available a on a.ingredient_id = ri.ingredient_id
      where ri.recipe_id = t.id and a.ingredient_id is null
        and ri.is_required and not ri.is_optional
        and (
          ri.ingredient_role in ('core', 'supporting')
          or ri.importance_level >= 2
          or ((ri.ingredient_role = 'seasoning'
            or i.ingredient_type in ('seasoning', 'sauce', 'oil'))
            and ri.importance_level >= 2 and not i.is_basic_seasoning)
        )
    ) as can_make_now
  from target t;
$$;

create or replace function public.recipes_unlocked_by_ingredient(
  p_existing text[],
  p_new_ingredient text
)
returns table (
  recipe_id uuid,
  recipe_name text,
  unlock_status text,
  missing_core_ingredients text[],
  missing_seasonings text[],
  match_ratio numeric,
  can_make_now boolean
)
language sql
stable
security invoker
set search_path = ''
as $$
  with before_match as (
    select * from public.match_recipes_by_ingredients(p_existing)
  ), after_match as (
    select * from public.match_recipes_by_ingredients(
      array_append(coalesce(p_existing, array[]::text[]), p_new_ingredient)
    )
  )
  select
    a.recipe_id,
    a.recipe_name,
    case
      when a.can_make_now and not coalesce(b.can_make_now, false) then 'newly_makeable'
      else 'closer'
    end,
    a.missing_core_ingredients,
    a.missing_seasonings,
    a.match_ratio,
    a.can_make_now
  from after_match a
  left join before_match b on b.recipe_id = a.recipe_id
  where (a.can_make_now and not coalesce(b.can_make_now, false))
     or cardinality(a.missing_core_ingredients)
        < coalesce(cardinality(b.missing_core_ingredients), 2147483647)
  order by (a.can_make_now and not coalesce(b.can_make_now, false)) desc,
           cardinality(a.missing_core_ingredients),
           a.match_ratio desc,
           a.recipe_name;
$$;

do $$
declare
  table_name text;
begin
  foreach table_name in array array[
    'data_sources', 'recipes', 'ingredients', 'ingredient_aliases',
    'recipe_aliases', 'recipe_ingredients', 'recipe_steps',
    'step_ingredients', 'ingredient_substitutions', 'recipe_tools',
    'ingredient_prices'
  ]
  loop
    execute format('alter table public.%I enable row level security', table_name);
    execute format('revoke all on table public.%I from anon, authenticated', table_name);
    execute format('grant select on table public.%I to anon, authenticated', table_name);
    execute format(
      'create policy %I on public.%I for select to anon, authenticated using (true)',
      table_name || '_public_read', table_name
    );
  end loop;
end;
$$;

revoke all on public.ingredient_cooccurrences from public, anon, authenticated;
revoke all on public.recipe_details from public, anon, authenticated;
grant select on public.ingredient_cooccurrences to anon, authenticated;
grant select on public.recipe_details to anon, authenticated;

revoke all on function public.normalize_zh_name(text) from public;
revoke all on function public.resolve_ingredient_ids(text[]) from public;
revoke all on function public.recipes_for_ingredient(text) from public;
revoke all on function public.match_recipes_by_ingredients(text[]) from public;
revoke all on function public.recipe_missing_ingredients(text, text[]) from public;
revoke all on function public.recipes_unlocked_by_ingredient(text[], text) from public;

grant execute on function public.normalize_zh_name(text) to anon, authenticated, service_role;
grant execute on function public.resolve_ingredient_ids(text[]) to anon, authenticated, service_role;
grant execute on function public.recipes_for_ingredient(text) to anon, authenticated, service_role;
grant execute on function public.match_recipes_by_ingredients(text[]) to anon, authenticated, service_role;
grant execute on function public.recipe_missing_ingredients(text, text[]) to anon, authenticated, service_role;
grant execute on function public.recipes_unlocked_by_ingredient(text[], text) to anon, authenticated, service_role;

grant select, insert, update on all tables in schema public to service_role;
grant usage, select on all sequences in schema public to service_role;

commit;

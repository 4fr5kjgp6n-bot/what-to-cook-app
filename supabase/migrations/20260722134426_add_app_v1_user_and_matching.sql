begin;

-- The App contract has exactly four publication states. Approval is the
-- transition to published, not a separate public state.
alter table public.recipes drop constraint recipes_publication_status_check;
alter table public.recipes
  add constraint recipes_publication_status_check
    check (publication_status in ('draft', 'review', 'published', 'hidden')),
  add constraint recipes_featured_requires_published_check
    check (not is_featured or publication_status = 'published');

create table public.ingredient_relations (
  id uuid primary key default gen_random_uuid(),
  broader_ingredient_id uuid not null references public.ingredients(id) on delete restrict,
  narrower_ingredient_id uuid not null references public.ingredients(id) on delete restrict,
  relation_type text not null default 'is_a'
    check (relation_type in ('is_a', 'same_family')),
  broader_to_narrower_strength numeric(4,3) not null
    check (broader_to_narrower_strength > 0 and broader_to_narrower_strength < 1),
  narrower_to_broader_strength numeric(4,3) not null
    check (narrower_to_broader_strength > 0 and narrower_to_broader_strength < 1),
  substitution_hint text not null check (btrim(substitution_hint) <> ''),
  source_kind text not null default 'manual_review'
    check (source_kind in ('manual_review', 'source_explicit', 'derived_taxonomy')),
  source_notes text,
  is_active boolean not null default true,
  needs_review boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (broader_ingredient_id <> narrower_ingredient_id),
  unique (broader_ingredient_id, narrower_ingredient_id, relation_type)
);

create index ingredient_relations_narrower_idx
  on public.ingredient_relations (narrower_ingredient_id, broader_ingredient_id)
  where is_active;
create index ingredient_relations_broader_idx
  on public.ingredient_relations (broader_ingredient_id, narrower_ingredient_id)
  where is_active;

create trigger ingredient_relations_set_updated_at
before update on public.ingredient_relations
for each row execute function app_private.set_updated_at();

with requested_relations (
  broader_name, narrower_name, broader_to_narrower_strength,
  narrower_to_broader_strength
) as (
  values
    ('猪肉', '五花肉', 0.650::numeric, 0.900::numeric),
    ('猪肉', '猪里脊', 0.600::numeric, 0.900::numeric),
    ('猪肉', '猪肉末', 0.550::numeric, 0.850::numeric),
    ('猪肉', '排骨', 0.450::numeric, 0.800::numeric)
)
insert into public.ingredient_relations (
  broader_ingredient_id, narrower_ingredient_id, relation_type,
  broader_to_narrower_strength, narrower_to_broader_strength,
  substitution_hint, source_kind, source_notes, needs_review
)
select
  broader.id, narrower.id, 'is_a',
  rr.broader_to_narrower_strength, rr.narrower_to_broader_strength,
  '同属猪肉层级，但部位或形态不同；不能视为完全相同，使用前需确认菜谱要求。',
  'manual_review',
  '第一版测试层级，由项目需求明确指定；强度是保守的推荐排序参数。',
  false
from requested_relations rr
join public.ingredients broader
  on broader.name_normalized = public.normalize_zh_name(rr.broader_name)
join public.ingredients narrower
  on narrower.name_normalized = public.normalize_zh_name(rr.narrower_name)
on conflict (broader_ingredient_id, narrower_ingredient_id, relation_type) do nothing;

create table public.user_ingredients (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  ingredient_id uuid not null references public.ingredients(id) on delete restrict,
  quantity_value numeric check (quantity_value is null or quantity_value >= 0),
  unit text,
  quantity_text text,
  expires_at date,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, ingredient_id)
);

create table public.user_kitchen_tools (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  tool_name text not null check (btrim(tool_name) <> ''),
  tool_normalized text not null check (btrim(tool_normalized) <> ''),
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  unique (user_id, tool_normalized)
);

create table public.user_favorites (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  recipe_id uuid not null references public.recipes(id) on delete cascade,
  created_at timestamptz not null default now(),
  unique (user_id, recipe_id)
);

create index user_ingredients_ingredient_idx
  on public.user_ingredients (ingredient_id, user_id);
create index user_kitchen_tools_user_created_idx
  on public.user_kitchen_tools (user_id, created_at desc);
create index user_favorites_recipe_idx
  on public.user_favorites (recipe_id, user_id);

create trigger user_ingredients_set_updated_at
before update on public.user_ingredients
for each row execute function app_private.set_updated_at();
create trigger user_kitchen_tools_set_updated_at
before update on public.user_kitchen_tools
for each row execute function app_private.set_updated_at();

alter table public.ingredient_relations enable row level security;
alter table public.user_ingredients enable row level security;
alter table public.user_kitchen_tools enable row level security;
alter table public.user_favorites enable row level security;

revoke all on table public.ingredient_relations from anon, authenticated;
revoke all on table public.user_ingredients from anon, authenticated;
revoke all on table public.user_kitchen_tools from anon, authenticated;
revoke all on table public.user_favorites from anon, authenticated;
grant select on table public.ingredient_relations to anon, authenticated;
grant select, insert, update, delete on table public.user_ingredients to authenticated;
grant select, insert, update, delete on table public.user_kitchen_tools to authenticated;
grant select, insert, delete on table public.user_favorites to authenticated;
grant select, insert, update, delete on table public.ingredient_relations,
  public.user_ingredients, public.user_kitchen_tools, public.user_favorites to service_role;

create policy ingredient_relations_public_read
on public.ingredient_relations for select to anon, authenticated
using (is_active and not needs_review);

create policy user_ingredients_select_own on public.user_ingredients
for select to authenticated
using ((select auth.uid()) is not null and (select auth.uid()) = user_id);
create policy user_ingredients_insert_own on public.user_ingredients
for insert to authenticated
with check ((select auth.uid()) is not null and (select auth.uid()) = user_id);
create policy user_ingredients_update_own on public.user_ingredients
for update to authenticated
using ((select auth.uid()) is not null and (select auth.uid()) = user_id)
with check ((select auth.uid()) is not null and (select auth.uid()) = user_id);
create policy user_ingredients_delete_own on public.user_ingredients
for delete to authenticated
using ((select auth.uid()) is not null and (select auth.uid()) = user_id);

create policy user_kitchen_tools_select_own on public.user_kitchen_tools
for select to authenticated
using ((select auth.uid()) is not null and (select auth.uid()) = user_id);
create policy user_kitchen_tools_insert_own on public.user_kitchen_tools
for insert to authenticated
with check ((select auth.uid()) is not null and (select auth.uid()) = user_id);
create policy user_kitchen_tools_update_own on public.user_kitchen_tools
for update to authenticated
using ((select auth.uid()) is not null and (select auth.uid()) = user_id)
with check ((select auth.uid()) is not null and (select auth.uid()) = user_id);
create policy user_kitchen_tools_delete_own on public.user_kitchen_tools
for delete to authenticated
using ((select auth.uid()) is not null and (select auth.uid()) = user_id);

create policy user_favorites_select_own_published on public.user_favorites
for select to authenticated
using (
  (select auth.uid()) is not null and (select auth.uid()) = user_id
  and exists (
    select 1 from public.recipes r
    where r.id = user_favorites.recipe_id and r.publication_status = 'published'
  )
);
create policy user_favorites_insert_own_published on public.user_favorites
for insert to authenticated
with check (
  (select auth.uid()) is not null and (select auth.uid()) = user_id
  and exists (
    select 1 from public.recipes r
    where r.id = user_favorites.recipe_id and r.publication_status = 'published'
  )
);
create policy user_favorites_delete_own on public.user_favorites
for delete to authenticated
using ((select auth.uid()) is not null and (select auth.uid()) = user_id);

create or replace function public.resolve_ingredient_matches(p_names text[])
returns table (
  input_name text,
  input_ingredient_id uuid,
  matched_ingredient_id uuid,
  match_type text,
  match_strength numeric,
  substitution_hint text
)
language sql stable security invoker set search_path = ''
as $$
  with inputs as (
    select distinct value as input_name, public.normalize_zh_name(value) as normalized
    from unnest(coalesce(p_names, array[]::text[])) as value
    where public.normalize_zh_name(value) <> ''
  ), resolved as (
    select inp.input_name, i.id as input_ingredient_id
    from inputs inp join public.ingredients i on i.name_normalized = inp.normalized
    union
    select inp.input_name, ia.ingredient_id
    from inputs inp join public.ingredient_aliases ia on ia.alias_normalized = inp.normalized
  ), candidates as (
    select r.input_name, r.input_ingredient_id,
      r.input_ingredient_id as matched_ingredient_id,
      'exact'::text as match_type, 1.000::numeric as match_strength,
      null::text as substitution_hint
    from resolved r
    union all
    select r.input_name, r.input_ingredient_id, rel.narrower_ingredient_id,
      'broader_to_narrower', rel.broader_to_narrower_strength,
      rel.substitution_hint
    from resolved r
    join public.ingredient_relations rel
      on rel.broader_ingredient_id = r.input_ingredient_id
     and rel.is_active and not rel.needs_review
    union all
    select r.input_name, r.input_ingredient_id, rel.broader_ingredient_id,
      'narrower_to_broader', rel.narrower_to_broader_strength,
      rel.substitution_hint
    from resolved r
    join public.ingredient_relations rel
      on rel.narrower_ingredient_id = r.input_ingredient_id
     and rel.is_active and not rel.needs_review
    union all
    select r.input_name, r.input_ingredient_id, sibling.narrower_ingredient_id,
      'same_family',
      round(least(source_rel.narrower_to_broader_strength,
        sibling.broader_to_narrower_strength) * 0.750, 3),
      sibling.substitution_hint
    from resolved r
    join public.ingredient_relations source_rel
      on source_rel.narrower_ingredient_id = r.input_ingredient_id
     and source_rel.is_active and not source_rel.needs_review
    join public.ingredient_relations sibling
      on sibling.broader_ingredient_id = source_rel.broader_ingredient_id
     and sibling.narrower_ingredient_id <> source_rel.narrower_ingredient_id
     and sibling.is_active and not sibling.needs_review
  ), ranked as (
    select c.*, row_number() over (
      partition by c.matched_ingredient_id
      order by c.match_strength desc, c.input_name
    ) as row_rank
    from candidates c
  )
  select input_name, input_ingredient_id, matched_ingredient_id,
    match_type, match_strength, substitution_hint
  from ranked where row_rank = 1;
$$;

drop function if exists public.recipes_unlocked_by_ingredient(text[], text);
drop function if exists public.recipe_missing_ingredients(text, text[]);
drop function if exists public.match_recipes_by_ingredients(text[]);
drop function if exists public.recipes_for_ingredient(text);

create function public.recipes_for_ingredient(p_ingredient text)
returns table (
  recipe_id uuid, recipe_name text, difficulty_level smallint,
  total_time_minutes integer, core_ingredients text[], seasonings text[],
  ingredient_match_type text, ingredient_match_strength numeric,
  substitution_hint text
)
language sql stable security invoker set search_path = ''
as $$
  with matches as (
    select * from public.resolve_ingredient_matches(array[p_ingredient])
  ), recipe_matches as (
    select distinct on (ri.recipe_id)
      ri.recipe_id, m.match_type, m.match_strength, m.substitution_hint
    from public.recipe_ingredients ri
    join matches m on m.matched_ingredient_id = ri.ingredient_id
    where ri.deleted_at is null
    order by ri.recipe_id, m.match_strength desc
  )
  select
    r.id, r.name_zh, r.difficulty_level, r.total_time_minutes,
    coalesce(array_agg(distinct i.name_zh order by i.name_zh)
      filter (where ri.ingredient_role in ('core', 'supporting')),
      array[]::text[]),
    coalesce(array_agg(distinct i.name_zh order by i.name_zh)
      filter (where ri.ingredient_role = 'seasoning'
        or (ri.ingredient_role not in ('core', 'supporting')
          and i.ingredient_type in ('seasoning', 'sauce', 'oil'))),
      array[]::text[]),
    rm.match_type, rm.match_strength, rm.substitution_hint
  from public.recipes r
  join recipe_matches rm on rm.recipe_id = r.id
  join public.recipe_ingredients ri on ri.recipe_id = r.id and ri.deleted_at is null
  join public.ingredients i on i.id = ri.ingredient_id
  where r.publication_status = 'published'
  group by r.id, r.name_zh, r.difficulty_level, r.total_time_minutes,
    rm.match_type, rm.match_strength, rm.substitution_hint
  order by rm.match_strength desc, r.difficulty_level nulls last,
    r.total_time_minutes nulls last, r.name_zh;
$$;

create function public.match_recipes_by_ingredients(p_available text[])
returns table (
  recipe_id uuid,
  recipe_name text,
  recommendation_bucket text,
  matched_core_count bigint,
  total_core_count bigint,
  matched_core_ingredients text[],
  related_core_matches jsonb,
  missing_core_ingredients text[],
  missing_key_seasonings text[],
  missing_regular_seasonings text[],
  match_ratio numeric,
  can_make_now boolean,
  recommendation_reason text,
  difficulty_level smallint,
  total_time_minutes integer
)
language sql stable security invoker set search_path = ''
as $$
  with available_matches as (
    select * from public.resolve_ingredient_matches(p_available)
  ), ingredient_rows as (
    select
      r.id as recipe_id, r.name_zh as recipe_name,
      r.difficulty_level, r.total_time_minutes,
      i.name_zh as ingredient_name, ri.ingredient_role,
      ri.importance_level, ri.is_required, ri.is_optional,
      i.ingredient_type, i.is_basic_seasoning,
      am.input_name, am.match_type, am.match_strength, am.substitution_hint,
      (ri.ingredient_role in ('core', 'supporting')) as is_core,
      (ri.ingredient_role not in ('core', 'supporting') and (
        ri.ingredient_role = 'seasoning'
        or i.ingredient_type in ('seasoning', 'sauce', 'oil')
      )) as is_seasoning
    from public.recipes r
    join public.recipe_ingredients ri on ri.recipe_id = r.id and ri.deleted_at is null
    join public.ingredients i on i.id = ri.ingredient_id
    left join available_matches am on am.matched_ingredient_id = ri.ingredient_id
    where r.publication_status = 'published'
  ), scored as (
    select
      ir.recipe_id, ir.recipe_name, ir.difficulty_level, ir.total_time_minutes,
      count(*) filter (where ir.is_core and ir.is_required and not ir.is_optional
        and ir.match_type = 'exact')::bigint as matched_core_count,
      count(*) filter (where ir.is_core and ir.is_required and not ir.is_optional
        )::bigint as total_core_count,
      coalesce(array_agg(ir.ingredient_name order by ir.ingredient_name) filter (
        where ir.is_core and ir.is_required and not ir.is_optional
          and ir.match_type = 'exact'), array[]::text[]) as matched_core,
      coalesce(jsonb_agg(jsonb_build_object(
        'available_ingredient', ir.input_name,
        'required_ingredient', ir.ingredient_name,
        'match_type', ir.match_type,
        'match_strength', ir.match_strength,
        'substitution_hint', ir.substitution_hint
      ) order by ir.match_strength desc, ir.ingredient_name) filter (
        where ir.is_core and ir.is_required and not ir.is_optional
          and ir.match_type is not null and ir.match_type <> 'exact'
      ), '[]'::jsonb) as related_core,
      coalesce(array_agg(ir.ingredient_name order by ir.ingredient_name) filter (
        where ir.is_core and ir.is_required and not ir.is_optional
          and coalesce(ir.match_type, '') <> 'exact'
      ), array[]::text[]) as missing_core,
      coalesce(array_agg(ir.ingredient_name order by ir.ingredient_name) filter (
        where ir.is_seasoning and ir.is_required and not ir.is_optional
          and ir.importance_level >= 2 and not ir.is_basic_seasoning
          and coalesce(ir.match_type, '') <> 'exact'
      ), array[]::text[]) as missing_key,
      coalesce(array_agg(ir.ingredient_name order by ir.ingredient_name) filter (
        where ir.is_seasoning and ir.is_required and not ir.is_optional
          and (ir.importance_level < 2 or ir.is_basic_seasoning)
          and coalesce(ir.match_type, '') <> 'exact'
      ), array[]::text[]) as missing_regular,
      count(*) filter (where ir.match_type is not null)::bigint as any_match_count,
      count(*) filter (where ir.is_core and ir.is_required and not ir.is_optional
        and coalesce(ir.match_type, '') <> 'exact')::integer as missing_core_count,
      count(*) filter (where ir.is_seasoning and ir.is_required and not ir.is_optional
        and ir.importance_level >= 2 and not ir.is_basic_seasoning
        and coalesce(ir.match_type, '') <> 'exact')::integer as missing_key_count,
      count(*) filter (where ir.is_seasoning and ir.is_required and not ir.is_optional
        and (ir.importance_level < 2 or ir.is_basic_seasoning)
        and coalesce(ir.match_type, '') <> 'exact')::integer as missing_regular_count,
      count(*) filter (where ir.is_core and ir.is_required and not ir.is_optional
        and ir.match_type is not null and ir.match_type <> 'exact'
      )::integer as related_core_count,
      sum(case
        when ir.is_core and ir.is_required and not ir.is_optional
          then 10.0 * coalesce(ir.match_strength, 0)
        when ir.is_seasoning and ir.is_required and not ir.is_optional
          and ir.importance_level >= 2 and not ir.is_basic_seasoning
          then 3.0 * coalesce(ir.match_strength, 0)
        when ir.is_seasoning and ir.is_required and not ir.is_optional
          then 1.0 * coalesce(ir.match_strength, 0)
        else 0 end) as weighted_match,
      sum(case
        when ir.is_core and ir.is_required and not ir.is_optional then 10.0
        when ir.is_seasoning and ir.is_required and not ir.is_optional
          and ir.importance_level >= 2 and not ir.is_basic_seasoning then 3.0
        when ir.is_seasoning and ir.is_required and not ir.is_optional then 1.0
        else 0 end) as weighted_total
    from ingredient_rows ir
    group by ir.recipe_id, ir.recipe_name, ir.difficulty_level, ir.total_time_minutes
  ), bucketed as (
    select s.*,
      case
        when s.missing_core_count = 0 and s.missing_key_count = 0 then 'can_make_now'
        when s.missing_core_count + s.missing_key_count = 1 then 'missing_one'
        when s.missing_core_count + s.missing_key_count = 2 then 'missing_two'
        else 'needs_shopping' end as bucket,
      case when s.weighted_total = 0 then 0::numeric
        else round(s.weighted_match::numeric / s.weighted_total::numeric, 4)
      end as ratio
    from scored s
  )
  select
    b.recipe_id, b.recipe_name, b.bucket,
    b.matched_core_count, b.total_core_count, b.matched_core, b.related_core,
    b.missing_core, b.missing_key, b.missing_regular, b.ratio,
    (b.bucket = 'can_make_now'),
    case b.bucket
      when 'can_make_now' then '核心食材和关键调料齐全'
      when 'missing_one' then '还缺 1 项核心食材或关键调料'
      when 'missing_two' then '还缺 2 项核心食材或关键调料'
      else format('需要采购 %s 项核心食材和 %s 项关键调料',
        b.missing_core_count, b.missing_key_count)
    end || case when b.related_core_count > 0
      then format('；发现 %s 项同类匹配，需确认是否可替代', b.related_core_count)
      else '' end,
    b.difficulty_level, b.total_time_minutes
  from bucketed b
  where b.any_match_count > 0
  order by case b.bucket when 'can_make_now' then 0 when 'missing_one' then 1
      when 'missing_two' then 2 else 3 end,
    (b.missing_core_count * 10 + b.missing_key_count * 3 + b.missing_regular_count),
    b.ratio desc, b.difficulty_level nulls last, b.recipe_name;
$$;

create function public.recipe_missing_ingredients(
  p_recipe_name text,
  p_available text[]
)
returns table (
  recipe_id uuid, recipe_name text,
  matched_core_ingredients text[], related_core_matches jsonb,
  missing_core_ingredients text[], missing_key_seasonings text[],
  missing_regular_seasonings text[], optional_ingredients text[],
  match_ratio numeric, recommendation_bucket text,
  recommendation_reason text, can_make_now boolean
)
language sql stable security invoker set search_path = ''
as $$
  with target as (
    select r.id, r.name_zh
    from public.recipes r
    where r.publication_status = 'published'
      and (
        r.name_normalized = public.normalize_zh_name(p_recipe_name)
        or exists (
          select 1 from public.recipe_aliases ra
          where ra.recipe_id = r.id
            and ra.alias_normalized = public.normalize_zh_name(p_recipe_name)
        )
      )
    order by r.created_at limit 1
  ), available_matches as (
    select * from public.resolve_ingredient_matches(p_available)
  ), ingredient_rows as (
    select
      t.id as recipe_id, t.name_zh as recipe_name,
      i.name_zh as ingredient_name, ri.ingredient_role,
      ri.importance_level, ri.is_required, ri.is_optional,
      i.ingredient_type, i.is_basic_seasoning,
      am.input_name, am.match_type, am.match_strength, am.substitution_hint,
      (ri.ingredient_role in ('core', 'supporting')) as is_core,
      (ri.ingredient_role not in ('core', 'supporting') and (
        ri.ingredient_role = 'seasoning'
        or i.ingredient_type in ('seasoning', 'sauce', 'oil')
      )) as is_seasoning
    from target t
    join public.recipe_ingredients ri on ri.recipe_id = t.id and ri.deleted_at is null
    join public.ingredients i on i.id = ri.ingredient_id
    left join available_matches am on am.matched_ingredient_id = ri.ingredient_id
  ), summary as (
    select
      ir.recipe_id, ir.recipe_name,
      coalesce(array_agg(ir.ingredient_name order by ir.ingredient_name) filter (
        where ir.is_core and ir.is_required and not ir.is_optional
          and ir.match_type = 'exact'), array[]::text[]) as matched_core,
      coalesce(jsonb_agg(jsonb_build_object(
        'available_ingredient', ir.input_name,
        'required_ingredient', ir.ingredient_name,
        'match_type', ir.match_type,
        'match_strength', ir.match_strength,
        'substitution_hint', ir.substitution_hint
      ) order by ir.match_strength desc, ir.ingredient_name) filter (
        where ir.is_core and ir.is_required and not ir.is_optional
          and ir.match_type is not null and ir.match_type <> 'exact'
      ), '[]'::jsonb) as related_core,
      coalesce(array_agg(ir.ingredient_name order by ir.ingredient_name) filter (
        where ir.is_core and ir.is_required and not ir.is_optional
          and coalesce(ir.match_type, '') <> 'exact'
      ), array[]::text[]) as missing_core,
      coalesce(array_agg(ir.ingredient_name order by ir.ingredient_name) filter (
        where ir.is_seasoning and ir.is_required and not ir.is_optional
          and ir.importance_level >= 2 and not ir.is_basic_seasoning
          and coalesce(ir.match_type, '') <> 'exact'
      ), array[]::text[]) as missing_key,
      coalesce(array_agg(ir.ingredient_name order by ir.ingredient_name) filter (
        where ir.is_seasoning and ir.is_required and not ir.is_optional
          and (ir.importance_level < 2 or ir.is_basic_seasoning)
          and coalesce(ir.match_type, '') <> 'exact'
      ), array[]::text[]) as missing_regular,
      coalesce(array_agg(ir.ingredient_name order by ir.ingredient_name) filter (
        where ir.is_optional), array[]::text[]) as optional_items,
      count(*) filter (where ir.is_core and ir.is_required and not ir.is_optional
        and coalesce(ir.match_type, '') <> 'exact')::integer as missing_core_count,
      count(*) filter (where ir.is_seasoning and ir.is_required and not ir.is_optional
        and ir.importance_level >= 2 and not ir.is_basic_seasoning
        and coalesce(ir.match_type, '') <> 'exact')::integer as missing_key_count,
      count(*) filter (where ir.is_core and ir.is_required and not ir.is_optional
        and ir.match_type is not null and ir.match_type <> 'exact'
      )::integer as related_core_count,
      sum(case
        when ir.is_core and ir.is_required and not ir.is_optional
          then 10.0 * coalesce(ir.match_strength, 0)
        when ir.is_seasoning and ir.is_required and not ir.is_optional
          and ir.importance_level >= 2 and not ir.is_basic_seasoning
          then 3.0 * coalesce(ir.match_strength, 0)
        when ir.is_seasoning and ir.is_required and not ir.is_optional
          then 1.0 * coalesce(ir.match_strength, 0)
        else 0 end) as weighted_match,
      sum(case
        when ir.is_core and ir.is_required and not ir.is_optional then 10.0
        when ir.is_seasoning and ir.is_required and not ir.is_optional
          and ir.importance_level >= 2 and not ir.is_basic_seasoning then 3.0
        when ir.is_seasoning and ir.is_required and not ir.is_optional then 1.0
        else 0 end) as weighted_total
    from ingredient_rows ir
    group by ir.recipe_id, ir.recipe_name
  ), bucketed as (
    select s.*,
      case
        when s.missing_core_count = 0 and s.missing_key_count = 0 then 'can_make_now'
        when s.missing_core_count + s.missing_key_count = 1 then 'missing_one'
        when s.missing_core_count + s.missing_key_count = 2 then 'missing_two'
        else 'needs_shopping' end as bucket
    from summary s
  )
  select
    b.recipe_id, b.recipe_name, b.matched_core, b.related_core,
    b.missing_core, b.missing_key, b.missing_regular, b.optional_items,
    case when b.weighted_total = 0 then 0::numeric
      else round(b.weighted_match::numeric / b.weighted_total::numeric, 4) end,
    b.bucket,
    case b.bucket
      when 'can_make_now' then '核心食材和关键调料齐全'
      when 'missing_one' then '还缺 1 项核心食材或关键调料'
      when 'missing_two' then '还缺 2 项核心食材或关键调料'
      else format('需要采购 %s 项核心食材和 %s 项关键调料',
        b.missing_core_count, b.missing_key_count)
    end || case when b.related_core_count > 0
      then format('；发现 %s 项同类匹配，需确认是否可替代', b.related_core_count)
      else '' end,
    (b.bucket = 'can_make_now')
  from bucketed b;
$$;

create function public.recipes_unlocked_by_ingredient(
  p_existing text[], p_new_ingredient text
)
returns table (
  recipe_id uuid, recipe_name text, unlock_status text,
  recommendation_bucket text, matched_core_ingredients text[],
  related_core_matches jsonb, missing_core_ingredients text[],
  missing_key_seasonings text[], missing_regular_seasonings text[],
  match_ratio numeric, recommendation_reason text, can_make_now boolean
)
language sql stable security invoker set search_path = ''
as $$
  with before_match as (
    select * from public.match_recipes_by_ingredients(p_existing)
  ), after_match as (
    select * from public.match_recipes_by_ingredients(
      array_append(coalesce(p_existing, array[]::text[]), p_new_ingredient)
    )
  ), compared as (
    select a.*, b.can_make_now as before_can_make,
      coalesce(cardinality(b.missing_core_ingredients), 214748364) * 10
        + coalesce(cardinality(b.missing_key_seasonings), 214748364) * 3
        + coalesce(cardinality(b.missing_regular_seasonings), 214748364) as before_gap,
      cardinality(a.missing_core_ingredients) * 10
        + cardinality(a.missing_key_seasonings) * 3
        + cardinality(a.missing_regular_seasonings) as after_gap
    from after_match a left join before_match b on b.recipe_id = a.recipe_id
  )
  select
    c.recipe_id, c.recipe_name,
    case when c.can_make_now and not coalesce(c.before_can_make, false)
      then 'newly_makeable' else 'closer' end,
    c.recommendation_bucket, c.matched_core_ingredients,
    c.related_core_matches, c.missing_core_ingredients,
    c.missing_key_seasonings, c.missing_regular_seasonings,
    c.match_ratio, c.recommendation_reason, c.can_make_now
  from compared c
  where (c.can_make_now and not coalesce(c.before_can_make, false))
     or c.after_gap < c.before_gap
  order by (c.can_make_now and not coalesce(c.before_can_make, false)) desc,
    c.after_gap, c.match_ratio desc, c.recipe_name;
$$;

create function public.get_published_recipes(
  p_limit integer default 20, p_offset integer default 0
)
returns table (
  recipe_id uuid, recipe_name text, category text, description text,
  difficulty_level smallint, total_time_minutes integer, is_featured boolean
)
language sql stable security invoker set search_path = ''
as $$
  select r.id, r.name_zh, r.category, r.description,
    r.difficulty_level, r.total_time_minutes, r.is_featured
  from public.recipes r
  where r.publication_status = 'published'
  order by r.is_featured desc, r.reviewed_at desc nulls last, r.name_zh
  limit least(greatest(coalesce(p_limit, 20), 1), 100)
  offset greatest(coalesce(p_offset, 0), 0);
$$;

create function public.get_published_recipe_detail(p_recipe_id uuid)
returns table (recipe jsonb)
language sql stable security invoker set search_path = ''
as $$
  select to_jsonb(rd) from public.recipe_details rd
  where rd.id = p_recipe_id;
$$;

create function public.my_ingredients()
returns setof public.user_ingredients
language sql stable security invoker set search_path = ''
as $$
  select ui.* from public.user_ingredients ui
  where ui.user_id = (select auth.uid()) order by ui.updated_at desc;
$$;

create function public.my_kitchen_tools()
returns setof public.user_kitchen_tools
language sql stable security invoker set search_path = ''
as $$
  select ukt.* from public.user_kitchen_tools ukt
  where ukt.user_id = (select auth.uid()) order by ukt.updated_at desc;
$$;

create function public.my_favorite_recipes()
returns table (
  favorite_id uuid, recipe_id uuid, recipe_name text,
  difficulty_level smallint, total_time_minutes integer,
  favorited_at timestamptz
)
language sql stable security invoker set search_path = ''
as $$
  select uf.id, r.id, r.name_zh, r.difficulty_level,
    r.total_time_minutes, uf.created_at
  from public.user_favorites uf
  join public.recipes r on r.id = uf.recipe_id
  where uf.user_id = (select auth.uid())
    and r.publication_status = 'published'
  order by uf.created_at desc;
$$;

create function public.estimate_recipe_cost(
  p_recipe_id uuid, p_country_code text default null
)
returns table (
  recipe_id uuid, pricing_status text, estimated_cost numeric,
  currency text, priced_ingredient_count bigint,
  total_ingredient_count bigint, notes text
)
language sql stable security invoker set search_path = ''
as $$
  select r.id, 'not_available'::text, null::numeric, null::text,
    0::bigint, count(ri.id)::bigint,
    format('第一版未导入可靠价格；国家筛选为 %s。',
      coalesce(p_country_code, '未指定'))
  from public.recipes r
  left join public.recipe_ingredients ri
    on ri.recipe_id = r.id and ri.deleted_at is null
  where r.id = p_recipe_id and r.publication_status = 'published'
  group by r.id;
$$;

-- Correct the action value to the stored publication state.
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
  if p_action not in ('publish', 'hide', 'review', 'draft') then
    raise exception 'unsupported review action' using errcode = '22023';
  end if;
  v_status := case when p_action = 'publish' then 'published' else p_action end;
  if p_action = 'publish' and exists (
    select 1 from public.recipe_review_issues(p_recipe_id) where severity = 'severe'
  ) then
    raise exception '严重审核错误未解决，不能发布' using errcode = '23514';
  end if;
  if p_action = 'hide' and nullif(btrim(coalesce(p_notes, '')), '') is null then
    raise exception '隐藏菜谱必须填写原因' using errcode = '23514';
  end if;

  update public.recipes
  set publication_status = v_status,
      is_featured = case when v_status = 'published' then is_featured else false end,
      needs_review = (v_status in ('review', 'draft')),
      reviewed_at = case when v_status in ('published', 'hidden') then now() else null end,
      reviewed_by = case when v_status in ('published', 'hidden')
        then (select auth.uid()) else null end,
      review_notes = case when p_notes is not null then p_notes else review_notes end
  where id = p_recipe_id
  returning * into v_recipe;

  if v_recipe.id is null then
    raise exception 'recipe not found' using errcode = 'P0002';
  end if;
  return v_recipe;
end;
$$;

revoke all on function public.resolve_ingredient_matches(text[]) from public, anon, authenticated;
revoke all on function public.recipes_for_ingredient(text) from public, anon, authenticated;
revoke all on function public.match_recipes_by_ingredients(text[]) from public, anon, authenticated;
revoke all on function public.recipe_missing_ingredients(text, text[]) from public, anon, authenticated;
revoke all on function public.recipes_unlocked_by_ingredient(text[], text) from public, anon, authenticated;
revoke all on function public.get_published_recipes(integer, integer) from public, anon, authenticated;
revoke all on function public.get_published_recipe_detail(uuid) from public, anon, authenticated;
revoke all on function public.my_ingredients() from public, anon, authenticated;
revoke all on function public.my_kitchen_tools() from public, anon, authenticated;
revoke all on function public.my_favorite_recipes() from public, anon, authenticated;
revoke all on function public.estimate_recipe_cost(uuid, text) from public, anon, authenticated;

grant execute on function public.resolve_ingredient_matches(text[]) to anon, authenticated, service_role;
grant execute on function public.recipes_for_ingredient(text) to anon, authenticated, service_role;
grant execute on function public.match_recipes_by_ingredients(text[]) to anon, authenticated, service_role;
grant execute on function public.recipe_missing_ingredients(text, text[]) to anon, authenticated, service_role;
grant execute on function public.recipes_unlocked_by_ingredient(text[], text) to anon, authenticated, service_role;
grant execute on function public.get_published_recipes(integer, integer) to anon, authenticated, service_role;
grant execute on function public.get_published_recipe_detail(uuid) to anon, authenticated, service_role;
grant execute on function public.estimate_recipe_cost(uuid, text) to anon, authenticated, service_role;
grant execute on function public.my_ingredients() to authenticated, service_role;
grant execute on function public.my_kitchen_tools() to authenticated, service_role;
grant execute on function public.my_favorite_recipes() to authenticated, service_role;

create or replace function public.admin_update_ingredient_alias(
  p_alias_id uuid,
  p_alias_name text,
  p_review_status text
)
returns public.ingredient_aliases
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_alias public.ingredient_aliases;
begin
  if not app_private.is_review_admin() then
    raise exception 'administrator access required' using errcode = '42501';
  end if;
  if btrim(coalesce(p_alias_name, '')) = '' then
    raise exception 'alias name cannot be empty' using errcode = '23514';
  end if;
  if p_review_status not in ('pending', 'accepted', 'rejected', 'further_review') then
    raise exception 'invalid alias review status' using errcode = '22023';
  end if;

  update public.ingredient_aliases ia set
    alias_name = p_alias_name,
    alias_normalized = public.normalize_zh_name(p_alias_name),
    review_status = p_review_status,
    needs_review = (p_review_status <> 'accepted')
  where ia.id = p_alias_id
  returning ia.* into v_alias;

  if v_alias.id is null then
    raise exception 'ingredient alias not found' using errcode = 'P0002';
  end if;
  return v_alias;
end;
$$;

revoke all on function public.admin_update_ingredient_alias(uuid, text, text)
  from public, anon, authenticated;
grant execute on function public.admin_update_ingredient_alias(uuid, text, text)
  to authenticated, service_role;

commit;

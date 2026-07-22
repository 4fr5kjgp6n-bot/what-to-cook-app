begin;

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
      filter (where ri.ingredient_role in ('core', 'supporting')),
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
        where ri.ingredient_role in ('core', 'supporting')
          and ri.is_required and not ri.is_optional and a.ingredient_id is not null
      ) as matched_core_count,
      count(distinct ri.ingredient_id) filter (
        where ri.ingredient_role in ('core', 'supporting')
          and ri.is_required and not ri.is_optional
      ) as total_core_count,
      coalesce(array_agg(distinct i.name_zh order by i.name_zh) filter (
        where ri.ingredient_role in ('core', 'supporting')
          and ri.is_required and not ri.is_optional and a.ingredient_id is null
      ), array[]::text[]) as missing_core_ingredients,
      coalesce(array_agg(distinct i.name_zh order by i.name_zh) filter (
        where (ri.ingredient_role = 'seasoning'
            or i.ingredient_type in ('seasoning', 'sauce', 'oil'))
          and ri.is_required and not ri.is_optional and a.ingredient_id is null
      ), array[]::text[]) as missing_seasonings,
      count(distinct ri.ingredient_id) filter (where a.ingredient_id is not null) as any_match_count,
      count(distinct ri.ingredient_id) filter (
        where ri.ingredient_role in ('core', 'supporting')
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
        and ri.ingredient_role in ('core', 'supporting')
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
          or ((ri.ingredient_role = 'seasoning'
            or i.ingredient_type in ('seasoning', 'sauce', 'oil'))
            and ri.importance_level >= 2 and not i.is_basic_seasoning)
        )
    ) as can_make_now
  from target t;
$$;

commit;

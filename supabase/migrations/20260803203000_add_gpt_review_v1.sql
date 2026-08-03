begin;

alter table public.recipes
  add column source_project_ref text,
  add column source_recipe_id uuid,
  add column source_content_hash text,
  add column gpt_review_status text not null default 'needs_human'
    check (gpt_review_status in ('ready', 'needs_human', 'blocked')),
  add column gpt_review_score smallint not null default 0
    check (gpt_review_score between 0 and 100),
  add column gpt_reviewed_at timestamptz,
  add column gpt_review_version text,
  add column gpt_review_summary jsonb not null default '{}'::jsonb;

create unique index recipes_source_project_recipe_uidx
  on public.recipes (source_project_ref, source_recipe_id)
  where source_project_ref is not null and source_recipe_id is not null;
create index recipes_gpt_review_queue_idx
  on public.recipes (gpt_review_status, gpt_review_score desc, updated_at desc);

create table app_private.gpt_review_runs (
  id uuid primary key default gen_random_uuid(),
  source_project_ref text not null,
  source_snapshot_sha256 text not null,
  review_version text not null,
  reviewer_name text not null,
  rule_set_version text not null,
  status text not null default 'running'
    check (status in ('running', 'completed', 'failed')),
  stats jsonb not null default '{}'::jsonb,
  error_message text,
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  unique (source_project_ref, source_snapshot_sha256, review_version)
);

create table app_private.gpt_review_changes (
  id uuid primary key default gen_random_uuid(),
  run_id uuid not null references app_private.gpt_review_runs(id) on delete restrict,
  source_recipe_id uuid not null,
  target_recipe_id uuid references public.recipes(id) on delete set null,
  entity_type text not null
    check (entity_type in ('recipe', 'ingredient_relation', 'step', 'step_ingredient', 'tool')),
  source_entity_id uuid,
  target_entity_id uuid,
  field_name text not null check (btrim(field_name) <> ''),
  before_value jsonb,
  after_value jsonb,
  reason_code text not null check (btrim(reason_code) <> ''),
  reason_zh text not null check (btrim(reason_zh) <> ''),
  confidence numeric(4,3) not null check (confidence between 0 and 1),
  automated boolean not null default true,
  created_at timestamptz not null default now()
);

create index gpt_review_changes_run_recipe_idx
  on app_private.gpt_review_changes (run_id, source_recipe_id, created_at);
create index gpt_review_changes_target_recipe_idx
  on app_private.gpt_review_changes (target_recipe_id, created_at)
  where target_recipe_id is not null;

alter table app_private.gpt_review_runs enable row level security;
alter table app_private.gpt_review_changes enable row level security;
revoke all on table app_private.gpt_review_runs from public, anon, authenticated;
revoke all on table app_private.gpt_review_changes from public, anon, authenticated;
grant select, insert, update on table app_private.gpt_review_runs to service_role;
grant select, insert, update on table app_private.gpt_review_changes to service_role;

create policy gpt_review_runs_client_deny
on app_private.gpt_review_runs for all to anon, authenticated
using (false) with check (false);
create policy gpt_review_changes_client_deny
on app_private.gpt_review_changes for all to anon, authenticated
using (false) with check (false);

create or replace function app_private.import_gpt_review_batch(
  p_run_id uuid,
  p_records jsonb
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_record jsonb;
  v_ingredient jsonb;
  v_alias jsonb;
  v_step jsonb;
  v_link jsonb;
  v_tool jsonb;
  v_source_id uuid;
  v_recipe_id uuid;
  v_ingredient_id uuid;
  v_step_id uuid;
  v_seen integer := 0;
  v_ready integer := 0;
  v_needs_human integer := 0;
  v_blocked integer := 0;
begin
  if not exists (
    select 1 from app_private.gpt_review_runs run
    where run.id = p_run_id and run.status = 'running'
  ) then
    raise exception 'active GPT review run not found' using errcode = 'P0002';
  end if;

  for v_record in select value from jsonb_array_elements(coalesce(p_records, '[]'::jsonb))
  loop
    v_seen := v_seen + 1;

    insert into public.data_sources (
      name, repository_url, license_name, license_status, notes
    ) values (
      v_record->>'source_name',
      case v_record->>'source_name'
        when 'HowToCook' then 'https://github.com/Anduin2017/HowToCook'
        when 'Counterfactual Recipe Generation' then 'https://github.com/xxxiaol/counterfactual-recipe-generation'
        else 'https://example.invalid/source-not-configured'
      end,
      case v_record->>'source_name' when 'HowToCook' then 'Unlicense' else null end,
      case v_record->>'source_name' when 'HowToCook' then 'verified' else 'unknown' end,
      case v_record->>'source_name'
        when 'HowToCook' then 'GPT v1 isolated copy; Markdown source, no images.'
        when 'Counterfactual Recipe Generation' then 'Non-commercial test copy; upstream license still requires review.'
        else 'Imported into isolated GPT v1 project.'
      end
    ) on conflict (name) do update set
      repository_url = excluded.repository_url,
      license_name = excluded.license_name,
      license_status = excluded.license_status,
      notes = excluded.notes
    returning id into v_source_id;

    insert into public.recipes (
      name_zh, name_normalized, category, description, difficulty_level,
      prep_time_minutes, cook_time_minutes, total_time_minutes, servings,
      source_id, source_file, source_record_id, raw_source_text, needs_review,
      publication_status, is_featured, launch_candidate, review_notes,
      source_project_ref, source_recipe_id, source_content_hash,
      gpt_review_status, gpt_review_score, gpt_reviewed_at,
      gpt_review_version, gpt_review_summary
    ) values (
      v_record->>'name_zh',
      v_record->>'name_normalized',
      nullif(v_record->>'category', ''),
      nullif(v_record->>'description', ''),
      nullif(v_record->>'difficulty_level', '')::smallint,
      nullif(v_record->>'prep_time_minutes', '')::integer,
      nullif(v_record->>'cook_time_minutes', '')::integer,
      nullif(v_record->>'total_time_minutes', '')::integer,
      nullif(v_record->>'servings', '')::numeric,
      v_source_id,
      v_record->>'source_file',
      v_record->>'source_record_id',
      v_record->>'raw_source_text',
      coalesce((v_record->>'needs_review')::boolean, true),
      case when v_record->>'gpt_review_status' = 'ready' then 'approved' else 'review' end,
      false,
      coalesce((v_record->>'launch_candidate')::boolean, false),
      v_record->>'review_notes',
      v_record->>'source_project_ref',
      (v_record->>'source_recipe_id')::uuid,
      nullif(v_record->>'source_content_hash', ''),
      v_record->>'gpt_review_status',
      (v_record->>'gpt_review_score')::smallint,
      now(),
      v_record->>'gpt_review_version',
      coalesce(v_record->'gpt_review_summary', '{}'::jsonb)
    )
    on conflict (source_project_ref, source_recipe_id)
      where source_project_ref is not null and source_recipe_id is not null
    do update set
      name_zh = excluded.name_zh,
      name_normalized = excluded.name_normalized,
      category = excluded.category,
      description = excluded.description,
      difficulty_level = excluded.difficulty_level,
      prep_time_minutes = excluded.prep_time_minutes,
      cook_time_minutes = excluded.cook_time_minutes,
      total_time_minutes = excluded.total_time_minutes,
      servings = excluded.servings,
      source_id = excluded.source_id,
      source_file = excluded.source_file,
      source_record_id = excluded.source_record_id,
      raw_source_text = excluded.raw_source_text,
      needs_review = excluded.needs_review,
      publication_status = excluded.publication_status,
      is_featured = false,
      launch_candidate = excluded.launch_candidate,
      review_notes = excluded.review_notes,
      source_content_hash = excluded.source_content_hash,
      gpt_review_status = excluded.gpt_review_status,
      gpt_review_score = excluded.gpt_review_score,
      gpt_reviewed_at = now(),
      gpt_review_version = excluded.gpt_review_version,
      gpt_review_summary = excluded.gpt_review_summary
    returning id into v_recipe_id;

    insert into app_private.source_records (
      source_id, source_file, source_record_id, content_hash, raw_record_text,
      processing_status, recipe_id, needs_review, last_seen_run_id
    ) values (
      v_source_id,
      v_record->>'source_file',
      v_record->>'source_record_id',
      coalesce(nullif(v_record->>'source_content_hash', ''), encode(digest(v_record->>'raw_source_text', 'sha256'), 'hex')),
      v_record->>'raw_source_text',
      'parsed',
      v_recipe_id,
      coalesce((v_record->>'needs_review')::boolean, true),
      null
    ) on conflict (source_id, source_record_id) do update set
      source_file = excluded.source_file,
      content_hash = excluded.content_hash,
      raw_record_text = excluded.raw_record_text,
      processing_status = excluded.processing_status,
      recipe_id = excluded.recipe_id,
      needs_review = excluded.needs_review,
      last_seen_run_id = null;

    for v_ingredient in
      select value from jsonb_array_elements(coalesce(v_record->'ingredients', '[]'::jsonb))
    loop
      insert into public.ingredients (
        name_zh, name_normalized, name_en, ingredient_type, category,
        is_basic_seasoning, europe_availability, needs_review
      ) values (
        v_ingredient->>'name_zh',
        v_ingredient->>'name_normalized',
        nullif(v_ingredient->>'name_en', ''),
        coalesce(nullif(v_ingredient->>'ingredient_type', ''), 'other'),
        nullif(v_ingredient->>'category', ''),
        coalesce((v_ingredient->>'is_basic_seasoning')::boolean, false),
        nullif(v_ingredient->>'europe_availability', ''),
        false
      ) on conflict (name_normalized) do update set
        name_zh = excluded.name_zh,
        ingredient_type = excluded.ingredient_type,
        is_basic_seasoning = excluded.is_basic_seasoning,
        needs_review = false
      returning id into v_ingredient_id;

      insert into public.recipe_ingredients (
        recipe_id, ingredient_id, quantity_value, quantity_min, quantity_max,
        unit, quantity_text, ingredient_role, importance_level,
        is_required, is_optional, preparation_note, source_text,
        needs_review, deleted_at, deleted_by
      ) values (
        v_recipe_id,
        v_ingredient_id,
        nullif(v_ingredient->>'quantity_value', '')::numeric,
        nullif(v_ingredient->>'quantity_min', '')::numeric,
        nullif(v_ingredient->>'quantity_max', '')::numeric,
        nullif(v_ingredient->>'unit', ''),
        nullif(v_ingredient->>'quantity_text', ''),
        v_ingredient->>'ingredient_role',
        (v_ingredient->>'importance_level')::smallint,
        coalesce((v_ingredient->>'is_required')::boolean, true),
        coalesce((v_ingredient->>'is_optional')::boolean, false),
        nullif(v_ingredient->>'preparation_note', ''),
        coalesce(v_ingredient->>'source_text', v_ingredient->>'name_zh'),
        false,
        null,
        null
      ) on conflict (recipe_id, ingredient_id) where deleted_at is null
      do update set
        quantity_value = excluded.quantity_value,
        quantity_min = excluded.quantity_min,
        quantity_max = excluded.quantity_max,
        unit = excluded.unit,
        quantity_text = excluded.quantity_text,
        ingredient_role = excluded.ingredient_role,
        importance_level = excluded.importance_level,
        is_required = excluded.is_required,
        is_optional = excluded.is_optional,
        preparation_note = excluded.preparation_note,
        source_text = excluded.source_text,
        needs_review = false;
    end loop;

    for v_alias in
      select value from jsonb_array_elements(coalesce(v_record->'ingredient_aliases', '[]'::jsonb))
    loop
      select id into v_ingredient_id
      from public.ingredients
      where name_normalized = public.normalize_zh_name(v_alias->>'canonical_name');
      if v_ingredient_id is not null then
        insert into public.ingredient_aliases (
          ingredient_id, alias_name, alias_normalized, source_id,
          confidence, needs_review, review_status
        ) values (
          v_ingredient_id,
          v_alias->>'alias_name',
          v_alias->>'alias_normalized',
          v_source_id,
          nullif(v_alias->>'confidence', '')::numeric,
          false,
          'accepted'
        ) on conflict (ingredient_id, alias_normalized, source_id) do update set
          alias_name = excluded.alias_name,
          confidence = excluded.confidence,
          needs_review = false,
          review_status = 'accepted';
      end if;
    end loop;

    for v_alias in
      select value from jsonb_array_elements(coalesce(v_record->'recipe_aliases', '[]'::jsonb))
    loop
      insert into public.recipe_aliases (
        recipe_id, alias_name, alias_normalized, source_id,
        confidence, needs_review, review_status
      ) values (
        v_recipe_id,
        v_alias->>'alias_name',
        v_alias->>'alias_normalized',
        v_source_id,
        nullif(v_alias->>'confidence', '')::numeric,
        false,
        'accepted'
      ) on conflict (recipe_id, alias_normalized, source_id) do update set
        alias_name = excluded.alias_name,
        confidence = excluded.confidence,
        needs_review = false,
        review_status = 'accepted';
    end loop;

    for v_step in
      select value from jsonb_array_elements(coalesce(v_record->'steps', '[]'::jsonb))
    loop
      insert into public.recipe_steps (
        recipe_id, step_number, instruction, estimated_time_minutes,
        heat_level, source_text, needs_review, deleted_at, deleted_by
      ) values (
        v_recipe_id,
        (v_step->>'step_number')::integer,
        v_step->>'instruction',
        nullif(v_step->>'estimated_time_minutes', '')::integer,
        nullif(v_step->>'heat_level', ''),
        coalesce(v_step->>'source_text', v_step->>'instruction'),
        false,
        null,
        null
      ) on conflict (recipe_id, step_number) where deleted_at is null
      do update set
        instruction = excluded.instruction,
        estimated_time_minutes = excluded.estimated_time_minutes,
        heat_level = excluded.heat_level,
        source_text = excluded.source_text,
        needs_review = false
      returning id into v_step_id;

      for v_link in
        select value from jsonb_array_elements(coalesce(v_step->'ingredients', '[]'::jsonb))
      loop
        select id into v_ingredient_id
        from public.ingredients
        where name_normalized = v_link->>'ingredient_name_normalized';
        if v_ingredient_id is not null then
          insert into public.step_ingredients (
            recipe_step_id, ingredient_id, usage_note, confidence,
            needs_review, deleted_at, deleted_by
          ) values (
            v_step_id,
            v_ingredient_id,
            nullif(v_link->>'usage_note', ''),
            coalesce(nullif(v_link->>'confidence', '')::numeric, 1.0),
            false,
            null,
            null
          ) on conflict (recipe_step_id, ingredient_id) where deleted_at is null
          do update set
            usage_note = excluded.usage_note,
            confidence = excluded.confidence,
            needs_review = false;
        end if;
      end loop;
    end loop;

    for v_tool in
      select value from jsonb_array_elements(coalesce(v_record->'tools', '[]'::jsonb))
    loop
      insert into public.recipe_tools (
        recipe_id, tool_name, is_required, source_text,
        needs_review, deleted_at, deleted_by
      ) values (
        v_recipe_id,
        v_tool->>'tool_name',
        coalesce((v_tool->>'is_required')::boolean, true),
        coalesce(v_tool->>'source_text', v_tool->>'tool_name'),
        false,
        null,
        null
      ) on conflict (recipe_id, tool_name) where deleted_at is null
      do update set
        is_required = excluded.is_required,
        source_text = excluded.source_text,
        needs_review = false;
    end loop;

    update app_private.gpt_review_changes change
    set target_recipe_id = v_recipe_id
    where change.run_id = p_run_id
      and change.source_recipe_id = (v_record->>'source_recipe_id')::uuid
      and change.target_recipe_id is null;

    case v_record->>'gpt_review_status'
      when 'ready' then v_ready := v_ready + 1;
      when 'needs_human' then v_needs_human := v_needs_human + 1;
      else v_blocked := v_blocked + 1;
    end case;
  end loop;

  return jsonb_build_object(
    'recipes_seen', v_seen,
    'ready', v_ready,
    'needs_human', v_needs_human,
    'blocked', v_blocked
  );
end;
$$;

create or replace function app_private.import_gpt_change_batch(
  p_run_id uuid,
  p_changes jsonb
)
returns bigint
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_inserted bigint;
begin
  if not exists (
    select 1 from app_private.gpt_review_runs run
    where run.id = p_run_id and run.status = 'running'
  ) then
    raise exception 'active GPT review run not found' using errcode = 'P0002';
  end if;

  insert into app_private.gpt_review_changes (
    run_id, source_recipe_id, target_recipe_id, entity_type,
    source_entity_id, target_entity_id, field_name,
    before_value, after_value, reason_code, reason_zh,
    confidence, automated
  )
  select
    p_run_id,
    (value->>'source_recipe_id')::uuid,
    recipe.id,
    value->>'entity_type',
    nullif(value->>'source_entity_id', '')::uuid,
    nullif(value->>'target_entity_id', '')::uuid,
    value->>'field_name',
    value->'before_value',
    value->'after_value',
    value->>'reason_code',
    value->>'reason_zh',
    (value->>'confidence')::numeric,
    coalesce((value->>'automated')::boolean, true)
  from jsonb_array_elements(coalesce(p_changes, '[]'::jsonb)) item(value)
  left join public.recipes recipe
    on recipe.source_project_ref = (
      select run.source_project_ref from app_private.gpt_review_runs run where run.id = p_run_id
    )
   and recipe.source_recipe_id = (value->>'source_recipe_id')::uuid;

  get diagnostics v_inserted = row_count;
  return v_inserted;
end;
$$;

revoke all on function app_private.import_gpt_review_batch(uuid, jsonb)
  from public, anon, authenticated;
revoke all on function app_private.import_gpt_change_batch(uuid, jsonb)
  from public, anon, authenticated;
grant execute on function app_private.import_gpt_review_batch(uuid, jsonb) to service_role;
grant execute on function app_private.import_gpt_change_batch(uuid, jsonb) to service_role;

create or replace view public.gpt_review_overview
with (security_invoker = true)
as
select
  r.id,
  r.source_project_ref,
  r.source_recipe_id,
  r.name_zh,
  r.category,
  r.publication_status,
  r.gpt_review_status,
  r.gpt_review_score,
  r.gpt_review_version,
  r.gpt_reviewed_at,
  r.gpt_review_summary,
  r.launch_candidate,
  r.needs_review,
  count(distinct ri.id) filter (where ri.deleted_at is null) as ingredient_count,
  count(distinct rs.id) filter (where rs.deleted_at is null) as step_count,
  count(distinct rt.id) filter (where rt.deleted_at is null) as tool_count
from public.recipes r
left join public.recipe_ingredients ri on ri.recipe_id = r.id
left join public.recipe_steps rs on rs.recipe_id = r.id
left join public.recipe_tools rt on rt.recipe_id = r.id
group by r.id;

revoke all on public.gpt_review_overview from public, anon, authenticated;
grant select on public.gpt_review_overview to authenticated, service_role;

commit;

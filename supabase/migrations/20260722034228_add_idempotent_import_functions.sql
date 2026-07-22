begin;

create or replace function app_private.import_recipe_batch(
  p_source_name text,
  p_run_id uuid,
  p_records jsonb
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_source_id uuid;
  v_record jsonb;
  v_ingredient jsonb;
  v_alias jsonb;
  v_step jsonb;
  v_link jsonb;
  v_tool jsonb;
  v_recipe_id uuid;
  v_ingredient_id uuid;
  v_step_id uuid;
  v_recipe_mutable boolean;
  v_inserted boolean;
  v_recipes_seen integer := 0;
  v_recipes_inserted integer := 0;
begin
  select id into v_source_id
  from public.data_sources
  where name = p_source_name;

  if v_source_id is null then
    raise exception 'unknown data source: %', p_source_name;
  end if;

  if p_run_id is not null and not exists (
    select 1 from app_private.etl_import_runs where id = p_run_id
  ) then
    raise exception 'unknown import run: %', p_run_id;
  end if;

  for v_record in select value from jsonb_array_elements(p_records)
  loop
    v_recipes_seen := v_recipes_seen + 1;
    v_recipe_id := null;
    v_inserted := false;

    insert into public.recipes (
      name_zh, name_normalized, category, description, difficulty_level,
      prep_time_minutes, cook_time_minutes, total_time_minutes, servings,
      source_id, source_file, source_record_id, raw_source_text, needs_review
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
      coalesce((v_record->>'needs_review')::boolean, true)
    )
    on conflict (source_id, source_record_id) do nothing
    returning id into v_recipe_id;

    if v_recipe_id is not null then
      v_inserted := true;
      v_recipes_inserted := v_recipes_inserted + 1;
      v_recipe_mutable := true;
    else
      select id, needs_review into v_recipe_id, v_recipe_mutable
      from public.recipes
      where source_id = v_source_id
        and source_record_id = v_record->>'source_record_id';
    end if;

    if not v_inserted and v_recipe_mutable then
      update public.recipes set
        name_zh = v_record->>'name_zh',
        name_normalized = v_record->>'name_normalized',
        category = nullif(v_record->>'category', ''),
        description = nullif(v_record->>'description', ''),
        difficulty_level = nullif(v_record->>'difficulty_level', '')::smallint,
        prep_time_minutes = nullif(v_record->>'prep_time_minutes', '')::integer,
        cook_time_minutes = nullif(v_record->>'cook_time_minutes', '')::integer,
        total_time_minutes = nullif(v_record->>'total_time_minutes', '')::integer,
        servings = nullif(v_record->>'servings', '')::numeric,
        source_file = v_record->>'source_file',
        raw_source_text = v_record->>'raw_source_text',
        needs_review = coalesce((v_record->>'needs_review')::boolean, true)
      where id = v_recipe_id and needs_review;
    end if;

    insert into app_private.source_records (
      source_id, source_file, source_record_id, content_hash, raw_record_text,
      processing_status, recipe_id, needs_review, last_seen_run_id
    ) values (
      v_source_id,
      v_record->>'source_file',
      v_record->>'source_record_id',
      v_record->>'source_content_hash',
      v_record->>'raw_source_text',
      'parsed',
      v_recipe_id,
      coalesce((v_record->>'needs_review')::boolean, true),
      p_run_id
    )
    on conflict (source_id, source_record_id) do update set
      source_file = excluded.source_file,
      content_hash = excluded.content_hash,
      raw_record_text = excluded.raw_record_text,
      processing_status = excluded.processing_status,
      recipe_id = excluded.recipe_id,
      needs_review = excluded.needs_review,
      last_seen_run_id = excluded.last_seen_run_id;

    if v_recipe_mutable then
      for v_ingredient in
        select value from jsonb_array_elements(coalesce(v_record->'ingredients', '[]'::jsonb))
      loop
        v_ingredient_id := null;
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
          coalesce((v_ingredient->>'ingredient_needs_review')::boolean, true)
        )
        on conflict (name_normalized) do nothing
        returning id into v_ingredient_id;

        if v_ingredient_id is null then
          select id into v_ingredient_id
          from public.ingredients
          where name_normalized = v_ingredient->>'name_normalized';

          update public.ingredients set
            name_zh = v_ingredient->>'name_zh',
            ingredient_type = coalesce(nullif(v_ingredient->>'ingredient_type', ''), 'other'),
            category = nullif(v_ingredient->>'category', ''),
            is_basic_seasoning = coalesce((v_ingredient->>'is_basic_seasoning')::boolean, false),
            europe_availability = nullif(v_ingredient->>'europe_availability', ''),
            needs_review = coalesce((v_ingredient->>'ingredient_needs_review')::boolean, true)
          where id = v_ingredient_id and needs_review;
        end if;

        insert into public.recipe_ingredients (
          recipe_id, ingredient_id, quantity_value, quantity_min, quantity_max,
          unit, quantity_text, ingredient_role, importance_level, is_required,
          is_optional, preparation_note, source_text, needs_review
        ) values (
          v_recipe_id,
          v_ingredient_id,
          nullif(v_ingredient->>'quantity_value', '')::numeric,
          nullif(v_ingredient->>'quantity_min', '')::numeric,
          nullif(v_ingredient->>'quantity_max', '')::numeric,
          nullif(v_ingredient->>'unit', ''),
          nullif(v_ingredient->>'quantity_text', ''),
          coalesce(nullif(v_ingredient->>'ingredient_role', ''), 'supporting'),
          coalesce(nullif(v_ingredient->>'importance_level', '')::smallint, 1),
          coalesce((v_ingredient->>'is_required')::boolean, true),
          coalesce((v_ingredient->>'is_optional')::boolean, false),
          nullif(v_ingredient->>'preparation_note', ''),
          coalesce(v_ingredient->>'source_text', v_ingredient->>'name_zh'),
          coalesce((v_ingredient->>'needs_review')::boolean, true)
        )
        on conflict (recipe_id, ingredient_id) do update set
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
          needs_review = excluded.needs_review
        where public.recipe_ingredients.needs_review;
      end loop;

      for v_alias in
        select value from jsonb_array_elements(coalesce(v_record->'ingredient_aliases', '[]'::jsonb))
      loop
        select id into v_ingredient_id
        from public.ingredients
        where name_normalized = public.normalize_zh_name(v_alias->>'canonical_name');
        if v_ingredient_id is not null then
          insert into public.ingredient_aliases (
            ingredient_id, alias_name, alias_normalized, source_id, confidence, needs_review
          ) values (
            v_ingredient_id,
            v_alias->>'alias_name',
            v_alias->>'alias_normalized',
            v_source_id,
            nullif(v_alias->>'confidence', '')::numeric,
            coalesce((v_alias->>'needs_review')::boolean, true)
          ) on conflict (ingredient_id, alias_normalized, source_id) do nothing;
        end if;
      end loop;

      for v_alias in
        select value from jsonb_array_elements(coalesce(v_record->'recipe_aliases', '[]'::jsonb))
      loop
        insert into public.recipe_aliases (
          recipe_id, alias_name, alias_normalized, source_id, confidence, needs_review
        ) values (
          v_recipe_id,
          v_alias->>'alias_name',
          v_alias->>'alias_normalized',
          v_source_id,
          nullif(v_alias->>'confidence', '')::numeric,
          coalesce((v_alias->>'needs_review')::boolean, true)
        ) on conflict (recipe_id, alias_normalized, source_id) do nothing;
      end loop;

      for v_step in
        select value from jsonb_array_elements(coalesce(v_record->'steps', '[]'::jsonb))
      loop
        v_step_id := null;
        insert into public.recipe_steps (
          recipe_id, step_number, instruction, estimated_time_minutes,
          heat_level, source_text, needs_review
        ) values (
          v_recipe_id,
          (v_step->>'step_number')::integer,
          v_step->>'instruction',
          nullif(v_step->>'estimated_time_minutes', '')::integer,
          nullif(v_step->>'heat_level', ''),
          coalesce(v_step->>'source_text', v_step->>'instruction'),
          coalesce((v_step->>'needs_review')::boolean, true)
        )
        on conflict (recipe_id, step_number) do update set
          instruction = excluded.instruction,
          estimated_time_minutes = excluded.estimated_time_minutes,
          heat_level = excluded.heat_level,
          source_text = excluded.source_text,
          needs_review = excluded.needs_review
        where public.recipe_steps.needs_review
        returning id into v_step_id;

        if v_step_id is null then
          select id into v_step_id
          from public.recipe_steps
          where recipe_id = v_recipe_id
            and step_number = (v_step->>'step_number')::integer;
        end if;

        for v_link in
          select value from jsonb_array_elements(coalesce(v_step->'ingredients', '[]'::jsonb))
        loop
          select id into v_ingredient_id
          from public.ingredients
          where name_normalized = v_link->>'ingredient_name_normalized';
          if v_ingredient_id is not null then
            insert into public.step_ingredients (
              recipe_step_id, ingredient_id, usage_note, confidence, needs_review
            ) values (
              v_step_id,
              v_ingredient_id,
              nullif(v_link->>'usage_note', ''),
              nullif(v_link->>'confidence', '')::numeric,
              coalesce((v_link->>'needs_review')::boolean, true)
            )
            on conflict (recipe_step_id, ingredient_id) do update set
              usage_note = excluded.usage_note,
              confidence = excluded.confidence,
              needs_review = excluded.needs_review
            where public.step_ingredients.needs_review;
          end if;
        end loop;
      end loop;

      for v_tool in
        select value from jsonb_array_elements(coalesce(v_record->'tools', '[]'::jsonb))
      loop
        insert into public.recipe_tools (
          recipe_id, tool_name, is_required, source_text, needs_review
        ) values (
          v_recipe_id,
          v_tool->>'tool_name',
          coalesce((v_tool->>'is_required')::boolean, true),
          coalesce(v_tool->>'source_text', v_tool->>'tool_name'),
          coalesce((v_tool->>'needs_review')::boolean, true)
        )
        on conflict (recipe_id, tool_name) do update set
          is_required = excluded.is_required,
          source_text = excluded.source_text,
          needs_review = excluded.needs_review
        where public.recipe_tools.needs_review;
      end loop;
    end if;
  end loop;

  return jsonb_build_object(
    'recipes_seen', v_recipes_seen,
    'recipes_inserted', v_recipes_inserted,
    'recipes_existing', v_recipes_seen - v_recipes_inserted
  );
end;
$$;

create or replace function app_private.import_substitution_batch(
  p_source_name text,
  p_records jsonb
)
returns jsonb
language plpgsql
security invoker
set search_path = ''
as $$
declare
  v_source_id uuid;
  v_record jsonb;
  v_original_id uuid;
  v_substitute_id uuid;
  v_seen integer := 0;
begin
  select id into v_source_id from public.data_sources where name = p_source_name;
  if v_source_id is null then
    raise exception 'unknown data source: %', p_source_name;
  end if;

  for v_record in select value from jsonb_array_elements(p_records)
  loop
    v_seen := v_seen + 1;
    insert into public.ingredients (name_zh, name_normalized, ingredient_type, needs_review)
    values (v_record->>'original_name', v_record->>'original_normalized', 'other', true)
    on conflict (name_normalized) do nothing;
    insert into public.ingredients (name_zh, name_normalized, ingredient_type, needs_review)
    values (v_record->>'substitute_name', v_record->>'substitute_normalized', 'other', true)
    on conflict (name_normalized) do nothing;

    select id into v_original_id from public.ingredients
    where name_normalized = v_record->>'original_normalized';
    select id into v_substitute_id from public.ingredients
    where name_normalized = v_record->>'substitute_normalized';

    insert into public.ingredient_substitutions (
      original_ingredient_id, substitute_ingredient_id, substitution_type,
      confidence, source_id, notes, needs_review
    ) values (
      v_original_id,
      v_substitute_id,
      v_record->>'substitution_type',
      nullif(v_record->>'confidence', '')::numeric,
      v_source_id,
      nullif(v_record->>'notes', ''),
      coalesce((v_record->>'needs_review')::boolean, true)
    ) on conflict (
      original_ingredient_id, substitute_ingredient_id, substitution_type, source_id
    ) do nothing;
  end loop;

  return jsonb_build_object('substitutions_seen', v_seen);
end;
$$;

revoke all on function app_private.import_recipe_batch(text, uuid, jsonb) from public, anon, authenticated;
revoke all on function app_private.import_substitution_batch(text, jsonb) from public, anon, authenticated;
grant execute on function app_private.import_recipe_batch(text, uuid, jsonb) to service_role;
grant execute on function app_private.import_substitution_batch(text, jsonb) to service_role;

commit;

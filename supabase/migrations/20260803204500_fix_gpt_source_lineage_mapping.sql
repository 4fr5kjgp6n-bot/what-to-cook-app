begin;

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
  v_patched jsonb;
  v_source_project_ref text;
  v_seen bigint;
  v_ready bigint;
  v_needs_human bigint;
  v_blocked bigint;
begin
  select run.source_project_ref into v_source_project_ref
  from app_private.gpt_review_runs run
  where run.id = p_run_id and run.status = 'running';

  if v_source_project_ref is null then
    raise exception 'active GPT review run not found' using errcode = 'P0002';
  end if;

  select coalesce(jsonb_agg(
    jsonb_set(
      case when value->>'gpt_review_status' = 'ready'
        then jsonb_set(value, '{gpt_review_status}', '"needs_human"'::jsonb)
        else value
      end,
      '{source_project_ref}',
      to_jsonb(coalesce(nullif(value->>'source_project_ref', ''), v_source_project_ref))
    )
  ), '[]'::jsonb)
  into v_patched
  from jsonb_array_elements(coalesce(p_records, '[]'::jsonb)) item(value);

  perform app_private.import_gpt_review_batch_v1_legacy(p_run_id, v_patched);

  update public.recipes recipe
  set
    source_project_ref = coalesce(
      nullif(source.value->>'source_project_ref', ''), v_source_project_ref
    ),
    publication_status = 'review',
    needs_review = (source.value->>'gpt_review_status' <> 'ready'),
    gpt_review_status = source.value->>'gpt_review_status',
    gpt_review_score = (source.value->>'gpt_review_score')::smallint,
    gpt_review_version = source.value->>'gpt_review_version',
    gpt_review_summary = coalesce(source.value->'gpt_review_summary', '{}'::jsonb),
    launch_candidate = coalesce((source.value->>'launch_candidate')::boolean, false),
    gpt_reviewed_at = now()
  from jsonb_array_elements(coalesce(p_records, '[]'::jsonb)) source(value)
  where recipe.source_recipe_id = (source.value->>'source_recipe_id')::uuid;

  select
    count(*),
    count(*) filter (where value->>'gpt_review_status' = 'ready'),
    count(*) filter (where value->>'gpt_review_status' = 'needs_human'),
    count(*) filter (where value->>'gpt_review_status' = 'blocked')
  into v_seen, v_ready, v_needs_human, v_blocked
  from jsonb_array_elements(coalesce(p_records, '[]'::jsonb)) item(value);

  return jsonb_build_object(
    'recipes_seen', v_seen,
    'ready', v_ready,
    'needs_human', v_needs_human,
    'blocked', v_blocked
  );
end;
$$;

revoke all on function app_private.import_gpt_review_batch(uuid, jsonb)
  from public, anon, authenticated;
grant execute on function app_private.import_gpt_review_batch(uuid, jsonb)
  to service_role;

commit;

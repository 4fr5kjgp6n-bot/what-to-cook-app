begin;

create table app_private.counterfactual_transformations (
  id uuid primary key default gen_random_uuid(),
  source_id uuid not null references public.data_sources(id),
  source_file text not null,
  source_record_id text not null,
  base_dish text,
  target_dish text,
  original_ingredient text,
  changed_ingredient text,
  raw_source_text text not null,
  needs_review boolean not null default true,
  created_at timestamptz not null default now(),
  unique (source_id, source_record_id)
);

create index counterfactual_transformations_source_idx
  on app_private.counterfactual_transformations (source_id);

grant select, insert, update on app_private.counterfactual_transformations to service_role;

create or replace function app_private.import_counterfactual_transformations(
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
  v_seen integer := 0;
begin
  select id into v_source_id from public.data_sources where name = p_source_name;
  if v_source_id is null then
    raise exception 'unknown data source: %', p_source_name;
  end if;

  for v_record in select value from jsonb_array_elements(p_records)
  loop
    v_seen := v_seen + 1;
    insert into app_private.counterfactual_transformations (
      source_id, source_file, source_record_id, base_dish, target_dish,
      original_ingredient, changed_ingredient, raw_source_text, needs_review
    ) values (
      v_source_id,
      v_record->>'source_file',
      v_record->>'source_record_id',
      nullif(v_record->>'base_dish', ''),
      nullif(v_record->>'target_dish', ''),
      nullif(v_record->>'original_ingredient', ''),
      nullif(v_record->>'changed_ingredient', ''),
      v_record->>'raw_source_text',
      coalesce((v_record->>'needs_review')::boolean, true)
    )
    on conflict (source_id, source_record_id) do update set
      source_file = excluded.source_file,
      base_dish = excluded.base_dish,
      target_dish = excluded.target_dish,
      original_ingredient = excluded.original_ingredient,
      changed_ingredient = excluded.changed_ingredient,
      raw_source_text = excluded.raw_source_text,
      needs_review = excluded.needs_review;
  end loop;

  return jsonb_build_object('transformations_seen', v_seen);
end;
$$;

revoke all on function app_private.import_counterfactual_transformations(text, jsonb)
from public, anon, authenticated;
grant execute on function app_private.import_counterfactual_transformations(text, jsonb)
to service_role;

commit;

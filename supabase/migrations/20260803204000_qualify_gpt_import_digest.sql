begin;

do $$
declare
  v_definition text;
begin
  select pg_get_functiondef(
    'app_private.import_gpt_review_batch_v1_legacy(uuid,jsonb)'::regprocedure
  ) into v_definition;

  if position(
    'digest(v_record->>''raw_source_text'', ''sha256'')' in v_definition
  ) > 0 then
    v_definition := replace(
      v_definition,
      'digest(v_record->>''raw_source_text'', ''sha256'')',
      'extensions.digest(v_record->>''raw_source_text'', ''sha256'')'
    );
    execute v_definition;
  end if;
end;
$$;

commit;

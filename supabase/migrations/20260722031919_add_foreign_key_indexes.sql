begin;

create index etl_import_runs_source_idx
  on app_private.etl_import_runs (source_id);
create index source_records_recipe_idx
  on app_private.source_records (recipe_id);
create index source_records_run_idx
  on app_private.source_records (last_seen_run_id);
create index duplicate_candidates_recipe_b_idx
  on app_private.recipe_duplicate_candidates (recipe_b_id);
create index ingredient_aliases_source_idx
  on public.ingredient_aliases (source_id);
create index recipe_aliases_source_idx
  on public.recipe_aliases (source_id);
create index ingredient_substitutions_source_idx
  on public.ingredient_substitutions (source_id);

commit;

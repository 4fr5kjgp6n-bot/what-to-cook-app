begin;
create policy admin_users_client_deny on app_private.admin_users for all to anon,authenticated using(false) with check(false);
create policy counterfactual_transformations_client_deny on app_private.counterfactual_transformations for all to anon,authenticated using(false) with check(false);
create policy etl_import_runs_client_deny on app_private.etl_import_runs for all to anon,authenticated using(false) with check(false);
create policy recipe_duplicate_candidates_client_deny on app_private.recipe_duplicate_candidates for all to anon,authenticated using(false) with check(false);
create policy source_records_client_deny on app_private.source_records for all to anon,authenticated using(false) with check(false);

drop policy data_sources_admin_read on public.data_sources; drop policy data_sources_public_read on public.data_sources;
create policy data_sources_anon_read on public.data_sources for select to anon using(true);
create policy data_sources_authenticated_read on public.data_sources for select to authenticated using(true);
drop policy ingredients_admin_read on public.ingredients; drop policy ingredients_public_read on public.ingredients;
create policy ingredients_anon_read on public.ingredients for select to anon using(true);
create policy ingredients_authenticated_read on public.ingredients for select to authenticated using(true);
drop policy ingredient_prices_admin_read on public.ingredient_prices; drop policy ingredient_prices_public_read on public.ingredient_prices;
create policy ingredient_prices_anon_read on public.ingredient_prices for select to anon using(true);
create policy ingredient_prices_authenticated_read on public.ingredient_prices for select to authenticated using(true);

drop policy ingredient_aliases_admin_read on public.ingredient_aliases; drop policy ingredient_aliases_public_read on public.ingredient_aliases;
create policy ingredient_aliases_anon_read on public.ingredient_aliases for select to anon using(review_status='accepted');
create policy ingredient_aliases_authenticated_read on public.ingredient_aliases for select to authenticated using(review_status='accepted' or (select app_private.is_review_admin()));
drop policy ingredient_substitutions_admin_read on public.ingredient_substitutions; drop policy ingredient_substitutions_public_read on public.ingredient_substitutions;
create policy ingredient_substitutions_anon_read on public.ingredient_substitutions for select to anon using(review_status='accepted');
create policy ingredient_substitutions_authenticated_read on public.ingredient_substitutions for select to authenticated using(review_status='accepted' or (select app_private.is_review_admin()));
drop policy recipes_admin_read on public.recipes; drop policy recipes_public_read on public.recipes;
create policy recipes_anon_read on public.recipes for select to anon using(publication_status='published');
create policy recipes_authenticated_read on public.recipes for select to authenticated using(publication_status='published' or (select app_private.is_review_admin()));

drop policy recipe_aliases_admin_read on public.recipe_aliases; drop policy recipe_aliases_public_read on public.recipe_aliases;
create policy recipe_aliases_anon_read on public.recipe_aliases for select to anon using(review_status='accepted' and exists(select 1 from public.recipes r where r.id=recipe_id and r.publication_status='published'));
create policy recipe_aliases_authenticated_read on public.recipe_aliases for select to authenticated using((select app_private.is_review_admin()) or (review_status='accepted' and exists(select 1 from public.recipes r where r.id=recipe_id and r.publication_status='published')));
drop policy recipe_ingredients_admin_read on public.recipe_ingredients; drop policy recipe_ingredients_public_read on public.recipe_ingredients;
create policy recipe_ingredients_anon_read on public.recipe_ingredients for select to anon using(deleted_at is null and exists(select 1 from public.recipes r where r.id=recipe_id and r.publication_status='published'));
create policy recipe_ingredients_authenticated_read on public.recipe_ingredients for select to authenticated using((select app_private.is_review_admin()) or (deleted_at is null and exists(select 1 from public.recipes r where r.id=recipe_id and r.publication_status='published')));
drop policy recipe_steps_admin_read on public.recipe_steps; drop policy recipe_steps_public_read on public.recipe_steps;
create policy recipe_steps_anon_read on public.recipe_steps for select to anon using(deleted_at is null and exists(select 1 from public.recipes r where r.id=recipe_id and r.publication_status='published'));
create policy recipe_steps_authenticated_read on public.recipe_steps for select to authenticated using((select app_private.is_review_admin()) or (deleted_at is null and exists(select 1 from public.recipes r where r.id=recipe_id and r.publication_status='published')));
drop policy recipe_tools_admin_read on public.recipe_tools; drop policy recipe_tools_public_read on public.recipe_tools;
create policy recipe_tools_anon_read on public.recipe_tools for select to anon using(deleted_at is null and exists(select 1 from public.recipes r where r.id=recipe_id and r.publication_status='published'));
create policy recipe_tools_authenticated_read on public.recipe_tools for select to authenticated using((select app_private.is_review_admin()) or (deleted_at is null and exists(select 1 from public.recipes r where r.id=recipe_id and r.publication_status='published')));
drop policy step_ingredients_admin_read on public.step_ingredients; drop policy step_ingredients_public_read on public.step_ingredients;
create policy step_ingredients_anon_read on public.step_ingredients for select to anon using(deleted_at is null and exists(select 1 from public.recipe_steps s join public.recipes r on r.id=s.recipe_id where s.id=recipe_step_id and s.deleted_at is null and r.publication_status='published'));
create policy step_ingredients_authenticated_read on public.step_ingredients for select to authenticated using((select app_private.is_review_admin()) or (deleted_at is null and exists(select 1 from public.recipe_steps s join public.recipes r on r.id=s.recipe_id where s.id=recipe_step_id and s.deleted_at is null and r.publication_status='published')));

create index admin_users_created_by_idx on app_private.admin_users(created_by);
create index recipe_ingredients_deleted_by_idx on public.recipe_ingredients(deleted_by);
create index recipe_steps_deleted_by_idx on public.recipe_steps(deleted_by);
create index step_ingredients_deleted_by_idx on public.step_ingredients(deleted_by);
create index recipe_tools_deleted_by_idx on public.recipe_tools(deleted_by);
commit;

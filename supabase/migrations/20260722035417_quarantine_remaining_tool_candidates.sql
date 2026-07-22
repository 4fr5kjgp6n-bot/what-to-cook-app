begin;

with tool_candidates as (
  select ri.recipe_id, i.name_zh, ri.source_text
  from public.recipe_ingredients ri
  join public.ingredients i on i.id = ri.ingredient_id
  where coalesce(i.category, '') <> 'tool_candidate'
    and i.name_zh ~ '(锅|碗|砵)'
    and i.name_zh !~ '(二锅头|锅巴|火锅|刀豆|豌豆|碗豆)'
)
insert into public.recipe_tools (recipe_id, tool_name, is_required, source_text, needs_review)
select recipe_id, name_zh, true, source_text, true
from tool_candidates
on conflict (recipe_id, tool_name) do nothing;

update public.recipe_ingredients ri
set ingredient_role = 'garnish',
    importance_level = 0,
    is_required = false,
    is_optional = true,
    needs_review = true,
    preparation_note = concat_ws(
      '; ', nullif(ri.preparation_note, ''),
      'ETL tool candidate retained for audit; excluded from recipe matching'
    )
from public.ingredients i
where i.id = ri.ingredient_id
  and coalesce(i.category, '') <> 'tool_candidate'
  and i.name_zh ~ '(锅|碗|砵)'
  and i.name_zh !~ '(二锅头|锅巴|火锅|刀豆|豌豆|碗豆)';

update public.ingredients i
set category = 'tool_candidate', needs_review = true
where coalesce(i.category, '') <> 'tool_candidate'
  and i.name_zh ~ '(锅|碗|砵)'
  and i.name_zh !~ '(二锅头|锅巴|火锅|刀豆|豌豆|碗豆)';

commit;

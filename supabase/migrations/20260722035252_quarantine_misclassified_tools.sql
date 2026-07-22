begin;

with tool_candidates as (
  select
    ri.id as recipe_ingredient_id,
    ri.recipe_id,
    i.id as ingredient_id,
    i.name_zh,
    ri.source_text
  from public.recipe_ingredients ri
  join public.ingredients i on i.id = ri.ingredient_id
  where i.name_zh ~ '(炒锅|煮锅|蒸锅|汤锅|砂锅|平底锅|奶锅|高压锅|电饭煲|电炖锅|空气炸锅|微波炉|烤箱|冰箱|砧板|锅铲|漏勺|打蛋器|煲汤盅|陶瓷碗|玻璃碗|不锈钢碗|小碗|大碗|锅盖|保鲜膜|料理机|榨汁机|破壁机)'
    and i.name_zh !~ '(二锅头|锅巴|刀豆|豌豆)'
)
insert into public.recipe_tools (
  recipe_id, tool_name, is_required, source_text, needs_review
)
select recipe_id, name_zh, true, source_text, true
from tool_candidates
on conflict (recipe_id, tool_name) do nothing;

with tool_candidates as (
  select ri.id
  from public.recipe_ingredients ri
  join public.ingredients i on i.id = ri.ingredient_id
  where i.name_zh ~ '(炒锅|煮锅|蒸锅|汤锅|砂锅|平底锅|奶锅|高压锅|电饭煲|电炖锅|空气炸锅|微波炉|烤箱|冰箱|砧板|锅铲|漏勺|打蛋器|煲汤盅|陶瓷碗|玻璃碗|不锈钢碗|小碗|大碗|锅盖|保鲜膜|料理机|榨汁机|破壁机)'
    and i.name_zh !~ '(二锅头|锅巴|刀豆|豌豆)'
)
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
where ri.id in (select id from tool_candidates);

update public.ingredients i
set category = 'tool_candidate', needs_review = true
where i.name_zh ~ '(炒锅|煮锅|蒸锅|汤锅|砂锅|平底锅|奶锅|高压锅|电饭煲|电炖锅|空气炸锅|微波炉|烤箱|冰箱|砧板|锅铲|漏勺|打蛋器|煲汤盅|陶瓷碗|玻璃碗|不锈钢碗|小碗|大碗|锅盖|保鲜膜|料理机|榨汁机|破壁机)'
  and i.name_zh !~ '(二锅头|锅巴|刀豆|豌豆)';

commit;

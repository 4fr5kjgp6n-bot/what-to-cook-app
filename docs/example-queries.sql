-- 1. 猪肉可以做什么
select * from public.recipes_for_ingredient('猪肉');

-- 2. 猪肉 + 青椒可以做什么
select *
from public.match_recipes_by_ingredients(array['猪肉', '青椒'])
limit 20;

-- 3. 用户有猪肉、青椒、盐和油，做回锅肉还缺什么
-- 猪肉不会自动视为五花肉，这是有意的数据边界。
select *
from public.recipe_missing_ingredients(
  '回锅肉', array['猪肉', '青椒', '盐', '油']
);

-- 4. 新增牛肉后解锁或更接近哪些菜谱
select *
from public.recipes_unlocked_by_ingredient(
  array['土豆', '盐', '油'], '牛肉'
);

-- 5. 完整菜谱、食材和步骤
select * from public.recipe_details where name_zh = '回锅肉';

-- 6. 青椒与猪肉共同出现在哪些菜谱
select r.id, r.name_zh
from public.recipes r
join public.recipe_ingredients a on a.recipe_id = r.id
join public.ingredients ia on ia.id = a.ingredient_id and ia.name_normalized = public.normalize_zh_name('青椒')
join public.recipe_ingredients b on b.recipe_id = r.id
join public.ingredients ib on ib.id = b.ingredient_id and ib.name_normalized = public.normalize_zh_name('猪肉');

-- 7. 食材共现
select c.*, ia.name_zh ingredient_a, ib.name_zh ingredient_b
from public.ingredient_cooccurrences c
join public.ingredients ia on ia.id = c.ingredient_a_id
join public.ingredients ib on ib.id = c.ingredient_b_id
where ia.name_normalized = public.normalize_zh_name('猪肉')
   or ib.name_normalized = public.normalize_zh_name('猪肉')
order by shared_recipe_count desc;

-- 8. 首页已发布菜谱
select * from public.get_published_recipes(20, 0);

-- 9. 精确与同类食材匹配
select m.*, i.name_zh as matched_name
from public.resolve_ingredient_matches(array['猪肉']) m
join public.ingredients i on i.id = m.matched_ingredient_id
order by m.match_strength desc;

-- 10. 当前用户冰箱、厨具和收藏
select * from public.my_ingredients();
select * from public.my_kitchen_tools();
select * from public.my_favorite_recipes();

-- 11. 成本估算占位
select * from public.estimate_recipe_cost('recipe-uuid', 'IE');

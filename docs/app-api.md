# 第一版 App 数据接口

所有公开菜谱 RPC 都显式过滤 `publication_status = 'published'`。

| 场景 | RPC 或表 |
|---|---|
| 首页 | `get_published_recipes(limit, offset)` |
| 菜谱详情 | `get_published_recipe_detail(recipe_id)` |
| 点击食材 | `recipes_for_ingredient(name)` |
| 多食材推荐 | `match_recipes_by_ingredients(text[])` |
| 目标菜谱缺什么 | `recipe_missing_ingredients(name, text[])` |
| 新食材解锁 | `recipes_unlocked_by_ingredient(text[], text)` |
| 我的冰箱 | `user_ingredients` / `my_ingredients()` |
| 我的厨具 | `user_kitchen_tools` / `my_kitchen_tools()` |
| 收藏 | `user_favorites` / `my_favorite_recipes()` |
| 成本占位 | `estimate_recipe_cost(recipe_id, country_code)` |

推荐分组为 `can_make_now`、`missing_one`、`missing_two`、`needs_shopping`。评分权重为核心食材 10、关键调料 3、普通调料 1。

同类食材只提供部分匹配分数和替代提示，不会从缺失清单中移除，也不会让 `can_make_now` 变为真。三个用户表通过 `(select auth.uid()) = user_id` RLS 隔离。

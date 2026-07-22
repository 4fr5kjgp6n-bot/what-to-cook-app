# 数据模型

本项目使用 Supabase PostgreSQL 17。业务目录位于 `public`，ETL 审计数据位于不暴露给 Data API 的 `app_private`。

## 公共表

| 表 | 用途 | 主要唯一性规则 |
| --- | --- | --- |
| `data_sources` | 数据来源、仓库和许可状态 | `name`、`repository_url` |
| `recipes` | 菜谱及完整原文 | `(source_id, source_record_id)` |
| `ingredients` | 食材与调料词典 | `name_normalized` |
| `ingredient_aliases` | 食材同义写法 | `(ingredient_id, alias_normalized, source_id)` |
| `recipe_aliases` | 菜名别名 | `(recipe_id, alias_normalized, source_id)` |
| `recipe_ingredients` | 菜谱所需食材、用量和权重 | `(recipe_id, ingredient_id)` |
| `recipe_steps` | 独立烹饪步骤 | `(recipe_id, step_number)` |
| `step_ingredients` | 步骤中明确出现的食材 | `(recipe_step_id, ingredient_id)` |
| `ingredient_substitutions` | 来源明确的替换关系 | 原食材、替换食材、类型、来源 |
| `recipe_tools` | 来源明确的厨具 | `(recipe_id, tool_name)` |
| `ingredient_prices` | 未来超市价格结构 | 当前为空 |
| `ingredient_relations` | 食材上下位关系、匹配强度和替代提示 | 上位、下位、关系类型 |
| `user_ingredients` | 用户冰箱 | `(user_id, ingredient_id)` |
| `user_kitchen_tools` | 用户厨具 | `(user_id, tool_normalized)` |
| `user_favorites` | 用户收藏 | `(user_id, recipe_id)` |

所有公共表均启用 RLS。目录数据对 `anon` 和普通 `authenticated` 客户端只读；审核管理员可在严格策略下编辑目录。三个用户表只允许已登录用户增删改查自己的记录；服务端导入角色负责批量写入。

## 视图

- `ingredient_cooccurrences`：由 `recipe_ingredients` 实时推导食材共现次数和共同菜谱，不存储 AI 生成关系。
- `recipe_details`：将一个菜谱的食材与步骤聚合为 JSON，便于 App 获取完整详情。

两个视图均使用 PostgreSQL 17 的 `security_invoker = true`。

## 查询函数

- `recipes_for_ingredient(text)`：按单个食材反查菜谱。
- `match_recipes_by_ingredients(text[])`：多食材匹配、缺失项和排序。
- `recipe_missing_ingredients(text, text[])`：目标菜谱还缺什么。
- `recipes_unlocked_by_ingredient(text[], text)`：新增食材后解锁或更接近的菜谱。

核心食材只按 `core` 和 `supporting` 角色计分。调料独立返回；只有非基础、重要度不低于 2 的关键调料会阻止 `can_make_now`。

第一版推荐权重为核心食材 10、关键调料 3、普通调料 1；结果分为 `can_make_now`、`missing_one`、`missing_two`、`needs_shopping`。

`recipes.publication_status` 只有 `draft`、`review`、`published`、`hidden`。所有存量和新导入记录默认 `review`。

## 私有审计表

- `etl_import_runs`：每次 ETL 的版本、状态和统计。
- `source_records`：内容 hash、原始记录和处理状态。
- `recipe_duplicate_candidates`：疑似重复候选，不自动合并。
- `counterfactual_transformations`：完整保存 50 组研究菜名与食材变换，包括无法映射为替换关系的 4 条“新增食材”记录。
- `admin_users`：审核管理员名单，客户端不可写。

`review_audit_logs` 位于公共 schema 但只允许审核管理员读取，用于追踪审核修改、发布和隐藏。

ETL 不执行清表或删除。已经人工将 `needs_review` 改为 false 的记录不会被后续导入覆盖。

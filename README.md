# 留子菜谱云端数据第一版

面向海外中国留学生的中国家常菜目录、食材反查和多食材匹配数据库。

## 当前状态

- Supabase 测试项目已部署菜谱目录、审核、用户数据和推荐 migration。
- 已导入 369 道 HowToCook 菜谱和 2 道质量合格的 Counterfactual 样本菜谱。
- 公开目录只读，导入只能通过后端数据库连接或已连接的 Supabase 管理工具执行。
- 现有菜谱全部保持 `review`；只有人工审核后才能进入 `published`。
- 没有图片、价格或大型训练语料。

详细结果见 [数据质量报告](docs/data-quality-report.md)。

## 目录

- `supabase/migrations/`：表、索引、RLS、视图、查询函数和幂等导入函数
- `scripts/parsers/`：两个来源各自的解析器
- `scripts/normalization.py`：名称、类别和数量标准化
- `scripts/deduplicate.py`：完全重复去除和疑似重复候选
- `scripts/import_supabase.py`：可重复 PostgreSQL 导入入口
- `config/`：别名、单位、基础调料、分类、停用词和数量规则
- `admin/`：仅供授权审核员使用的内部审核页面
- `tests/`：标准库 `unittest` 测试
- `docs/`：模型、来源、质量规则和示例查询

## 运行

要求 Python 3.11+、`curl`。直接写 Supabase 时另需 PostgreSQL 客户端 `psql`。

```bash
python3 scripts/fetch_sources.py --source all

PYTHONPATH=. python3 -m scripts.parsers.howtocook \
  data/raw/HowToCook data/processed/howtocook_all.jsonl

PYTHONPATH=. python3 -m scripts.parsers.counterfactual \
  data/raw/counterfactual-recipe-generation \
  data/processed/counterfactual --limit 50

PYTHONPATH=. python3 -m scripts.deduplicate \
  data/processed/howtocook_all.jsonl \
  data/processed/howtocook_deduplicated.jsonl \
  data/processed/duplicate_candidates.jsonl

PYTHONPATH=. python3 -m unittest discover -s tests -v
```

生成本地质量报告：

```bash
PYTHONPATH=. python3 -m scripts.quality_report \
  --howtocook data/processed/howtocook_all.jsonl \
  --counterfactual data/processed/counterfactual/counterfactual_recipes.jsonl \
  --quarantine data/processed/counterfactual/counterfactual_quarantine.jsonl \
  --output data/processed/local-quality-report.md
```

## 导入 Supabase

只对开发或测试项目执行。真实连接串只放环境变量，不写入文件：

```bash
export SUPABASE_DB_URL='postgresql://...'
PYTHONPATH=. python3 -m scripts.import_supabase --source all --batch-size 25
```

可以先检查待导入数量，不连接数据库：

```bash
PYTHONPATH=. python3 -m scripts.import_supabase --source all --dry-run
```

脚本不清表、不删除记录，并以来源记录 ID 幂等 upsert。人工审核完成的记录不会被覆盖。

## 查询

```sql
select * from public.recipes_for_ingredient('猪肉');
select * from public.match_recipes_by_ingredients(array['猪肉', '青椒']);
select * from public.recipe_missing_ingredients(
  '回锅肉', array['猪肉', '青椒', '盐', '油']
);
```

更多示例见 [example-queries.sql](docs/example-queries.sql)。

第一版 App RPC 见 [app-api.md](docs/app-api.md)，内部审核步骤见 [review-workflow.md](docs/review-workflow.md)。

## 内部审核页面

页面只使用 Supabase URL 和 publishable key，管理员身份由 `app_private.admin_users` 决定：

```bash
cd admin
cp .env.example .env
npm install
npm run dev
```

不要在 `.env` 或浏览器代码中放置数据库密码、secret key 或 service role key。构建和页面测试分别运行 `npm run build`、`npm run test:run`。

## 许可提醒

HowToCook 为 Unlicense。Counterfactual 仓库未发现明确 LICENSE，本项目当前仅按所有者指示用于非商用测试；商业化前必须重新确认其许可与数据使用范围。

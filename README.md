# 留子菜谱云端数据第一版

面向海外中国留学生的中国家常菜目录、食材反查和多食材匹配数据库。

## 当前状态

- Supabase 测试项目已部署菜谱目录和审核 migration。
- 已导入 369 道 HowToCook 菜谱和 2 道质量合格的 Counterfactual 样本菜谱。
- 公开目录只读，导入只能通过后端数据库连接或已连接的 Supabase 管理工具执行。
- 没有图片、价格或大型训练语料。

详细结果见 [数据质量报告](docs/data-quality-report.md)。

## 目录

- `supabase/migrations/`：表、索引、RLS、视图、查询函数和幂等导入函数
- `scripts/parsers/`：两个来源各自的解析器
- `scripts/normalization.py`：名称、类别和数量标准化
- `scripts/deduplicate.py`：完全重复去除和疑似重复候选
- `scripts/import_supabase.py`：可重复 PostgreSQL 导入入口
- `config/`：别名、单位、基础调料、分类、停用词和数量规则
- `tests/`：标准库 `unittest` 测试
- `docs/`：模型、来源、质量规则和示例查询
- `admin/`：React + TypeScript 内部菜谱审核后台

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

## 内部审核后台

```bash
cp admin/.env.example admin/.env
npm --prefix admin install
npm --prefix admin run dev
```

只可配置 publishable key，禁止使用 `service_role`。管理员配置、审核流程和部署方法见 [审核后台文档](docs/review-admin.md)。

## 许可提醒

HowToCook 为 Unlicense。Counterfactual 仓库未发现明确 LICENSE，本项目当前仅按所有者指示用于非商用测试；商业化前必须重新确认其许可与数据使用范围。

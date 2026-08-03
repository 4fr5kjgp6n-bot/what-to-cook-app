# GPT 审核版菜谱数据库 v1

## 隔离范围

- 独立 Supabase 项目：`liuzi-gpt-review-v1`
- Project ref：`vimfuobzatvlyqvhrvpv`
- Region：`eu-west-1`
- 数据 API：`https://vimfuobzatvlyqvhrvpv.supabase.co`
- 来源项目：`hxlubargnsbdtlddjduh`，导出和质量盘点期间只读
- 不复制 Auth 用户、用户收藏、用户库存或 Lidl 价格数据
- 不在仓库中保存数据库密码、service role key、publishable key 或 `.env`

## 固定来源

- 来源菜谱：371 道（HowToCook 369，道 Counterfactual 样本 2）
- 来源快照 SHA-256：`6391646bc2f57a07f5e6bf3ccbbd4561246ef6399cc0a55a8baf8170fe6065a8`
- 原项目 ref、原菜谱 UUID、来源文件和内容哈希保存在目标记录中
- 本地导出快照与生成结果位于被 `.gitignore` 排除的 `data/processed/`，不会提交原始大数据

## 审核含义

每道菜都写入：

- `gpt_review_status`：`ready`、`needs_human` 或 `blocked`
- `gpt_review_score`：0–100
- `gpt_review_version`
- `gpt_review_summary`
- `source_project_ref`、`source_recipe_id` 和 `source_content_hash`

`ready` 不等于公开发布。为兼容 App 的四状态合同，通过审核但未公开的菜谱使用：

```text
publication_status = review
needs_review = false
gpt_review_status = ready
```

只有人工执行发布动作后，RLS 才允许匿名或普通用户读取该菜谱及其关系。本次没有执行发布。

## v1 处理内容

- 从原始 Markdown 补回旧解析器漏掉的食材与明确用量
- 解析数值、范围、分数和按份数表达；定性用量保留原文，不编造数字
- 将杯、锅、刮刀、打火机、筛网、保鲜膜等从食材移到厨具
- 按菜名、食材类别、是否可选和原文顺序复核角色、重要度和必需性
- 连续化步骤编号，保留原步骤语义，提取明确的时间与火力
- 重建步骤—食材关系，移除指向厨具或不存在食材的关系
- 保留每项变更的原因、前后值、置信度和目标菜谱关联
- 明火、生食、半熟等安全语义保留人工复核，不自动放行

## 运行

先通过只读管理连接导出当前来源快照，然后执行：

```bash
PYTHONPATH=. python3 -m scripts.gpt_review_v1 \
  --input-glob '../data/processed/gpt_source_batch_*.json' \
  --output-dir ../data/processed/gpt_review_v1_final \
  --batch-size 20

PYTHONPATH=. python3 -m unittest discover -s tests -v
```

DDL 只通过 `supabase/migrations/` 中的前向迁移应用。已经执行的旧迁移不应修改。

## 当前限制

- 14 道保留 `needs_human`，1 道模板记录为 `blocked`
- 213 道原文没有明确人数，62 道没有明确总时长
- 147 道至少有一项关键/配料未给出可解析或定性的用量；原文未给出的数字没有补造
- 新项目没有复制管理员 Auth 用户；需要单独创建用户并写入 `app_private.admin_users`
- 现有 Cloudflare 审核网址仍连接原测试项目，未切换到 GPT v1 项目

## 回滚

该版本与来源项目完全隔离。回滚应用接入时只需恢复原 Supabase URL 和 publishable key；来源数据库没有被本流程修改。若要删除独立项目，应先从 Supabase Dashboard 导出需要保留的数据，再执行项目级删除。

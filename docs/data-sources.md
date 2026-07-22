# 数据来源

## HowToCook

- 仓库：<https://github.com/Anduin2017/HowToCook>
- 本次分支：`master`
- 许可：Unlicense，状态 `verified`
- 用途：菜名、原料、用量、步骤和明确厨具的主要来源
- 本次发现：369 个 `dishes/**/*.md` 菜谱文件
- 排除：全部图片和非菜谱文档

导入使用仓库相对路径作为稳定 `source_record_id`，并为每份 Markdown 计算 SHA-256。原始 Markdown 完整保存在 `raw_source_text`。

## Counterfactual Recipe Generation

- 仓库：<https://github.com/xxxiaol/counterfactual-recipe-generation>
- 本次分支：`main`
- 上游说明：EMNLP 2022 论文配套数据
- 许可：仓库未发现明确 LICENSE，状态 `unknown`
- 当前使用边界：项目所有者确认的非商用测试；商业化前必须重新审查许可

本阶段读取：

- `data/base_recipes.txt`：2,500 行，50 个菜名，每个菜名 50 条文本
- `data/changing_ingres.txt`：50 条食材变换，其中 46 条有原食材和替换食材，4 条是新增食材
- `data/dish_pairs.txt`：50 对基础菜与目标菜
- `data/glossary_dict.pkl`：食材、动作和工具词典

pickle 在加载前通过 `pickletools` 检查，禁止 GLOBAL、REDUCE、BUILD、PERSID 等构造或代码执行操作。本次文件没有这些操作码。

未下载、未处理 `recipe_corpus_finetune.zip`，也没有通过 Google Drive 获取约 147 万条训练语料。

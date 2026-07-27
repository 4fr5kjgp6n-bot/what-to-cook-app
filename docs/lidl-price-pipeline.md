# Lidl Ireland 价格流程（第一版）

## 可行性结论

最近复查：2026-07-28（Europe/Dublin）。

第一阶段可以进行小规模、低频的公开页面验证，但不应扩大为全站爬虫。

- [robots.txt](https://www.lidl.ie/robots.txt) 未禁止本项目选定的 `/h/...` 食品分类页；它明确禁止了 `/q/search?id=*`、数字路径和部分 CDN 路径。
- [公开条款入口](https://www.lidl.ie/c/terms-and-conditions/s10022774) 当前主要是活动与 Lidl Plus 条款索引；检查时没有发现针对选定公开分类页的自动采集或数据再利用禁令。
- [Food & Drink](https://www.lidl.ie/c/c1101) 和选定分类页无需登录、Lidl Plus、门店或地区选择即可显示公开商品与参考价格。
- 页面是 Nuxt 服务端渲染，首屏商品记录位于 HTML 的 `script#__NUXT_DATA__`。其中包含商品 ID、名称、品牌、价格、包装、促销、Lidl Plus 标记、有效期和来源路径。
- 页面同时公开了 `/q/api/search` 加载地址，但直接打开在检查环境中被客户端拦截。第一版不依赖该接口，只读取普通分类 HTML。
- 未在分类页看到验证码；隐私页说明 reCAPTCHA 用于竞赛和订阅表单，不是本流程访问的页面。

这不是法律意见。如果 Lidl 更新 robots、公开条款或发送 403、429、验证码/阻止页面，当前批次必须立即停止并重新评估。

## 固定范围

只访问以下三个 Ireland 食品分类：

1. [Fruit & veg](https://www.lidl.ie/h/fresh-fruit-vegetables/h10071012)
2. [Meat & Poultry](https://www.lidl.ie/h/meat-poultry/h10095752)
3. [Cheese, Dairy & Eggs](https://www.lidl.ie/h/cheese-dairy-eggs/h10095761)

硬限制：3 个分类页、100 个商品、单线程、robots 与首个分类页之间以及后续每次请求之间默认 3 秒延迟、每页失败最多重试 2 次并退避。403、429、验证码或明确阻止信号不重试。没有图片、库存、评论、登录数据、Lidl Plus 私有接口、门店或城市价格。

## 数据流

1. `fetch.py` 检查 robots，再保存最多三个 HTML 到被 Git 忽略的批次目录。
2. `parse.py` 只解析本地 HTML，可以完全离线运行固定样本测试。
3. `normalize.py` 解析包装、普通/促销/Lidl Plus 价格、单位价格和有效期。
4. `load.py` 通过 `SUPABASE_DB_URL` 和 `psql` 幂等写入批次、原始、商品、价格候选和规则匹配建议。
5. 管理员审核价格候选；批准操作才写入 `ingredient_price_observations`。
6. App 只读取 `current_ingredient_prices` 中审核通过且仍有效的数据。

原始 HTML 不提交仓库；数据库 `raw_payload` 只保留解析所需的商品结构，不保存无意义的整页副本。

## 数据库对象

私有 `retail_internal` schema：

- `scrape_batches`
- `raw_retailer_products`
- `scrape_errors`

公开 schema 中受 RLS 保护的清洗、审核与正式对象：

- `retailers`
- `retailer_locations`
- `retailer_products`
- `product_ingredient_matches`
- `retail_price_candidates`
- `ingredient_price_observations`
- `price_review_audit_logs`
- `price_review_queue`（管理员视图，`security_invoker`）
- `current_ingredient_prices`（App 只读视图，`security_invoker`）
- `review_retail_price(...)`（管理员审核事务）

现有空表 `ingredient_prices` 保留并标记为旧接口，没有删除或改名。

管理员判断只使用 `auth.jwt().app_metadata.role` 的 `admin` / `retail_price_reviewer`，或现有 `app_private.admin_users` 表。不会使用可由用户修改的 `user_metadata`。

## 本地运行

要求 Python 3.11 和 PostgreSQL 客户端。解析测试不需要网络或数据库：

```bash
PYTHONPATH=. python3 -m unittest discover -s tests -v
```

只抓取和解析、不写数据库：

```bash
PYTHONPATH=. python3 -m scripts.retailers.lidl_ie.run \
  --batch-key manual-check-001 --max-products 36 --skip-load
```

写入测试 Supabase：

```bash
export SUPABASE_DB_URL='postgresql://...'
PYTHONPATH=. python3 -m scripts.retailers.lidl_ie.run \
  --batch-key manual-load-001 --max-products 36
```

相同 `batch-key` 会得到相同批次 ID；批次、原始商品、商品、候选和正式观察都有唯一约束，重复执行不会新增重复记录。已审核候选不会被后续采集覆盖。

## 审核页面

```bash
python3 -m http.server 4173 --directory admin/price-review
```

打开 `http://localhost:4173`，输入 Supabase URL、publishable key 和管理员账号。页面不会接受 service_role key。管理员可筛选异常、促销、Lidl Plus、匹配/未匹配商品，修正包装与价格、选择标准食材、批准、拒绝或标记无法匹配。所有操作由数据库函数写入审计日志。

## GitHub Actions

工作流 `Lidl Ireland price pipeline` 只有 `workflow_dispatch`，没有 schedule：

1. 在仓库 Secrets 新增 `SUPABASE_DB_URL`（只连接测试项目）。
2. 手动 Run workflow。
3. `fetch_live=false` 只运行离线测试；`true` 才会抓三个页面并写数据库。
4. 质量报告和不含页面正文的运行 manifest 作为 14 天 artifact 保存；即使任务失败也可查看状态、HTTP 状态和尝试次数，日志不输出连接串。

停止方式：不要触发工作流，或在 Actions 中禁用该工作流。仓库没有定时器、Edge Function 或其他后台任务。

选择 GitHub Actions 是因为它适合手动、可审计的短任务，并提供明确日志。当前不选 Supabase Edge Function：网页抓取、退避、本地样本解析和 `psql` 批量加载在 Actions 中更容易测试和停止；为了“用 Supabase”而迁移到 Edge Function 不会增加安全性。

## 数据质量与扩大条件

每次批次生成 `quality-report.md`，包括页面、商品、价格、包装、促销、Lidl Plus、建议匹配、未匹配和审核数量，并列出最多 20 条人工可读样本。

2026-07-22 的首批小样本已经写入测试 Supabase：3/3 页面成功，56 个商品、57 个候选、17 个规则建议、0 个自动批准。2026-07-28 又做了一次不写库验证：3/3 页面成功，49 个商品、51 个候选、17 个规则建议、0 个自动批准。详细抽样和“已部署 / 仅验证”区别见 [lidl-price-quality-report.md](lidl-price-quality-report.md)。

只有以下条件连续满足后才建议扩大：robots/条款没有新增限制；没有 403/429/验证码；三类页面多次手动运行结构稳定；包装和价格人工抽查正确；管理员批准流程与 App 视图权限测试通过。下一阶段仍需单独审批，不能自动增加国家、零售商、城市、门店或定时频率。

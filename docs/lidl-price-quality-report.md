# Lidl Ireland 第一版价格质量报告

最新受限验证批次：`codex-feasibility-20260728`

执行日期：2026-07-28（Europe/Dublin）

范围：Ireland 全国公开参考页；Fruit & veg、Meat & Poultry、Cheese, Dairy & Eggs

这次验证只抓取、解析和生成报告，没有写数据库。测试 Supabase 中仍保留 2026-07-22 的首批已加载数据，部署快照见下文。

## 最新网页验证结果

| 指标 | 数量 |
|---|---:|
| 分类页面请求 / 成功 / 失败 | 3 / 3 / 0 |
| HTTP 403 / 429 / 验证码 | 0 / 0 / 0 |
| 去重商品 | 49 |
| 成功解析价格 | 51 |
| 成功解析包装规格 | 7 |
| 普通价格候选 | 17 |
| 促销或会员价格候选 | 34 |
| Lidl Plus 价格候选 | 34 |
| 规则型食材建议 | 17 |
| 自动无法匹配商品 | 32 |
| 需要人工审核价格 | 51 |
| 已批准正式价格 | 0 |

所有自动匹配都只是 `suggested`，因此即使解析没有警告，51 条候选也全部需要人工审核。包装成功率仍是主要限制：公开分类卡片经常只给价格，不给重量或数量。无法解释的规格保留原始字段并进入审核，不会猜测，也不能批准为正式价格。

## 20 条可复现随机抽样

抽样使用批次键作为随机种子，便于复核同一批次。

| 原始商品名 | 原始价格 | 解析价格 | 包装 | 建议食材 | 状态 | 来源 |
|---|---:|---:|---|---|---|---|
| 2 Irish Duck Breast Fillets | Lidl Plus €5.49 | €5.49 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/deluxe-2-irish-duck-breast-fillets/p11399261) |
| Deluxe 2 Irish Angus Striploin Steaks | €12.99；Lidl Plus €11.69 | €12.99 | 454g | — | unmatched | [页面](https://www.lidl.ie/p/deluxe-deluxe-2-irish-angus-striploin-steaks/p10060405) |
| Black and White Pudding | €1.29 | €1.29 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/deluxe-black-and-white-pudding/p11401953) |
| Irish Chicken Legs | Lidl Plus €2.15 | €2.15 | 未提供 | 鸡肉 | suggested | [页面](https://www.lidl.ie/p/irish-chicken-legs/p11400195) |
| Pork Loin Medallions | Lidl Plus €3.00 | €3.00 | 未提供 | 猪肉 | suggested | [页面](https://www.lidl.ie/p/pork-loin-medallions/p11407080) |
| Scamorza Cheese | €3.69 | €3.69 | 300g | 奶酪 | suggested | [页面](https://www.lidl.ie/p/italiamo-scamorza-cheese/p10061477) |
| Cheese Wedge | €3.99 | €3.99 | 未提供 | 奶酪 | suggested | [页面](https://www.lidl.ie/p/cheese-wedge/p11137575) |
| Blueberries | Lidl Plus €2.99 | €2.99 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/blueberries/p11150945) |
| Pain Au Chocolat | Lidl Plus €1.09 | €1.09 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/pain-au-chocolat/p10062234) |
| Irish Chicken Breast Fillets | Lidl Plus €8.99 | €8.99 | 未提供 | 鸡胸肉 | suggested | [页面](https://www.lidl.ie/p/irish-chicken-breast-fillets/p11399111) |
| Irish Beef Stir Fry | Lidl Plus €3.49 | €3.49 | 未提供 | 牛肉 | suggested | [页面](https://www.lidl.ie/p/irish-beef-stir-fry/p11401586) |
| 4 Irish Turkey Burgers | Lidl Plus €3.69 | €3.69 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/4-irish-turkey-burgers/p11399103) |
| Spanish Tapas Selection | €4.49 | €4.49 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/sol-mar-spanish-tapas-selection/p11137731) |
| XXL Unsmoked Irish Rashers | €2.59 | €2.59 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/glensallagh-xxl-unsmoked-irish-rashers/p11398780) |
| Irish Yogurts | Lidl Plus €0.66 | €0.66 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/deluxe-irish-yogurts/p11115679) |
| Fresh Irish Mini Chicken Breast Fillets | Lidl Plus €3.00 | €3.00 | 未提供 | 鸡胸肉 | suggested | [页面](https://www.lidl.ie/p/fresh-irish-mini-chicken-breast-fillets/p11397540) |
| Irish Chicken Breast Fillets | Lidl Plus €4.89 | €4.89 | 未提供 | 鸡胸肉 | suggested | [页面](https://www.lidl.ie/p/irish-chicken-breast-fillets/p11400194) |
| PIATNICA Cottage Cheese | €1.29 | €1.29 | 未提供 | 奶酪 | suggested | [页面](https://www.lidl.ie/p/piatnica-cottage-cheese/p11219233) |
| Emmental Mild Cheese | €3.49 | €3.49 | 200g | 奶酪 | suggested | [页面](https://www.lidl.ie/p/alpenfest-emmental-mild-cheese/p10061200) |
| XXL Smoked Irish Rashers | €2.59 | €2.59 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/glensallagh-xxl-smoked-irish-rashers/p11399886) |

## 测试 Supabase 部署快照

2026-07-22 的批次 `codex-feasibility-20260722` 已真实加载到项目 `hxlubargnsbdtlddjduh`：

| 对象 | 数量 |
|---|---:|
| 抓取批次 | 1 |
| 原始商品 | 56 |
| 清洗商品 | 56 |
| 价格候选 | 57 |
| 建议匹配 | 17 |
| 正式批准匹配 | 0 |
| 正式价格观察 | 0 |
| App 当前价格 | 0 |

相同批次重复导入后数量不变，验证了批次、原始商品、候选与建议匹配的幂等性。没有自动批准，所以正式观察和 App 最新价格保持为 0。

## 结构、合规与稳定性风险

- 商品数据来自无需登录的公开分类 HTML `script#__NUXT_DATA__`，没有调用 Lidl Plus App 或私有接口。
- `robots.txt` 当前未禁止选定的 `/h/...` 页面；公开条款入口未发现针对这些分类页的自动采集或再利用禁令。这不是法律意见，规则变化时必须重新评估。
- 页面结构可能随 Nuxt/devalue 版本变化；固定样本测试会在静默解析失败前报错。
- 全国参考价不是门店库存或门店实时售价；Lidl Plus 价格独立标记，不会冒充普通价格。
- 2026-07-28 的三个页面相较 2026-07-22 从 56 个商品变为 49 个，说明促销陈列会变化，不应把页面快照当作稳定商品目录。

## 结论

建议继续维持手动、低频、小规模验证，但暂不扩大分类、频率、国家或零售商。进入下一阶段前，应先创建审核管理员、人工复核包装与价格，并批准少量可解释候选，验证 App 成本计算。

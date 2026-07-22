# Lidl Ireland 第一批价格质量报告

批次：`codex-feasibility-20260722`

执行日期：2026-07-22

范围：Ireland，全国公开参考页；Fruit & veg、Meat & Poultry、Cheese, Dairy & Eggs

## 结果

| 指标 | 数量 |
|---|---:|
| 分类页面请求 / 成功 / 失败 | 3 / 3 / 0 |
| HTTP 403 / 429 / 验证码 | 0 / 0 / 0 |
| 去重商品 | 56 |
| 价格候选 | 57 |
| 普通价格候选 | 26 |
| 促销或会员价格候选 | 31 |
| Lidl Plus 价格候选 | 31 |
| 包装规格成功解析 | 9 |
| 规则型食材建议 | 17 |
| 自动无法匹配商品 | 39 |
| 需要人工审核价格 | 54 |
| 已批准正式价格 | 0 |

相同批次重复导入后，数据库数量保持为 1 个批次、56 个原始商品、56 个清洗商品、57 个候选和 17 个建议，证明第一版导入幂等。正式观察和 App 最新价格都保持为 0，因为没有自动批准。

包装成功率是当前主要限制：公开分类卡片经常只给价格，不给重量/数量。此类记录保留原始文本并进入审核，不会补猜规格，也不能批准为正式价格。部分页面仍展示已经过期的活动；它们标记为 `promotion_expired_at_observation`，数据库保留候选但拒绝批准。

## 20 条人工可读抽样

| 原始商品名 | 原始价格 | 解析价格 | 包装 | 建议食材 | 状态 | 来源 |
|---|---:|---:|---|---|---|---|
| Pointed Red Peppers | Lidl Plus €0.99 | €0.99 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/pointed-red-peppers/p11029609) |
| Loose Cherries | Lidl Plus €8.90 | €8.90 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/loose-cherries/p11150847) |
| Mushrooms | Lidl Plus €0.69 | €0.69 | 未提供 | 蘑菇 | suggested | [页面](https://www.lidl.ie/p/mushrooms/p11151171) |
| Loose Easy Peelers | Lidl Plus €0.45 | €0.45 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/loose-easy-peelers/p11268470) |
| DELUXE Premium Baby Potatoes | Lidl Plus €0.79 | €0.79 | 未提供 | 土豆 | suggested | [页面](https://www.lidl.ie/p/deluxe-premium-baby-potatoes/p11493370) |
| Organic Single Fruit Pouch | Lidl Plus €0.50 | €0.50 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/organic-single-fruit-pouch/p11689872) |
| Deluxe 2 Irish Angus Striploin Steaks | €12.99；Lidl Plus €11.69 | €12.99 / €11.69 | 454g | — | unmatched / expired | [页面](https://www.lidl.ie/p/deluxe-deluxe-2-irish-angus-striploin-steaks/p10060405) |
| Ham Hock On The Bone | €4.49 | €4.49 | 600g | — | unmatched | [页面](https://www.lidl.ie/p/alpenfest-ham-hock-on-the-bone/p10061233) |
| Chicken Bucket | €7.99 | €7.99 | 750g | — | unmatched | [页面](https://www.lidl.ie/p/food-festival-chicken-bucket/p10062382) |
| Silesian Sausage | €4.29 | €4.29 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/kuljanka-silesian-sausage/p11210069) |
| Premium Irish Back Bacon | €2.49 | €2.49 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/deluxe-premium-irish-back-bacon/p11326952) |
| Fresh Irish Mini Chicken Breast Fillets | Lidl Plus €3.00 | €3.00 | 未提供 | 鸡胸肉 | suggested | [页面](https://www.lidl.ie/p/fresh-irish-mini-chicken-breast-fillets/p11397540) |
| XXL Unsmoked Irish Rashers | €2.59 | €2.59 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/glensallagh-xxl-unsmoked-irish-rashers/p11398780) |
| Irish Chicken Breast Fillets | Lidl Plus €8.99 | €8.99 | 未提供 | 鸡胸肉 | suggested | [页面](https://www.lidl.ie/p/irish-chicken-breast-fillets/p11399111) |
| Irish Lean Pork Mince | Lidl Plus €3.00 | €3.00 | 未提供 | 猪肉末 | suggested | [页面](https://www.lidl.ie/p/irish-lean-pork-mince/p11399223) |
| 2 Irish Duck Breast Fillets | Lidl Plus €5.49 | €5.49 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/deluxe-2-irish-duck-breast-fillets/p11399261) |
| Family Pack Irish Mince Beef | Lidl Plus €5.29 | €5.29 | 未提供 | 牛肉末 | suggested | [页面](https://www.lidl.ie/p/family-pack-irish-mince-beef/p11399867) |
| XXL Smoked Irish Rashers | €2.59 | €2.59 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/glensallagh-xxl-smoked-irish-rashers/p11399886) |
| Irish Chicken Legs | Lidl Plus €2.15 | €2.15 | 未提供 | 鸡肉 | suggested | [页面](https://www.lidl.ie/p/irish-chicken-legs/p11400195) |
| Crumbed Irish Ham Family Pack | Lidl Plus €1.98 | €1.98 | 未提供 | — | unmatched | [页面](https://www.lidl.ie/p/glensallagh-crumbed-irish-ham-family-pack/p11401186) |

## 验证与结论

- 固定样本、包装、普通/促销/Lidl Plus、多件价、去重、匹配和阻止信号测试通过。
- 回滚数据库测试确认：未审核价格不出现在 App 视图；匿名用户无写权限；管理员批准会原子写入匹配、正式历史和审计日志；已过期候选不能批准。
- Supabase Security Advisor 最终为 0 项；Performance Advisor 只剩 `unused_index` INFO，符合新部署/测试项目尚无长期查询统计的状态。
- 不建议现在扩大采集。先人工审核这 57 个候选，并确认更多页面是否能稳定提供包装信息。

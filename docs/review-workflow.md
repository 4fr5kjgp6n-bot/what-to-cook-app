# 菜谱审核流程

第一版不自动发布任何菜谱。现有及后续导入记录默认进入 `review`。

## 管理员准备

先在 Supabase Auth 创建审核员账户，再通过 SQL Editor 或后端管理员连接登记。客户端不能修改管理员名单：

```sql
insert into app_private.admin_users (user_id)
values ('审核员的 auth.users.id');
```

审核客户端只使用 publishable key，禁止在浏览器放置 secret 或 service role key。

## 查看与操作

可以运行仓库 `admin/` 中的内部审核页面；它支持待审核列表、基础信息、食材角色与必需性、步骤、厨具、食材别名、批准发布和隐藏。页面启动方式见 README。

```sql
select * from public.recipe_review_queue order by issue_count desc, updated_at desc;
select * from public.recipe_review_issues('recipe-uuid');
```

RLS 允许审核管理员修改菜谱基础信息、食材角色、是否必需、步骤、厨具和别名。不得改写 `raw_source_text`；关系删除使用 `deleted_at` 软删除。

批准发布：

```sql
select public.review_recipe('recipe-uuid', 'publish', '已核对原文、食材和步骤');
```

隐藏错误菜谱必须填写原因：

```sql
select public.review_recipe('recipe-uuid', 'hide', '原始记录无法可靠解析');
```

`publish` 会拒绝仍含 severe 级问题的菜谱。修改已发布菜谱会自动退回 `review`，操作记录保存在 `review_audit_logs`。

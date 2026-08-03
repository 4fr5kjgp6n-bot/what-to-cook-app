# 留子菜谱内部审核后台

后台使用 React 19、TypeScript、Vite、Supabase Auth 和 PostgreSQL RLS。浏览器只使用 publishable key；真实权限由 `app_private.admin_users` 验证，不依赖用户可修改的 `user_metadata`。

## 启动

复制 `admin/.env.example` 为 `admin/.env`，填写项目 URL 和 publishable key，然后运行：

```bash
npm --prefix admin install
npm --prefix admin run dev
```

构建命令为 `npm --prefix admin run build`，生成的 `admin/dist/` 可部署到静态站点。Cloudflare Pages 配置为：项目根目录 `admin/`、构建命令 `npm run build`、输出目录 `dist/`。生产与预览环境只配置 `VITE_SUPABASE_URL` 和 `VITE_SUPABASE_PUBLISHABLE_KEY`。

## 添加管理员

先在 Supabase Dashboard 的 Authentication → Users 创建邮箱/密码用户（页面没有注册入口），再用 SQL Editor 执行：

```sql
insert into app_private.admin_users(user_id)
select id from auth.users where lower(email)=lower('admin@example.com')
on conflict(user_id) do update set active=true;
```

撤销时将该用户的 `active` 更新为 `false`。不要把密码写入 SQL、GitHub、文档或部署日志。

## 使用

列表支持状态、缺步骤、缺食材、待审关系、疑似厨具和首发候选筛选，搜索菜名、别名、食材及来源文件。详情页集中编辑基础信息、食材、步骤、步骤食材、厨具、别名和替代关系；原始来源只读。

- 保存：只保存修改。
- 通过：设为 `approved` 并记录审核人和时间。
- 发布：数据库再次校验菜名、核心食材、步骤、顺序、时间和关键关系；严重错误会阻止发布。
- 隐藏：必须填写原因。
- 首发候选：勾选 `launch_candidate` 后保存，不会自动发布。
- 快捷键：`Ctrl/Command+S` 保存，`+Shift+A` 通过，`+Shift+P` 发布，`+Shift+H` 隐藏。

关系删除使用 `deleted_at/deleted_by` 软删除。`review_audit_logs` 自动记录修改、通过、发布、隐藏、添加和删除关系的前后数据，客户端只能读取不能伪造。

## 测试

```bash
PYTHONPATH=. python3 -m unittest discover -s tests -v
npm --prefix admin run test:run
npm --prefix admin run build
```

部署前需手工创建一个管理员和一个普通 Auth 用户，完成一次登录、保存、通过、发布、隐藏及审计日志冒烟测试。

Cloudflare Pages 使用 `admin/public/_redirects` 处理 SPA 刷新，使用 `admin/public/_headers` 设置浏览器安全响应头。回滚时在 Pages 的 Deployments 中将前一个成功版本设为 Production；数据库 migration 只前向修复，不回改已经执行的历史文件。

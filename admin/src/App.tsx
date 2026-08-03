import { FormEvent, useEffect, useMemo, useState } from "react";
import type { Session } from "@supabase/supabase-js";
import { supabase } from "./lib/supabase";
import {
  act,
  detail as getDetail,
  isAdmin,
  labels,
  progress as getProgress,
  queue,
  save,
  type Filter,
  type Sort,
} from "./api";
import { canPublish, mergeIssues, validateHideReason } from "./lib/review";
import type {
  Decision,
  Detail,
  Ingredient,
  QueueRow,
  RecipeIngredient,
  Step,
  StepLink,
  Tool,
} from "./types";
const num = (v: string) => (v === "" ? null : Number(v));
const newId = () => crypto.randomUUID();
export default function App() {
  const [session, setSession] = useState<Session | null>(null),
    [admin, setAdmin] = useState<boolean | null>(null),
    [loading, setLoading] = useState(true),
    [selected, setSelected] = useState<string | null>(
      new URLSearchParams(location.search).get("recipe"),
    );
  useEffect(() => {
    const run = async (s: Session | null) => {
      setSession(s);
      setAdmin(s ? await isAdmin().catch(() => false) : null);
      setLoading(false);
    };
    supabase.auth.getSession().then((x) => run(x.data.session));
    const { x } = { x: supabase.auth.onAuthStateChange((_e, s) => run(s)) };
    return () => x.data.subscription.unsubscribe();
  }, []);
  const nav = (id: string | null) => {
    history.pushState({}, "", id ? `?recipe=${id}` : location.pathname);
    setSelected(id);
  };
  if (loading) return <Center text="正在验证管理员权限…" />;
  if (!session) return <Login />;
  if (!admin)
    return (
      <Center
        text="当前账户没有审核权限"
        action={() => supabase.auth.signOut()}
      />
    );
  return <Queue session={session} selected={selected} nav={nav} />;
}
function Center({ text, action }: { text: string; action?: () => void }) {
  return (
    <main className="center">
      <div className="logo">留</div>
      <h1>{text}</h1>
      {action && <button onClick={action}>退出登录</button>}
    </main>
  );
}
function Login() {
  const [email, setEmail] = useState(""),
    [password, setPassword] = useState(""),
    [error, setError] = useState(""),
    [busy, setBusy] = useState(false);
  const submit = async (e: FormEvent) => {
    e.preventDefault();
    setBusy(true);
    const x = await supabase.auth.signInWithPassword({ email, password });
    setError(x.error?.message || "");
    setBusy(false);
  };
  return (
    <main className="login">
      <form className="login-card" onSubmit={submit}>
        <div className="logo">留</div>
        <small>INTERNAL REVIEW</small>
        <h1>留子菜谱审核台</h1>
        <p>仅限已授权的内部审核人员</p>
        <label>
          邮箱
          <input
            type="email"
            required
            value={email}
            onChange={(e) => setEmail(e.target.value)}
          />
        </label>
        <label>
          密码
          <input
            type="password"
            required
            value={password}
            onChange={(e) => setPassword(e.target.value)}
          />
        </label>
        {error && <div className="error">{error}</div>}
        <button className="primary" disabled={busy}>
          {busy ? "正在登录…" : "登录"}
        </button>
        <em>没有注册入口 · 权限由数据库管理员授予</em>
      </form>
    </main>
  );
}
function Queue({
  session,
  selected,
  nav,
}: {
  session: Session;
  selected: string | null;
  nav: (x: string | null) => void;
}) {
  const [rows, setRows] = useState<QueueRow[]>([]),
    [filter, setFilter] = useState<Filter>("review"),
    [sort, setSort] = useState<Sort>("issues"),
    [search, setSearch] = useState(""),
    [page, setPage] = useState(1),
    [count, setCount] = useState(0),
    [stats, setStats] = useState({ total: 0, reviewed: 0, remaining: 0 }),
    [loading, setLoading] = useState(true);
  const load = async () => {
    setLoading(true);
    const [q, p] = await Promise.all([
      queue({ filter, sort, search, page }),
      getProgress(),
    ]);
    setRows(q.rows);
    setCount(q.count);
    setStats(p);
    setLoading(false);
  };
  useEffect(() => {
    const t = setTimeout(load, 200);
    return () => clearTimeout(t);
  }, [filter, sort, search, page]);
  const index = rows.findIndex((x) => x.id === selected);
  if (selected)
    return (
      <Editor
        id={selected}
        session={session}
        stats={stats}
        prev={index > 0 ? rows[index - 1].id : null}
        next={index >= 0 && index < rows.length - 1 ? rows[index + 1].id : null}
        nav={nav}
        reload={load}
      />
    );
  const filters: [Filter, string][] = [
    ["all", "全部"],
    ["review", "待审核"],
    ["approved", "已通过"],
    ["published", "已发布"],
    ["hidden", "已隐藏"],
    ["needs_review", "需检查"],
    ["missing_steps", "缺步骤"],
    ["missing_ingredients", "缺食材"],
    ["unreviewed_ingredients", "未审核关系"],
    ["suspect_tools", "厨具误分类"],
    ["launch", "首发候选"],
  ];
  return (
    <>
      <header>
        <b>
          <span className="logo mini">留</span>菜谱审核台
        </b>
        <span>
          {session.user.email}　
          <button onClick={() => supabase.auth.signOut()}>退出</button>
        </span>
      </header>
      <main className="wrap">
        <section className="heading">
          <div>
            <small>REVIEW QUEUE</small>
            <h1>菜谱审核</h1>
            <p>集中检查菜谱、食材、步骤与厨具关系</p>
          </div>
          <div className="progress">
            <b>{stats.reviewed}</b> / {stats.total} 已审核
            <div>
              <i
                style={{
                  width: `${stats.total ? (stats.reviewed / stats.total) * 100 : 0}%`,
                }}
              />
            </div>
            <small>剩余 {stats.remaining} 道</small>
          </div>
        </section>
        <section className="filters">
          <nav>
            {filters.map((x) => (
              <button
                className={filter === x[0] ? "active" : ""}
                onClick={() => {
                  setFilter(x[0]);
                  setPage(1);
                }}
              >
                {x[1]}
              </button>
            ))}
          </nav>
          <div>
            <input
              placeholder="搜索菜名、别名、食材或来源文件"
              value={search}
              onChange={(e) => setSearch(e.target.value)}
            />
            <select
              value={sort}
              onChange={(e) => setSort(e.target.value as Sort)}
            >
              <option value="issues">问题最多</option>
              <option value="updated">最近更新</option>
              <option value="name">菜名</option>
              <option value="ingredients">食材数量</option>
              <option value="steps">步骤数量</option>
            </select>
          </div>
        </section>
        <section className="table-card">
          <p>{count} 道符合条件</p>
          <div className="scroll">
            <table>
              <thead>
                <tr>
                  <th>菜名 / 来源</th>
                  <th>状态</th>
                  <th>难度</th>
                  <th>总时间</th>
                  <th>食材</th>
                  <th>步骤</th>
                  <th>问题</th>
                  <th>更新</th>
                </tr>
              </thead>
              <tbody>
                {loading ? (
                  <tr>
                    <td colSpan={8}>正在读取…</td>
                  </tr>
                ) : (
                  rows.map((r) => (
                    <tr onClick={() => nav(r.id)}>
                      <td>
                        <b>{r.name_zh}</b>
                        {r.launch_candidate && <mark>首发</mark>}
                        <small>
                          {r.source_name} · {r.source_file}
                        </small>
                      </td>
                      <td>
                        <mark className={r.publication_status}>
                      {r.publication_status === 'review' && !r.needs_review
                        ? '已通过'
                        : labels[r.publication_status]}
                        </mark>
                        {r.needs_review && <small>需检查</small>}
                      </td>
                      <td>{r.difficulty_level || "—"}</td>
                      <td>
                        {r.total_time_minutes === null
                          ? "—"
                          : r.total_time_minutes + " 分"}
                      </td>
                      <td>{r.ingredient_count}</td>
                      <td>{r.step_count}</td>
                      <td>
                        <strong className="issues">{r.issue_count}</strong>
                      </td>
                      <td>{new Date(r.updated_at).toLocaleDateString()}</td>
                    </tr>
                  ))
                )}
              </tbody>
            </table>
          </div>
          <footer>
            第 {page} / {Math.max(1, Math.ceil(count / 20))} 页{" "}
            <span>
              <button disabled={page === 1} onClick={() => setPage(page - 1)}>
                上一页
              </button>
              <button
                disabled={page >= Math.ceil(count / 20)}
                onClick={() => setPage(page + 1)}
              >
                下一页
              </button>
            </span>
          </footer>
        </section>
      </main>
    </>
  );
}
function Editor({
  id,
  session,
  stats,
  prev,
  next,
  nav,
  reload,
}: {
  id: string;
  session: Session;
  stats: any;
  prev: string | null;
  next: string | null;
  nav: (x: string | null) => void;
  reload: () => Promise<void>;
}) {
  const [d, setD] = useState<Detail | null>(null),
    [dirty, setDirty] = useState(false),
    [busy, setBusy] = useState(false),
    [error, setError] = useState(""),
    [auto, setAuto] = useState(true),
    [hide, setHide] = useState(false),
    [reason, setReason] = useState("");
  const load = async () => {
    setD(await getDetail(id));
    setDirty(false);
  };
  useEffect(() => {
    load().catch((e) => setError(e.message));
  }, [id]);
  useEffect(() => {
    const f = (e: BeforeUnloadEvent) => {
      if (dirty) e.preventDefault();
    };
    addEventListener("beforeunload", f);
    return () => removeEventListener("beforeunload", f);
  }, [dirty]);
  const change = (f: (x: Detail) => Detail) => {
    setD((x) => (x ? f(x) : x));
    setDirty(true);
  };
  const issues = useMemo(() => (d ? mergeIssues(d.issues, d) : []), [d]);
  const go = (x: string | null) => {
    if (!dirty || confirm("有未保存修改，确定离开？")) nav(x);
  };
  const persist = async (stay = false) => {
    if (!d) return false;
    setBusy(true);
    setError("");
    try {
      await save(d, session.user.id);
      await load();
      await reload();
      if (!stay && auto && next) nav(next);
      return true;
    } catch (e: any) {
      setError(e.message);
      return false;
    } finally {
      setBusy(false);
    }
  };
  const action = async (
    a: "approve" | "publish" | "hide" | "review",
    notes?: string,
  ) => {
    if (a === "publish" && !canPublish(issues))
      return setError("仍有严重错误，不能发布");
    if (a === "hide" && !validateHideReason(notes || ""))
      return setError("隐藏必须填写原因");
    if (dirty && !(await persist(true))) return;
    setBusy(true);
    try {
      await act(id, a, notes);
      await reload();
      if (auto && next) nav(next);
      else await load();
    } catch (e: any) {
      setError(e.message);
    } finally {
      setBusy(false);
      setHide(false);
    }
  };
  useEffect(() => {
    const k = (e: KeyboardEvent) => {
      if (!(e.metaKey || e.ctrlKey)) return;
      if (e.key === "s") {
        e.preventDefault();
        persist();
      }
      if (e.shiftKey && e.key.toLowerCase() === "a") action("approve");
      if (e.shiftKey && e.key.toLowerCase() === "p") action("publish");
      if (e.shiftKey && e.key.toLowerCase() === "h") setHide(true);
    };
    addEventListener("keydown", k);
    return () => removeEventListener("keydown", k);
  }, [d, dirty, issues]);
  if (!d) return <Center text={error || "正在读取菜谱…"} />;
  const R = d.recipe,
    updateIng = (id: string, p: Partial<RecipeIngredient>) =>
      change((x) => ({
        ...x,
        ingredients: x.ingredients.map((v) =>
          v.id === id ? { ...v, ...p } : v,
        ),
      })),
    updateStep = (id: string, p: Partial<Step>) =>
      change((x) => ({
        ...x,
        steps: x.steps.map((v) => (v.id === id ? { ...v, ...p } : v)),
      })),
    updateTool = (id: string, p: Partial<Tool>) =>
      change((x) => ({
        ...x,
        tools: x.tools.map((v) => (v.id === id ? { ...v, ...p } : v)),
      }));
  const activeIng = d.ingredients.filter((x) => !x._deleted);
  const addIng = () => {
    const i = d.catalog.find(
      (x) => !activeIng.some((y) => y.ingredient_id === x.id),
    );
    if (i)
      change((x) => ({
        ...x,
        ingredients: [
          ...x.ingredients,
          {
            id: newId(),
            recipe_id: R.id,
            ingredient_id: i.id,
            quantity_value: null,
            quantity_min: null,
            quantity_max: null,
            unit: null,
            quantity_text: null,
            ingredient_role: "supporting",
            importance_level: 1,
            is_required: true,
            is_optional: false,
            preparation_note: null,
            source_text: i.name_zh,
            needs_review: true,
            deleted_at: null,
            ingredient: i,
            _new: true,
          },
        ],
      }));
  };
  const addStep = () =>
    change((x) => ({
      ...x,
      steps: [
        ...x.steps,
        {
          id: newId(),
          recipe_id: R.id,
          step_number: x.steps.filter((v) => !v._deleted).length + 1,
          instruction: "",
          estimated_time_minutes: null,
          heat_level: null,
          source_text: "",
          needs_review: true,
          deleted_at: null,
          ingredients: [],
          _new: true,
        },
      ],
    }));
  const move = (id: string, n: number) =>
    change((x) => {
      const a = x.steps.filter((v) => !v._deleted),
        i = a.findIndex((v) => v.id === id),
        j = i + n;
      if (j < 0 || j >= a.length) return x;
      [a[i], a[j]] = [a[j], a[i]];
      return {
        ...x,
        steps: a
          .map((v, k) => ({ ...v, step_number: k + 1 }))
          .concat(x.steps.filter((v) => v._deleted)),
      };
    });
  const toggle = (sid: string, ing: Ingredient, on: boolean) =>
    change((x) => ({
      ...x,
      steps: x.steps.map((s) => {
        if (s.id !== sid) return s;
        const e = s.ingredients.find((v) => v.ingredient_id === ing.id);
        if (e)
          return {
            ...s,
            ingredients: s.ingredients.map((v) =>
              v.id === e.id ? { ...v, _deleted: !on } : v,
            ),
          };
        const link: StepLink = {
          id: newId(),
          recipe_step_id: s.id,
          ingredient_id: ing.id,
          usage_note: null,
          confidence: 1,
          needs_review: false,
          deleted_at: null,
          ingredient: ing,
          _new: true,
        };
        return { ...s, ingredients: [...s.ingredients, link] };
      }),
    }));
  return (
    <>
      <header className="detail-head">
        <span>
          <button onClick={() => go(null)}>← 返回列表</button>　
          <button disabled={!prev} onClick={() => prev && go(prev)}>
            ← 上一道
          </button>
          <button disabled={!next} onClick={() => next && go(next)}>
            下一道 →
          </button>
        </span>
        <small>
          {stats.reviewed}/{stats.total} 已审核 · 剩余 {stats.remaining}
        </small>
      </header>
      <main className="editor">
        <section className="title">
          <div>
            <h1>
              {R.name_zh}{" "}
              <mark className={R.publication_status}>
                {R.publication_status === 'review' && !R.needs_review
                  ? '已通过'
                  : labels[R.publication_status]}
              </mark>
              {dirty && <em>● 未保存</em>}
            </h1>
            <p>
              {R.data_sources?.name} · {R.source_file}
            </p>
          </div>
          <label>
            <input
              type="checkbox"
              checked={auto}
              onChange={(e) => setAuto(e.target.checked)}
            />
            操作后自动下一道
          </label>
        </section>
        {error && <div className="error">{error}</div>}
        <Card
          title="审核问题"
          code="!"
          actions={
            <span>
              {issues.filter((x) => x.severity === "severe").length} 严重 ·{" "}
              {issues.filter((x) => x.severity === "check").length} 检查
            </span>
          }
        >
          <div className="issue-list">
            {issues.map((x) => (
              <mark className={x.severity}>{x.message}</mark>
            ))}
          </div>
        </Card>
        <Card title="基础信息" code="A">
          <div className="grid">
            <Field
              label="中文菜名"
              value={R.name_zh}
              set={(v) =>
                change((x) => ({ ...x, recipe: { ...x.recipe, name_zh: v } }))
              }
            />
            <Field
              label="标准化菜名"
              value={R.name_normalized}
              set={(v) =>
                change((x) => ({
                  ...x,
                  recipe: { ...x.recipe, name_normalized: v },
                }))
              }
            />
            <Field
              label="分类"
              value={R.category || ""}
              set={(v) =>
                change((x) => ({
                  ...x,
                  recipe: { ...x.recipe, category: v || null },
                }))
              }
            />
            <label>
              难度
              <select
                value={R.difficulty_level || ""}
                onChange={(e) =>
                  change((x) => ({
                    ...x,
                    recipe: {
                      ...x.recipe,
                      difficulty_level: num(e.target.value),
                    },
                  }))
                }
              >
                <option value="">未设置</option>
                    {[1, 2, 3, 4, 5].map((n) => (
                      <option key={n} value={n}>{n}/5</option>
                ))}
              </select>
            </label>
            {[
              ["准备时间", R.prep_time_minutes, "prep_time_minutes"],
              ["烹饪时间", R.cook_time_minutes, "cook_time_minutes"],
              ["总时间", R.total_time_minutes, "total_time_minutes"],
              ["份数", R.servings, "servings"],
            ].map(([l, v, k]: any) => (
              <label>
                {l}
                <input
                  type="number"
                  min="0"
                  value={v ?? ""}
                  onChange={(e) =>
                    change((x) => ({
                      ...x,
                      recipe: { ...x.recipe, [k]: num(e.target.value) },
                    }))
                  }
                />
              </label>
            ))}
            <label className="checks">
              <input
                type="checkbox"
                checked={R.needs_review}
                onChange={(e) =>
                  change((x) => ({
                    ...x,
                    recipe: { ...x.recipe, needs_review: e.target.checked },
                  }))
                }
              />
              待审核{" "}
              <input
                type="checkbox"
                checked={R.is_featured}
                onChange={(e) =>
                  change((x) => ({
                    ...x,
                    recipe: { ...x.recipe, is_featured: e.target.checked },
                  }))
                }
              />
              精选{" "}
              <input
                type="checkbox"
                checked={R.launch_candidate}
                onChange={(e) =>
                  change((x) => ({
                    ...x,
                    recipe: { ...x.recipe, launch_candidate: e.target.checked },
                  }))
                }
              />
              首发
            </label>
            <label className="wide">
              简介
              <textarea
                value={R.description || ""}
                onChange={(e) =>
                  change((x) => ({
                    ...x,
                    recipe: { ...x.recipe, description: e.target.value },
                  }))
                }
              />
            </label>
            <label className="wide">
              审核备注
              <textarea
                value={R.review_notes || ""}
                onChange={(e) =>
                  change((x) => ({
                    ...x,
                    recipe: { ...x.recipe, review_notes: e.target.value },
                  }))
                }
              />
            </label>
          </div>
          <details>
            <summary>只读原始来源</summary>
            <pre>{R.raw_source_text}</pre>
          </details>
        </Card>
        <Card
          title="食材与调料"
          code="B"
          actions={<button onClick={addIng}>＋ 添加食材</button>}
        >
          <div className="scroll">
            <table className="edit">
              <thead>
                <tr>
                  <th>食材</th>
                  <th>用量</th>
                  <th>角色</th>
                  <th>重要度</th>
                  <th>属性</th>
                  <th>处理</th>
                  <th>审核</th>
                  <th />
                </tr>
              </thead>
              <tbody>
                {d.ingredients
                  .filter((v) => !v._deleted)
                  .map((v) => (
                    <tr>
                      <td>
                        <select
                          value={v.ingredient_id}
                          onChange={(e) => {
                            const i = d.catalog.find(
                              (x) => x.id === e.target.value,
                            )!;
                            updateIng(v.id, {
                              ingredient_id: i.id,
                              ingredient: i,
                            });
                          }}
                        >
                          {d.catalog.map((i) => (
                            <option value={i.id}>{i.name_zh}</option>
                          ))}
                        </select>
                        <small>
                          {v.ingredient.name_normalized} ·{" "}
                          {v.ingredient.ingredient_type}
                        </small>
                      </td>
                      <td>
                        <input
                          type="number"
                          min="0"
                          step="any"
                          placeholder="单值"
                          value={v.quantity_value ?? ""}
                          onChange={(e) =>
                            updateIng(v.id, {
                              quantity_value: num(e.target.value),
                            })
                          }
                        />
                        <input
                          type="number"
                          min="0"
                          step="any"
                          placeholder="最小值"
                          value={v.quantity_min ?? ""}
                          onChange={(e) =>
                            updateIng(v.id, {
                              quantity_min: num(e.target.value),
                            })
                          }
                        />
                        <input
                          type="number"
                          min="0"
                          step="any"
                          placeholder="最大值"
                          value={v.quantity_max ?? ""}
                          onChange={(e) =>
                            updateIng(v.id, {
                              quantity_max: num(e.target.value),
                            })
                          }
                        />
                        <input
                          placeholder="单位"
                          value={v.unit || ""}
                          onChange={(e) =>
                            updateIng(v.id, { unit: e.target.value })
                          }
                        />
                        <input
                          placeholder="原始用量"
                          value={v.quantity_text || ""}
                          onChange={(e) =>
                            updateIng(v.id, { quantity_text: e.target.value })
                          }
                        />
                      </td>
                      <td>
                        <select
                          value={v.ingredient_role}
                          onChange={(e) =>
                            updateIng(v.id, {
                              ingredient_role: e.target.value as any,
                            })
                          }
                        >
                          {["core", "supporting", "seasoning", "garnish"].map(
                            (x) => (
                              <option>{x}</option>
                            ),
                          )}
                        </select>
                      </td>
                      <td>
                        <select
                          value={v.importance_level}
                          onChange={(e) =>
                            updateIng(v.id, {
                              importance_level: +e.target.value,
                            })
                          }
                        >
                          {[3, 2, 1, 0].map((x) => (
                            <option>{x}</option>
                          ))}
                        </select>
                      </td>
                      <td>
                        <label>
                          <input
                            type="checkbox"
                            checked={v.is_required}
                            onChange={(e) =>
                              updateIng(v.id, {
                                is_required: e.target.checked,
                                is_optional: e.target.checked
                                  ? false
                                  : v.is_optional,
                              })
                            }
                          />
                          必需
                        </label>
                        <label>
                          <input
                            type="checkbox"
                            checked={v.is_optional}
                            onChange={(e) =>
                              updateIng(v.id, {
                                is_optional: e.target.checked,
                                is_required: e.target.checked
                                  ? false
                                  : v.is_required,
                              })
                            }
                          />
                          可选
                        </label>
                      </td>
                      <td>
                        <input
                          value={v.preparation_note || ""}
                          onChange={(e) =>
                            updateIng(v.id, {
                              preparation_note: e.target.value,
                            })
                          }
                        />
                        <small>原文：{v.source_text}</small>
                      </td>
                      <td>
                        <input
                          type="checkbox"
                          checked={v.needs_review}
                          onChange={(e) =>
                            updateIng(v.id, { needs_review: e.target.checked })
                          }
                        />
                      </td>
                      <td>
                        <button
                          className="danger"
                          onClick={() => updateIng(v.id, { _deleted: true })}
                        >
                          ×
                        </button>
                      </td>
                    </tr>
                  ))}
              </tbody>
            </table>
          </div>
        </Card>
        <Card
          title="烹饪步骤"
          code="C"
          actions={<button onClick={addStep}>＋ 添加步骤</button>}
        >
          {d.steps
            .filter((v) => !v._deleted)
            .map((s, i, a) => (
              <article className="step">
                <b>{i + 1}</b>
                <div>
                  <textarea
                    value={s.instruction}
                    onChange={(e) =>
                      updateStep(s.id, { instruction: e.target.value })
                    }
                  />
                  <span>
                    <label>
                      分钟
                      <input
                        type="number"
                        value={s.estimated_time_minutes ?? ""}
                        onChange={(e) =>
                          updateStep(s.id, {
                            estimated_time_minutes: num(e.target.value),
                          })
                        }
                      />
                    </label>
                    <label>
                      火力
                      <input
                        value={s.heat_level || ""}
                        onChange={(e) =>
                          updateStep(s.id, { heat_level: e.target.value })
                        }
                      />
                    </label>
                    <label>
                      <input
                        type="checkbox"
                        checked={s.needs_review}
                        onChange={(e) =>
                          updateStep(s.id, { needs_review: e.target.checked })
                        }
                      />
                      待审核
                    </label>
                  </span>
                  <div className="chips">
                    使用食材：
                    {activeIng.map((v) => (
                      <label>
                        <input
                          type="checkbox"
                          checked={s.ingredients.some(
                            (x) =>
                              x.ingredient_id === v.ingredient_id &&
                              !x._deleted,
                          )}
                          onChange={(e) =>
                            toggle(s.id, v.ingredient, e.target.checked)
                          }
                        />
                        {v.ingredient.name_zh}
                      </label>
                    ))}
                  </div>
                  <details>
                    <summary>原始步骤</summary>
                    <pre>{s.source_text}</pre>
                  </details>
                </div>
                <aside>
                  <button disabled={i === 0} onClick={() => move(s.id, -1)}>
                    ↑
                  </button>
                  <button
                    disabled={i === a.length - 1}
                    onClick={() => move(s.id, 1)}
                  >
                    ↓
                  </button>
                  <button
                    className="danger"
                    onClick={() => updateStep(s.id, { _deleted: true })}
                  >
                    ×
                  </button>
                </aside>
              </article>
            ))}
        </Card>
        <Card
          title="厨具"
          code="D"
          actions={
            <button
              onClick={() =>
                change((x) => ({
                  ...x,
                  tools: [
                    ...x.tools,
                    {
                      id: newId(),
                      recipe_id: R.id,
                      tool_name: "",
                      is_required: true,
                      source_text: "",
                      needs_review: true,
                      deleted_at: null,
                      _new: true,
                    },
                  ],
                }))
              }
            >
              ＋ 添加厨具
            </button>
          }
        >
          {d.tools
            .filter((v) => !v._deleted)
            .map((v) => (
              <div className="tool">
                <input
                  value={v.tool_name}
                  onChange={(e) =>
                    updateTool(v.id, { tool_name: e.target.value })
                  }
                />
                <small>来源：{v.source_text || "人工新增"}</small>
                <label>
                  <input
                    type="checkbox"
                    checked={v.is_required}
                    onChange={(e) =>
                      updateTool(v.id, { is_required: e.target.checked })
                    }
                  />
                  必需
                </label>
                <label>
                  <input
                    type="checkbox"
                    checked={v.needs_review}
                    onChange={(e) =>
                      updateTool(v.id, { needs_review: e.target.checked })
                    }
                  />
                  待审核
                </label>
                <button
                  className="danger"
                  onClick={() => updateTool(v.id, { _deleted: true })}
                >
                  ×
                </button>
              </div>
            ))}
        </Card>
        <Card title="别名与替代关系" code="E">
          <div className="relations">
            <Relations
              title="菜名别名"
              rows={d.aliases}
              set={(rid, v) =>
                change((x) => ({
                  ...x,
                  aliases: x.aliases.map((a) =>
                    a.id === rid ? { ...a, review_status: v } : a,
                  ),
                }))
              }
            />
            <Relations
              title="食材别名"
              rows={d.ingredientAliases}
              set={(rid, v) =>
                change((x) => ({
                  ...x,
                  ingredientAliases: x.ingredientAliases.map((a) =>
                    a.id === rid ? { ...a, review_status: v } : a,
                  ),
                }))
              }
            />
            <Relations
              title="替代食材"
              rows={d.substitutions as any}
              set={(rid, v) =>
                change((x) => ({
                  ...x,
                  substitutions: x.substitutions.map((a) =>
                    a.id === rid ? { ...a, review_status: v } : a,
                  ),
                }))
              }
            />
          </div>
        </Card>
      </main>
      <footer className="actions">
        <small>⌘S 保存　⌘⇧A 通过　⌘⇧P 发布　⌘⇧H 隐藏</small>
        <span>
          <button onClick={() => action("review")}>保持待审核</button>
          <button onClick={() => setHide(true)}>隐藏</button>
          <button disabled={!dirty || busy} onClick={() => persist()}>
            保存修改
          </button>
          <button onClick={() => action("approve")}>通过审核</button>
          <button
            className="primary"
            disabled={!canPublish(issues) || busy}
            onClick={() => action("publish")}
          >
            通过并发布
          </button>
        </span>
      </footer>
      {hide && (
        <div className="modal">
          <form
            onSubmit={(e) => {
              e.preventDefault();
              action("hide", reason);
            }}
          >
            <h2>隐藏“{R.name_zh}”</h2>
            <p>必须填写原因，操作会进入审计日志。</p>
            <textarea
              autoFocus
              value={reason}
              onChange={(e) => setReason(e.target.value)}
            />
            <span>
              <button type="button" onClick={() => setHide(false)}>
                取消
              </button>
              <button className="danger" disabled={!validateHideReason(reason)}>
                确认隐藏
              </button>
            </span>
          </form>
        </div>
      )}
    </>
  );
}
function Card({
  title,
  code,
  actions,
  children,
}: {
  title: string;
  code: string;
  actions?: any;
  children: any;
}) {
  return (
    <section className="card">
      <div className="card-title">
        <h2>
          <i>{code}</i>
          {title}
        </h2>
        {actions}
      </div>
      {children}
    </section>
  );
}
function Field({
  label,
  value,
  set,
}: {
  label: string;
  value: string;
  set: (x: string) => void;
}) {
  return (
    <label>
      {label}
      <input value={value} onChange={(e) => set(e.target.value)} />
    </label>
  );
}
function Relations({
  title,
  rows,
  set,
}: {
  title: string;
  rows: any[];
  set: (id: string, v: Decision) => void;
}) {
  return (
    <div>
      <h3>{title}</h3>
      {rows.length ? (
        rows.map((r) => (
          <p>
            <span>
              {r.alias_name ||
                `${r.original?.name_zh || ""} → ${r.substitute?.name_zh || ""}`}
              <small>{r.alias_normalized || r.substitution_type}</small>
            </span>
            <select
              value={r.review_status}
              onChange={(e) => set(r.id, e.target.value as Decision)}
            >
              <option value="pending">待审核</option>
              <option value="accepted">接受</option>
              <option value="rejected">拒绝</option>
              <option value="further_review">进一步检查</option>
            </select>
          </p>
        ))
      ) : (
        <em>暂无关系</em>
      )}
    </div>
  );
}

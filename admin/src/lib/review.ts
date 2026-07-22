import type { Detail, Issue } from "../types";
export const canPublish = (x: Issue[]) =>
  !x.some((i) => i.severity === "severe");
export const validateHideReason = (x: string) => !!x.trim();
export function clientIssues(d: Detail) {
  const out: Issue[] = [];
  const ing = d.ingredients.filter((x) => !x._deleted),
    steps = d.steps.filter((x) => !x._deleted);
  const add = (code: string, message: string) =>
    out.push({ code, severity: "severe", message });
  if (!d.recipe.name_zh.trim()) add("missing_name", "菜名不能为空");
  if (!d.recipe.name_normalized.trim())
    add("missing_normalized_name", "菜名标准化为空");
  if (!ing.length) add("no_ingredients", "没有食材");
  if (
    !ing.some((x) => x.ingredient_role === "core" && x.importance_level === 3)
  )
    add("no_core_ingredient", "没有核心食材");
  if (!steps.length) add("no_steps", "没有步骤");
  if (new Set(steps.map((x) => x.step_number)).size !== steps.length)
    add("duplicate_step_number", "步骤编号重复");
  if (
    [
      ...steps.map((x) => x.estimated_time_minutes),
      d.recipe.prep_time_minutes,
      d.recipe.cook_time_minutes,
      d.recipe.total_time_minutes,
    ].some((x) => x !== null && x < 0)
  )
    add("invalid_time", "时间不能为负数");
  if (ing.some((x) => x.is_required && x.is_optional))
    add("required_and_optional", "食材不能同时标记为必需和可选");
  if (ing.some((x) => x.needs_review && x.importance_level >= 2))
    add("unreviewed_key_relation", "存在无法识别的关键食材关系");
  return out;
}
export const mergeIssues = (server: Issue[], d: Detail) => [
  ...new Map([...server, ...clientIssues(d)].map((x) => [x.code, x])).values(),
];

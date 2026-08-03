import { supabase } from "./lib/supabase";
import type {
  Alias,
  Detail,
  Ingredient,
  Issue,
  QueueRow,
  RecipeIngredient,
  Step,
  Substitution,
  Tool,
} from "./types";
export type Filter =
  | "all"
  | "review"
  | "approved"
  | "published"
  | "hidden"
  | "needs_review"
  | "missing_steps"
  | "missing_ingredients"
  | "unreviewed_ingredients"
  | "suspect_tools"
  | "launch";
export type Sort = "issues" | "updated" | "name" | "ingredients" | "steps";
const ok = (e: { message: string } | null) => {
  if (e) throw new Error(e.message);
};
export async function isAdmin() {
  const { data, error } = await supabase
    .from("admin_session")
    .select("is_admin")
    .single();
  ok(error);
  return !!data?.is_admin;
}
export async function queue(o: {
  filter: Filter;
  sort: Sort;
  search: string;
  page: number;
}) {
  let q: any = supabase
    .from("recipe_review_queue")
    .select("*", { count: "exact" });
  const map: any = {
    published: ["publication_status", "published"],
    hidden: ["publication_status", "hidden"],
    needs_review: ["needs_review", true],
    missing_steps: ["step_count", 0],
    missing_ingredients: ["ingredient_count", 0],
    unreviewed_ingredients: ["has_unreviewed_ingredients", true],
    suspect_tools: ["has_suspect_tools", true],
    launch: ["launch_candidate", true],
  };
  if (o.filter === "review")
    q = q.eq("publication_status", "review").eq("needs_review", true);
  else if (o.filter === "approved")
    q = q.eq("publication_status", "review").eq("needs_review", false);
  else if (map[o.filter]) q = q.eq(...map[o.filter]);
  if (o.search.trim()) q = q.ilike("search_text", `%${o.search.trim()}%`);
  const order: any = {
    issues: ["issue_count", false],
    updated: ["updated_at", false],
    name: ["name_zh", true],
    ingredients: ["ingredient_count", false],
    steps: ["step_count", false],
  };
  const [c, a] = order[o.sort],
    from = (o.page - 1) * 20;
  const { data, error, count } = await q
    .order(c, { ascending: a })
    .range(from, from + 19);
  ok(error);
  return { rows: (data || []) as QueueRow[], count: count || 0 };
}
export async function progress() {
  const count = async (v?: string, passed?: boolean) => {
    let q: any = supabase
      .from("recipes")
      .select("id", { head: true, count: "exact" });
    if (v) q = q.eq("publication_status", v);
    if (passed !== undefined) q = q.eq("needs_review", !passed);
    const { count, error } = await q;
    ok(error);
    return count || 0;
  };
  const [t, a, p, h] = await Promise.all([
    count(),
    count("review", true),
    count("published"),
    count("hidden"),
  ]);
  return { total: t, reviewed: a + p + h, remaining: t - a - p - h };
}
async function catalog() {
  const out: Ingredient[] = [];
  for (let from = 0; ; from += 1000) {
    const { data, error } = await supabase
      .from("ingredients")
      .select(
        "id,name_zh,name_normalized,ingredient_type,category,needs_review",
      )
      .order("name_zh")
      .range(from, from + 999);
    ok(error);
    out.push(...(data as Ingredient[]));
    if (!data || data.length < 1000) break;
  }
  return out;
}
export async function detail(id: string): Promise<Detail> {
  const [r, i, s, t, a, issues, cat] = await Promise.all([
    supabase
      .from("recipes")
      .select("*,data_sources(name)")
      .eq("id", id)
      .single(),
    supabase
      .from("recipe_ingredients")
      .select("*,ingredient:ingredients(*)")
      .eq("recipe_id", id)
      .is("deleted_at", null),
    supabase
      .from("recipe_steps")
      .select("*")
      .eq("recipe_id", id)
      .is("deleted_at", null)
      .order("step_number"),
    supabase
      .from("recipe_tools")
      .select("*")
      .eq("recipe_id", id)
      .is("deleted_at", null),
    supabase.from("recipe_aliases").select("*").eq("recipe_id", id),
    supabase.rpc("recipe_review_issues", { p_recipe_id: id }),
    catalog(),
  ]);
  [r, i, s, t, a, issues].forEach((x) => ok(x.error));
  const steps = (s.data || []) as Step[],
    ids = steps.map((x) => x.id);
  let links: any[] = [];
  if (ids.length) {
    const x = await supabase
      .from("step_ingredients")
      .select("*,ingredient:ingredients(*)")
      .in("recipe_step_id", ids)
      .is("deleted_at", null);
    ok(x.error);
    links = x.data || [];
  }
  const ingredients = i.data as unknown as RecipeIngredient[],
    ingIds = [...new Set(ingredients.map((x) => x.ingredient_id))];
  let ia: Alias[] = [],
    subs: Substitution[] = [];
  if (ingIds.length) {
    const [x, y, z] = await Promise.all([
      supabase
        .from("ingredient_aliases")
        .select("*,ingredient:ingredients(*)")
        .in("ingredient_id", ingIds),
      supabase
        .from("ingredient_substitutions")
        .select(
          "*,original:ingredients!original_ingredient_id(*),substitute:ingredients!substitute_ingredient_id(*)",
        )
        .in("original_ingredient_id", ingIds),
      supabase
        .from("ingredient_substitutions")
        .select(
          "*,original:ingredients!original_ingredient_id(*),substitute:ingredients!substitute_ingredient_id(*)",
        )
        .in("substitute_ingredient_id", ingIds),
    ]);
    [x, y, z].forEach((q) => ok(q.error));
    ia = x.data as unknown as Alias[];
    subs = [
      ...new Map(
        [...(y.data || []), ...(z.data || [])].map((q) => [q.id, q]),
      ).values(),
    ] as unknown as Substitution[];
  }
  return {
    recipe: r.data as any,
    ingredients,
    steps: steps.map((x) => ({
      ...x,
      ingredients: links.filter((y) => y.recipe_step_id === x.id),
    })),
    tools: t.data as Tool[],
    aliases: a.data as Alias[],
    ingredientAliases: ia,
    substitutions: subs,
    issues: issues.data as Issue[],
    catalog: cat,
  };
}
export async function save(d: Detail, user: string) {
  const R = d.recipe;
  let x: any = await supabase
    .from("recipes")
    .update({
      name_zh: R.name_zh,
      name_normalized: R.name_normalized,
      category: R.category,
      description: R.description,
      difficulty_level: R.difficulty_level,
      prep_time_minutes: R.prep_time_minutes,
      cook_time_minutes: R.cook_time_minutes,
      total_time_minutes: R.total_time_minutes,
      servings: R.servings,
      needs_review: R.needs_review,
      is_featured: R.is_featured,
      launch_candidate: R.launch_candidate,
      review_notes: R.review_notes,
    })
    .eq("id", R.id);
  ok(x.error);
  for (const v of d.ingredients) {
    if (v._new && v._deleted) continue;
    if (v._deleted)
      x = await supabase
        .from("recipe_ingredients")
        .update({ deleted_at: new Date().toISOString(), deleted_by: user })
        .eq("id", v.id);
    else {
      const q = {
        recipe_id: R.id,
        ingredient_id: v.ingredient_id,
        quantity_value: v.quantity_value,
        quantity_min: v.quantity_min,
        quantity_max: v.quantity_max,
        unit: v.unit,
        quantity_text: v.quantity_text,
        ingredient_role: v.ingredient_role,
        importance_level: v.importance_level,
        is_required: v.is_required,
        is_optional: v.is_optional,
        preparation_note: v.preparation_note,
        source_text: v.source_text || v.ingredient.name_zh,
        needs_review: v.needs_review,
      };
      x = v._new
        ? await supabase.from("recipe_ingredients").insert(q)
        : await supabase.from("recipe_ingredients").update(q).eq("id", v.id);
    }
    ok(x.error);
  }
  const map = new Map<string, string>();
  for (let n = 0; n < d.steps.length; n++) {
    const v = d.steps[n];
    if (v._new && v._deleted) continue;
    if (v._deleted) {
      x = await supabase
        .from("recipe_steps")
        .update({ deleted_at: new Date().toISOString(), deleted_by: user })
        .eq("id", v.id);
      ok(x.error);
      continue;
    }
    const q = {
      recipe_id: R.id,
      step_number: v._new ? 100000 + n : v.step_number,
      instruction: v.instruction,
      estimated_time_minutes: v.estimated_time_minutes,
      heat_level: v.heat_level,
      source_text: v.source_text || v.instruction,
      needs_review: v.needs_review,
    };
    if (v._new) {
      x = await supabase.from("recipe_steps").insert(q).select("id").single();
      ok(x.error);
      map.set(v.id, x.data.id);
    } else {
      x = await supabase.from("recipe_steps").update(q).eq("id", v.id);
      ok(x.error);
      map.set(v.id, v.id);
    }
  }
  x = await supabase.rpc("reorder_recipe_steps", {
    p_recipe_id: R.id,
    p_step_ids: d.steps.filter((v) => !v._deleted).map((v) => map.get(v.id)),
  });
  ok(x.error);
  for (const step of d.steps.filter((v) => !v._deleted))
    for (const v of step.ingredients) {
      if (v._new && v._deleted) continue;
      if (v._deleted)
        x = await supabase
          .from("step_ingredients")
          .update({ deleted_at: new Date().toISOString(), deleted_by: user })
          .eq("id", v.id);
      else {
        const q = {
          recipe_step_id: map.get(step.id),
          ingredient_id: v.ingredient_id,
          usage_note: v.usage_note,
          confidence: v.confidence,
          needs_review: v.needs_review,
        };
        x = v._new
          ? await supabase.from("step_ingredients").insert(q)
          : await supabase.from("step_ingredients").update(q).eq("id", v.id);
      }
      ok(x.error);
    }
  for (const v of d.tools) {
    if (v._new && v._deleted) continue;
    if (v._deleted)
      x = await supabase
        .from("recipe_tools")
        .update({ deleted_at: new Date().toISOString(), deleted_by: user })
        .eq("id", v.id);
    else {
      const q = {
        recipe_id: R.id,
        tool_name: v.tool_name,
        is_required: v.is_required,
        source_text: v.source_text || v.tool_name,
        needs_review: v.needs_review,
      };
      x = v._new
        ? await supabase.from("recipe_tools").insert(q)
        : await supabase.from("recipe_tools").update(q).eq("id", v.id);
    }
    ok(x.error);
  }
  for (const [v, table] of [
    ...d.aliases.map((v) => [v, "recipe_aliases"]),
    ...d.ingredientAliases.map((v) => [v, "ingredient_aliases"]),
    ...d.substitutions.map((v) => [v, "ingredient_substitutions"]),
  ] as [Alias | Substitution, string][]) {
    x = await supabase
      .from(table)
      .update({
        review_status: v.review_status,
        needs_review: v.review_status !== "accepted",
      })
      .eq("id", v.id);
    ok(x.error);
  }
}
export async function act(
  id: string,
  action: "approve" | "publish" | "hide" | "review",
  notes?: string,
) {
  const { error } = await supabase.rpc("review_recipe", {
    p_recipe_id: id,
    p_action: action,
    p_notes: notes || null,
  });
  ok(error);
}
export const labels: any = {
  draft: "草稿",
  review: "待审核",
  approved: "已通过",
  published: "已发布",
  hidden: "已隐藏",
};

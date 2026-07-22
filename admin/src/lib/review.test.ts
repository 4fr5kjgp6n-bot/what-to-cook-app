import { describe, it, expect } from "vitest";
import {
  canPublish,
  clientIssues,
  mergeIssues,
  validateHideReason,
} from "./review";
import type { Detail } from "../types";
const good = (): Detail => ({
  recipe: {
    id: "r",
    name_zh: "番茄炒蛋",
    name_normalized: "番茄炒蛋",
    category: null,
    description: null,
    difficulty_level: 1,
    prep_time_minutes: 1,
    cook_time_minutes: 2,
    total_time_minutes: 3,
    servings: 2,
    source_file: "x",
    source_record_id: "1",
    raw_source_text: "raw",
    needs_review: true,
    publication_status: "review",
    is_featured: false,
    launch_candidate: true,
    review_notes: null,
    updated_at: "",
    data_sources: null,
  },
  ingredients: [
    {
      id: "i",
      recipe_id: "r",
      ingredient_id: "x",
      quantity_value: 1,
      quantity_min: null,
      quantity_max: null,
      unit: "个",
      quantity_text: "1个",
      ingredient_role: "core",
      importance_level: 3,
      is_required: true,
      is_optional: false,
      preparation_note: null,
      source_text: "x",
      needs_review: false,
      deleted_at: null,
      ingredient: {
        id: "x",
        name_zh: "蛋",
        name_normalized: "蛋",
        ingredient_type: "protein",
        category: null,
        needs_review: false,
      },
    },
  ],
  steps: [
    {
      id: "s",
      recipe_id: "r",
      step_number: 1,
      instruction: "炒",
      estimated_time_minutes: 2,
      heat_level: null,
      source_text: "炒",
      needs_review: false,
      deleted_at: null,
      ingredients: [],
    },
  ],
  tools: [],
  aliases: [],
  ingredientAliases: [],
  substitutions: [],
  issues: [],
  catalog: [],
});
describe("审核发布校验", () => {
  it("完整草稿通过", () => expect(clientIssues(good())).toEqual([]));
  it("空菜名阻止", () => {
    const d = good();
    d.recipe.name_zh = " ";
    expect(clientIssues(d).map((x) => x.code)).toContain("missing_name");
  });
  it("空标准名阻止", () => {
    const d = good();
    d.recipe.name_normalized = "";
    expect(clientIssues(d).map((x) => x.code)).toContain(
      "missing_normalized_name",
    );
  });
  it("无食材阻止", () => {
    const d = good();
    d.ingredients = [];
    expect(clientIssues(d).map((x) => x.code)).toContain("no_ingredients");
  });
  it("无核心食材阻止", () => {
    const d = good();
    d.ingredients[0].importance_level = 2;
    expect(clientIssues(d).map((x) => x.code)).toContain("no_core_ingredient");
  });
  it("软删除食材不计入", () => {
    const d = good();
    d.ingredients[0]._deleted = true;
    expect(clientIssues(d).map((x) => x.code)).toContain("no_ingredients");
  });
  it("无步骤阻止", () => {
    const d = good();
    d.steps = [];
    expect(clientIssues(d).map((x) => x.code)).toContain("no_steps");
  });
  it("重复步骤号阻止", () => {
    const d = good();
    d.steps.push({ ...d.steps[0], id: "s2" });
    expect(clientIssues(d).map((x) => x.code)).toContain(
      "duplicate_step_number",
    );
  });
  it("负时间阻止", () => {
    const d = good();
    d.recipe.total_time_minutes = -1;
    expect(clientIssues(d).map((x) => x.code)).toContain("invalid_time");
  });
  it("必需可选冲突阻止", () => {
    const d = good();
    d.ingredients[0].is_optional = true;
    expect(clientIssues(d).map((x) => x.code)).toContain(
      "required_and_optional",
    );
  });
  it("关键关系待审阻止", () => {
    const d = good();
    d.ingredients[0].needs_review = true;
    expect(clientIssues(d).map((x) => x.code)).toContain(
      "unreviewed_key_relation",
    );
  });
  it("隐藏原因必填", () => {
    expect(validateHideReason(" ")).toBe(false);
    expect(validateHideReason("重复")).toBe(true);
  });
  it("严重问题阻止发布", () => {
    expect(canPublish([{ code: "x", severity: "check", message: "x" }])).toBe(
      true,
    );
    expect(canPublish([{ code: "x", severity: "severe", message: "x" }])).toBe(
      false,
    );
  });
  it("合并问题去重", () => {
    const d = good();
    d.steps = [];
    expect(
      mergeIssues(
        [{ code: "no_steps", severity: "severe", message: "x" }],
        d,
      ).filter((x) => x.code === "no_steps"),
    ).toHaveLength(1);
  });
});

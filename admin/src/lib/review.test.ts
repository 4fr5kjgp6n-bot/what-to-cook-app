import { describe, expect, it } from "vitest";
import { canPublish, clientIssues, validateHideReason } from "./review";
import type { Detail } from "../types";

const validDetail = {
  recipe: {
    name_zh: "测试菜",
    name_normalized: "测试菜",
    prep_time_minutes: 5,
    cook_time_minutes: 10,
    total_time_minutes: 15,
  },
  ingredients: [
    {
      ingredient_role: "core",
      importance_level: 3,
      is_required: true,
      is_optional: false,
      needs_review: false,
      _deleted: false,
    },
  ],
  steps: [
    {
      step_number: 1,
      estimated_time_minutes: 10,
      _deleted: false,
    },
  ],
} as unknown as Detail;

describe("review guards", () => {
  it("allows a complete recipe to be published", () => {
    expect(clientIssues(validDetail)).toEqual([]);
    expect(canPublish([])).toBe(true);
  });

  it("blocks publication when a severe issue exists", () => {
    const detail = structuredClone(validDetail);
    detail.recipe.name_zh = "";
    const issues = clientIssues(detail);
    expect(issues.some((issue) => issue.code === "missing_name")).toBe(true);
    expect(canPublish(issues)).toBe(false);
  });

  it("requires a reason before hiding a recipe", () => {
    expect(validateHideReason("   ")).toBe(false);
    expect(validateHideReason("原始记录错误")).toBe(true);
  });
});

export type Status = "draft" | "review" | "approved" | "published" | "hidden";
export type Decision = "pending" | "accepted" | "rejected" | "further_review";
export interface Issue {
  code: string;
  severity: "severe" | "check" | "info";
  message: string;
}
export interface QueueRow {
  id: string;
  name_zh: string;
  name_normalized: string;
  publication_status: Status;
  needs_review: boolean;
  difficulty_level: number | null;
  total_time_minutes: number | null;
  launch_candidate: boolean;
  is_featured: boolean;
  source_file: string;
  source_name: string;
  updated_at: string;
  ingredient_count: number;
  step_count: number;
  issue_count: number;
  has_unreviewed_ingredients: boolean;
  has_suspect_tools: boolean;
  search_text: string;
}
export interface Ingredient {
  id: string;
  name_zh: string;
  name_normalized: string;
  ingredient_type: string;
  category: string | null;
  needs_review: boolean;
}
export interface RecipeIngredient {
  id: string;
  recipe_id: string;
  ingredient_id: string;
  quantity_value: number | null;
  quantity_min: number | null;
  quantity_max: number | null;
  unit: string | null;
  quantity_text: string | null;
  ingredient_role: "core" | "supporting" | "seasoning" | "garnish";
  importance_level: number;
  is_required: boolean;
  is_optional: boolean;
  preparation_note: string | null;
  source_text: string;
  needs_review: boolean;
  deleted_at: string | null;
  ingredient: Ingredient;
  _new?: boolean;
  _deleted?: boolean;
}
export interface StepLink {
  id: string;
  recipe_step_id: string;
  ingredient_id: string;
  usage_note: string | null;
  confidence: number | null;
  needs_review: boolean;
  deleted_at: string | null;
  ingredient: Ingredient;
  _new?: boolean;
  _deleted?: boolean;
}
export interface Step {
  id: string;
  recipe_id: string;
  step_number: number;
  instruction: string;
  estimated_time_minutes: number | null;
  heat_level: string | null;
  source_text: string;
  needs_review: boolean;
  deleted_at: string | null;
  ingredients: StepLink[];
  _new?: boolean;
  _deleted?: boolean;
}
export interface Tool {
  id: string;
  recipe_id: string;
  tool_name: string;
  is_required: boolean;
  source_text: string;
  needs_review: boolean;
  deleted_at: string | null;
  _new?: boolean;
  _deleted?: boolean;
}
export interface Alias {
  id: string;
  alias_name: string;
  alias_normalized: string;
  review_status: Decision;
  needs_review: boolean;
  ingredient?: Ingredient;
}
export interface Substitution {
  id: string;
  review_status: Decision;
  needs_review: boolean;
  substitution_type: string;
  notes: string | null;
  original?: Ingredient;
  substitute?: Ingredient;
}
export interface Recipe {
  id: string;
  name_zh: string;
  name_normalized: string;
  category: string | null;
  description: string | null;
  difficulty_level: number | null;
  prep_time_minutes: number | null;
  cook_time_minutes: number | null;
  total_time_minutes: number | null;
  servings: number | null;
  source_file: string;
  source_record_id: string;
  raw_source_text: string;
  needs_review: boolean;
  publication_status: Status;
  is_featured: boolean;
  launch_candidate: boolean;
  review_notes: string | null;
  updated_at: string;
  data_sources: { name: string } | null;
}
export interface Detail {
  recipe: Recipe;
  ingredients: RecipeIngredient[];
  steps: Step[];
  tools: Tool[];
  aliases: Alias[];
  ingredientAliases: Alias[];
  substitutions: Substitution[];
  issues: Issue[];
  catalog: Ingredient[];
}

import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]
MIGRATIONS = ROOT / "supabase" / "migrations"


class AppV1MigrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.review_sql = (MIGRATIONS / "20260722133227_add_recipe_review_admin.sql").read_text(encoding="utf-8").lower()
        cls.app_sql = (MIGRATIONS / "20260722134426_add_app_v1_user_and_matching.sql").read_text(encoding="utf-8").lower()
        cls.harden_sql = (MIGRATIONS / "20260722134655_harden_review_policies.sql").read_text(encoding="utf-8").lower()
        cls.edit_sql = (MIGRATIONS / "20260722135210_enforce_review_after_catalog_edits.sql").read_text(encoding="utf-8").lower()
        cls.final_review_sql = (MIGRATIONS / "20260722140422_finalize_review_publication_workflow.sql").read_text(encoding="utf-8").lower()

    def test_publication_lifecycle_has_exact_app_states(self) -> None:
        self.assertIn("publication_status in ('draft', 'review', 'published', 'hidden')", self.app_sql)
        self.assertIn("default 'review'", self.review_sql)
        self.assertIn("not is_featured or publication_status = 'published'", self.app_sql)

    def test_public_functions_filter_published_recipes(self) -> None:
        self.assertGreaterEqual(self.app_sql.count("publication_status = 'published'"), 8)
        self.assertIn("create function public.get_published_recipes", self.app_sql)
        self.assertIn("create function public.get_published_recipe_detail", self.app_sql)

    def test_related_ingredients_are_partial_not_exact(self) -> None:
        self.assertIn("broader_to_narrower_strength", self.app_sql)
        self.assertIn("narrower_to_broader_strength", self.app_sql)
        self.assertIn("'exact'::text", self.app_sql)
        self.assertIn("broader_to_narrower_strength < 1", self.app_sql)

    def test_recommendation_buckets_and_weights_are_present(self) -> None:
        for bucket in ("can_make_now", "missing_one", "missing_two", "needs_shopping"):
            self.assertIn(bucket, self.app_sql)
        for weight in ("then 10.0", "then 3.0", "then 1.0"):
            self.assertIn(weight, self.app_sql)

    def test_user_tables_have_owner_rls(self) -> None:
        for table in ("user_ingredients", "user_kitchen_tools", "user_favorites"):
            self.assertIn(f"create table public.{table}", self.app_sql)
            self.assertIn(f"alter table public.{table} enable row level security", self.app_sql)
        self.assertGreaterEqual(self.app_sql.count("(select auth.uid()) = user_id"), 10)

    def test_review_admin_and_public_policies_are_hardened(self) -> None:
        self.assertIn("create table app_private.admin_users", self.review_sql)
        self.assertIn("security definer", self.review_sql)
        self.assertIn("(select auth.uid()) is not null", self.review_sql)
        self.assertIn("recipes_anon_read", self.harden_sql)
        self.assertIn("recipes_authenticated_read", self.harden_sql)

    def test_published_edits_return_to_review(self) -> None:
        self.assertIn("reset_published_recipe_on_basic_edit", self.edit_sql)
        self.assertIn("reset_published_recipe_on_relation_edit", self.edit_sql)
        self.assertIn("publication_status = 'review'", self.edit_sql)

    def test_approval_is_publication_not_an_intermediate_state(self) -> None:
        self.assertIn("p_action not in ('publish', 'hide', 'review', 'draft')", self.final_review_sql)
        self.assertNotIn("'approve'", self.final_review_sql)


if __name__ == "__main__":
    unittest.main()

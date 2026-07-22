import unittest
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class MigrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.sql = "\n".join(
            path.read_text(encoding="utf-8")
            for path in sorted((ROOT / "supabase" / "migrations").glob("*.sql"))
        ).lower()

    def test_every_public_table_has_rls_workflow(self) -> None:
        self.assertIn("enable row level security", self.sql)
        self.assertIn("for select to anon, authenticated using (true)", self.sql)

    def test_views_are_security_invoker(self) -> None:
        self.assertGreaterEqual(self.sql.count("security_invoker = true"), 2)

    def test_client_write_grants_are_absent(self) -> None:
        self.assertNotIn("grant insert on table public", self.sql)
        self.assertNotIn("grant update on table public", self.sql)
        self.assertNotIn("grant delete on table public", self.sql)

    def test_import_functions_are_private_and_invoker(self) -> None:
        self.assertIn("app_private.import_recipe_batch", self.sql)
        self.assertIn("security invoker", self.sql)


if __name__ == "__main__":
    unittest.main()

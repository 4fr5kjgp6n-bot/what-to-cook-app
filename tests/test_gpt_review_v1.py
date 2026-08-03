import unittest
from pathlib import Path

from scripts.gpt_review_v1 import (
    cleaned_ingredient_name,
    infer_servings,
    load_rules,
    parse_quantity,
    raw_candidate_names,
    tool_names,
)


class GptReviewV1Tests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.rules = load_rules()

    def test_tool_is_not_treated_as_ingredient(self):
        self.assertEqual(tool_names("1 个空气炸锅", self.rules), ["空气炸锅"])
        self.assertEqual(tool_names("北京二锅头酒", self.rules), [])
        self.assertEqual(tool_names("火锅底料", self.rules), [])

    def test_embedded_quantity_is_removed_from_name(self):
        self.assertEqual(cleaned_ingredient_name("生抽 10 ml"), "生抽")
        self.assertEqual(cleaned_ingredient_name("[蔗糖糖浆]"), "蔗糖糖浆")
        self.assertEqual(cleaned_ingredient_name("1 袋 半成品意大利面"), "半成品意大利面")
        self.assertEqual(cleaned_ingredient_name("皮蛋 一个（没有也可以不放）"), "皮蛋")

    def test_quantity_parser_handles_range_fraction_and_per_serving_factor(self):
        empty = {"quantity_value": None, "quantity_min": None, "quantity_max": None, "unit": None}
        self.assertEqual(parse_quantity("盐 1-2 克", empty)["quantity_max"], 2.0)
        self.assertEqual(parse_quantity("洋葱 1/2 个", empty)["quantity_value"], 0.5)
        self.assertEqual(parse_quantity("肉量 = 份数 * 180 克", empty)["quantity_value"], 180.0)

    def test_servings_uses_explicit_people_count(self):
        self.assertEqual(infer_servings("一份正好够 2 个人吃。")[0], 2.0)
        self.assertEqual(infer_servings("每份（约 2-3 人份）：")[0], 2.5)
        self.assertIsNone(infer_servings("每份：")[0])

    def test_raw_calculation_recovers_missing_ingredient_name(self):
        self.assertEqual(raw_candidate_names("一块青柠（切成两个半块）", True)[0][0], "青柠")
        self.assertEqual(raw_candidate_names("半干荞麦面 100g", True)[0][0], "半干荞麦面")
        self.assertEqual(raw_candidate_names("必备：鸡翅中（推荐品牌）", False)[0][0], "鸡翅中")
        self.assertEqual(raw_candidate_names("鸭子：1000g", True)[0][0], "鸭子")
        self.assertEqual(raw_candidate_names("20 ml 蜂蜜", True)[0][0], "蜂蜜")
        self.assertEqual(raw_candidate_names("清水(50ml)", True)[0][0], "清水")
        self.assertEqual(raw_candidate_names("炒料：盐、味精、生抽", True), [
            ("盐", False), ("味精", False), ("生抽", False)
        ])
        self.assertEqual(raw_candidate_names("注：如果有可能，请把刀磨锋利", True), [])

    def test_gpt_schema_is_private_and_does_not_auto_publish(self):
        root = Path(__file__).resolve().parents[1]
        migration = (root / "supabase" / "migrations" / "20260803203000_add_gpt_review_v1.sql").read_text()
        mapping_fix = (root / "supabase" / "migrations" / "20260803204500_fix_gpt_source_lineage_mapping.sql").read_text()
        self.assertIn("alter table app_private.gpt_review_runs enable row level security", migration.lower())
        self.assertIn("alter table app_private.gpt_review_changes enable row level security", migration.lower())
        self.assertIn("with (security_invoker = true)", migration.lower())
        self.assertNotIn("grant execute on function app_private.import_gpt_review_batch(uuid, jsonb)\n  to authenticated", migration.lower())
        self.assertIn("publication_status = 'review'", mapping_fix.lower())
        self.assertNotIn("publication_status = 'published'", mapping_fix.lower())


if __name__ == "__main__":
    unittest.main()

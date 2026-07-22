import unittest

from scripts.normalization import Normalizer, normalize_name


class NormalizationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.normalizer = Normalizer()

    def test_known_aliases_are_canonicalized(self) -> None:
        self.assertEqual(self.normalizer.canonicalize_ingredient("西红柿")[:2], ("番茄", "番茄"))
        self.assertEqual(self.normalizer.canonicalize_ingredient("马铃薯")[:2], ("土豆", "土豆"))
        self.assertEqual(self.normalizer.canonicalize_ingredient("生抽酱油")[:2], ("生抽", "生抽"))

    def test_protected_terms_are_not_merged(self) -> None:
        names = ["酱油", "生抽", "老抽", "青椒", "红椒", "小米辣", "猪肉", "五花肉"]
        canonical = [self.normalizer.canonicalize_ingredient(name)[1] for name in names]
        self.assertEqual(len(canonical), len(set(canonical)))

    def test_normalize_removes_only_search_punctuation(self) -> None:
        self.assertEqual(normalize_name(" 西红柿（炒）鸡蛋 "), "西红柿炒鸡蛋")

    def test_uncertain_quantity_stays_text_only(self) -> None:
        parsed = self.normalizer.parse_quantity("盐适量")
        self.assertIsNone(parsed["quantity_value"])
        self.assertTrue(parsed["needs_review"])

    def test_exact_and_range_quantities(self) -> None:
        exact = self.normalizer.parse_quantity("生抽 5ml")
        self.assertEqual((exact["quantity_value"], exact["unit"]), (5.0, "ml"))
        range_value = self.normalizer.parse_quantity("盐 1.5-2g")
        self.assertEqual((range_value["quantity_min"], range_value["quantity_max"]), (1.5, 2.0))


if __name__ == "__main__":
    unittest.main()

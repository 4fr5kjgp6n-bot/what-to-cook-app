import tempfile
import unittest
from pathlib import Path

from scripts.normalization import Normalizer
from scripts.parsers.counterfactual import split_numbered_steps
from scripts.parsers.howtocook import parse_recipe, parse_steps


class HowToCookParserTests(unittest.TestCase):
    def test_numbered_steps_are_global_across_subsections(self) -> None:
        text = """### 准备\n1. 土豆切丝\n2. 清洗土豆丝\n### 烹饪\n1. 大火翻炒 2 分钟\n"""
        steps, skipped = parse_steps(text, {"简易版本"})
        self.assertEqual([step["step_number"] for step in steps], [1, 2, 3])
        self.assertFalse(skipped)
        self.assertEqual(steps[-1]["heat_level"], "大火")
        self.assertEqual(steps[-1]["estimated_time_minutes"], 2)

    def test_first_version_is_kept_and_second_version_skipped(self) -> None:
        text = """### 简易版本\n1. 鸡肉切丁\n2. 炒熟\n### 复杂版本\n1. 另行处理\n"""
        steps, skipped = parse_steps(text, {"简易版本"})
        self.assertEqual(len(steps), 2)
        self.assertTrue(skipped)

    def test_recipe_preserves_raw_source_and_separates_steps(self) -> None:
        markdown = """# 测试菜的做法

结构测试记录。

预估烹饪难度：★★

## 必备原料和工具

- 土豆
- 盐
- 平底锅

## 计算

- 土豆 200g
- 盐少许

## 操作

1. 土豆切丝
2. 加盐翻炒 2 分钟
"""
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            recipe_path = root / "dishes" / "test" / "测试菜.md"
            recipe_path.parent.mkdir(parents=True)
            recipe_path.write_text(markdown, encoding="utf-8")
            record = parse_recipe(recipe_path, root, Normalizer())
        self.assertEqual(record["name_zh"], "测试菜")
        self.assertEqual(len(record["ingredients"]), 2)
        self.assertEqual(len(record["tools"]), 1)
        self.assertEqual(len(record["steps"]), 2)
        self.assertEqual(record["raw_source_text"], markdown)


class CounterfactualParserTests(unittest.TestCase):
    def test_only_explicit_numbered_steps_are_split(self) -> None:
        ingredients = [{"name_normalized": "土豆", "quantity_text": "土豆"}]
        steps = split_numbered_steps("准备食材。1、土豆切丝。2、下锅翻炒。", ingredients)
        self.assertEqual(len(steps), 2)
        self.assertEqual(steps[0]["ingredients"][0]["confidence"], 1.0)

    def test_unnumbered_prose_is_not_promoted_to_steps(self) -> None:
        self.assertEqual(split_numbered_steps("洗净后下锅炒熟。", []), [])


if __name__ == "__main__":
    unittest.main()

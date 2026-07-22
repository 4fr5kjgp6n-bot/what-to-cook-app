import unittest

from scripts.deduplicate import deduplicate_records, jaccard


class DeduplicateTests(unittest.TestCase):
    def test_exact_content_is_removed_but_similar_name_is_only_flagged(self) -> None:
        records = [
            {
                "source_file": "a.md", "source_record_id": "a.md", "source_content_hash": "same",
                "name_normalized": "测试菜", "ingredients": [{"name_normalized": "土豆"}],
            },
            {
                "source_file": "copy.md", "source_record_id": "copy.md", "source_content_hash": "same",
                "name_normalized": "测试菜", "ingredients": [{"name_normalized": "土豆"}],
            },
            {
                "source_file": "b.md", "source_record_id": "b.md", "source_content_hash": "different",
                "name_normalized": "测试菜", "ingredients": [{"name_normalized": "土豆"}, {"name_normalized": "盐"}],
            },
        ]
        unique, removed, candidates = deduplicate_records(records)
        self.assertEqual(len(unique), 2)
        self.assertEqual(removed, 1)
        self.assertEqual(len(candidates), 1)
        self.assertEqual(candidates[0]["review_status"], "pending")

    def test_jaccard(self) -> None:
        self.assertEqual(jaccard({"猪肉", "青椒"}, {"猪肉", "土豆"}), 1 / 3)


if __name__ == "__main__":
    unittest.main()

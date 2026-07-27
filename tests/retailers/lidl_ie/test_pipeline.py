from __future__ import annotations

import argparse
import json
import shutil
import tempfile
import unittest
from pathlib import Path
from unittest import mock
from urllib import error

from scripts.retailers.lidl_ie.fetch import FetchFailure, SourceBlocked, fetch_text
from scripts.retailers.lidl_ie.normalize import (
    as_decimal,
    build_candidates,
    decimal_text,
    normalize_file,
    parse_package,
    parse_unit_price,
    suggest_match,
)
from scripts.retailers.lidl_ie.parse import extract_nuxt_json, parse_batch
from scripts.retailers.lidl_ie.common import decode_nuxt_payload, find_product_objects, read_jsonl
from scripts.retailers.lidl_ie.run import positive_product_limit


ROOT = Path(__file__).resolve().parents[3]
FIXTURES = Path(__file__).resolve().parent / "fixtures"


class FakeResponse:
    status = 200

    class Headers:
        @staticmethod
        def get_content_charset() -> str:
            return "utf-8"

    headers = Headers()

    def __init__(self, body: str) -> None:
        self.body = body

    def read(self) -> bytes:
        return self.body.encode()


class LidlPipelineTests(unittest.TestCase):
    def test_three_fixed_category_pages_parse(self) -> None:
        expected = {
            "fruit.html": "Irish Tomatoes",
            "meat.html": "Irish Chicken Breast Fillets",
            "dairy.html": "Free Range Eggs",
        }
        for filename, title in expected.items():
            html_text = (FIXTURES / filename).read_text(encoding="utf-8")
            root = decode_nuxt_payload(extract_nuxt_json(html_text))
            products = find_product_objects(root)
            self.assertEqual([title], [item["title"] for item in products])

    def test_batch_deduplicates_external_product_id(self) -> None:
        with tempfile.TemporaryDirectory() as temp:
            batch = Path(temp)
            pages = []
            for index, filename in enumerate(("fruit.html", "meat.html", "dairy.html"), 1):
                target = f"{index}.html"
                shutil.copyfile(FIXTURES / filename, batch / target)
                pages.append({
                    "filename": target,
                    "url": f"https://www.lidl.ie/h/category-{index}/h{index}",
                    "category": filename.removesuffix(".html"),
                    "fetched_at": "2026-07-22T12:00:00+00:00",
                    "http_status": 200,
                    "attempt_count": 1,
                })
            manifest = {
                "batch_id": "00000000-0000-0000-0000-000000000001",
                "retailer_code": "lidl_ie",
                "status": "completed",
                "products_found": 0,
                "errors": [],
                "pages": pages,
            }
            (batch / "manifest.json").write_text(json.dumps(manifest), encoding="utf-8")
            parsed = parse_batch(batch)
            records = read_jsonl(parsed)
            self.assertEqual(3, len(records))
            normalized = normalize_file(parsed)
            self.assertEqual(3, len(read_jsonl(normalized)))

    def test_package_formats(self) -> None:
        cases = {
            "500g": ("500", "g", 1),
            "1kg": ("1", "kg", 1),
            "6 pack": ("1", "each", 6),
            "6 × 330ml": ("330", "ml", 6),
            "2 x 250g": ("250", "g", 2),
            "each": ("1", "each", 1),
            "price per kg": ("1", "kg", 1),
        }
        for value, expected in cases.items():
            parsed = parse_package(value)
            self.assertEqual(expected, (parsed["quantity"], parsed["unit"], parsed["count"]))
            self.assertEqual([], parsed["flags"])

    def test_text_price_formats(self) -> None:
        self.assertEqual("2.49", decimal_text(as_decimal("€2.49")))
        self.assertEqual("2.49", decimal_text(as_decimal("€2.49 each")))
        self.assertEqual(("4.99", "kg"), parse_unit_price("€4.99/kg"))
        candidate = build_candidates({
            "price": {
                "price": "€4.99",
                "packaging": {"text": "price per kg"},
            },
        })[0]
        self.assertEqual("kg", candidate["price_basis"])
        self.assertEqual("4.99", candidate["unit_price"])

    def test_non_positive_product_limit_is_rejected(self) -> None:
        with self.assertRaises(argparse.ArgumentTypeError):
            positive_product_limit("0")
        with self.assertRaises(ValueError):
            parse_batch(Path("."), max_products=0)

    def test_regular_sale_and_lidl_plus_are_separate(self) -> None:
        meat = find_product_objects(decode_nuxt_payload(extract_nuxt_json(
            (FIXTURES / "meat.html").read_text(encoding="utf-8")
        )))[0]
        meat_prices = build_candidates(meat)
        self.assertEqual("6.49", meat_prices[0]["regular_price"])
        self.assertEqual("5.49", meat_prices[0]["sale_price"])
        self.assertFalse(meat_prices[0]["is_lidl_plus"])

        dairy = find_product_objects(decode_nuxt_payload(extract_nuxt_json(
            (FIXTURES / "dairy.html").read_text(encoding="utf-8")
        )))[0]
        dairy_prices = build_candidates(dairy)
        self.assertEqual(2, len(dairy_prices))
        self.assertFalse(dairy_prices[0]["is_lidl_plus"])
        self.assertTrue(dairy_prices[1]["is_lidl_plus"])
        self.assertEqual("multi_buy", dairy_prices[1]["promotion_type"])

    def test_rule_matches_are_suggestions_only(self) -> None:
        match = suggest_match("Irish Chicken Breast Fillets")
        self.assertEqual("鸡胸肉", match["ingredient_name_zh"])
        self.assertEqual("suggested", match["match_status"])
        self.assertIsNone(suggest_match("Chicken Flavour Crisps"))
        self.assertIsNone(suggest_match("Chicken Bucket"))

    def test_lidl_plus_without_source_regular_price_is_not_invented(self) -> None:
        product = {
            "title": "Mushrooms",
            "price": {"currencyCode": "EUR"},
            "lidlPlus": [{"lidlPlusText": "With Lidl Plus", "price": {"price": 0.69}}],
        }
        candidates = build_candidates(product)
        self.assertEqual(1, len(candidates))
        self.assertTrue(candidates[0]["is_lidl_plus"])

    def test_403_and_429_stop_without_retry(self) -> None:
        config = {
            "max_retries": 2,
            "user_agent": "test",
            "timeout_seconds": 1,
            "stop_http_statuses": [403, 429],
            "captcha_markers": ["captcha"],
        }
        for status in (403, 429):
            with mock.patch(
                "scripts.retailers.lidl_ie.fetch._request_once",
                return_value=("blocked", status),
            ) as opener:
                with self.assertRaises(SourceBlocked):
                    fetch_text("https://www.lidl.ie/test", config)
                self.assertEqual(1, opener.call_count)

    def test_retry_failure_preserves_status_and_attempt_count(self) -> None:
        config = {
            "max_retries": 2,
            "user_agent": "test",
            "timeout_seconds": 1,
            "stop_http_statuses": [403, 429],
            "captcha_markers": ["captcha"],
        }
        with mock.patch(
            "scripts.retailers.lidl_ie.fetch._request_once",
            return_value=("server error", 500),
        ) as opener, mock.patch("scripts.retailers.lidl_ie.fetch.time.sleep"):
            with self.assertRaises(FetchFailure) as raised:
                fetch_text("https://www.lidl.ie/test", config)
        self.assertEqual(500, raised.exception.http_status)
        self.assertEqual(3, raised.exception.attempt_count)
        self.assertEqual(3, opener.call_count)

    def test_captcha_marker_stops(self) -> None:
        config = {
            "max_retries": 2,
            "user_agent": "test",
            "timeout_seconds": 1,
            "stop_http_statuses": [403, 429],
            "captcha_markers": ["verify you are human"],
        }
        with mock.patch(
            "scripts.retailers.lidl_ie.fetch._request_once",
            return_value=("Verify you are human", 200),
        ):
            with self.assertRaises(SourceBlocked):
                fetch_text("https://www.lidl.ie/test", config)


class RetailMigrationTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.sql = (ROOT / "supabase" / "migrations" / "20260722135145_add_lidl_ie_price_pipeline.sql").read_text(encoding="utf-8").lower()

    def test_raw_schema_is_not_granted_to_clients(self) -> None:
        self.assertIn("revoke all on schema retail_internal from public, anon, authenticated", self.sql)
        self.assertNotIn("grant usage on schema retail_internal to anon", self.sql)

    def test_public_view_is_security_invoker_and_approved_only(self) -> None:
        self.assertIn("view public.current_ingredient_prices\nwith (security_invoker = true)", self.sql)
        self.assertIn("where o.quality_status = 'approved'", self.sql)
        self.assertIn("partition by ingredient_id, retailer_location_id, is_lidl_plus", self.sql)

    def test_no_automatic_approval(self) -> None:
        self.assertIn("'suggested'", self.sql)
        self.assertIn("review_retail_price", self.sql)
        self.assertNotIn("match_status = 'approved' where match_status = 'suggested'", self.sql)

    def test_idempotency_constraints_exist(self) -> None:
        self.assertIn("unique (retailer_code, country_code, batch_key)", self.sql)
        self.assertIn("unique (scrape_batch_id, source_url, content_hash)", self.sql)
        self.assertIn("unique (raw_retailer_product_id, is_lidl_plus)", self.sql)
        self.assertIn("source_observation_hash text not null unique", self.sql)


if __name__ == "__main__":
    unittest.main()

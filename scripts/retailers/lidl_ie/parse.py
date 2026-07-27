from __future__ import annotations

import argparse
import json
from html.parser import HTMLParser
from pathlib import Path
from typing import Any

from scripts.retailers.lidl_ie.common import (
    canonical_hash,
    decode_nuxt_payload,
    find_product_objects,
    load_json_config,
    write_jsonl,
)


ALLOWED_PRODUCT_FIELDS = {
    "brand", "canonicalUrl", "category", "itemId", "keyfacts", "lidlPlus",
    "multipack", "price", "productId", "renderedTs", "storeEndDate",
    "storeStartDate", "title",
}


class NuxtDataParser(HTMLParser):
    def __init__(self) -> None:
        super().__init__(convert_charrefs=True)
        self.capture = False
        self.parts: list[str] = []

    def handle_starttag(self, tag: str, attrs: list[tuple[str, str | None]]) -> None:
        attributes = dict(attrs)
        if tag == "script" and attributes.get("id") == "__NUXT_DATA__":
            self.capture = True

    def handle_endtag(self, tag: str) -> None:
        if tag == "script" and self.capture:
            self.capture = False

    def handle_data(self, data: str) -> None:
        if self.capture:
            self.parts.append(data)


def extract_nuxt_json(html: str) -> Any:
    parser = NuxtDataParser()
    parser.feed(html)
    payload = "".join(parser.parts).strip()
    if not payload:
        raise ValueError("page does not contain __NUXT_DATA__")
    return json.loads(payload)


def minimize_product(product: dict[str, Any]) -> dict[str, Any]:
    return {key: product[key] for key in ALLOWED_PRODUCT_FIELDS if key in product}


def parse_batch(batch_dir: Path, output: Path | None = None, max_products: int | None = None) -> Path:
    config = load_json_config()
    requested_products = config["max_products"] if max_products is None else max_products
    if requested_products <= 0:
        raise ValueError("max_products must be greater than zero")
    max_products = min(requested_products, config["max_products"])
    manifest_path = batch_dir / "manifest.json"
    manifest = json.loads(manifest_path.read_text(encoding="utf-8"))
    records: list[dict[str, Any]] = []
    seen: set[str] = set()
    parse_errors: list[dict[str, Any]] = []

    for page in manifest.get("pages", []):
        if len(records) >= max_products:
            break
        try:
            html = (batch_dir / page["filename"]).read_text(encoding="utf-8")
            root = decode_nuxt_payload(extract_nuxt_json(html))
            products = find_product_objects(root, limit=max_products - len(records))
            if not products:
                raise ValueError("no product objects found in Nuxt payload")
            for product in products:
                product_id = str(product.get("productId") or product.get("itemId"))
                if product_id in seen:
                    continue
                seen.add(product_id)
                payload = minimize_product(product)
                records.append({
                    "batch_id": manifest["batch_id"],
                    "retailer_code": manifest["retailer_code"],
                    "source_url": page["url"],
                    "source_category": page["category"],
                    "external_product_id": product_id,
                    "raw_payload": payload,
                    "content_hash": canonical_hash(payload),
                    "fetched_at": page["fetched_at"],
                })
        except Exception as exc:
            parse_errors.append({
                "source_url": page["url"],
                "http_status": page.get("http_status"),
                "error_type": "parse_error",
                "error_message": str(exc),
                "attempt_count": page.get("attempt_count", 1),
            })

    output = output or batch_dir / "parsed_products.jsonl"
    write_jsonl(output, records)
    manifest["products_found"] = len(records)
    manifest["errors"].extend(parse_errors)
    if parse_errors and manifest["status"] == "completed":
        manifest["status"] = "partial"
    manifest_path.write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    return output


def main() -> None:
    parser = argparse.ArgumentParser(description="Parse saved Lidl HTML without making network requests.")
    parser.add_argument("batch_dir", type=Path)
    parser.add_argument("--output", type=Path)
    parser.add_argument("--max-products", type=int, default=100)
    args = parser.parse_args()
    print(parse_batch(args.batch_dir, args.output, args.max_products))


if __name__ == "__main__":
    main()

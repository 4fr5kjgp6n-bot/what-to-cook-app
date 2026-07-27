from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Any

from scripts.import_supabase import Psql, quote_payload, sql_text
from scripts.retailers.lidl_ie.common import read_jsonl


def sql_value(value: Any, prefix: str = "value") -> str:
    if value is None:
        return "null"
    if isinstance(value, bool):
        return "true" if value else "false"
    if isinstance(value, (int, float)):
        return str(value)
    return sql_text(str(value), prefix)


def sql_text_array(values: list[str]) -> str:
    if not values:
        return "array[]::text[]"
    return "array[" + ",".join(sql_text(value, "flag") for value in values) + "]::text[]"


def raw_and_product_sql(record: dict[str, Any]) -> str:
    candidate = next((item for item in record["candidates"] if not item["is_lidl_plus"]), None)
    candidate = candidate or (record["candidates"][0] if record["candidates"] else {})
    return f"""
insert into retail_internal.raw_retailer_products (
  scrape_batch_id, retailer_code, source_url, source_category,
  external_product_id, product_name_raw, brand_raw, package_text_raw,
  price_text_raw, unit_price_text_raw, promotion_text_raw, validity_text_raw,
  raw_payload, content_hash, observed_at, parse_status
) values (
  {sql_text(record['batch_id'], 'batch')}::uuid,
  {sql_text(record['retailer_code'], 'retailer')},
  {sql_text(record['source_url'], 'source_url')},
  {sql_value(record.get('source_category'), 'source_category')},
  {sql_text(record['external_product_id'], 'product_id')},
  {sql_text(record['product_name_raw'], 'raw_name')},
  {sql_value(record.get('brand'), 'brand')},
  {sql_value(record.get('package_text_raw'), 'package_text')},
  {sql_value(record.get('price_text_raw'), 'price_text')},
  {sql_value(record.get('unit_price_text_raw'), 'unit_price_text')},
  {sql_value(record.get('promotion_text_raw'), 'promotion_text')},
  {sql_value(record.get('validity_text_raw'), 'validity_text')},
  {quote_payload(record['raw_payload'], 'raw_payload')},
  {sql_text(record['content_hash'], 'content_hash')},
  {sql_text(record['observed_at'], 'observed_at')}::timestamptz,
  {sql_text(record['parse_status'], 'parse_status')}
)
on conflict (scrape_batch_id, source_url, content_hash) do update set
  parse_status = excluded.parse_status;

insert into public.retailer_products (
  retailer_id, external_product_id, product_name, product_name_normalized,
  brand, category, package_quantity, package_unit, package_count, package_text,
  source_url, first_seen_at, last_seen_at, is_active, needs_review
)
select
  r.id, {sql_text(record['external_product_id'], 'product_id')},
  {sql_text(record['product_name'], 'product_name')},
  {sql_text(record['product_name_normalized'], 'normalized_name')},
  {sql_value(record.get('brand'), 'brand')},
  {sql_value(record.get('category'), 'category')},
  {sql_value(candidate.get('package_quantity'), 'package_quantity')}::numeric,
  {sql_value(candidate.get('package_unit'), 'package_unit')},
  {sql_value(candidate.get('package_count'), 'package_count')}::integer,
  {sql_value(candidate.get('package_text'), 'package_text')},
  {sql_text(record['source_product_url'], 'product_url')},
  {sql_text(record['observed_at'], 'first_seen')}::timestamptz,
  {sql_text(record['observed_at'], 'last_seen')}::timestamptz,
  true, true
from public.retailers r where r.code = 'lidl_ie'
on conflict (retailer_id, external_product_id) do update set
  product_name = excluded.product_name,
  product_name_normalized = excluded.product_name_normalized,
  brand = excluded.brand,
  category = excluded.category,
  package_quantity = case when public.retailer_products.needs_review then excluded.package_quantity else public.retailer_products.package_quantity end,
  package_unit = case when public.retailer_products.needs_review then excluded.package_unit else public.retailer_products.package_unit end,
  package_count = case when public.retailer_products.needs_review then excluded.package_count else public.retailer_products.package_count end,
  package_text = case when public.retailer_products.needs_review then excluded.package_text else public.retailer_products.package_text end,
  source_url = excluded.source_url,
  first_seen_at = least(public.retailer_products.first_seen_at, excluded.first_seen_at),
  last_seen_at = greatest(public.retailer_products.last_seen_at, excluded.last_seen_at),
  is_active = true;
"""


def candidate_sql(record: dict[str, Any], candidate: dict[str, Any]) -> str:
    return f"""
insert into public.retail_price_candidates (
  raw_retailer_product_id, retailer_product_id, retailer_location_id,
  scrape_batch_id, product_name_raw, currency, regular_price, sale_price,
  effective_price, price_basis, package_quantity, package_unit, package_count,
  unit_price, unit_price_unit, promotion_type, promotion_text, is_lidl_plus,
  promotion_start_at, promotion_end_at, observed_at, valid_until, source_url,
  parse_flags, review_status
)
select
  raw.id, product.id, location.id,
  {sql_text(record['batch_id'], 'batch')}::uuid,
  {sql_text(record['product_name_raw'], 'raw_name')},
  'EUR',
  {sql_value(candidate.get('regular_price'), 'regular_price')}::numeric,
  {sql_value(candidate.get('sale_price'), 'sale_price')}::numeric,
  {sql_value(candidate.get('effective_price'), 'effective_price')}::numeric,
  {sql_text(candidate['price_basis'], 'price_basis')},
  {sql_value(candidate.get('package_quantity'), 'package_quantity')}::numeric,
  {sql_value(candidate.get('package_unit'), 'package_unit')},
  {sql_value(candidate.get('package_count'), 'package_count')}::integer,
  {sql_value(candidate.get('unit_price'), 'unit_price')}::numeric,
  {sql_value(candidate.get('unit_price_unit'), 'unit_price_unit')},
  {sql_value(candidate.get('promotion_type'), 'promotion_type')},
  {sql_value(candidate.get('promotion_text'), 'promotion_text')},
  {sql_value(candidate['is_lidl_plus'])},
  {sql_value(candidate.get('promotion_start_at'), 'promotion_start')}::timestamptz,
  {sql_value(candidate.get('promotion_end_at'), 'promotion_end')}::timestamptz,
  {sql_text(record['observed_at'], 'observed_at')}::timestamptz,
  {sql_value(candidate.get('valid_until'), 'valid_until')}::timestamptz,
  {sql_text(record['source_product_url'], 'source_url')},
  {sql_text_array(candidate['parse_flags'])}, 'needs_review'
from retail_internal.raw_retailer_products raw
join public.retailers retailer on retailer.code = 'lidl_ie'
join public.retailer_products product
  on product.retailer_id = retailer.id
 and product.external_product_id = {sql_text(record['external_product_id'], 'product_id')}
join public.retailer_locations location
  on location.retailer_id = retailer.id and location.is_national_reference
where raw.scrape_batch_id = {sql_text(record['batch_id'], 'batch')}::uuid
  and raw.source_url = {sql_text(record['source_url'], 'source_url')}
  and raw.content_hash = {sql_text(record['content_hash'], 'content_hash')}
on conflict (raw_retailer_product_id, is_lidl_plus) do update set
  regular_price = excluded.regular_price,
  sale_price = excluded.sale_price,
  effective_price = excluded.effective_price,
  price_basis = excluded.price_basis,
  package_quantity = excluded.package_quantity,
  package_unit = excluded.package_unit,
  package_count = excluded.package_count,
  unit_price = excluded.unit_price,
  unit_price_unit = excluded.unit_price_unit,
  promotion_type = excluded.promotion_type,
  promotion_text = excluded.promotion_text,
  promotion_start_at = excluded.promotion_start_at,
  promotion_end_at = excluded.promotion_end_at,
  observed_at = excluded.observed_at,
  valid_until = excluded.valid_until,
  source_url = excluded.source_url,
  parse_flags = excluded.parse_flags
where public.retail_price_candidates.review_status = 'needs_review';
"""


def suggestion_sql(record: dict[str, Any]) -> str:
    match = record.get("suggested_match")
    if not match:
        return ""
    return f"""
insert into public.product_ingredient_matches (
  retailer_product_id, ingredient_id, match_type, confidence,
  match_status, match_reason
)
select product.id, ingredient.id,
  {sql_text(match['match_type'], 'match_type')},
  {sql_value(match['confidence'])}::numeric,
  'suggested', {sql_text(match['match_reason'], 'match_reason')}
from public.retailer_products product
join public.retailers retailer on retailer.id = product.retailer_id and retailer.code = 'lidl_ie'
join public.ingredients ingredient on ingredient.name_zh = {sql_text(match['ingredient_name_zh'], 'ingredient')}
where product.external_product_id = {sql_text(record['external_product_id'], 'product_id')}
on conflict (retailer_product_id, ingredient_id) do update set
  match_type = excluded.match_type,
  confidence = excluded.confidence,
  match_reason = excluded.match_reason,
  updated_at = now()
where public.product_ingredient_matches.match_status = 'suggested';
"""


def build_load_sql(batch_dir: Path) -> tuple[str, dict[str, int]]:
    manifest = json.loads((batch_dir / "manifest.json").read_text(encoding="utf-8"))
    records = read_jsonl(batch_dir / "normalized_products.jsonl")
    if not records:
        raise RuntimeError("no normalized products to load")
    sql_parts = ["begin;", f"""
insert into retail_internal.scrape_batches (
  id, batch_key, retailer_code, country_code, started_at, completed_at,
  status, target_urls, pages_requested, pages_succeeded, pages_failed,
  products_found, parser_version, error_summary
) values (
  {sql_text(manifest['batch_id'], 'batch_id')}::uuid,
  {sql_text(manifest['batch_key'], 'batch_key')},
  {sql_text(manifest['retailer_code'], 'retailer_code')},
  {sql_text(manifest['country_code'], 'country_code')},
  {sql_text(manifest['started_at'], 'started_at')}::timestamptz,
  {sql_value(manifest.get('completed_at'), 'completed_at')}::timestamptz,
  {sql_text(manifest['status'], 'status')},
  {quote_payload(manifest['target_urls'], 'target_urls')},
  {manifest['pages_requested']}, {manifest['pages_succeeded']},
  {manifest['pages_failed']}, {manifest['products_found']},
  {sql_text(manifest['parser_version'], 'parser_version')},
  {quote_payload(manifest.get('errors', []), 'errors')}
)
on conflict (retailer_code, country_code, batch_key) do update set
  completed_at = excluded.completed_at,
  status = excluded.status,
  pages_requested = excluded.pages_requested,
  pages_succeeded = excluded.pages_succeeded,
  pages_failed = excluded.pages_failed,
  products_found = excluded.products_found,
  parser_version = excluded.parser_version,
  error_summary = excluded.error_summary;
"""]
    for error_record in manifest.get("errors", []):
        sql_parts.append(f"""
insert into retail_internal.scrape_errors (
  scrape_batch_id, source_url, http_status, error_type, error_message, attempt_count
) values (
  {sql_text(manifest['batch_id'], 'batch')}::uuid,
  {sql_text(error_record['source_url'], 'error_url')},
  {sql_value(error_record.get('http_status'))}::integer,
  {sql_text(error_record['error_type'], 'error_type')},
  {sql_text(error_record['error_message'], 'error_message')},
  {error_record.get('attempt_count', 1)}
)
on conflict (scrape_batch_id, source_url, error_type, attempt_count) do nothing;
""")
    candidate_count = 0
    suggestion_count = 0
    for record in records:
        sql_parts.append(raw_and_product_sql(record))
        for candidate in record["candidates"]:
            sql_parts.append(candidate_sql(record, candidate))
            candidate_count += 1
        suggestion = suggestion_sql(record)
        if suggestion:
            sql_parts.append(suggestion)
            suggestion_count += 1
    sql_parts.append("commit;")
    stats = {"products": len(records), "candidates": candidate_count, "suggestions": suggestion_count}
    return "\n".join(sql_parts), stats


def load_batch(batch_dir: Path) -> dict[str, int]:
    sql, stats = build_load_sql(batch_dir)
    Psql().execute(sql)
    return stats


def main() -> None:
    parser = argparse.ArgumentParser(description="Idempotently load normalized Lidl data into Supabase.")
    parser.add_argument("batch_dir", type=Path)
    args = parser.parse_args()
    print(json.dumps(load_batch(args.batch_dir), sort_keys=True))


if __name__ == "__main__":
    main()

from __future__ import annotations

import argparse
import html
import re
from decimal import Decimal, InvalidOperation, ROUND_HALF_UP
from pathlib import Path
from typing import Any

from scripts.retailers.lidl_ie.common import (
    from_epoch,
    load_json_config,
    normalize_product_name,
    read_jsonl,
    write_jsonl,
)


MONEY = re.compile(r"€\s*(\d+(?:[.,]\d{1,2})?)")
MULTI_BUY = re.compile(r"(?i)\b(\d+)\s+for\s+€\s*(\d+(?:[.,]\d{1,2})?)")
UNIT_PRICE = re.compile(r"(?i)(?:€\s*)?(\d+(?:[.,]\d+)?)\s*(?:/|per\s+|=\s*)(kg|l|each)\b")
PACKAGE_MULTI = re.compile(r"(?i)^\s*(\d+)\s*[x×]\s*(\d+(?:[.,]\d+)?)\s*(kg|g|l|ml)\s*$")
PACKAGE_SINGLE = re.compile(r"(?i)^\s*(\d+(?:[.,]\d+)?)\s*(kg|g|l|ml)\s*$")
PACKAGE_COUNT = re.compile(r"(?i)^\s*(\d+)\s*(?:pack|pk|pieces?|pcs?)\s*$")
PACKAGE_PRICE_BASIS = re.compile(r"(?i)^\s*price\s+per\s+(kg|l)\s*$")


def as_decimal(value: Any) -> Decimal | None:
    if value in (None, "", 0, 0.0):
        return None
    if isinstance(value, str):
        money = MONEY.search(html.unescape(value))
        if money:
            value = money.group(1)
    try:
        number = Decimal(str(value).replace(",", "."))
    except (InvalidOperation, ValueError):
        return None
    return number if number > 0 else None


def decimal_text(value: Decimal | None) -> str | None:
    if value is None:
        return None
    return format(value.quantize(Decimal("0.0001"), rounding=ROUND_HALF_UP).normalize(), "f")


def find_packaging(price: dict[str, Any]) -> tuple[str | None, str | None]:
    packaging = price.get("packaging")
    if isinstance(packaging, dict):
        package_text = packaging.get("text") or packaging.get("packagingText")
        base = packaging.get("basePrice")
        unit_text = base.get("text") if isinstance(base, dict) else None
        if not unit_text and isinstance(price.get("basePrice"), dict):
            unit_text = price["basePrice"].get("text")
        return package_text, unit_text
    base = price.get("basePrice")
    if isinstance(base, dict):
        return None, base.get("text")
    return None, None


def parse_package(text: str | None) -> dict[str, Any]:
    result = {"quantity": None, "unit": None, "count": None, "flags": []}
    if not text:
        result["flags"].append("package_missing")
        return result
    cleaned = html.unescape(text).strip().replace("ℓ", "l")
    match = PACKAGE_MULTI.fullmatch(cleaned)
    if match:
        result.update(quantity=match.group(2).replace(",", "."), unit=match.group(3).lower(), count=int(match.group(1)))
        return result
    match = PACKAGE_SINGLE.fullmatch(cleaned)
    if match:
        result.update(quantity=match.group(1).replace(",", "."), unit=match.group(2).lower(), count=1)
        return result
    match = PACKAGE_COUNT.fullmatch(cleaned)
    if match:
        result.update(quantity="1", unit="each", count=int(match.group(1)))
        return result
    match = PACKAGE_PRICE_BASIS.fullmatch(cleaned)
    if match:
        result.update(quantity="1", unit=match.group(1).lower(), count=1)
        return result
    if cleaned.casefold() == "each":
        result.update(quantity="1", unit="each", count=1)
        return result
    result["flags"].append("package_unparsed")
    return result


def parse_unit_price(text: str | None) -> tuple[str | None, str | None]:
    if not text:
        return None, None
    cleaned = html.unescape(text).replace("€", "€")
    match = UNIT_PRICE.search(cleaned)
    if not match:
        reverse = re.search(r"(?i)\b1\s*(kg|l)\s*=\s*(\d+(?:[.,]\d+)?)", cleaned)
        if reverse:
            return reverse.group(2).replace(",", "."), reverse.group(1).lower()
        return None, None
    return match.group(1).replace(",", "."), match.group(2).lower()


def computed_unit_price(
    effective: Decimal | None, quantity: str | None, unit: str | None, count: int | None
) -> tuple[str | None, str | None]:
    if effective is None or quantity is None or unit is None:
        return None, None
    amount = as_decimal(quantity)
    if amount is None:
        return None, None
    multiplier = Decimal(count or 1)
    if unit == "g":
        denominator, basis = amount * multiplier / Decimal(1000), "kg"
    elif unit == "kg":
        denominator, basis = amount * multiplier, "kg"
    elif unit == "ml":
        denominator, basis = amount * multiplier / Decimal(1000), "l"
    elif unit == "l":
        denominator, basis = amount * multiplier, "l"
    elif unit in {"each", "pack"}:
        denominator, basis = multiplier, "each"
    else:
        return None, None
    if denominator <= 0:
        return None, None
    return decimal_text(effective / denominator), basis


def discount_text(price: dict[str, Any], extra: str | None = None) -> str | None:
    discount = price.get("discount")
    values = [extra]
    if isinstance(discount, dict):
        values.extend([discount.get("discountText"), discount.get("bargainHintText")])
    return next((str(value).strip() for value in values if value and str(value).strip() not in {"BargainHint_Text"}), None)


def make_candidate(
    price: dict[str, Any], *, package_fallback: str | None, unit_fallback: str | None,
    is_lidl_plus: bool, promotion_extra: str | None, product: dict[str, Any]
) -> dict[str, Any] | None:
    current = as_decimal(price.get("price"))
    old = as_decimal(price.get("oldPrice"))
    promotion = discount_text(price, promotion_extra)
    if current is None and old is None:
        return None
    if current is None:
        current = old
        old = None
    regular = old if old and current and current <= old else current
    sale = current if old and current and current < old else None
    package_text, unit_text = find_packaging(price)
    package_text = package_text or package_fallback
    unit_text = unit_text or unit_fallback
    package = parse_package(package_text)
    unit_price, unit_price_unit = parse_unit_price(unit_text)
    effective = sale or regular
    if unit_price is None:
        unit_price, unit_price_unit = computed_unit_price(
            effective, package["quantity"], package["unit"], package["count"]
        )
    multi = MULTI_BUY.search(promotion or "")
    package_basis = PACKAGE_PRICE_BASIS.fullmatch(html.unescape(package_text or "").strip())
    if multi:
        promotion_type = "multi_buy"
        price_basis = "multi_buy"
    elif package_basis:
        promotion_type = "lidl_plus" if is_lidl_plus else ("sale" if sale else None)
        price_basis = package_basis.group(1).lower()
    elif is_lidl_plus:
        promotion_type = "lidl_plus"
        price_basis = "each" if package["unit"] == "each" else "package"
    elif sale:
        promotion_type = "sale"
        price_basis = "each" if package["unit"] == "each" else "package"
    else:
        promotion_type = None
        price_basis = "each" if package["unit"] == "each" else "package"
    flags = list(package["flags"])
    if unit_text and unit_price is None:
        flags.append("unit_price_unparsed")
    if sale and regular and sale > regular:
        flags.append("sale_above_regular")
    if (
        isinstance(product.get("storeEndDate"), (int, float))
        and isinstance(product.get("renderedTs"), (int, float))
        and product["storeEndDate"] < product["renderedTs"]
    ):
        flags.append("promotion_expired_at_observation")
    return {
        "currency": "EUR",
        "regular_price": decimal_text(regular),
        "sale_price": decimal_text(sale),
        "effective_price": decimal_text(effective),
        "price_basis": price_basis,
        "package_quantity": package["quantity"],
        "package_unit": package["unit"],
        "package_count": package["count"],
        "package_text": package_text,
        "unit_price": unit_price,
        "unit_price_unit": unit_price_unit,
        "unit_price_text_raw": unit_text,
        "promotion_type": promotion_type,
        "promotion_text": promotion,
        "is_lidl_plus": is_lidl_plus,
        "promotion_start_at": from_epoch(product.get("storeStartDate")),
        "promotion_end_at": from_epoch(product.get("storeEndDate")),
        "valid_until": from_epoch(product.get("storeEndDate")),
        "parse_flags": sorted(set(flags)),
    }


def build_candidates(product: dict[str, Any]) -> list[dict[str, Any]]:
    main_price = product.get("price") if isinstance(product.get("price"), dict) else {}
    package_text, unit_text = find_packaging(main_price)
    plus_items = product.get("lidlPlus") if isinstance(product.get("lidlPlus"), list) else []
    candidates: list[dict[str, Any]] = []
    normal = make_candidate(
        main_price, package_fallback=package_text, unit_fallback=unit_text,
        is_lidl_plus=False, promotion_extra=None, product=product,
    )
    if normal:
        candidates.append(normal)
    for plus in plus_items[:1]:
        if not isinstance(plus, dict) or not isinstance(plus.get("price"), dict):
            continue
        plus_price = plus["price"]
        plus_package, plus_unit = find_packaging(plus_price)
        plus_candidate = make_candidate(
            plus_price, package_fallback=plus_package or package_text,
            unit_fallback=plus_unit or unit_text, is_lidl_plus=True,
            promotion_extra=plus.get("highlightText") or plus.get("lidlPlusText"),
            product=product,
        )
        if plus_candidate:
            candidates.append(plus_candidate)
            plus_old_price = as_decimal(plus_price.get("oldPrice"))
            if normal is None and plus_old_price is not None:
                candidates.insert(0, {
                    **plus_candidate,
                    "sale_price": None,
                    "regular_price": decimal_text(plus_old_price),
                    "effective_price": decimal_text(plus_old_price),
                    "promotion_type": None,
                    "promotion_text": None,
                    "is_lidl_plus": False,
                    "unit_price": computed_unit_price(
                        plus_old_price,
                        plus_candidate.get("package_quantity"),
                        plus_candidate.get("package_unit"),
                        plus_candidate.get("package_count"),
                    )[0],
                })
    return candidates


def suggest_match(product_name: str) -> dict[str, Any] | None:
    config = load_json_config("matching_rules.yml")
    normalized = normalize_product_name(product_name)
    if any(term in normalized for term in config["excluded_terms"]):
        return None
    for rule in config["rules"]:
        if re.search(rule["pattern"], normalized, flags=re.IGNORECASE):
            return {
                "ingredient_name_zh": rule["ingredient_name_zh"],
                "match_type": rule["match_type"],
                "confidence": rule["confidence"],
                "match_status": "suggested",
                "match_reason": f"Deterministic rule matched /{rule['pattern']}/; human approval required.",
            }
    return None


def normalize_record(record: dict[str, Any]) -> dict[str, Any]:
    product = record["raw_payload"]
    title = str(product.get("title") or "").strip()
    brand = product.get("brand") if isinstance(product.get("brand"), dict) else {}
    keyfacts = product.get("keyfacts") if isinstance(product.get("keyfacts"), dict) else {}
    candidates = build_candidates(product)
    package_text = next((item.get("package_text") for item in candidates if item.get("package_text")), None)
    observed_at = from_epoch(product.get("renderedTs")) or record["fetched_at"]
    raw_price_text = "; ".join(
        f"{'Lidl Plus ' if item['is_lidl_plus'] else ''}€{item['effective_price']}"
        for item in candidates if item.get("effective_price")
    ) or None
    promotion_text = "; ".join(
        item["promotion_text"] for item in candidates if item.get("promotion_text")
    ) or None
    parse_flags = sorted({flag for item in candidates for flag in item["parse_flags"]})
    parse_status = "failed" if not title or not candidates else ("needs_review" if parse_flags else "parsed")
    source_url = "https://www.lidl.ie" + str(product.get("canonicalUrl")) if product.get("canonicalUrl") else record["source_url"]
    return {
        **record,
        "product_name_raw": title,
        "product_name": title,
        "product_name_normalized": normalize_product_name(title),
        "brand": brand.get("name"),
        "category": keyfacts.get("wonCategoryPrimary") or product.get("category") or record["source_category"],
        "package_text_raw": package_text,
        "price_text_raw": raw_price_text,
        "unit_price_text_raw": next((item.get("unit_price_text_raw") for item in candidates if item.get("unit_price_text_raw")), None),
        "promotion_text_raw": promotion_text,
        "validity_text_raw": " - ".join(filter(None, [from_epoch(product.get("storeStartDate")), from_epoch(product.get("storeEndDate"))])) or None,
        "observed_at": observed_at,
        "parse_status": parse_status,
        "parse_flags": parse_flags,
        "source_product_url": source_url,
        "candidates": candidates,
        "suggested_match": suggest_match(title),
    }


def normalize_file(source: Path, output: Path | None = None) -> Path:
    output = output or source.with_name("normalized_products.jsonl")
    write_jsonl(output, (normalize_record(record) for record in read_jsonl(source)))
    return output


def main() -> None:
    parser = argparse.ArgumentParser(description="Normalize parsed Lidl products and prices.")
    parser.add_argument("source", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    print(normalize_file(args.source, args.output))


if __name__ == "__main__":
    main()

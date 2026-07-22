from __future__ import annotations

import json
import re
from dataclasses import dataclass
from pathlib import Path
from typing import Any


PROJECT_ROOT = Path(__file__).resolve().parents[1]
CONFIG_DIR = PROJECT_ROOT / "config"


def load_config(name: str) -> dict[str, Any]:
    """Load JSON-compatible YAML without a third-party dependency."""
    with (CONFIG_DIR / name).open("r", encoding="utf-8") as handle:
        return json.load(handle)


def normalize_name(value: str) -> str:
    value = value.strip().lower()
    return re.sub(r"[\s·•、，,。;；:：()（）【】\[\]_-]+", "", value)


@dataclass(frozen=True)
class AliasRule:
    alias: str
    canonical: str
    confidence: float
    needs_review: bool


class Normalizer:
    def __init__(self) -> None:
        alias_config = load_config("ingredient_aliases.yml")
        self.alias_rules = [AliasRule(**item) for item in alias_config["aliases"]]
        self.alias_by_normalized = {
            normalize_name(rule.alias): rule for rule in self.alias_rules
        }
        self.protected_groups = [
            {normalize_name(item) for item in group}
            for group in alias_config["protected_distinctions"]
        ]
        self.units = load_config("unit_mappings.yml")["units"]
        self.basic = {
            normalize_name(item)
            for item in load_config("basic_seasonings.yml")["basic_seasonings"]
        }
        categories = load_config("seasoning_categories.yml")
        self.category_names = {
            category: {normalize_name(item) for item in names}
            for category, names in categories.items()
        }
        quantity = load_config("quantity_patterns.yml")
        self.uncertain_terms = tuple(quantity["uncertain_terms"])
        self.exact_quantity = re.compile(quantity["exact_pattern"])
        self.range_quantity = re.compile(quantity["range_pattern"])

    def canonicalize_ingredient(self, value: str) -> tuple[str, str, AliasRule | None]:
        cleaned = clean_ingredient_name(value)
        normalized = normalize_name(cleaned)
        rule = self.alias_by_normalized.get(normalized)
        if rule:
            return rule.canonical, normalize_name(rule.canonical), rule
        return cleaned, normalized, None

    def classify_ingredient(self, name: str) -> str:
        normalized = normalize_name(name)
        for category in ("oil", "sauce", "seasoning", "optional_garnish"):
            if normalized in self.category_names[category]:
                return category
        if name.endswith("酱") or name.endswith("醋"):
            return "sauce"
        if name.endswith("油") and name != "酱油":
            return "oil"
        if name.endswith("盐"):
            return "seasoning"
        if re.search(r"猪|牛|羊|鸡|鸭|鹅|鱼|虾|蟹|肉|蛋|排骨|肥肠|蛤|贝", name):
            return "protein"
        if re.search(r"米|面|粉|饭|馒头|饼|年糕", name):
            return "staple"
        if re.search(r"菜|椒|瓜|豆|笋|菇|茄|葱|姜|蒜|藕|芹|萝卜|番茄|土豆", name):
            return "vegetable"
        return "other"

    def is_basic_seasoning(self, name: str) -> bool:
        return normalize_name(name) in self.basic

    def parse_quantity(self, text: str) -> dict[str, Any]:
        result: dict[str, Any] = {
            "quantity_value": None,
            "quantity_min": None,
            "quantity_max": None,
            "unit": None,
            "quantity_text": text.strip() or None,
            "needs_review": False,
        }
        if not text.strip():
            result["needs_review"] = True
            return result
        if any(term in text for term in self.uncertain_terms) or "*" in text or "/" in text:
            result["needs_review"] = True
            return result
        range_match = self.range_quantity.search(text)
        if range_match:
            result["quantity_min"] = float(range_match.group(1))
            result["quantity_max"] = float(range_match.group(2))
            result["unit"] = self.units[range_match.group(3)]
            return result
        exact_matches = list(self.exact_quantity.finditer(text))
        if len(exact_matches) == 1:
            match = exact_matches[0]
            result["quantity_value"] = float(match.group(1))
            result["unit"] = self.units[match.group(2)]
            return result
        result["needs_review"] = True
        return result


def clean_ingredient_name(value: str) -> str:
    value = value.strip().strip("`*_#- ")
    value = re.sub(r"^(主料|辅料|调料|原料)\s*[：:]\s*", "", value)
    value = re.sub(r"的用量$", "", value)
    value = re.sub(r"（.*?）|\(.*?\)", "", value)
    value = re.sub(r"\s*(可选|适量|少许|若干)$", "", value)
    return value.strip(" ：:，,。.;；")

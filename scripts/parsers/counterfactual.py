from __future__ import annotations

import argparse
import hashlib
import json
import pickle
import pickletools
import re
from pathlib import Path
from typing import Any

from scripts.normalization import Normalizer, normalize_name


BLOCKED_PICKLE_OPS = {
    "GLOBAL", "STACK_GLOBAL", "REDUCE", "BUILD", "OBJ", "INST",
    "NEWOBJ", "NEWOBJ_EX", "EXT1", "EXT2", "EXT4", "PERSID", "BINPERSID",
}
NUMBERED_STEP_RE = re.compile(r"(?<![0-9])(?:步骤\s*)?[0-9]+\s*[、.．)]\s*")


def load_data_only_pickle(path: Path) -> Any:
    """Reject constructors and globals before loading the upstream data-only pickle."""
    payload = path.read_bytes()
    blocked = [
        (opcode.name, argument, position)
        for opcode, argument, position in pickletools.genops(payload)
        if opcode.name in BLOCKED_PICKLE_OPS
    ]
    if blocked:
        raise ValueError(f"unsafe pickle opcodes found: {blocked[:5]}")
    return pickle.loads(payload)  # noqa: S301 - validated as data-only above


def find_ingredients(text: str, vocabulary: set[str], normalizer: Normalizer) -> list[dict[str, Any]]:
    single_allowed = {"盐", "糖", "油", "醋", "水", "葱", "姜", "蒜", "蛋", "鸡", "鱼", "虾"}
    candidates = {
        item.strip() for item in vocabulary
        if item.strip()
        and (len(item.strip()) >= 2 or item.strip() in single_allowed)
        and item.strip() in text
    }
    # Keep the most specific explicit term when one match is wholly contained in another.
    selected = sorted(candidates, key=lambda item: (-len(item), item))
    selected = [
        item for index, item in enumerate(selected)
        if not any(item in other for other in selected[:index])
    ]
    output = []
    seen: set[str] = set()
    for original in selected:
        canonical, normalized, alias_rule = normalizer.canonicalize_ingredient(original)
        if not normalized or normalized in seen:
            continue
        seen.add(normalized)
        ingredient_type = normalizer.classify_ingredient(canonical)
        if ingredient_type in {"seasoning", "oil"}:
            role, importance = "seasoning", 1
        elif ingredient_type == "sauce":
            role, importance = "seasoning", 2
        elif ingredient_type in {"protein", "vegetable", "staple"}:
            role, importance = "core", 3
        else:
            role, importance = "supporting", 2
        sentence = next(
            (part.strip() for part in re.split(r"[。！？；;]", text) if original in part),
            original,
        )
        output.append({
            "name_zh": canonical,
            "name_normalized": normalized,
            "name_en": None,
            "ingredient_type": ingredient_type,
            "category": None,
            "is_basic_seasoning": normalizer.is_basic_seasoning(canonical),
            "europe_availability": None,
            "ingredient_needs_review": True,
            "quantity_value": None,
            "quantity_min": None,
            "quantity_max": None,
            "unit": None,
            "quantity_text": original,
            "ingredient_role": role,
            "importance_level": importance,
            "is_required": True,
            "is_optional": False,
            "preparation_note": None,
            "source_text": sentence,
            "needs_review": True,
            "alias_rule": (
                {
                    "alias_name": alias_rule.alias,
                    "alias_normalized": normalize_name(alias_rule.alias),
                    "canonical_name": alias_rule.canonical,
                    "confidence": alias_rule.confidence,
                    "needs_review": alias_rule.needs_review,
                }
                if alias_rule else None
            ),
        })
    return output


def split_numbered_steps(text: str, ingredients: list[dict[str, Any]]) -> list[dict[str, Any]]:
    matches = list(NUMBERED_STEP_RE.finditer(text))
    if len(matches) < 2:
        return []
    steps = []
    for index, match in enumerate(matches):
        end = matches[index + 1].start() if index + 1 < len(matches) else len(text)
        instruction = text[match.end():end].strip(" ，,。.;；")
        if not instruction:
            continue
        links = []
        for ingredient in ingredients:
            explicit = ingredient["quantity_text"]
            if explicit and explicit in instruction:
                links.append({
                    "ingredient_name_normalized": ingredient["name_normalized"],
                    "usage_note": explicit,
                    "confidence": 1.0,
                    "needs_review": False,
                })
        steps.append({
            "step_number": len(steps) + 1,
            "instruction": instruction,
            "estimated_time_minutes": None,
            "heat_level": next(
                (value for value in ("大火", "中大火", "中火", "中小火", "小火") if value in instruction),
                None,
            ),
            "source_text": instruction,
            "needs_review": True,
            "ingredients": links,
        })
    return steps


def parse_base_sample(source_root: Path, limit: int) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    glossary = load_data_only_pickle(source_root / "data" / "glossary_dict.pkl")
    if not isinstance(glossary, list) or len(glossary) != 3 or not isinstance(glossary[0], dict):
        raise ValueError("unexpected glossary structure")
    vocabulary = set(glossary[0])
    normalizer = Normalizer()
    imported: list[dict[str, Any]] = []
    quarantine: list[dict[str, Any]] = []
    lines = (source_root / "data" / "base_recipes.txt").read_text(encoding="utf-8").splitlines()
    groups: dict[str, list[tuple[int, str]]] = {}
    for line_number, raw in enumerate(lines, start=1):
        dish_name = raw.split("\t", 1)[0].strip()
        groups.setdefault(dish_name, []).append((line_number, raw))
    if limit >= len(groups):
        sampled = [records[len(records) // 2] for records in list(groups.values())[:limit]]
    else:
        stride = max(1, len(lines) // limit)
        sampled = [(index + 1, lines[index]) for index in range(0, len(lines), stride)][:limit]
    for line_number, raw in sampled:
        parts = raw.split("\t", 2)
        record_id = f"base_recipes.txt:{line_number}"
        if len(parts) != 3:
            quarantine.append({
                "source_record_id": record_id,
                "raw_source_text": raw,
                "reason": "expected three tab-separated fields",
            })
            continue
        base_dish, target_dish, recipe_text = (part.strip() for part in parts)
        ingredients = find_ingredients(recipe_text, vocabulary, normalizer)
        steps = split_numbered_steps(recipe_text, ingredients)
        reasons = []
        if not base_dish or not target_dish:
            reasons.append("empty dish name")
        if len(ingredients) < 2:
            reasons.append("fewer than two explicit glossary ingredients")
        if len(steps) < 2:
            reasons.append("recipe has fewer than two explicit numbered steps")
        base = {
            "name_zh": base_dish,
            "name_normalized": normalize_name(base_dish),
            "category": "research_supplement",
            "description": None,
            "difficulty_level": None,
            "prep_time_minutes": None,
            "cook_time_minutes": None,
            "total_time_minutes": None,
            "servings": None,
            "source_file": "data/base_recipes.txt",
            "source_record_id": record_id,
            "source_content_hash": hashlib.sha256(raw.encode("utf-8")).hexdigest(),
            "raw_source_text": raw,
            "needs_review": True,
            "ingredients": ingredients,
            "ingredient_aliases": [
                item["alias_rule"] for item in ingredients if item["alias_rule"]
            ],
            "recipe_aliases": [],
            "steps": steps,
            "tools": [],
            "counterfactual_target_dish": target_dish,
            "parser_warnings": reasons,
        }
        for ingredient in base["ingredients"]:
            ingredient.pop("alias_rule", None)
        if reasons:
            quarantine.append({**base, "reason": "; ".join(reasons)})
        else:
            imported.append(base)
    return imported, quarantine


def parse_relationship_files(source_root: Path) -> dict[str, list[dict[str, Any]]]:
    normalizer = Normalizer()
    changes = (source_root / "data" / "changing_ingres.txt").read_text(encoding="utf-8").splitlines()
    pairs = (source_root / "data" / "dish_pairs.txt").read_text(encoding="utf-8").splitlines()
    substitutions = []
    change_records = []
    for line_number, raw in enumerate(changes, start=1):
        values = raw.split()
        original = values[0] if len(values) == 2 else None
        substitute = values[-1] if values else None
        change_records.append({
            "source_record_id": f"transformation:{line_number}",
            "original_ingredient": original,
            "changed_ingredient": substitute,
            "raw_change_text": raw,
        })
        if original and substitute:
            original_name, original_normalized, _ = normalizer.canonicalize_ingredient(original)
            substitute_name, substitute_normalized, _ = normalizer.canonicalize_ingredient(substitute)
            substitutions.append({
                "source_file": "data/changing_ingres.txt",
                "source_record_id": f"changing_ingres.txt:{line_number}",
                "original_name": original_name,
                "original_normalized": original_normalized,
                "substitute_name": substitute_name,
                "substitute_normalized": substitute_normalized,
                "substitution_type": "counterfactual_replacement",
                "confidence": 1.0,
                "notes": raw,
                "needs_review": True,
            })
    dish_pairs = []
    for line_number, raw in enumerate(pairs, start=1):
        values = raw.split(maxsplit=1)
        dish_pairs.append({
            "source_file": "data/dish_pairs.txt",
            "source_record_id": f"dish_pairs.txt:{line_number}",
            "base_dish": values[0] if values else None,
            "target_dish": values[1] if len(values) == 2 else None,
            "raw_source_text": raw,
            "needs_review": len(values) != 2,
        })
    transformations = []
    for index in range(max(len(change_records), len(dish_pairs))):
        change = change_records[index] if index < len(change_records) else {}
        pair = dish_pairs[index] if index < len(dish_pairs) else {}
        transformations.append({
            "source_file": "data/dish_pairs.txt + data/changing_ingres.txt",
            "source_record_id": f"transformation:{index + 1}",
            "base_dish": pair.get("base_dish"),
            "target_dish": pair.get("target_dish"),
            "original_ingredient": change.get("original_ingredient"),
            "changed_ingredient": change.get("changed_ingredient"),
            "raw_source_text": json.dumps({
                "dish_pair": pair.get("raw_source_text"),
                "ingredient_change": change.get("raw_change_text"),
            }, ensure_ascii=False),
            "needs_review": bool(
                pair.get("needs_review")
                or not change.get("original_ingredient")
                or not change.get("changed_ingredient")
            ),
        })
    return {
        "substitutions": substitutions,
        "dish_pairs": dish_pairs,
        "transformations": transformations,
    }


def write_jsonl(path: Path, records: list[dict[str, Any]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8") as handle:
        for record in records:
            handle.write(json.dumps(record, ensure_ascii=False) + "\n")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("source_root", type=Path)
    parser.add_argument("output_dir", type=Path)
    parser.add_argument("--limit", type=int, default=50)
    args = parser.parse_args()
    imported, quarantine = parse_base_sample(args.source_root, args.limit)
    relationships = parse_relationship_files(args.source_root)
    write_jsonl(args.output_dir / "counterfactual_recipes.jsonl", imported)
    write_jsonl(args.output_dir / "counterfactual_quarantine.jsonl", quarantine)
    write_jsonl(args.output_dir / "counterfactual_substitutions.jsonl", relationships["substitutions"])
    write_jsonl(args.output_dir / "counterfactual_dish_pairs.jsonl", relationships["dish_pairs"])
    write_jsonl(args.output_dir / "counterfactual_transformations.jsonl", relationships["transformations"])
    print(json.dumps({
        "sampled": args.limit,
        "quality_passed": len(imported),
        "quarantined": len(quarantine),
        "substitutions": len(relationships["substitutions"]),
        "dish_pairs": len(relationships["dish_pairs"]),
        "transformations": len(relationships["transformations"]),
    }, ensure_ascii=False))


if __name__ == "__main__":
    main()

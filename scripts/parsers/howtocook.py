from __future__ import annotations

import argparse
import hashlib
import json
import re
from pathlib import Path
from typing import Any

from scripts.normalization import Normalizer, clean_ingredient_name, load_config, normalize_name


SECTION_RE = re.compile(r"^##\s+(.+?)\s*$", re.MULTILINE)
STEP_RE = re.compile(r"^\s*\d+[.、]\s*(.+?)\s*$")
BULLET_RE = re.compile(r"^\s*[-*+]\s+(.+?)\s*$")
TITLE_RE = re.compile(r"^#\s+(.+?)(?:的做法)?\s*$", re.MULTILINE)


def section_text(markdown: str, heading: str) -> str:
    matches = list(SECTION_RE.finditer(markdown))
    for index, match in enumerate(matches):
        if match.group(1).strip() == heading:
            start = match.end()
            end = matches[index + 1].start() if index + 1 < len(matches) else len(markdown)
            return markdown[start:end].strip()
    return ""


def parse_description(markdown: str) -> str | None:
    title = TITLE_RE.search(markdown)
    if not title:
        return None
    tail = markdown[title.end():]
    boundary = re.search(r"^(?:预估烹饪难度|##\s)", tail, re.MULTILINE)
    text = tail[: boundary.start() if boundary else len(tail)]
    paragraphs = [
        re.sub(r"!\[[^]]*]\([^)]*\)", "", item).strip()
        for item in re.split(r"\n\s*\n", text)
    ]
    return next((item for item in paragraphs if item), None)


def parse_total_time(description: str | None) -> int | None:
    if not description:
        return None
    hour = re.search(r"(?:约|大约|需要|耗时|全程)?\s*([0-9]+(?:\.[0-9]+)?)\s*(?:个)?小时", description)
    minute = re.search(r"(?:约|大约|需要|耗时|全程)?\s*([0-9]+)\s*分钟", description)
    if hour:
        return round(float(hour.group(1)) * 60)
    if minute:
        return int(minute.group(1))
    return None


def extract_required_items(text: str, stopwords: dict[str, Any]) -> list[dict[str, Any]]:
    items: list[dict[str, Any]] = []
    invalid = set(stopwords["invalid_ingredient_terms"])
    tools = set(stopwords["known_tools"])
    for line in text.splitlines():
        bullet = BULLET_RE.match(line)
        if not bullet:
            continue
        raw = bullet.group(1).strip()
        if raw.startswith(("注", "注意")):
            continue
        explicit = re.findall(r"`([^`]+)`", raw)
        if explicit:
            names = explicit
        elif re.match(r"^(主料|辅料|调料)[：:]", raw):
            payload = re.split(r"[：:]", raw, maxsplit=1)[1]
            names = re.split(r"[、，,]", payload)
        else:
            names = re.split(r"[、，,]", re.split(r"[（(：:]", raw, maxsplit=1)[0])
        for value in names:
            name = clean_ingredient_name(value)
            if not name or name in invalid or len(name) > 20:
                continue
            optional = bool(re.search(
                rf"`?{re.escape(value.strip('` '))}`?\s*[（(]可选[）)]", raw
            ))
            tool_match = (
                any(tool in name for tool in tools)
                and not re.search(r"二锅头|锅巴|火锅|刀豆|豌豆|碗豆", name)
            )
            kind = "tool" if tool_match or name.endswith("刀") else "ingredient"
            items.append({
                "name": name,
                "source_text": raw,
                "is_optional": optional,
                "kind": kind,
            })
    return items


def calculation_lines(text: str) -> list[tuple[str, str]]:
    output: list[tuple[str, str]] = []
    for line in text.splitlines():
        bullet = BULLET_RE.match(line)
        if not bullet:
            continue
        raw = bullet.group(1).strip()
        raw = re.sub(r"^[`*]+|[`*]+$", "", raw)
        parts = re.split(r"\s*(?:=|：|:)\s*|\s+的用量为\s+", raw, maxsplit=1)
        if len(parts) == 1:
            match = re.match(r"^(.{1,20}?)\s+([0-9].*)$", raw)
            if not match:
                continue
            parts = [match.group(1), match.group(2)]
        name = clean_ingredient_name(parts[0])
        if name:
            output.append((name, raw))
    return output


def parse_steps(text: str, alternative_headings: set[str]) -> tuple[list[dict[str, Any]], bool]:
    steps: list[dict[str, Any]] = []
    skipped_alternative = False
    current: dict[str, Any] | None = None
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith("### "):
            heading = stripped[4:].strip()
            is_version = heading in alternative_headings or bool(re.search(r"版本|做法", heading))
            if is_version and (steps or current):
                skipped_alternative = True
                break
            continue
        match = STEP_RE.match(line)
        if match:
            if current:
                steps.append(current)
            instruction = match.group(1).strip()
            current = {
                "step_number": len(steps) + 1,
                "instruction": instruction,
                "source_text": stripped,
                "estimated_time_minutes": extract_step_minutes(instruction),
                "heat_level": extract_heat(instruction),
                "needs_review": False,
            }
        elif current and BULLET_RE.match(line):
            note = BULLET_RE.match(line).group(1).strip()  # type: ignore[union-attr]
            current["instruction"] += "；" + note
            current["source_text"] += "\n" + stripped
    if current:
        steps.append(current)
    return steps, skipped_alternative


def extract_step_minutes(text: str) -> int | None:
    matches = [int(value) for value in re.findall(r"([0-9]+)\s*分钟", text)]
    return sum(matches) if matches else None


def extract_heat(text: str) -> str | None:
    for value in ("大火", "中大火", "中火", "中小火", "小火"):
        if value in text:
            return value
    return None


def parse_recipe(path: Path, source_root: Path, normalizer: Normalizer) -> dict[str, Any]:
    markdown = path.read_text(encoding="utf-8")
    title = TITLE_RE.search(markdown)
    if not title:
        raise ValueError("missing H1 recipe title")
    name = title.group(1).strip()
    source_file = path.relative_to(source_root).as_posix()
    stopwords = load_config("stopwords.yml")
    required = extract_required_items(section_text(markdown, "必备原料和工具"), stopwords)
    calculations = calculation_lines(section_text(markdown, "计算"))
    calc_by_name = {normalize_name(name): raw for name, raw in calculations}
    ingredients: list[dict[str, Any]] = []
    tools: list[dict[str, Any]] = []
    seen: set[str] = set()
    alias_records: list[dict[str, Any]] = []
    for item in required:
        if item["kind"] == "tool":
            tools.append({
                "tool_name": item["name"],
                "is_required": not item["is_optional"],
                "source_text": item["source_text"],
                "needs_review": False,
            })
            continue
        canonical, normalized, alias_rule = normalizer.canonicalize_ingredient(item["name"])
        if not normalized or normalized in seen:
            continue
        seen.add(normalized)
        if alias_rule:
            alias_records.append({
                "alias_name": alias_rule.alias,
                "alias_normalized": normalize_name(alias_rule.alias),
                "canonical_name": alias_rule.canonical,
                "confidence": alias_rule.confidence,
                "needs_review": alias_rule.needs_review,
            })
        calc_text = (
            calc_by_name.get(normalize_name(item["name"]))
            or calc_by_name.get(normalized)
        )
        quantity = normalizer.parse_quantity(calc_text or item["source_text"])
        ingredient_type = normalizer.classify_ingredient(canonical)
        optional = item["is_optional"] or bool(calc_text and re.search(r"(?:^|\D)0\s*[-~～至]", calc_text))
        if optional:
            role, importance = "garnish", 0
        elif ingredient_type in {"seasoning", "oil"}:
            role, importance = "seasoning", 1
        elif ingredient_type == "sauce":
            role, importance = "seasoning", 2
        elif ingredient_type in {"protein", "vegetable", "staple"}:
            role, importance = "core", 3
        else:
            role, importance = "supporting", 2
        ingredients.append({
            "name_zh": canonical,
            "name_normalized": normalized,
            "name_en": None,
            "ingredient_type": ingredient_type,
            "category": None,
            "is_basic_seasoning": normalizer.is_basic_seasoning(canonical),
            "europe_availability": None,
            "ingredient_needs_review": ingredient_type == "other",
            **quantity,
            "ingredient_role": role,
            "importance_level": importance,
            "is_required": not optional,
            "is_optional": optional,
            "preparation_note": None,
            "source_text": calc_text or item["source_text"],
        })
    steps, skipped_alternative = parse_steps(
        section_text(markdown, "操作"), set(stopwords["alternative_headings"])
    )
    for step in steps:
        links = []
        for ingredient in ingredients:
            candidates = {ingredient["name_zh"]}
            candidates.update(
                record["alias_name"] for record in alias_records
                if record["canonical_name"] == ingredient["name_zh"]
            )
            matched = next((value for value in candidates if value in step["source_text"]), None)
            if matched:
                links.append({
                    "ingredient_name_normalized": ingredient["name_normalized"],
                    "usage_note": matched,
                    "confidence": 1.0,
                    "needs_review": False,
                })
        step["ingredients"] = links
    difficulty = re.search(r"预估烹饪难度[：:]\s*([★☆]+)", markdown)
    description = parse_description(markdown)
    needs_review = (
        not ingredients
        or not steps
        or skipped_alternative
        or any(item["needs_review"] for item in ingredients)
    )
    recipe_alias_config = load_config("recipe_aliases.yml")["aliases"]
    recipe_aliases = [
        {
            "alias_name": item["alias"],
            "alias_normalized": normalize_name(item["alias"]),
            "confidence": item["confidence"],
            "needs_review": item["needs_review"],
        }
        for item in recipe_alias_config
        if normalize_name(item["canonical"]) == normalize_name(name)
    ]
    return {
        "name_zh": name,
        "name_normalized": normalize_name(name),
        "category": source_file.split("/")[1] if "/" in source_file else None,
        "description": description,
        "difficulty_level": difficulty.group(1).count("★") if difficulty else None,
        "prep_time_minutes": None,
        "cook_time_minutes": None,
        "total_time_minutes": parse_total_time(description),
        "servings": None,
        "source_file": source_file,
        "source_record_id": source_file,
        "source_content_hash": hashlib.sha256(markdown.encode("utf-8")).hexdigest(),
        "raw_source_text": markdown,
        "needs_review": needs_review,
        "ingredients": ingredients,
        "ingredient_aliases": alias_records,
        "recipe_aliases": recipe_aliases,
        "steps": steps,
        "tools": tools,
        "parser_warnings": ["alternative steps skipped"] if skipped_alternative else [],
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("source_root", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("--limit", type=int)
    parser.add_argument("--paths-file", type=Path)
    args = parser.parse_args()
    paths = sorted(args.source_root.glob("dishes/**/*.md"))
    if args.paths_file:
        wanted = {
            line.strip() for line in args.paths_file.read_text(encoding="utf-8").splitlines()
            if line.strip()
        }
        paths = [path for path in paths if path.relative_to(args.source_root).as_posix() in wanted]
    if args.limit:
        paths = paths[: args.limit]
    normalizer = Normalizer()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    with args.output.open("w", encoding="utf-8") as handle:
        for path in paths:
            try:
                record = parse_recipe(path, args.source_root, normalizer)
            except Exception as exc:
                record = {
                    "source_file": path.relative_to(args.source_root).as_posix(),
                    "error": str(exc),
                    "needs_review": True,
                }
            handle.write(json.dumps(record, ensure_ascii=False) + "\n")


if __name__ == "__main__":
    main()

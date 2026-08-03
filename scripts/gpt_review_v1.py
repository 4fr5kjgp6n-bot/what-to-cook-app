from __future__ import annotations

import argparse
import copy
import glob
import hashlib
import json
import re
from collections import Counter
from pathlib import Path
from typing import Any

from scripts.normalization import Normalizer, normalize_name


PROJECT_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_CONFIG = PROJECT_ROOT / "config" / "gpt_review_v1.json"

UNIT_MAP = {
    "克": "g", "g": "g", "G": "g", "千克": "kg", "公斤": "kg", "kg": "kg",
    "毫升": "ml", "ml": "ml", "mL": "ml", "升": "l", "L": "l",
    "个": "个", "只": "只", "颗": "颗", "棵": "棵", "片": "片", "块": "块",
    "根": "根", "把": "把", "勺": "勺", "汤匙": "汤匙", "茶匙": "茶匙",
    "斤": "斤", "瓣": "瓣", "杯": "杯", "碗": "碗", "袋": "袋", "包": "包",
    "盒": "盒", "罐": "罐", "瓶": "瓶", "朵": "朵", "枚": "枚", "段": "段",
    "圈": "圈", "粒": "粒", "株": "株", "张": "张", "份": "份", "滴": "滴",
}
UNIT_PATTERN = "|".join(sorted((re.escape(x) for x in UNIT_MAP), key=len, reverse=True))
EXACT_QUANTITY_RE = re.compile(
    rf"(?<![0-9.])([0-9]+(?:\.[0-9]+)?)\s*({UNIT_PATTERN})(?![0-9])", re.I
)
RANGE_QUANTITY_RE = re.compile(
    rf"(?<![0-9.])([0-9]+(?:\.[0-9]+)?)\s*[-~～至]\s*"
    rf"([0-9]+(?:\.[0-9]+)?)\s*({UNIT_PATTERN})(?![0-9])", re.I
)
FACTOR_QUANTITY_RE = re.compile(
    rf"(?:份数\s*[*×]\s*|)([0-9]+(?:\.[0-9]+)?)\s*({UNIT_PATTERN})\s*(?:[*×]\s*份数|)",
    re.I,
)
FRACTION_QUANTITY_RE = re.compile(rf"(?<!\d)(\d+)\s*/\s*(\d+)\s*({UNIT_PATTERN})", re.I)

SEASONING_NAMES = {
    "盐", "食盐", "食用盐", "糖", "白糖", "白砂糖", "冰糖", "味精", "鸡精",
    "胡椒", "胡椒粉", "黑胡椒", "黑胡椒粉", "白胡椒粉", "花椒", "青花椒",
    "八角", "大料", "桂皮", "香叶", "丁香", "小茴香", "五香粉", "十三香",
    "淀粉", "生粉", "孜然", "孜然粉", "辣椒粉", "陈皮", "白芷", "甘草",
}
GARNISH_NAMES = {"葱花", "香菜", "白芝麻", "熟白芝麻", "芝麻", "薄荷叶"}
PROTEIN_RE = re.compile(r"猪|牛|羊|鸡|鸭|鹅|鱼|虾|蟹|肉|蛋|排骨|肥肠|蛤|贝|鱿鱼|章鱼|培根|火腿")
STAPLE_RE = re.compile(r"米|面|粉|饭|馒头|饼|年糕|燕麦|面包|粉丝|粉条|意大利面|螺蛳粉")
VEGETABLE_RE = re.compile(r"菜|椒|瓜|豆|笋|菇|茄|葱|姜|蒜|藕|芹|萝卜|番茄|土豆|玉米|芋|薯|韭|木耳|海带")
OPTIONAL_RE = re.compile(r"可选|可不放|可以不放|按喜好|装饰")
HEAT_LEVELS = ("大火", "中大火", "中火", "中小火", "小火")
FOOD_ANCHORS = tuple(sorted({
    "金枪鱼", "鸡肝", "田螺", "牛油果", "五花肉", "红烧肉", "牛肉", "羊排",
    "鸡翅", "鸡腿", "鸡肉", "猪肉", "虾仁", "大虾", "排骨", "鱼", "虾", "蟹",
    "番茄", "西红柿", "土豆", "茄子", "芹菜", "白菜", "豆腐", "玉米", "萝卜",
    "黄瓜", "青椒", "辣椒", "辣子", "蘑菇", "香菇", "蒜", "葱", "姜",
    "米饭", "大米", "玉米饭", "荞麦面", "热干面", "意大利面", "面", "粉", "馒头",
    "烧卖", "馅饼", "司康", "吐司", "饼", "蛋", "冰粉", "酸梅", "豆浆",
    "奶茶", "咖啡", "柠檬", "青柠", "薄荷", "朗姆酒", "金酒", "伏特加",
}, key=len, reverse=True))
BULLET_RE = re.compile(r"^\s*[-*+]\s+(.+?)\s*$")


def load_rules(path: Path = DEFAULT_CONFIG) -> dict[str, Any]:
    return json.loads(path.read_text(encoding="utf-8"))


def load_snapshot(pattern: str) -> list[dict[str, Any]]:
    records: list[dict[str, Any]] = []
    for path in sorted(glob.glob(pattern)):
        records.extend(json.loads(Path(path).read_text(encoding="utf-8")))
    ids = [item["source_recipe_id"] for item in records]
    if not records:
        raise ValueError(f"no snapshot records matched {pattern!r}")
    if len(ids) != len(set(ids)):
        raise ValueError("source snapshot contains duplicate recipe UUIDs")
    return records


def snapshot_sha256(records: list[dict[str, Any]]) -> str:
    payload = json.dumps(records, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def cleaned_ingredient_name(value: str) -> str:
    value = value.strip().strip("`*_#- []【】")
    leading = re.match(rf"^[0-9]+(?:\.[0-9]+)?\s*(?:{UNIT_PATTERN})\s*(?:的)?\s*(.+)$", value, re.I)
    if leading:
        value = leading.group(1).strip()
    colon = re.match(r"^([^：:]{1,20})\s*[：:]\s*(.+)$", value)
    if colon and colon.group(1) not in {"必备", "可选", "主料", "辅料", "调料", "原料"}:
        value = colon.group(1).strip()
    value = re.sub(r"^\d+(?:\.\d+)?\s*(?:个|袋|包|盒|瓶|罐|杯)\s*", "", value)
    value = re.sub(r"^网购", "", value)
    value = re.sub(r"^(?:也可以是|可使用|建议使用)", "", value)
    parenthetical = re.match(r"^([^（(]{1,30})[（(]([^）)]*)", value)
    if parenthetical and re.search(r"[0-9一二三四五六七八九十半两]|可选|约|根据|推荐|喜欢|最佳|比如|不放", parenthetical.group(2)):
        value = parenthetical.group(1).strip()
    value = re.sub(
        rf"\s+[0-9]+(?:\.[0-9]+)?\s*(?:{UNIT_PATTERN})(?:\s*[（(].*?[）)])?\s*$",
        "",
        value,
        flags=re.I,
    )
    value = re.sub(r"\s+[0-9]+(?:\.[0-9]+)?(?:\s*[-~～至/]\s*[0-9]*)?.*$", "", value)
    value = re.sub(r"\s*[一二两三四五六七八九十半]+\s*(?:个|只|颗|片|袋|包|盒|杯|碗|瓣|根|瓶|斤|块)\s*$", "", value)
    value = re.sub(r"(?:手指头大小|拇指块)$", "", value)
    return value.strip(" ：:，,。.;；")


def invalid_ingredient_name(value: str, rules: dict[str, Any]) -> bool:
    if value in rules["invalid_ingredient_names"] or not value or len(value) > 24:
        return True
    if re.fullmatch(r"[0-9.]+", value):
        return True
    return bool(re.search(
        r"可以搜索|教程用的是|没这个方便|JD|打折|同样是因为|洗起来|底下更容易|"
        r"一般一个人|个人经验|个人选择|原则|万物皆可|根据|作为|注意|需要烤箱|"
        r"时间\s*[A-Za-z0-9]|成年人|一顿|价格|不推荐使用|方便成熟|人多可以|依次累加|^开始",
        value,
    ))


def tool_names(value: str, rules: dict[str, Any]) -> list[str]:
    normalized = value.strip()
    if any(food in normalized for food in rules["protected_food_names"]):
        return []
    output: list[str] = []
    for needle, canonical in rules["tool_patterns"]:
        if needle in normalized and needle in {"锅", "碗", "盆"} and output:
            break
        if needle in normalized and canonical not in output:
            output.append(canonical)
            if needle == "锅" and len(output) > 1:
                output.pop()
            if needle in {"碗", "杯子", "盆", "锅"}:
                break
    return output


def classify_ingredient(name: str, normalizer: Normalizer) -> str:
    if name in GARNISH_NAMES:
        return "optional_garnish"
    if name in SEASONING_NAMES or name.endswith(("香料", "椒粉")):
        return "seasoning"
    if name.endswith(("黄油", "奶油", "奶酪", "芝士")):
        return "other"
    if name.endswith("油") and name not in {"酱油", "蚝油", "奶油", "黄油"}:
        return "oil"
    if name in {"酱油", "生抽", "老抽", "蚝油", "料酒", "醋", "陈醋", "香醋"} or name.endswith(("酱", "醋")):
        return "sauce"
    if PROTEIN_RE.search(name):
        return "protein"
    if STAPLE_RE.search(name):
        return "staple"
    if VEGETABLE_RE.search(name):
        return "vegetable"
    return normalizer.classify_ingredient(name)


def markdown_section(markdown: str, heading: str) -> str:
    matches = list(re.finditer(r"^##\s+(.+?)\s*$", markdown, re.MULTILINE))
    for index, match in enumerate(matches):
        if match.group(1).strip() == heading:
            end = matches[index + 1].start() if index + 1 < len(matches) else len(markdown)
            return markdown[match.end():end].strip()
    return ""


def raw_candidate_names(line: str, calculation: bool) -> list[tuple[str, bool]]:
    raw = re.sub(r"\[([^]]+)]\([^)]*\)", r"\1", line)
    raw = re.sub(r"[`*_#]", "", raw).strip()
    if re.match(r"^(?:注|注意|原则|如果|根据|推荐|作为|单人|一份|每份|中断|米粥|油的质量)", raw):
        return []
    optional = bool(OPTIONAL_RE.search(raw)) or raw.startswith("可选")
    label_match = re.match(r"^(必备|可选|主食材|副食材|主料|辅料|调料|调味料|原料|炒料|蘸料|香料包)\s*[：:]\s*(.+)$", raw)
    if label_match:
        raw = label_match.group(2).strip()
        if label_match.group(1) in {"调料", "调味料", "原料", "炒料", "蘸料", "香料包"}:
            parts = re.split(r"[、，,]", raw)
            output: list[tuple[str, bool]] = []
            for part in parts:
                output.extend(raw_candidate_names(part, calculation=False))
            return [(name, optional or is_optional) for name, is_optional in output]
        output = raw_candidate_names(raw, calculation=False)
        return [(name, optional or is_optional) for name, is_optional in output]
    if calculation:
        people_amount = re.match(r"^(.{1,12}?)[一二三四五六七八九十]+到[一二三四五六七八九十]+个人的量", raw)
        if people_amount:
            raw = people_amount.group(1)
        leading = re.match(rf"^[0-9]+(?:\.[0-9]+)?\s*(?:{UNIT_PATTERN})\s*(?:的)?\s*(.+)$", raw, re.I)
        if leading:
            raw = leading.group(1).strip()
        colon = re.match(r"^([^：:]{1,20})\s*[：:]\s*(.+)$", raw)
        if colon:
            raw = colon.group(1).strip()
        raw = re.split(r"\s*(?:=|的用量为|≥|<=|>=)\s*", raw, maxsplit=1)[0]
        parenthetical = re.match(r"^([^（(]{1,30})[（(]([^）)]*)", raw)
        if parenthetical and re.search(r"[0-9一二三四五六七八九十半两]|可选|约|适量", parenthetical.group(2)):
            raw = parenthetical.group(1).strip()
        raw = re.split(r"[，,]\s*(?=[0-9一二三四五六七八九十半两])", raw, maxsplit=1)[0]
        match = re.match(r"^(.{1,36}?)\s+(?=[0-9])", raw, re.I)
        if match:
            raw = match.group(1)
        raw = re.sub(r"^(?:[0-9]+(?:\.[0-9]+)?|[一二三四五六七八九十半两]+)\s*(?:块|珠|个|只|颗|片|袋|包|盒|杯|碗|瓣)\s*", "", raw)
        raw = re.sub(r"(?:[一二三四五六七八九十半两]+|[0-9]+(?:\.\d+)?)\s*(?:个|只|颗|片|袋|包|盒|杯|碗|瓣|根)\s*$", "", raw)
        raw = re.sub(r"(?:的)?(?:数量|用量|量)$", "", raw)
    else:
        raw = re.split(r"[（(]", raw, maxsplit=1)[0]
    if re.search(r"[、，,]", raw) and not re.search(r"\d", raw):
        parts = re.split(r"[、，,]", raw)
    else:
        parts = [raw]
    output: list[tuple[str, bool]] = []
    for part in parts:
        name = cleaned_ingredient_name(part)
        name = re.sub(r"^(?:一|二|三|四|五|六|七|八|九|十|半|两)\s*(?:块|珠|个|只|颗|片|袋|包|盒|杯|碗|瓣)\s*", "", name)
        if (0 < len(name) <= 24 and name not in {"每份", "一份", "总量", "人"}
                and not re.search(r"(?:时间|分钟|℃|毫升水体积|个人经验|成年人|注：|\.\.\.)", name)):
            output.append((name, optional))
    return output


def recover_raw_ingredients(recipe: dict[str, Any], rules: dict[str, Any], normalizer: Normalizer) -> list[dict[str, Any]]:
    raw = recipe.get("raw_source_text") or ""
    recovered: list[dict[str, Any]] = []
    for section_name, calculation in (("必备原料和工具", False), ("计算", True)):
        for line in markdown_section(raw, section_name).splitlines():
            bullet = BULLET_RE.match(line)
            if not bullet:
                continue
            source_text = bullet.group(1).strip()
            for name, optional in raw_candidate_names(source_text, calculation):
                if invalid_ingredient_name(name, rules) or tool_names(name, rules):
                    continue
                quantity = parse_quantity(source_text, {}) if calculation else {
                    "quantity_value": None, "quantity_min": None, "quantity_max": None,
                    "unit": None, "quantity_text": None,
                }
                recovered.append({
                    "source_relation_id": None,
                    "source_ingredient_id": None,
                    "name_zh": name,
                    "name_normalized": normalize_name(name),
                    "name_en": None,
                    "ingredient_type": classify_ingredient(name, normalizer),
                    "category": None,
                    "is_basic_seasoning": normalize_name(name) in {
                        normalize_name(x) for x in rules["basic_seasonings"]
                    },
                    "europe_availability": None,
                    "ingredient_needs_review": False,
                    **quantity,
                    "ingredient_role": "supporting",
                    "importance_level": 2,
                    "is_required": not optional,
                    "is_optional": optional,
                    "preparation_note": None,
                    "source_text": source_text,
                    "needs_review": False,
                    "recovered_from_raw": True,
                    "recovered_section": "calculation" if calculation else "required",
                })
    return recovered


def recover_raw_tools(recipe: dict[str, Any], rules: dict[str, Any]) -> list[dict[str, Any]]:
    output: dict[str, dict[str, Any]] = {}
    section = markdown_section(recipe.get("raw_source_text") or "", "必备原料和工具")
    for line in section.splitlines():
        bullet = BULLET_RE.match(line)
        if not bullet:
            continue
        source_text = bullet.group(1).strip()
        for tool in tool_names(source_text, rules):
            if re.search(rf"(?:不推荐|不要|无需)[^。；]*{re.escape(tool)}", source_text):
                continue
            output.setdefault(tool, {
                "tool_name": tool,
                "is_required": not bool(OPTIONAL_RE.search(source_text)),
                "source_text": source_text,
                "needs_review": False,
                "inferred_by_gpt_v1": True,
            })
    return list(output.values())


def ingredient_identity(name: str) -> str:
    value = normalize_name(name)
    value = re.sub(r"^(?:新鲜|熟透的|水浸|半干|冷冻|冰镇)", "", value)
    value = re.sub(r"(?:罐头|碎|末|片)$", "", value)
    return value


def title_match_score(title: str, ingredient: dict[str, Any]) -> int:
    normalized = ingredient["name_normalized"]
    score = 0
    if len(normalized) >= 2 and normalized in title:
        score = max(score, 120 + title.rfind(normalized))
    identity = ingredient_identity(ingredient["name_zh"])
    if len(identity) >= 2 and identity in title:
        score = max(score, 110 + title.rfind(identity))
    for anchor in FOOD_ANCHORS:
        if anchor in title and anchor in normalized:
            score = max(score, 80 + len(anchor) * 3 + title.rfind(anchor))
        if anchor == "辣椒" and "辣子" in title and anchor in normalized:
            score = max(score, 88)
        if anchor == "馒头" and "馍" in title and anchor in normalized:
            score = max(score, 88)
    if "米饭" in title and (normalized.endswith("米") or "大米" in normalized):
        score = max(score, 88)
    return score


def parse_quantity(text: str | None, existing: dict[str, Any]) -> dict[str, Any]:
    output = {
        "quantity_value": existing.get("quantity_value"),
        "quantity_min": existing.get("quantity_min"),
        "quantity_max": existing.get("quantity_max"),
        "unit": existing.get("unit"),
        "quantity_text": (text or "").strip() or None,
    }
    if any(output[key] is not None for key in ("quantity_value", "quantity_min", "quantity_max")):
        return output
    raw = text or ""
    match = RANGE_QUANTITY_RE.search(raw)
    if match:
        output.update(
            quantity_min=float(match.group(1)), quantity_max=float(match.group(2)),
            unit=UNIT_MAP.get(match.group(3), match.group(3).lower()),
        )
        return output
    match = FRACTION_QUANTITY_RE.search(raw)
    if match and int(match.group(2)):
        output.update(
            quantity_value=round(int(match.group(1)) / int(match.group(2)), 4),
            unit=UNIT_MAP.get(match.group(3), match.group(3).lower()),
        )
        return output
    match = FACTOR_QUANTITY_RE.search(raw) or EXACT_QUANTITY_RE.search(raw)
    if match:
        output.update(
            quantity_value=float(match.group(1)),
            unit=UNIT_MAP.get(match.group(2), match.group(2).lower()),
        )
    return output


def infer_servings(raw: str) -> tuple[float | None, float]:
    normalized = raw.replace("～", "-").replace("~", "-").replace("至", "-")
    patterns = (
        r"(?:一份|每份|本菜谱|适合|可供|够)\D{0,18}(\d+)\s*-\s*(\d+)\s*(?:个)?人",
        r"(\d+)\s*-\s*(\d+)\s*人份",
    )
    for pattern in patterns:
        match = re.search(pattern, normalized)
        if match:
            return (int(match.group(1)) + int(match.group(2))) / 2, 0.88
    patterns = (
        r"(?:一份|每份|本菜谱|适合|可供|够|按照)\D{0,18}(\d+)\s*(?:个)?人",
        r"(\d+)\s*人份",
    )
    for pattern in patterns:
        match = re.search(pattern, normalized)
        if match:
            return float(match.group(1)), 0.92
    chinese = re.search(r"每份[：:]?\s*([一二三四五六])人量", raw)
    if chinese:
        return float("一二三四五六".index(chinese.group(1)) + 1), 0.92
    if re.search(r"一人份|单人份|够一个人|1\s*个人|1\s*人量", raw):
        return 1.0, 0.92
    return None, 0.0


def infer_total_time(recipe: dict[str, Any]) -> tuple[int | None, float]:
    if recipe.get("total_time_minutes") is not None:
        return int(recipe["total_time_minutes"]), 1.0
    text = " ".join(filter(None, [recipe.get("description"), recipe.get("raw_source_text")]))
    hour = re.search(r"(?:全程|总共|大约|约|需要|耗时)[^。\n]{0,12}?([0-9]+(?:\.[0-9]+)?)\s*(?:个)?小时", text)
    minute = re.search(r"(?:全程|总共|大约|约|需要|耗时)[^。\n]{0,12}?([0-9]+)\s*分钟", text)
    if hour:
        return round(float(hour.group(1)) * 60), 0.85
    if minute:
        return int(minute.group(1)), 0.85
    return None, 0.0


def step_minutes(text: str, existing: int | None) -> int | None:
    if existing is not None:
        return existing
    values = [int(value) for value in re.findall(r"([0-9]+)\s*分钟", text)]
    return sum(values) if values else None


def step_heat(text: str, existing: str | None) -> str | None:
    if existing:
        return existing
    return next((level for level in HEAT_LEVELS if level in text), None)


def append_change(
    changes: list[dict[str, Any]], recipe_id: str, entity_type: str,
    source_entity_id: str | None, field: str, before: Any, after: Any,
    reason_code: str, reason_zh: str, confidence: float,
) -> None:
    if before == after:
        return
    changes.append({
        "source_recipe_id": recipe_id,
        "entity_type": entity_type,
        "source_entity_id": source_entity_id,
        "field_name": field,
        "before_value": before,
        "after_value": after,
        "reason_code": reason_code,
        "reason_zh": reason_zh,
        "confidence": round(confidence, 3),
        "automated": True,
    })


def review_recipe(source: dict[str, Any], rules: dict[str, Any], normalizer: Normalizer) -> tuple[dict[str, Any], list[dict[str, Any]]]:
    recipe = copy.deepcopy(source)
    recipe_id = source["source_recipe_id"]
    changes: list[dict[str, Any]] = []
    issues: list[dict[str, Any]] = []
    removed_names: list[str] = []
    inferred_tools: dict[str, dict[str, Any]] = {}
    cleaned: list[dict[str, Any]] = []
    normalized_redirects: dict[str, str] = {}

    source_ingredients: list[dict[str, Any]] = []
    for source_item in copy.deepcopy(source.get("ingredients", [])):
        original_name = source_item.get("name_zh", "")
        parts = [part.strip() for part in re.split(r"[、，]", original_name) if part.strip()]
        if len(parts) > 1 and all(len(part) <= 20 for part in parts):
            for index, part in enumerate(parts):
                split_item = copy.deepcopy(source_item)
                split_item["name_zh"] = part
                split_item["name_normalized"] = normalize_name(part)
                if index:
                    split_item["source_relation_id"] = None
                    split_item["source_ingredient_id"] = None
                source_ingredients.append(split_item)
        else:
            source_ingredients.append(source_item)
    for recovered in recover_raw_ingredients(source, rules, normalizer):
        recovered_identity = ingredient_identity(recovered["name_zh"])
        match = next((item for item in source_ingredients if (
            ingredient_identity(item["name_zh"]) == recovered_identity
            or (
                min(len(ingredient_identity(item["name_zh"])), len(recovered_identity)) >= 3
                and (
                    ingredient_identity(item["name_zh"]) in recovered_identity
                    or recovered_identity in ingredient_identity(item["name_zh"])
                )
            )
        )), None)
        if match:
            for field in ("quantity_value", "quantity_min", "quantity_max", "unit", "quantity_text"):
                if match.get(field) is None and recovered.get(field) is not None:
                    append_change(changes, recipe_id, "ingredient_relation", match.get("source_relation_id"),
                                  field, None, recovered[field], "recover_quantity_from_raw",
                                  "从原始计算栏补回旧解析器漏掉的用量。", 0.96)
                    match[field] = recovered[field]
            continue
        append_change(changes, recipe_id, "ingredient_relation", None, "active", False, True,
                      "recover_missing_ingredient", "从原始必备材料或计算栏补回旧解析器漏掉的食材。", 0.94)
        source_ingredients.append(recovered)

    for item in source_ingredients:
        entity_id = item.get("source_relation_id")
        original_name = item["name_zh"]
        original_tools = tool_names(original_name, rules)
        if original_tools:
            removed_names.append(original_name)
            for tool in original_tools:
                inferred_tools.setdefault(tool, {
                    "tool_name": tool, "is_required": bool(item.get("is_required", True)),
                    "source_text": item.get("source_text") or original_name,
                    "needs_review": False, "inferred_by_gpt_v1": True,
                })
            append_change(changes, recipe_id, "ingredient_relation", entity_id, "entity_type", "ingredient", "tool",
                          "move_tool_out_of_ingredients", "该条目是厨具或耗材，不应参与食材匹配。", 0.98)
            continue
        name = cleaned_ingredient_name(original_name)
        if invalid_ingredient_name(name, rules):
            removed_names.append(original_name)
            append_change(changes, recipe_id, "ingredient_relation", entity_id, "active", True, False,
                          "remove_pseudo_ingredient", "移除不是可食用食材的占位词。", 0.99)
            continue
        detected_tools = tool_names(name, rules)
        if detected_tools:
            removed_names.append(original_name)
            for tool in detected_tools:
                inferred_tools.setdefault(tool, {
                    "tool_name": tool, "is_required": bool(item.get("is_required", True)),
                    "source_text": item.get("source_text") or original_name,
                    "needs_review": False, "inferred_by_gpt_v1": True,
                })
            append_change(changes, recipe_id, "ingredient_relation", entity_id, "entity_type", "ingredient", "tool",
                          "move_tool_out_of_ingredients", "该条目是厨具或耗材，不应参与食材匹配。", 0.98)
            continue

        current = copy.deepcopy(item)
        old_normalized = current["name_normalized"]
        new_normalized = normalize_name(name)
        normalized_redirects[old_normalized] = new_normalized
        append_change(changes, recipe_id, "ingredient_relation", entity_id, "name_zh", original_name, name,
                      "clean_embedded_quantity", "从食材名称中移除括号、包装数或用量文字。", 0.96)
        current["name_zh"] = name
        current["name_normalized"] = new_normalized
        new_type = classify_ingredient(name, normalizer)
        append_change(changes, recipe_id, "ingredient_relation", entity_id, "ingredient_type",
                      current.get("ingredient_type"), new_type, "reclassify_consumable",
                      "按常见食材类别重新分类。", 0.9)
        current["ingredient_type"] = new_type
        current["ingredient_needs_review"] = False
        if current.get("recovered_section") == "required":
            quantity = {
                "quantity_value": current.get("quantity_value"),
                "quantity_min": current.get("quantity_min"),
                "quantity_max": current.get("quantity_max"),
                "unit": current.get("unit"),
                "quantity_text": current.get("quantity_text"),
            }
        else:
            quantity = parse_quantity(current.get("quantity_text") or current.get("source_text"), current)
        for field, value in quantity.items():
            append_change(changes, recipe_id, "ingredient_relation", entity_id, field, current.get(field), value,
                          "parse_per_serving_quantity", "从原始用量表达中解析数值或保留定性用量。", 0.9)
            current[field] = value
        cleaned.append(current)

    deduped: dict[str, dict[str, Any]] = {}
    for item in cleaned:
        key = item["name_normalized"]
        if key not in deduped:
            deduped[key] = item
            continue
        kept = deduped[key]
        if kept.get("quantity_value") is None and item.get("quantity_value") is not None:
            for field in ("quantity_value", "quantity_min", "quantity_max", "unit", "quantity_text"):
                if kept.get(field) is None and item.get(field) is not None:
                    kept[field] = item[field]
        append_change(changes, recipe_id, "ingredient_relation", item.get("source_relation_id"), "active", True, False,
                      "merge_duplicate_ingredient", "同一道菜中的规范化食材重复，合并为一条。", 0.97)
    ingredients = list(deduped.values())

    title = normalize_name(recipe["name_zh"])
    substantive = [
        item for item in ingredients
        if item["ingredient_type"] not in {"seasoning", "sauce", "oil", "optional_garnish"}
    ]
    candidates = [item for item in substantive if not item.get("is_optional")]
    if not candidates and recipe.get("category") in {"condiment", "drink"}:
        candidates = [item for item in ingredients if not item.get("is_optional")
                      and item["ingredient_type"] != "optional_garnish"]
    if not candidates:
        candidates = substantive or ingredients
    scored_candidates: list[tuple[float, dict[str, Any]]] = []
    for index, item in enumerate(candidates):
        title_score = title_match_score(title, item)
        type_score = 12 if item["ingredient_type"] in {"protein", "staple", "vegetable"} else 5
        quantity_score = min(float(item.get("quantity_value") or item.get("quantity_max") or 0), 1000) / 100
        scored_candidates.append((title_score + type_score + quantity_score - index / 1000, item))
    best_score = max((score for score, _ in scored_candidates), default=-1)
    strong = [(score, item) for score, item in scored_candidates if title_match_score(title, item) >= 80]
    if strong:
        primary_names = {item["name_normalized"] for _, item in strong}
    else:
        primary_names = {
            item["name_normalized"] for score, item in scored_candidates if score == best_score
        }
    primary_names.update(
        item["name_normalized"] for item in ingredients
        if not item.get("is_optional") and title_match_score(title, item) >= 100
    )
    for item in ingredients:
        entity_id = item.get("source_relation_id")
        optional = bool(item.get("is_optional")) or bool(OPTIONAL_RE.search(item.get("source_text") or ""))
        if item["name_normalized"] in primary_names:
            role, importance = "core", 3
            required = True
        elif optional or item["ingredient_type"] == "optional_garnish":
            role, importance = "garnish", 0
            required = False
        elif item["ingredient_type"] in {"seasoning", "oil"}:
            role, importance = "seasoning", 1
            required = bool(item.get("is_required", True))
        elif item["ingredient_type"] == "sauce":
            role, importance = "seasoning", 2 if item["name_normalized"] in title else 1
            required = bool(item.get("is_required", True))
        else:
            role, importance = "supporting", 2
            required = bool(item.get("is_required", True))
        for field, value, code, reason, confidence in (
            ("ingredient_role", role, "infer_ingredient_role", "按菜名、食材类别和是否可选判断角色。", 0.91),
            ("importance_level", importance, "infer_importance", "核心食材权重为 3，配料为 2，基础调料为 1。", 0.91),
            ("is_required", required, "align_required_flag", "必需标记与可选状态及食材角色保持一致。", 0.94),
            ("is_optional", not required, "align_optional_flag", "可选标记与必需状态保持互斥。", 0.94),
            ("needs_review", False, "review_relation", "食材名称和角色已通过 GPT v1 规则复核。", 0.86),
        ):
            append_change(changes, recipe_id, "ingredient_relation", entity_id, field, item.get(field), value,
                          code, reason, confidence)
            item[field] = value

    for item in recover_raw_tools(source, rules):
        inferred_tools.setdefault(item["tool_name"], item)
    existing_tools = source.get("tools", [])
    for item in existing_tools:
        detected = tool_names(item["tool_name"], rules) or [cleaned_ingredient_name(item["tool_name"])]
        for tool in detected:
            if tool:
                inferred_tools.setdefault(tool, {
                    "tool_name": tool, "is_required": bool(item.get("is_required", True)),
                    "source_text": item.get("source_text") or item["tool_name"],
                    "needs_review": False, "source_tool_id": item.get("source_tool_id"),
                })

    step_output: list[dict[str, Any]] = []
    ingredient_by_normalized = {i["name_normalized"]: i for i in ingredients}
    aliases_by_canonical: dict[str, set[str]] = {}
    for alias in source.get("ingredient_aliases", []):
        canonical = normalize_name(alias.get("canonical_name", ""))
        aliases_by_canonical.setdefault(canonical, set()).add(alias.get("alias_name", ""))
    for index, source_step in enumerate(source.get("steps", []), start=1):
        step = copy.deepcopy(source_step)
        entity_id = step.get("source_step_id")
        instruction = re.sub(r"\s+", " ", step.get("instruction", "")).strip()
        if not instruction:
            append_change(changes, recipe_id, "step", entity_id, "active", True, False,
                          "remove_empty_step", "移除空步骤。", 1.0)
            continue
        append_change(changes, recipe_id, "step", entity_id, "instruction", step.get("instruction"), instruction,
                      "normalize_step_whitespace", "清理步骤中的多余空白，不改写语义。", 0.99)
        append_change(changes, recipe_id, "step", entity_id, "step_number", step.get("step_number"), index,
                      "renumber_steps", "按原顺序重新连续编号。", 1.0)
        step["instruction"] = instruction
        step["step_number"] = index
        new_minutes = step_minutes(instruction, step.get("estimated_time_minutes"))
        new_heat = step_heat(instruction, step.get("heat_level"))
        append_change(changes, recipe_id, "step", entity_id, "estimated_time_minutes",
                      step.get("estimated_time_minutes"), new_minutes, "extract_step_time",
                      "从步骤文字中提取明确的分钟数。", 0.95)
        append_change(changes, recipe_id, "step", entity_id, "heat_level", step.get("heat_level"), new_heat,
                      "extract_heat_level", "从步骤文字中提取明确火力。", 0.95)
        step["estimated_time_minutes"] = new_minutes
        step["heat_level"] = new_heat
        step["needs_review"] = False

        for tool in tool_names(instruction, rules):
            inferred_tools.setdefault(tool, {
                "tool_name": tool, "is_required": True,
                "source_text": instruction, "needs_review": False,
                "inferred_by_gpt_v1": True,
            })
        links: dict[str, dict[str, Any]] = {}
        for link in source_step.get("ingredients", []):
            old = link["ingredient_name_normalized"]
            target = normalized_redirects.get(old, old)
            if target in ingredient_by_normalized:
                links[target] = {
                    "ingredient_name_normalized": target,
                    "usage_note": link.get("usage_note"),
                    "confidence": 1.0,
                    "needs_review": False,
                    "source_step_ingredient_id": link.get("source_step_ingredient_id"),
                }
        for normalized, ingredient in ingredient_by_normalized.items():
            candidates = {ingredient["name_zh"], *aliases_by_canonical.get(normalized, set())}
            matched = next((name for name in candidates if name and name in instruction), None)
            if matched:
                links[normalized] = {
                    "ingredient_name_normalized": normalized,
                    "usage_note": matched, "confidence": 1.0, "needs_review": False,
                }
        step["ingredients"] = list(links.values())
        step_output.append(step)

    servings = recipe.get("servings")
    servings_confidence = 1.0 if servings is not None else 0.0
    if servings is None:
        servings, servings_confidence = infer_servings(recipe.get("raw_source_text") or "")
        append_change(changes, recipe_id, "recipe", recipe_id, "servings", None, servings,
                      "infer_servings", "从原文中明确的人数或人份范围推断份量。", servings_confidence)
    total_time, time_confidence = infer_total_time(recipe)
    append_change(changes, recipe_id, "recipe", recipe_id, "total_time_minutes",
                  recipe.get("total_time_minutes"), total_time, "infer_total_time",
                  "从简介中的明确总时长推断。", time_confidence)
    description = recipe.get("description")
    if not description:
        description = f"按以下食材和步骤制作的{recipe['name_zh']}。"
        append_change(changes, recipe_id, "recipe", recipe_id, "description", None, description,
                      "fill_missing_description", "为缺少简介的菜谱补充中性说明。", 0.72)
    difficulty = recipe.get("difficulty_level")
    if difficulty is None:
        difficulty = 2 if len(step_output) <= 5 else 3
        append_change(changes, recipe_id, "recipe", recipe_id, "difficulty_level", None, difficulty,
                      "infer_difficulty", "按步骤数量保守补充难度。", 0.65)

    high_risk_matches = sorted({pattern for pattern in rules["high_risk_patterns"]
                                if pattern in (recipe.get("raw_source_text") or "")})
    if high_risk_matches:
        issues.append({"code": "food_safety_manual_check", "severity": "check",
                       "detail": "、".join(high_risk_matches)})
    if removed_names:
        issues.append({"code": "non_food_items_removed", "severity": "fixed",
                       "detail": "、".join(sorted(set(removed_names)))})
    if not ingredients:
        issues.append({"code": "no_ingredients", "severity": "blocker"})
    if not step_output:
        issues.append({"code": "no_steps", "severity": "blocker"})
    if ingredients and not any(i["ingredient_role"] == "core" and i["importance_level"] == 3 for i in ingredients):
        issues.append({"code": "no_core_ingredient", "severity": "blocker"})
    missing_key_quantity = [
        i["name_zh"] for i in ingredients
        if i["importance_level"] >= 2
        and i.get("quantity_value") is None and i.get("quantity_min") is None
        and i.get("quantity_max") is None
        and not any(term in (i.get("quantity_text") or "") for term in rules["qualitative_quantities"])
        and normalize_name(i.get("quantity_text") or "") in {"", i["name_normalized"]}
    ]
    if missing_key_quantity:
        issues.append({"code": "key_quantity_not_stated", "severity": "check",
                       "detail": "、".join(missing_key_quantity)})
    if servings is None:
        issues.append({"code": "servings_not_stated", "severity": "check"})
    if total_time is None:
        issues.append({"code": "total_time_not_stated", "severity": "check"})
    if recipe.get("category") == "template":
        issues.append({"code": "template_not_recipe", "severity": "blocker"})

    score = 100
    score -= min(20, len(missing_key_quantity) * 4)
    score -= 5 if servings is None else 0
    score -= 5 if total_time is None else 0
    score -= 20 if high_risk_matches else 0
    score -= 50 * sum(issue["severity"] == "blocker" for issue in issues)
    score = max(0, score)
    blockers = any(issue["severity"] == "blocker" for issue in issues)
    status = "blocked" if blockers else "needs_human" if high_risk_matches or score < 75 else "ready"
    target_publication = "review"
    append_change(changes, recipe_id, "recipe", recipe_id, "publication_status",
                  recipe.get("publication_status"), target_publication, "gpt_review_decision",
                  "GPT v1 通过以 review + needs_review=false 表示，不自动公开发布。", 0.9)

    recipe.update({
        "source_project_ref": rules["source_project_ref"],
        "ingredients": ingredients,
        "steps": step_output,
        "tools": sorted(inferred_tools.values(), key=lambda item: item["tool_name"]),
        "servings": servings,
        "total_time_minutes": total_time,
        "description": description,
        "difficulty_level": difficulty,
        "needs_review": status != "ready",
        "publication_status": target_publication,
        "launch_candidate": status == "ready" and score >= 85,
        "gpt_review_status": status,
        "gpt_review_score": score,
        "gpt_review_version": rules["review_version"],
        "gpt_review_summary": {
            "issues": issues,
            "ingredient_count": len(ingredients),
            "step_count": len(step_output),
            "tool_count": len(inferred_tools),
            "change_count": len(changes),
        },
        "review_notes": f"GPT v1 自动复核：{status}，质量分 {score}/100；未自动公开发布。",
    })
    return recipe, changes


def write_json(path: Path, payload: Any) -> None:
    path.write_text(json.dumps(payload, ensure_ascii=False, separators=(",", ":")), encoding="utf-8")


def run(pattern: str, output_dir: Path, batch_size: int, config: Path = DEFAULT_CONFIG) -> dict[str, Any]:
    rules = load_rules(config)
    normalizer = Normalizer()
    source = load_snapshot(pattern)
    digest = snapshot_sha256(source)
    reviewed: list[dict[str, Any]] = []
    changes: list[dict[str, Any]] = []
    for item in source:
        recipe, recipe_changes = review_recipe(item, rules, normalizer)
        reviewed.append(recipe)
        changes.extend(recipe_changes)
    output_dir.mkdir(parents=True, exist_ok=True)
    for index in range(0, len(reviewed), batch_size):
        write_json(output_dir / f"recipes_{index // batch_size:03d}.json", reviewed[index:index + batch_size])
    for index in range(0, len(changes), batch_size * 20):
        write_json(output_dir / f"changes_{index // (batch_size * 20):03d}.json", changes[index:index + batch_size * 20])
    status_counts = Counter(item["gpt_review_status"] for item in reviewed)
    issue_counts = Counter(
        issue["code"] for item in reviewed for issue in item["gpt_review_summary"]["issues"]
    )
    summary = {
        "source_project_ref": rules["source_project_ref"],
        "source_snapshot_sha256": digest,
        "review_version": rules["review_version"],
        "recipe_count": len(reviewed),
        "change_count": len(changes),
        "status_counts": dict(status_counts),
        "issue_counts": dict(issue_counts),
        "published_count": sum(item["publication_status"] == "published" for item in reviewed),
        "approved_not_public_count": sum(
            item["gpt_review_status"] == "ready"
            and item["publication_status"] == "review"
            and not item["needs_review"]
            for item in reviewed
        ),
    }
    write_json(output_dir / "summary.json", summary)
    return summary


def main() -> None:
    parser = argparse.ArgumentParser(description="Build an isolated, traceable GPT-reviewed recipe dataset.")
    parser.add_argument("--input-glob", default="../data/processed/gpt_source_batch_*.json")
    parser.add_argument("--output-dir", type=Path, default=Path("../data/processed/gpt_review_v1"))
    parser.add_argument("--batch-size", type=int, default=20)
    parser.add_argument("--config", type=Path, default=DEFAULT_CONFIG)
    args = parser.parse_args()
    print(json.dumps(run(args.input_glob, args.output_dir, args.batch_size, args.config), ensure_ascii=False, indent=2))


if __name__ == "__main__":
    main()

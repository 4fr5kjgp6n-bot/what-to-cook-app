from __future__ import annotations

import argparse
import json
from collections import defaultdict
from pathlib import Path
from typing import Any


def ingredient_set(record: dict[str, Any]) -> set[str]:
    return {
        item["name_normalized"]
        for item in record.get("ingredients", [])
        if item.get("name_normalized")
    }


def jaccard(left: set[str], right: set[str]) -> float:
    union = left | right
    return len(left & right) / len(union) if union else 0.0


def deduplicate_records(
    records: list[dict[str, Any]],
) -> tuple[list[dict[str, Any]], int, list[dict[str, Any]]]:
    """Remove only exact duplicate records; return similar names for manual review."""
    unique: list[dict[str, Any]] = []
    seen_source_keys: set[tuple[str, str]] = set()
    seen_hashes: set[str] = set()
    exact_removed = 0
    for record in records:
        source_key = (record.get("source_file", ""), record.get("source_record_id", ""))
        content_hash = record.get("source_content_hash", "")
        if source_key in seen_source_keys or (content_hash and content_hash in seen_hashes):
            exact_removed += 1
            continue
        seen_source_keys.add(source_key)
        if content_hash:
            seen_hashes.add(content_hash)
        unique.append(record)

    by_name: dict[str, list[dict[str, Any]]] = defaultdict(list)
    for record in unique:
        by_name[record.get("name_normalized", "")].append(record)
    candidates: list[dict[str, Any]] = []
    for normalized, same_name in by_name.items():
        if not normalized or len(same_name) < 2:
            continue
        for index, left in enumerate(same_name):
            for right in same_name[index + 1:]:
                candidates.append({
                    "name_normalized": normalized,
                    "source_record_a": left.get("source_record_id"),
                    "source_record_b": right.get("source_record_id"),
                    "ingredient_jaccard": round(
                        jaccard(ingredient_set(left), ingredient_set(right)), 4
                    ),
                    "review_status": "pending",
                })
    return unique, exact_removed, candidates


def read_jsonl(path: Path) -> list[dict[str, Any]]:
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line]


def write_jsonl(path: Path, records: list[dict[str, Any]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(
        "".join(json.dumps(record, ensure_ascii=False) + "\n" for record in records),
        encoding="utf-8",
    )


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("input", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("candidates", type=Path)
    args = parser.parse_args()
    unique, removed, candidates = deduplicate_records(read_jsonl(args.input))
    write_jsonl(args.output, unique)
    write_jsonl(args.candidates, candidates)
    print(json.dumps({
        "input": len(unique) + removed,
        "output": len(unique),
        "exact_duplicates_removed": removed,
        "review_candidates": len(candidates),
    }, ensure_ascii=False))


if __name__ == "__main__":
    main()

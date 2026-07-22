from __future__ import annotations

import argparse
import json
from pathlib import Path
from typing import Any


def read_jsonl(path: Path) -> list[dict[str, Any]]:
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line]


def summarize(records: list[dict[str, Any]]) -> dict[str, int]:
    valid = [record for record in records if "error" not in record]
    return {
        "records": len(records),
        "valid": len(valid),
        "failed": len(records) - len(valid),
        "needs_review": sum(bool(record.get("needs_review")) for record in valid),
        "without_ingredients": sum(not record.get("ingredients") for record in valid),
        "without_steps": sum(not record.get("steps") for record in valid),
        "ingredient_relations": sum(len(record.get("ingredients", [])) for record in valid),
        "steps": sum(len(record.get("steps", [])) for record in valid),
        "step_ingredient_links": sum(
            len(step.get("ingredients", []))
            for record in valid for step in record.get("steps", [])
        ),
        "unparsed_quantities": sum(
            bool(item.get("needs_review"))
            for record in valid for item in record.get("ingredients", [])
        ),
    }


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--howtocook", type=Path, required=True)
    parser.add_argument("--counterfactual", type=Path, required=True)
    parser.add_argument("--quarantine", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    how = summarize(read_jsonl(args.howtocook))
    counterfactual = summarize(read_jsonl(args.counterfactual))
    quarantined = read_jsonl(args.quarantine)
    report = f"""# Local ETL quality report

## HowToCook

- Candidate Markdown records: {how['records']}
- Parsed successfully: {how['valid']}
- Parser failures: {how['failed']}
- Recipes flagged for review: {how['needs_review']}
- Recipe–ingredient records: {how['ingredient_relations']}
- Steps: {how['steps']}
- Explicit step–ingredient links: {how['step_ingredient_links']}
- Quantity records requiring review: {how['unparsed_quantities']}
- Recipes without ingredients: {how['without_ingredients']}
- Recipes without steps: {how['without_steps']}

## Counterfactual sample

- Quality-passed recipes: {counterfactual['valid']}
- Quarantined sample records: {len(quarantined)}
- Acceptance rule: at least two explicit glossary ingredients and two explicit numbered steps.

No image files or the 1,479,764-record training archive are part of this pipeline.
"""
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(report, encoding="utf-8")
    print(json.dumps({"howtocook": how, "counterfactual_quarantined": len(quarantined)}))


if __name__ == "__main__":
    main()

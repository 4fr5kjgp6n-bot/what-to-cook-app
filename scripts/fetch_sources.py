from __future__ import annotations

import argparse
import json
import subprocess
import urllib.parse
from pathlib import Path


PROJECT_ROOT = Path(__file__).resolve().parents[1]
RAW_ROOT = PROJECT_ROOT / "data" / "raw"
USER_AGENT = "what-to-cook-etl/1.0"


def download(url: str) -> bytes:
    result = subprocess.run(
        ["curl", "--fail", "--silent", "--show-error", "--location",
         "--user-agent", USER_AGENT, url],
        check=True,
        capture_output=True,
    )
    return result.stdout


def fetch_howtocook(destination: Path) -> int:
    tree_url = "https://api.github.com/repos/Anduin2017/HowToCook/git/trees/master?recursive=1"
    tree = json.loads(download(tree_url))
    paths = sorted(
        item["path"] for item in tree["tree"]
        if item["type"] == "blob"
        and item["path"].startswith("dishes/")
        and item["path"].endswith(".md")
    )
    for path in paths:
        target = destination / path
        target.parent.mkdir(parents=True, exist_ok=True)
        encoded = urllib.parse.quote(path)
        target.write_bytes(download(
            f"https://raw.githubusercontent.com/Anduin2017/HowToCook/master/{encoded}"
        ))
    (destination / "SOURCE_REVISION.txt").write_text("master\n", encoding="utf-8")
    return len(paths)


def fetch_counterfactual(destination: Path) -> int:
    paths = [
        "README.md",
        "data/base_recipes.txt",
        "data/changing_ingres.txt",
        "data/dish_pairs.txt",
        "data/glossary_dict.pkl",
    ]
    for path in paths:
        target = destination / path
        target.parent.mkdir(parents=True, exist_ok=True)
        encoded = urllib.parse.quote(path)
        target.write_bytes(download(
            "https://raw.githubusercontent.com/xxxiaol/"
            f"counterfactual-recipe-generation/main/{encoded}"
        ))
    (destination / "SOURCE_REVISION.txt").write_text("main\n", encoding="utf-8")
    return len(paths)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", choices=("howtocook", "counterfactual", "all"), default="all")
    args = parser.parse_args()
    if args.source in {"howtocook", "all"}:
        count = fetch_howtocook(RAW_ROOT / "HowToCook")
        print(f"HowToCook markdown files downloaded: {count}")
    if args.source in {"counterfactual", "all"}:
        count = fetch_counterfactual(RAW_ROOT / "counterfactual-recipe-generation")
        print(f"Counterfactual files downloaded: {count}")


if __name__ == "__main__":
    main()

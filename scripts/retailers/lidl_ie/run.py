from __future__ import annotations

import argparse
from pathlib import Path

from scripts.retailers.lidl_ie.fetch import run as fetch
from scripts.retailers.lidl_ie.load import load_batch
from scripts.retailers.lidl_ie.normalize import normalize_file
from scripts.retailers.lidl_ie.parse import parse_batch
from scripts.retailers.lidl_ie.report import create_report


def positive_product_limit(value: str) -> int:
    try:
        parsed = int(value)
    except ValueError as exc:
        raise argparse.ArgumentTypeError("max-products must be an integer") from exc
    if parsed <= 0:
        raise argparse.ArgumentTypeError("max-products must be greater than zero")
    return parsed


def main() -> None:
    parser = argparse.ArgumentParser(description="Run the bounded Lidl Ireland price pipeline.")
    parser.add_argument("--output-root", type=Path)
    parser.add_argument("--batch-key")
    parser.add_argument("--max-products", type=positive_product_limit, default=100)
    parser.add_argument("--skip-load", action="store_true")
    args = parser.parse_args()
    kwargs = {"batch_key": args.batch_key}
    if args.output_root:
        kwargs["output_root"] = args.output_root
    batch_dir = fetch(**kwargs)
    parsed = parse_batch(batch_dir, max_products=args.max_products)
    normalize_file(parsed)
    print(create_report(batch_dir))
    print(batch_dir)
    if not args.skip_load:
        print(load_batch(batch_dir))


if __name__ == "__main__":
    main()

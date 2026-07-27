from __future__ import annotations

import hashlib
import json
import re
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Iterable


PROJECT_ROOT = Path(__file__).resolve().parents[3]
MODULE_DIR = Path(__file__).resolve().parent
DEFAULT_DATA_DIR = PROJECT_ROOT / "data" / "retail" / "lidl_ie"


def load_json_config(name: str = "config.yml") -> dict[str, Any]:
    return json.loads((MODULE_DIR / name).read_text(encoding="utf-8"))


def read_jsonl(path: Path) -> list[dict[str, Any]]:
    if not path.exists():
        return []
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line]


def write_jsonl(path: Path, records: Iterable[dict[str, Any]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("w", encoding="utf-8") as handle:
        for record in records:
            handle.write(json.dumps(record, ensure_ascii=False, sort_keys=True) + "\n")


def canonical_hash(value: Any) -> str:
    payload = json.dumps(value, ensure_ascii=False, sort_keys=True, separators=(",", ":"))
    return hashlib.sha256(payload.encode("utf-8")).hexdigest()


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat()


def from_epoch(value: Any) -> str | None:
    if not isinstance(value, (int, float)) or value <= 0:
        return None
    return datetime.fromtimestamp(value, tz=timezone.utc).isoformat()


def normalize_product_name(value: str) -> str:
    value = value.casefold().replace("×", "x")
    return re.sub(r"[^a-z0-9]+", " ", value).strip()


class NuxtDecodeError(ValueError):
    pass


def decode_nuxt_payload(flat: Any) -> Any:
    """Decode the reference-array format emitted by Nuxt/devalue.

    The Lidl category pages currently use only ordinary objects, arrays,
    primitives, and the common reactive/ref wrappers handled here. Unknown
    tagged values are retained as decoded arrays rather than guessed.
    """
    if not isinstance(flat, list):
        raise NuxtDecodeError("Nuxt payload is not a reference array")
    memo: dict[int, Any] = {}
    wrappers = {"Reactive", "ShallowReactive", "Ref", "ShallowRef"}

    def decode(value: Any) -> Any:
        if isinstance(value, int) and not isinstance(value, bool):
            if value < 0:
                return None
            if value >= len(flat):
                raise NuxtDecodeError(f"Nuxt reference {value} is out of range")
            if value in memo:
                return memo[value]
            raw = flat[value]
            if isinstance(raw, list):
                if raw and isinstance(raw[0], str) and raw[0] in wrappers:
                    result = decode(raw[1]) if len(raw) > 1 else None
                    memo[value] = result
                    return result
                result_list: list[Any] = []
                memo[value] = result_list
                result_list.extend(decode(item) for item in raw)
                return result_list
            if isinstance(raw, dict):
                result_dict: dict[str, Any] = {}
                memo[value] = result_dict
                result_dict.update({key: decode(item) for key, item in raw.items()})
                return result_dict
            memo[value] = raw
            return raw
        if isinstance(value, list):
            return [decode(item) for item in value]
        if isinstance(value, dict):
            return {key: decode(item) for key, item in value.items()}
        return value

    return decode(0)


def find_product_objects(root: Any, limit: int = 100) -> list[dict[str, Any]]:
    products: list[dict[str, Any]] = []
    seen_objects: set[int] = set()
    seen_products: set[str] = set()

    def walk(value: Any, depth: int = 0) -> None:
        if depth > 16 or len(products) >= limit or not isinstance(value, (dict, list)):
            return
        identity = id(value)
        if identity in seen_objects:
            return
        seen_objects.add(identity)
        if isinstance(value, dict):
            product_id = value.get("productId") or value.get("itemId")
            if product_id is not None and value.get("title") and isinstance(value.get("price"), dict):
                key = str(product_id)
                if key not in seen_products:
                    seen_products.add(key)
                    products.append(value)
            for child in list(value.values())[:400]:
                walk(child, depth + 1)
        else:
            for child in value[:4000]:
                walk(child, depth + 1)

    walk(root)
    return products

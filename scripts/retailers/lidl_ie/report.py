from __future__ import annotations

import argparse
import json
import random
from pathlib import Path

from scripts.retailers.lidl_ie.common import read_jsonl


def create_report(batch_dir: Path, output: Path | None = None) -> Path:
    manifest = json.loads((batch_dir / "manifest.json").read_text(encoding="utf-8"))
    records = read_jsonl(batch_dir / "normalized_products.jsonl")
    candidates = [candidate for record in records for candidate in record["candidates"]]
    promotions = [candidate for candidate in candidates if candidate.get("promotion_type")]
    suggested = [record for record in records if record.get("suggested_match")]
    # Automated matches are suggestions only, so every newly collected price
    # candidate requires a reviewer even when parsing has no warning flags.
    needs_review = candidates
    lines = [
        "# Lidl Ireland 小样本数据质量报告",
        "",
        f"- 批次：`{manifest['batch_key']}`",
        f"- 状态：`{manifest['status']}`",
        f"- 分类页面请求：{manifest['pages_requested']}",
        f"- 成功页面：{manifest['pages_succeeded']}",
        f"- 失败页面：{manifest['pages_failed']}",
        f"- 商品：{len(records)}",
        f"- 成功解析价格：{sum(bool(item.get('effective_price')) for item in candidates)}",
        f"- 成功解析包装：{sum(bool(item.get('package_quantity') and item.get('package_unit')) for item in candidates)}",
        f"- 普通价格：{sum(not item['is_lidl_plus'] for item in candidates)}",
        f"- 促销价格：{len(promotions)}",
        f"- Lidl Plus 价格：{sum(item['is_lidl_plus'] for item in candidates)}",
        f"- 建议匹配食材商品：{len(suggested)}",
        f"- 自动无法匹配商品：{len(records) - len(suggested)}",
        f"- 需要人工审核价格：{len(needs_review)}",
        "- 正式批准价格：0（采集器不会自动批准）",
        "",
        "## 人工抽样",
        "",
        "| 原始商品名 | 原始价格 | 解析价格 | 包装 | 建议食材 | 状态 | 来源 |",
        "|---|---:|---:|---|---|---|---|",
    ]
    sample_size = min(20, len(records))
    sample = random.Random(manifest["batch_key"]).sample(records, sample_size)
    for record in sample:
        candidate = next((item for item in record["candidates"] if not item["is_lidl_plus"]), None)
        candidate = candidate or (record["candidates"][0] if record["candidates"] else {})
        suggestion = record.get("suggested_match") or {}
        status = "suggested" if suggestion else "unmatched"
        lines.append(
            "| {name} | {raw} | {price} | {package} | {ingredient} | {status} | [页面]({url}) |".format(
                name=record["product_name_raw"].replace("|", "\\|"),
                raw=(record.get("price_text_raw") or "—").replace("|", "\\|"),
                price=candidate.get("effective_price") or "—",
                package=candidate.get("package_text") or "—",
                ingredient=suggestion.get("ingredient_name_zh") or "—",
                status=status,
                url=record["source_product_url"],
            )
        )
    lines.extend([
        "",
        "## 结构与风险",
        "",
        "- 商品数据来自公开分类 HTML 的 `__NUXT_DATA__`，不是 Lidl Plus 或门店私有接口。",
        "- 页面结构可能随 Nuxt/devalue 版本变化；固定样本测试会在静默解析失败前报错。",
        "- 全国参考价是公开页面参考，不代表门店库存或门店实时售价。",
        "- Lidl Plus 价格单独标记，不会作为普通价格发布。",
        "- 第一批数据在人工审核前不会进入 App 价格视图。",
        "",
        "## 建议",
        "",
        "在人工抽查、审核流程和至少数次手动批次稳定前，不扩大分类、频率或零售商范围。",
    ])
    output = output or batch_dir / "quality-report.md"
    output.write_text("\n".join(lines) + "\n", encoding="utf-8")
    return output


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("batch_dir", type=Path)
    parser.add_argument("--output", type=Path)
    args = parser.parse_args()
    print(create_report(args.batch_dir, args.output))


if __name__ == "__main__":
    main()

from __future__ import annotations

import argparse
import json
import shutil
import subprocess
import time
import uuid
from datetime import datetime, timezone
from pathlib import Path
from urllib import error, request, robotparser

from scripts.retailers.lidl_ie.common import DEFAULT_DATA_DIR, canonical_hash, load_json_config, utc_now


class FetchFailure(RuntimeError):
    def __init__(
        self,
        message: str,
        *,
        http_status: int | None = None,
        attempt_count: int = 1,
    ) -> None:
        super().__init__(message)
        self.http_status = http_status
        self.attempt_count = attempt_count


class SourceBlocked(FetchFailure):
    pass


def _request_once(url: str, config: dict) -> tuple[str, int]:
    """Make one verified HTTPS request, preferring the system curl trust store."""
    if shutil.which("curl"):
        result = subprocess.run(
            [
                "curl", "--silent", "--show-error", "--location",
                "--max-redirs", "3", "--max-time", str(config["timeout_seconds"]),
                "--proto", "=https", "--proto-redir", "=https",
                "--tlsv1.2", "--compressed",
                "--user-agent", config["user_agent"],
                "--header", "Accept: text/html,application/xhtml+xml,text/plain;q=0.9,*/*;q=0.5",
                "--header", "Accept-Language: en-IE,en;q=0.9",
                "--write-out", "\n%{http_code}", url,
            ],
            text=True,
            capture_output=True,
        )
        if result.returncode:
            raise error.URLError(result.stderr.strip() or f"curl exited {result.returncode}")
        body, separator, status_text = result.stdout.rpartition("\n")
        if not separator or not status_text.isdigit():
            raise error.URLError("curl response did not include an HTTP status")
        return body, int(status_text)

    headers = {
        "User-Agent": config["user_agent"],
        "Accept": "text/html,application/xhtml+xml,text/plain;q=0.9,*/*;q=0.5",
        "Accept-Language": "en-IE,en;q=0.9",
    }
    response = request.urlopen(
        request.Request(url, headers=headers),
        timeout=config["timeout_seconds"],
    )
    body = response.read().decode(response.headers.get_content_charset() or "utf-8", errors="replace")
    return body, response.status


def fetch_text(url: str, config: dict, *, retries: int | None = None) -> tuple[str, int, int]:
    max_retries = config["max_retries"] if retries is None else retries
    for attempt in range(1, max_retries + 2):
        try:
            body, status = _request_once(url, config)
            if status in config["stop_http_statuses"]:
                raise SourceBlocked(
                    f"source returned HTTP {status}",
                    http_status=status,
                    attempt_count=attempt,
                )
            if status >= 400:
                if attempt > max_retries:
                    raise FetchFailure(
                        f"source returned HTTP {status}",
                        http_status=status,
                        attempt_count=attempt,
                    )
                time.sleep(2 ** (attempt - 1))
                continue
            lowered = body.casefold()
            marker = next((item for item in config["captcha_markers"] if item in lowered), None)
            if marker:
                raise SourceBlocked(
                    f"source returned blocking marker: {marker}",
                    http_status=status,
                    attempt_count=attempt,
                )
            return body, status, attempt
        except error.HTTPError as exc:
            if exc.code in config["stop_http_statuses"]:
                raise SourceBlocked(
                    f"source returned HTTP {exc.code}",
                    http_status=exc.code,
                    attempt_count=attempt,
                ) from exc
            if attempt > max_retries:
                raise FetchFailure(
                    f"source returned HTTP {exc.code}",
                    http_status=exc.code,
                    attempt_count=attempt,
                ) from exc
        except error.URLError as exc:
            if attempt > max_retries:
                raise FetchFailure(
                    str(exc.reason),
                    attempt_count=attempt,
                ) from exc
        time.sleep(2 ** (attempt - 1))
    raise RuntimeError("unreachable retry state")


def error_record(source_url: str, exc: Exception) -> dict:
    return {
        "source_url": source_url,
        "http_status": getattr(exc, "http_status", None),
        "error_type": type(exc).__name__,
        "error_message": str(exc),
        "attempt_count": getattr(exc, "attempt_count", 1),
    }


def run(output_root: Path = DEFAULT_DATA_DIR / "raw", batch_key: str | None = None) -> Path:
    config = load_json_config()
    categories = config["categories"][: config["max_pages"]]
    batch_id = str(uuid.uuid5(uuid.NAMESPACE_URL, batch_key)) if batch_key else str(uuid.uuid4())
    batch_key = batch_key or datetime.now(timezone.utc).strftime("manual-%Y%m%dT%H%M%SZ")
    batch_dir = output_root / batch_id
    batch_dir.mkdir(parents=True, exist_ok=True)
    started_at = utc_now()
    manifest = {
        "batch_id": batch_id,
        "batch_key": batch_key,
        "retailer_code": config["retailer_code"],
        "country_code": config["country_code"],
        "parser_version": config["parser_version"],
        "started_at": started_at,
        "completed_at": None,
        "status": "running",
        "target_urls": [item["url"] for item in categories],
        "pages_requested": 0,
        "pages_succeeded": 0,
        "pages_failed": 0,
        "products_found": 0,
        "pages": [],
        "errors": [],
        "policy_checks": {},
    }

    robots_url = "https://www.lidl.ie/robots.txt"
    try:
        robots_text, robots_status, robots_attempts = fetch_text(robots_url, config)
        robots = robotparser.RobotFileParser()
        robots.set_url(robots_url)
        robots.parse(robots_text.splitlines())
        denied = [item["url"] for item in categories if not robots.can_fetch(config["user_agent"], item["url"])]
        manifest["policy_checks"] = {
            "robots_url": robots_url,
            "http_status": robots_status,
            "attempt_count": robots_attempts,
            "content_hash": canonical_hash(robots_text),
            "denied_target_urls": denied,
        }
        if denied:
            raise SourceBlocked(
                "robots.txt disallows one or more configured category pages",
                http_status=robots_status,
                attempt_count=robots_attempts,
            )
    except Exception as exc:
        manifest["status"] = "blocked" if isinstance(exc, SourceBlocked) else "failed"
        manifest["errors"].append(error_record(robots_url, exc))
        manifest["completed_at"] = utc_now()
        (batch_dir / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
        raise

    for index, category in enumerate(categories):
        # The robots request also counts: keep the configured gap before every
        # category request, including the first one.
        time.sleep(config["request_delay_seconds"])
        manifest["pages_requested"] += 1
        try:
            body, status, attempts = fetch_text(category["url"], config)
            filename = f"{index + 1:02d}-{category['name'].casefold().replace(' ', '-').replace('&', 'and')}.html"
            (batch_dir / filename).write_text(body, encoding="utf-8")
            manifest["pages_succeeded"] += 1
            manifest["pages"].append({
                "category": category["name"],
                "url": category["url"],
                "filename": filename,
                "http_status": status,
                "attempt_count": attempts,
                "content_hash": canonical_hash(body),
                "fetched_at": utc_now(),
            })
        except Exception as exc:
            manifest["pages_failed"] += 1
            manifest["errors"].append(error_record(category["url"], exc))
            if isinstance(exc, SourceBlocked):
                manifest["status"] = "blocked"
                break

    if manifest["status"] != "blocked":
        if manifest["pages_succeeded"] == manifest["pages_requested"]:
            manifest["status"] = "completed"
        elif manifest["pages_succeeded"]:
            manifest["status"] = "partial"
        else:
            manifest["status"] = "failed"
    manifest["completed_at"] = utc_now()
    (batch_dir / "manifest.json").write_text(json.dumps(manifest, indent=2), encoding="utf-8")
    if manifest["status"] in {"blocked", "failed"}:
        raise SystemExit(f"Lidl fetch stopped with status={manifest['status']}; see {batch_dir / 'manifest.json'}")
    return batch_dir


def main() -> None:
    parser = argparse.ArgumentParser(description="Fetch at most three public Lidl Ireland category pages.")
    parser.add_argument("--output-root", type=Path, default=DEFAULT_DATA_DIR / "raw")
    parser.add_argument("--batch-key", help="Stable idempotency key for a repeated batch")
    args = parser.parse_args()
    print(run(args.output_root, args.batch_key))


if __name__ == "__main__":
    main()

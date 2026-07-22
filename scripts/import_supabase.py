from __future__ import annotations

import argparse
import json
import os
import shutil
import subprocess
import uuid
from pathlib import Path
from typing import Any, Iterable

from scripts.normalization import load_config


PROJECT_ROOT = Path(__file__).resolve().parents[1]
PROCESSED = PROJECT_ROOT / "data" / "processed"


def read_jsonl(path: Path) -> list[dict[str, Any]]:
    return [json.loads(line) for line in path.read_text(encoding="utf-8").splitlines() if line]


def chunks(records: list[dict[str, Any]], size: int) -> Iterable[list[dict[str, Any]]]:
    for index in range(0, len(records), size):
        yield records[index:index + size]


def quote_payload(value: Any, prefix: str = "payload") -> str:
    serialized = json.dumps(value, ensure_ascii=False, separators=(",", ":"))
    tag = prefix
    while f"${tag}$" in serialized:
        tag += "x"
    return f"${tag}${serialized}${tag}$::jsonb"


def sql_text(value: str | None, prefix: str = "text") -> str:
    if value is None:
        return "null"
    tag = prefix
    while f"${tag}$" in value:
        tag += "x"
    return f"${tag}${value}${tag}$"


class Psql:
    def __init__(self) -> None:
        database_url = os.environ.get("SUPABASE_DB_URL")
        if not database_url:
            raise RuntimeError("SUPABASE_DB_URL is required")
        if not shutil.which("psql"):
            raise RuntimeError("psql is required; install the PostgreSQL client")
        self.environment = os.environ.copy()
        self.environment.pop("SUPABASE_DB_URL", None)
        self.environment["PGDATABASE"] = database_url

    def execute(self, query: str) -> str:
        result = subprocess.run(
            ["psql", "--no-psqlrc", "--set", "ON_ERROR_STOP=1", "--quiet"],
            input=query,
            text=True,
            capture_output=True,
            env=self.environment,
        )
        if result.returncode:
            raise RuntimeError(result.stderr.strip() or "psql failed")
        return result.stdout.strip()


def ensure_source(psql: Psql, name: str) -> None:
    config = load_config("data_sources.yml")[name]
    psql.execute(f"""
      insert into public.data_sources
        (name, repository_url, license_name, license_status, notes)
      values (
        {sql_text(name, 'name')},
        {sql_text(config['repository_url'], 'url')},
        {sql_text(config.get('license_name'), 'license')},
        {sql_text(config['license_status'], 'status')},
        {sql_text(config.get('notes'), 'notes')}
      )
      on conflict (name) do update set
        repository_url=excluded.repository_url,
        license_name=excluded.license_name,
        license_status=excluded.license_status,
        notes=excluded.notes;
    """)


def begin_run(psql: Psql, source_name: str, revision: str) -> uuid.UUID:
    run_id = uuid.uuid4()
    psql.execute(f"""
      insert into app_private.etl_import_runs
        (id, source_id, status, source_revision, parser_version)
      select '{run_id}', id, 'running', {sql_text(revision, 'revision')}, '1.0.0'
      from public.data_sources where name={sql_text(source_name, 'source')};
    """)
    return run_id


def finish_run(psql: Psql, run_id: uuid.UUID, status: str, stats: dict[str, Any], error: str | None = None) -> None:
    psql.execute(f"""
      update app_private.etl_import_runs
      set status={sql_text(status, 'status')}, finished_at=now(),
          stats={quote_payload(stats, 'stats')}, error_message={sql_text(error, 'error')}
      where id='{run_id}';
    """)


def import_recipes(psql: Psql, source_name: str, run_id: uuid.UUID, records: list[dict[str, Any]], batch_size: int) -> None:
    for batch in chunks(records, batch_size):
        psql.execute(
            "select app_private.import_recipe_batch("
            f"{sql_text(source_name, 'source')},'{run_id}'::uuid,{quote_payload(batch, 'recipes')});"
        )


def run_source(psql: Psql, source: str, batch_size: int) -> None:
    if source == "howtocook":
        source_name, revision = "HowToCook", "master"
        recipes = read_jsonl(PROCESSED / "howtocook_all.jsonl")
        ensure_source(psql, source_name)
        run_id = begin_run(psql, source_name, revision)
        try:
            import_recipes(psql, source_name, run_id, recipes, batch_size)
            finish_run(psql, run_id, "succeeded", {"recipes": len(recipes)})
        except Exception as exc:
            finish_run(psql, run_id, "failed", {}, str(exc))
            raise
        return

    source_name, revision = "Counterfactual Recipe Generation", "main"
    base = PROCESSED / "counterfactual"
    recipes = read_jsonl(base / "counterfactual_recipes.jsonl")
    substitutions = read_jsonl(base / "counterfactual_substitutions.jsonl")
    transformations = read_jsonl(base / "counterfactual_transformations.jsonl")
    ensure_source(psql, source_name)
    run_id = begin_run(psql, source_name, revision)
    try:
        import_recipes(psql, source_name, run_id, recipes, batch_size)
        psql.execute(
            "select app_private.import_substitution_batch("
            f"{sql_text(source_name, 'source')},{quote_payload(substitutions, 'subs')});"
        )
        psql.execute(
            "select app_private.import_counterfactual_transformations("
            f"{sql_text(source_name, 'source')},{quote_payload(transformations, 'transforms')});"
        )
        finish_run(psql, run_id, "succeeded", {
            "recipes": len(recipes),
            "substitutions": len(substitutions),
            "transformations": len(transformations),
        })
    except Exception as exc:
        finish_run(psql, run_id, "failed", {}, str(exc))
        raise


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--source", choices=("howtocook", "counterfactual", "all"), default="all")
    parser.add_argument("--batch-size", type=int, default=25)
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args()
    selected = ["howtocook", "counterfactual"] if args.source == "all" else [args.source]
    if args.dry_run:
        for source in selected:
            if source == "howtocook":
                print(source, len(read_jsonl(PROCESSED / "howtocook_all.jsonl")))
            else:
                print(source, len(read_jsonl(PROCESSED / "counterfactual" / "counterfactual_recipes.jsonl")))
        return
    psql = Psql()
    for source in selected:
        run_source(psql, source, args.batch_size)


if __name__ == "__main__":
    main()

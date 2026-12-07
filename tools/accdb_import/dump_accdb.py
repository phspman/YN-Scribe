#!/usr/bin/env python3
"""
Clean-room AccDB → JSON dump for NAVFIT98A user DBs and NF98A_Dte lookups.

Reads table/column data only via access-parser. Does not touch NAVFIT98A.exe.
PerformanceTraits is known-unreadable with current open-source parsers; it is
reported in gaps rather than blocking the dump.
"""

from __future__ import annotations

import argparse
import json
import sys
from datetime import date, datetime
from decimal import Decimal
from pathlib import Path
from typing import Any

from access_parser import AccessParser

USER_TABLES = ("Folders", "Reports", "Summary")
DTE_TABLES = (
    "PromotionRecom",
    "PromotionStatus",
    "PhysicalReadiness",
    "TraitPerformance",
    "TraitPerfRel",
    "BilletSubCat",
    "RankRating",
    "OtherRanks",
    "PerDates",
    "StateTbl",
    "PerformanceTraits",
)

# AccDB trait columns → modern Trait raw values used by the Apple app
TRAIT_COLUMN_MAP = {
    "PROF": "professionalKnowledge",
    "EO": "equalOpportunity",
    "MIL": "militaryBearing",
    "TEAM": "teamwork",
    "MIS": "missionAccomplishment",
    "LEAD": "leadership",
    "TAC": "tacticalPerformance",
    "QUAL": "qualityOfWork",
    "PA": "personalJobAccomplishment",
}


def serialize(value: Any) -> Any:
    if value is None:
        return None
    if isinstance(value, (datetime, date)):
        return value.isoformat()
    if isinstance(value, Decimal):
        return float(value)
    if isinstance(value, bytes):
        return None
    if isinstance(value, (int, float, str, bool)):
        return value
    return str(value)


def table_to_rows(table: dict[str, list[Any]]) -> tuple[list[str], list[dict[str, Any]]]:
    if not table:
        return [], []
    columns = list(table.keys())
    row_count = len(table[columns[0]]) if columns else 0
    rows: list[dict[str, Any]] = []
    for index in range(row_count):
        rows.append({column: serialize(table[column][index]) for column in columns})
    return columns, rows


def parse_table_safe(parser: AccessParser, table_name: str) -> dict[str, Any]:
    try:
        columns, rows = table_to_rows(parser.parse_table(table_name))
        return {"columns": columns, "row_count": len(rows), "rows": rows}
    except Exception as exc:  # noqa: BLE001 — surface parser gaps in dump metadata
        return {
            "columns": [],
            "row_count": 0,
            "rows": [],
            "error": f"{type(exc).__name__}: {exc}",
        }


def detect_kind(parser: AccessParser) -> str:
    names = set(parser.catalog.keys())
    if "Reports" in names:
        return "user"
    if "PromotionRecom" in names or "RankRating" in names:
        return "dte"
    return "unknown"


REPO_ROOT = Path(__file__).resolve().parents[2]


def source_label(path: Path) -> str:
    """The database's path from the repo root, so dumps don't record anyone's home folder."""
    try:
        return path.resolve().relative_to(REPO_ROOT).as_posix()
    except ValueError:
        return path.name


def dump_database(path: Path) -> dict[str, Any]:
    parser = AccessParser(str(path))
    kind = detect_kind(parser)
    catalog = sorted(name for name in parser.catalog if not name.startswith(("MSys", "f_")))
    payload: dict[str, Any] = {
        "source": source_label(path),
        "sourceName": path.name,
        "kind": kind,
        "catalog": catalog,
        "tables": {},
        "gaps": [],
        "meta": {
            "traitColumnMap": TRAIT_COLUMN_MAP,
            "generatedBy": "tools/accdb_import/dump_accdb.py",
            "cleanRoom": True,
        },
    }

    target_tables = USER_TABLES if kind == "user" else DTE_TABLES if kind == "dte" else catalog
    for table_name in target_tables:
        if table_name not in parser.catalog:
            payload["gaps"].append(
                {
                    "table": table_name,
                    "status": "missing",
                    "detail": "Table not present in this AccDB catalog.",
                }
            )
            continue
        result = parse_table_safe(parser, table_name)
        payload["tables"][table_name] = result
        if result.get("error"):
            payload["gaps"].append(
                {
                    "table": table_name,
                    "status": "unreadable",
                    "detail": result["error"],
                }
            )

    if kind == "user":
        reports = payload["tables"].get("Reports", {}).get("rows", [])
        payload["summary"] = {
            "reportCount": len(reports),
            "folderCount": payload["tables"].get("Folders", {}).get("row_count", 0),
            "summaryProfileCount": payload["tables"].get("Summary", {}).get("row_count", 0),
            "reportTypes": sorted(
                {row.get("ReportType") for row in reports if row.get("ReportType")}
            ),
        }
    return payload


def write_json(path: Path, payload: dict[str, Any]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def extract_lookups(dte_payload: dict[str, Any]) -> dict[str, Any]:
    """Compact lookup catalog for bundling into the Apple app."""
    tables = dte_payload.get("tables", {})
    lookups = {
        "sourceName": dte_payload.get("sourceName"),
        "promotionRecommendations": tables.get("PromotionRecom", {}).get("rows", []),
        "promotionStatuses": tables.get("PromotionStatus", {}).get("rows", []),
        "physicalReadiness": tables.get("PhysicalReadiness", {}).get("rows", []),
        "traitPerformance": tables.get("TraitPerformance", {}).get("rows", []),
        "traitStandards": tables.get("TraitPerfRel", {}).get("rows", []),
        "billetSubcategories": tables.get("BilletSubCat", {}).get("rows", []),
        "ranks": tables.get("RankRating", {}).get("rows", []),
        "otherRanks": tables.get("OtherRanks", {}).get("rows", []),
        "periodicDates": tables.get("PerDates", {}).get("rows", []),
        "states": tables.get("StateTbl", {}).get("rows", []),
        "gaps": dte_payload.get("gaps", []),
        "traitColumnMap": TRAIT_COLUMN_MAP,
        # TraitID in TraitPerfRel is opaque until PerformanceTraits is readable.
        # Provide the AccDB column order used by FITREP blocks 33–39 (+ EVAL extras).
        "traitIdGuess": [
            {"traitId": 1, "column": "PROF", "block": 33, "key": "professionalKnowledge"},
            {"traitId": 2, "column": "QUAL", "block": None, "key": "qualityOfWork"},
            {"traitId": 3, "column": "EO", "block": 34, "key": "equalOpportunity"},
            {"traitId": 4, "column": "MIL", "block": 35, "key": "militaryBearing"},
            {"traitId": 5, "column": "PA", "block": None, "key": "personalJobAccomplishment"},
            {"traitId": 6, "column": "TEAM", "block": 36, "key": "teamwork"},
            {"traitId": 7, "column": "LEAD", "block": 38, "key": "leadership"},
            {"traitId": 8, "column": "MIS", "block": 37, "key": "missionAccomplishment"},
            {"traitId": 9, "column": "TAC", "block": 39, "key": "tacticalPerformance"},
        ],
    }
    return lookups


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Dump NAVFIT98A AccDB tables to JSON")
    parser.add_argument("accdb", type=Path, help="Path to .accdb file")
    parser.add_argument(
        "-o",
        "--output",
        type=Path,
        help="Output JSON path (default: <name>.json beside input or under --outdir)",
    )
    parser.add_argument("--outdir", type=Path, help="Directory for default output path")
    parser.add_argument(
        "--lookups-out",
        type=Path,
        help="When dumping DTE, also write a compact lookups JSON for the app bundle",
    )
    args = parser.parse_args(argv)

    if not args.accdb.exists():
        print(f"error: AccDB not found: {args.accdb}", file=sys.stderr)
        return 1

    payload = dump_database(args.accdb)
    output = args.output
    if output is None:
        directory = args.outdir or args.accdb.parent
        output = directory / f"{args.accdb.stem}.json"

    write_json(output, payload)
    print(f"wrote {output} kind={payload['kind']} gaps={len(payload['gaps'])}")
    if payload.get("summary"):
        print(f"  reports={payload['summary']['reportCount']} folders={payload['summary']['folderCount']}")

    if args.lookups_out and payload["kind"] == "dte":
        write_json(args.lookups_out, extract_lookups(payload))
        print(f"wrote lookups {args.lookups_out}")

    for gap in payload["gaps"]:
        print(f"  gap: {gap['table']}: {gap['status']} — {gap['detail']}", file=sys.stderr)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

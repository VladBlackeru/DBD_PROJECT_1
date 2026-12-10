"""Load the selected 30 PLDB CSV columns into PostgreSQL staging."""

from __future__ import annotations

import argparse
import csv
import os
import sys
import uuid
from pathlib import Path
from typing import Dict, Iterable, List, Tuple

import psycopg2
from psycopg2.extras import execute_values

PROJECT_ROOT = Path(__file__).resolve().parents[1]
DEFAULT_CSV = PROJECT_ROOT / "data" / "pldb.csv"

# (CSV source column, staging column)
COLUMN_MAP: List[Tuple[str, str]] = [
    ("pldbId", "pldb_id"),
    ("title", "title"),
    ("type", "type_code"),
    ("appeared", "appeared"),
    ("description", "description"),
    ("rank", "rank"),
    ("languageRank", "language_rank"),
    ("lastActivity", "last_activity"),
    ("numberOfUsers", "number_of_users"),
    ("numberOfJobs", "number_of_jobs"),
    ("creators", "creators"),
    ("originCommunity", "origin_community"),
    ("country", "country"),
    ("website", "website"),
    ("wikipedia", "wikipedia_url"),
    ("reference", "reference_url"),
    ("githubRepo", "github_repo_url"),
    ("githubRepo.stars", "github_stars"),
    ("githubRepo.forks", "github_forks"),
    ("githubRepo.issues", "github_issues"),
    ("githubRepo.subscribers", "github_subscribers"),
    ("wikipedia.summary", "wikipedia_summary"),
    ("wikipedia.pageId", "wikipedia_page_id"),
    ("wikipedia.dailyPageViews", "wikipedia_daily_page_views"),
    ("wikipedia.backlinksCount", "wikipedia_backlinks_count"),
    ("isOpenSource", "is_open_source"),
    ("features.hasComments", "has_comments"),
    ("features.hasLineComments", "has_line_comments"),
    ("features.hasStrings", "has_strings"),
    ("features.hasPrintDebugging", "has_print_debugging"),
]

STAGING_COLUMNS = [target for _, target in COLUMN_MAP]


def get_connection():
    """Use environment variables; .pgpass may be used instead of DB_PASSWORD."""
    return psycopg2.connect(
        host=os.getenv("DB_HOST", "localhost"),
        port=os.getenv("DB_PORT", "5432"),
        dbname=os.getenv("DB_NAME", "programming_languages_db"),
        user=os.getenv("DB_USER", "postgres"),
        password=os.getenv("DB_PASSWORD") or "177013",
        connect_timeout=15,
    )


def read_csv(csv_path: Path) -> List[Tuple[int, Dict[str, str]]]:
    if not csv_path.is_file():
        raise FileNotFoundError(f"CSV file was not found: {csv_path}")

    # Wikipedia summaries can be relatively long.
    csv.field_size_limit(sys.maxsize)
    records: List[Tuple[int, Dict[str, str]]] = []

    with csv_path.open("r", encoding="utf-8-sig", newline="") as handle:
        reader = csv.DictReader(handle)
        if reader.fieldnames is None:
            raise ValueError("The CSV file does not contain a header row.")

        missing = [source for source, _ in COLUMN_MAP if source not in reader.fieldnames]
        if missing:
            raise ValueError(f"The CSV is missing required columns: {missing}")

        for row_number, row in enumerate(reader, start=1):
            record = {}
            for source, target in COLUMN_MAP:
                value = row.get(source)
                # Preserve raw source content; empty CSV cells remain empty strings.
                record[target] = value if value is not None else ""
            records.append((row_number, record))

    return records


def load_csv(csv_path: Path) -> str:
    records = read_csv(csv_path)
    batch_id = str(uuid.uuid4())
    connection = get_connection()

    try:
        # Commit the batch header first so a failed load can be logged.
        with connection:
            with connection.cursor() as cursor:
                cursor.execute(
                    """
                    INSERT INTO staging.etl_batches
                        (batch_id, source_file, status, rows_read)
                    VALUES (%s, %s, 'LOADING', %s)
                    """,
                    (batch_id, csv_path.name, len(records)),
                )

        insert_columns = ["batch_id", "source_row_number", *STAGING_COLUMNS]
        column_sql = ", ".join(insert_columns)
        values_template = "(" + ", ".join(["%s"] * len(insert_columns)) + ")"
        insert_sql = (
            f"INSERT INTO staging.language_raw ({column_sql}) VALUES %s"
        )

        values = []
        for row_number, record in records:
            values.append(
                (batch_id, row_number, *[record[column] for column in STAGING_COLUMNS])
            )

        with connection:
            with connection.cursor() as cursor:
                execute_values(
                    cursor,
                    insert_sql,
                    values,
                    template=values_template,
                    page_size=500,
                )
                cursor.execute(
                    """
                    UPDATE staging.etl_batches
                    SET status = 'LOADED', finished_at = clock_timestamp(),
                        rows_read = %s, error_message = NULL
                    WHERE batch_id = %s
                    """,
                    (len(records), batch_id),
                )

        print(f"Loaded {len(records):,} rows into staging.language_raw.")
        print(f"Batch ID: {batch_id}")
        return batch_id

    except Exception as exc:
        connection.rollback()
        try:
            with connection:
                with connection.cursor() as cursor:
                    cursor.execute(
                        """
                        UPDATE staging.etl_batches
                        SET status = 'FAILED', finished_at = clock_timestamp(),
                            error_message = %s
                        WHERE batch_id = %s
                        """,
                        (str(exc)[:4000], batch_id),
                    )
        except Exception:
            # Keep the original exception; a database outage may also prevent logging.
            pass
        raise
    finally:
        connection.close()


def main() -> None:
    parser = argparse.ArgumentParser(description="Load the 30 selected PLDB fields to PostgreSQL staging.")
    parser.add_argument("--csv", type=Path, default=DEFAULT_CSV, help="Path to pldb.csv")
    args = parser.parse_args()

    try:
        load_csv(args.csv.resolve())
    except Exception as exc:
        print(f"LOAD FAILED: {exc}", file=sys.stderr)
        raise SystemExit(1)


if __name__ == "__main__":
    main()

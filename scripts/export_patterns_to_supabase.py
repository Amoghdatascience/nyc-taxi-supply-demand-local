"""Publish the temporal dbt marts from BigQuery to Supabase for the dashboard.

Copies
    <project>.<dataset>.mart_temporal_patterns  -> public.temporal_patterns  (168 rows)
    <project>.<dataset>.mart_monthly_patterns   -> public.monthly_patterns   (12 rows)

Each table is replaced in one transaction, so the dashboard never reads a
half-written table. Run after `dbt build`.

Usage:
    python scripts/export_patterns_to_supabase.py
    python scripts/export_patterns_to_supabase.py --project my-proj --dataset my_dataset

Auth: BigQuery via Application Default Credentials (gcloud auth
application-default login, same as dbt). Supabase via SUPABASE_DB_URL from the
environment or .env at the repo root. Never prints the connection string.
"""
import argparse
import os
import sys

import pandas as pd
import psycopg2
from psycopg2.extras import execute_values

try:
    from dotenv import load_dotenv
    load_dotenv()
except ImportError:
    pass

DEFAULT_PROJECT = "hardy-geo-portofolio"
DEFAULT_DATASET = "geoops_dbt_dev"

# mart -> (target table, primary key, expected row count)
TABLES = {
    "mart_temporal_patterns": ("temporal_patterns", ["day_of_week", "hour_of_day"], 168),
    "mart_monthly_patterns": ("monthly_patterns", ["year", "month"], 12),
}


def pg_type(dtype) -> str:
    # BigQuery DATE arrives as db-dtypes "dbdate" (month_start).
    if str(dtype) == "dbdate":
        return "DATE"
    if pd.api.types.is_integer_dtype(dtype):
        return "BIGINT"
    if pd.api.types.is_float_dtype(dtype):
        return "DOUBLE PRECISION"
    if pd.api.types.is_bool_dtype(dtype):
        return "BOOLEAN"
    if pd.api.types.is_datetime64_any_dtype(dtype):
        return "TIMESTAMP"
    return "TEXT"


def to_python(value):
    """numpy/pandas scalars -> plain Python values psycopg2 can adapt."""
    if value is None or (not isinstance(value, str) and pd.isna(value)):
        return None
    if isinstance(value, pd.Timestamp):
        return value.to_pydatetime()
    return value.item() if hasattr(value, "item") else value


def replace_table(conn, table: str, key: list, df: pd.DataFrame) -> None:
    columns = ", ".join(f'"{c}" {pg_type(df[c].dtype)}' for c in df.columns)
    names = ", ".join(f'"{c}"' for c in df.columns)
    pk = ", ".join(f'"{c}"' for c in key)
    rows = [tuple(to_python(v) for v in row) for row in df.itertuples(index=False)]

    with conn:  # one transaction: drop + create + load, or nothing
        with conn.cursor() as cur:
            cur.execute(f'DROP TABLE IF EXISTS public."{table}"')
            cur.execute(f'CREATE TABLE public."{table}" ({columns}, PRIMARY KEY ({pk}))')
            execute_values(cur, f'INSERT INTO public."{table}" ({names}) VALUES %s', rows)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--project", default=os.environ.get("BQ_PROJECT", DEFAULT_PROJECT))
    parser.add_argument("--dataset", default=os.environ.get("BQ_DATASET", DEFAULT_DATASET))
    args = parser.parse_args()

    db_url = os.environ.get("SUPABASE_DB_URL")
    if not db_url:
        print("SUPABASE_DB_URL is not set", file=sys.stderr)
        return 1

    from google.cloud import bigquery  # imported late: only this script needs it

    bq = bigquery.Client(project=args.project)
    frames = {}
    for mart, (table, key, expected) in TABLES.items():
        df = bq.query(f"SELECT * FROM `{args.project}.{args.dataset}.{mart}`").to_dataframe()
        if len(df) != expected:
            print(f"{mart}: expected {expected} rows, got {len(df)} - not exporting", file=sys.stderr)
            return 2
        frames[table] = (key, df)
        print(f"read {mart}: {len(df)} rows")

    try:
        conn = psycopg2.connect(db_url, connect_timeout=20)
    except psycopg2.OperationalError as e:
        print(f"Supabase connect FAILED ({type(e).__name__}) - project may be paused", file=sys.stderr)
        return 3

    try:
        for table, (key, df) in frames.items():
            replace_table(conn, table, key, df)
            print(f"wrote public.{table}: {len(df)} rows")
    finally:
        conn.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())

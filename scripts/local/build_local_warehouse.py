"""Build the local DuckDB warehouse: the Flow 4 enrichment, without Spark or BigQuery.

Reproduces spark/flow4_h3_enrichment.py step for step and writes the same
table dbt reads, geoops_raw.yellow_trips_h3_enriched, into a DuckDB file:

  1. Read each month separately and cast to the common schema (D-045/D-045a:
     January 2023 uses different column types from Feb-Dec).
  2. Apply the D-040 trip filters (identical predicates).
  3. Join LocationID -> h3_res8 for pickup and dropoff (D-041/D-044) from the
     committed dbt seed, exactly as flow_04 rebuilds its lookup (D-059).
  4. Derive day_of_week (0=Monday) and hour_of_day from the pickup timestamp.

It also installs a few BigQuery-compatible SQL macros (safe_divide, countif)
so the dbt models run unchanged on DuckDB.

Usage:
    python scripts/local/build_local_warehouse.py
    python scripts/local/build_local_warehouse.py --tlc-dir ~/nyc_taxi_data

Inputs:  --tlc-dir (else $NYC_TLC_DIR, else local_data/tlc)
Output:  --duckdb  (else $NYC_LOCAL_DUCKDB, else local_data/nyc_taxi.duckdb)
"""
import argparse
import os
import sys
import time
from pathlib import Path

import duckdb

REPO = Path(__file__).resolve().parents[2]
SEED = REPO / "dbt" / "nyc_taxi_supply_demand" / "seeds" / "location_h3_zone_lookup.csv"
DEFAULT_TLC = Path(os.environ.get("NYC_TLC_DIR", REPO / "local_data" / "tlc")).expanduser()
DEFAULT_DB = Path(os.environ.get("NYC_LOCAL_DUCKDB", REPO / "local_data" / "nyc_taxi.duckdb")).expanduser()

# Same columns and casts as COMMON_COLS in spark/flow4_h3_enrichment.py.
COMMON_COLS = """
    cast(VendorID as bigint)               as VendorID,
    cast(tpep_pickup_datetime as timestamp)  as tpep_pickup_datetime,
    cast(tpep_dropoff_datetime as timestamp) as tpep_dropoff_datetime,
    cast(passenger_count as double)        as passenger_count,
    cast(trip_distance as double)          as trip_distance,
    cast(RatecodeID as double)             as RatecodeID,
    cast(store_and_fwd_flag as varchar)    as store_and_fwd_flag,
    cast(PULocationID as bigint)           as PULocationID,
    cast(DOLocationID as bigint)           as DOLocationID,
    cast(payment_type as bigint)           as payment_type,
    cast(fare_amount as double)            as fare_amount,
    cast(extra as double)                  as extra,
    cast(mta_tax as double)                as mta_tax,
    cast(tip_amount as double)             as tip_amount,
    cast(tolls_amount as double)           as tolls_amount,
    cast(improvement_surcharge as double)  as improvement_surcharge,
    cast(total_amount as double)           as total_amount,
    cast(congestion_surcharge as double)   as congestion_surcharge,
    cast(airport_fee as double)            as airport_fee
"""

# D-040, predicate for predicate. Spark's cast("int") truncates toward zero,
# which trunc() reproduces for passenger_count.
D040_FILTER = """
    tpep_pickup_datetime is not null
    and tpep_dropoff_datetime is not null
    and tpep_dropoff_datetime > tpep_pickup_datetime
    and epoch(tpep_dropoff_datetime) - epoch(tpep_pickup_datetime) <= 10800
    and PULocationID is not null
    and DOLocationID is not null
    and PULocationID not in (264, 265)
    and DOLocationID not in (264, 265)
    and passenger_count is not null
    and trunc(passenger_count) between 1 and 8
    and trip_distance is not null
    and trip_distance between 0.1 and 100.0
    and fare_amount is not null
    and fare_amount between 2.50 and 500.0
    and total_amount is not null
    and total_amount between 2.50 and 500.0
"""

# BigQuery functions the dbt models use that DuckDB lacks. Macros persist in
# the database file, so dbt (via dbt-duckdb) can call them like built-ins.
BIGQUERY_SHIMS = [
    "create or replace macro safe_divide(a, b) as case when b = 0 then null else a / b end",
    "create or replace macro countif(x) as count_if(x)",
]


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--tlc-dir", type=Path, default=DEFAULT_TLC)
    parser.add_argument("--duckdb", type=Path, default=DEFAULT_DB)
    parser.add_argument("--year", type=int, default=2023)
    args = parser.parse_args()

    tlc_dir, db_path = args.tlc_dir.expanduser(), args.duckdb.expanduser()
    files = [tlc_dir / f"yellow_tripdata_{args.year}-{m:02d}.parquet" for m in range(1, 13)]
    missing = [f.name for f in files if not f.exists()]
    if missing:
        print(f"Missing TLC files in {tlc_dir}: {', '.join(missing)}\n"
              f"Run: python scripts/local/download_tlc.py --tlc-dir {tlc_dir}", file=sys.stderr)
        return 1

    db_path.parent.mkdir(parents=True, exist_ok=True)
    started = time.time()
    con = duckdb.connect(str(db_path))
    for shim in BIGQUERY_SHIMS:
        con.execute(shim)
    con.execute("create schema if not exists geoops_raw")

    # Step 1: per-month read + cast, then union (D-045).
    months = "\nunion all by name\n".join(
        f"select {COMMON_COLS} from read_parquet('{f.as_posix()}')" for f in files)
    con.execute(f"create or replace temp table raw_trips as {months}")
    raw = con.execute("select count(*) from raw_trips").fetchone()[0]
    print(f"[Step 1] Raw rows:      {raw:,}")

    # Step 2: D-040 filters.
    con.execute(f"create or replace temp table filtered as select * from raw_trips where {D040_FILTER}")
    filtered = con.execute("select count(*) from filtered").fetchone()[0]
    print(f"[Step 2] After filter:  {filtered:,} ({(raw - filtered) / raw:.1%} dropped)")

    # Step 3: H3 lookup join (left join + drop nulls, as Spark does).
    con.execute(f"""
        create or replace temp table lookup as
        select cast(location_id as bigint) as LocationID, h3_res8
        from read_csv('{SEED.as_posix()}', header = true)
    """)
    # Step 4: temporal features from the pickup timestamp (D-042).
    con.execute("""
        create or replace table geoops_raw.yellow_trips_h3_enriched as
        select
            f.*,
            pu.h3_res8                                   as h3_pickup_res8,
            dr.h3_res8                                   as h3_dropoff_res8,
            cast(isodow(f.tpep_pickup_datetime) - 1 as integer) as day_of_week,  -- 0=Monday
            cast(hour(f.tpep_pickup_datetime) as integer)       as hour_of_day
        from filtered f
        left join lookup pu on f.PULocationID = pu.LocationID
        left join lookup dr on f.DOLocationID = dr.LocationID
        where pu.h3_res8 is not null and dr.h3_res8 is not null
    """)
    final = con.execute("select count(*) from geoops_raw.yellow_trips_h3_enriched").fetchone()[0]
    print(f"[Step 3] Final rows:    {final:,} ({filtered - final:,} null H3 dropped)")
    print(f"Wrote geoops_raw.yellow_trips_h3_enriched to {db_path} in {time.time() - started:.0f}s")
    con.close()
    return 0


if __name__ == "__main__":
    sys.exit(main())

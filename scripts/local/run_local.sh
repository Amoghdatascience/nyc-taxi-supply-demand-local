#!/usr/bin/env bash
# Local mode, end to end, no Google Cloud:
#   download TLC 2023 -> DuckDB enrichment (Flow 4 twin) -> dbt build -> dashboard
#
# Usage (from anywhere):
#   bash scripts/local/run_local.sh              # everything, then open the dashboard
#   bash scripts/local/run_local.sh --no-serve   # build only
#
# Env overrides: NYC_TLC_DIR (Parquet folder), NYC_LOCAL_DUCKDB (warehouse file),
#                PYTHON (interpreter with streamlit + scripts/local deps), PORT (default 8501)
set -euo pipefail

REPO="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
PYTHON="${PYTHON:-$REPO/.venv/bin/python}"
export NYC_TLC_DIR="${NYC_TLC_DIR:-$REPO/local_data/tlc}"
export NYC_LOCAL_DUCKDB="${NYC_LOCAL_DUCKDB:-$REPO/local_data/nyc_taxi.duckdb}"
# Local mode reads DuckDB; an inherited Supabase URL would switch the dashboard back.
unset SUPABASE_DB_URL

if [[ ! -x "$PYTHON" ]]; then
  echo "No Python at $PYTHON. Create the venv first:" >&2
  echo "  python3.12 -m venv .venv && .venv/bin/pip install -r streamlit/requirements.txt -r scripts/local/requirements.txt" >&2
  exit 1
fi

echo "== 1/4 Download TLC 2023 Parquet -> $NYC_TLC_DIR"
"$PYTHON" "$REPO/scripts/local/download_tlc.py" --tlc-dir "$NYC_TLC_DIR"

echo "== 2/4 Enrich trips into DuckDB -> $NYC_LOCAL_DUCKDB"
"$PYTHON" "$REPO/scripts/local/build_local_warehouse.py" --tlc-dir "$NYC_TLC_DIR" --duckdb "$NYC_LOCAL_DUCKDB"

echo "== 3/4 dbt build (target: local)"
cd "$REPO/dbt/nyc_taxi_supply_demand"
"$(dirname "$PYTHON")/dbt" build --profiles-dir "$REPO/local" --target local

if [[ "${1:-}" == "--no-serve" ]]; then
  echo "Built. Start the dashboard with: $PYTHON -m streamlit run streamlit/app.py --server.headless true"
  exit 0
fi

echo "== 4/4 Dashboard -> http://localhost:${PORT:-8501}  (Ctrl+C to stop)"
cd "$REPO"
# headless: skip Streamlit's first-run email prompt, which blocks the server
# from starting until it is answered in the terminal.
exec "$PYTHON" -m streamlit run streamlit/app.py \
  --server.headless true --server.port "${PORT:-8501}" --browser.gatherUsageStats false

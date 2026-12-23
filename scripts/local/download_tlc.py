"""Download TLC Yellow Taxi 2023 Parquet for local mode (no Google Cloud).

Same files flow_01 lands in GCS, straight from the official TLC CloudFront
endpoint (~606 MB for 12 months). Existing files are skipped, and each file is
written to a .part file first, so an interrupted run never leaves a truncated
Parquet behind.

Usage:
    python scripts/local/download_tlc.py                  # all 12 months
    python scripts/local/download_tlc.py --months 1 2 3   # a subset
    python scripts/local/download_tlc.py --tlc-dir ~/nyc_taxi_data

Destination: --tlc-dir, else $NYC_TLC_DIR, else local_data/tlc (gitignored).
"""
import argparse
import os
import sys
import urllib.request
from pathlib import Path

URL = "https://d37ci6vzurychx.cloudfront.net/trip-data/yellow_tripdata_{year}-{month:02d}.parquet"
REPO = Path(__file__).resolve().parents[2]
DEFAULT_DIR = Path(os.environ.get("NYC_TLC_DIR", REPO / "local_data" / "tlc")).expanduser()


def download(url: str, dest: Path) -> None:
    part = dest.with_suffix(".parquet.part")
    with urllib.request.urlopen(url, timeout=120) as response, open(part, "wb") as out:
        total = int(response.headers.get("Content-Length", 0))
        done = 0
        while chunk := response.read(1 << 20):
            out.write(chunk)
            done += len(chunk)
            if total:
                print(f"\r  {dest.name}: {done / total:6.1%} of {total / 2**20:.0f} MB", end="", flush=True)
    part.rename(dest)
    print()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--tlc-dir", type=Path, default=DEFAULT_DIR)
    parser.add_argument("--year", type=int, default=2023)
    parser.add_argument("--months", type=int, nargs="+", default=list(range(1, 13)))
    args = parser.parse_args()

    tlc_dir = args.tlc_dir.expanduser()
    tlc_dir.mkdir(parents=True, exist_ok=True)
    print(f"TLC Parquet -> {tlc_dir}")

    for month in args.months:
        dest = tlc_dir / f"yellow_tripdata_{args.year}-{month:02d}.parquet"
        if dest.exists() and dest.stat().st_size > 0:
            print(f"  {dest.name}: already downloaded")
            continue
        try:
            download(URL.format(year=args.year, month=month), dest)
        except OSError as error:
            print(f"\n  {dest.name}: download FAILED ({error})", file=sys.stderr)
            return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

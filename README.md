# NYC Taxi Supply–Demand Gap Analysis

**Where does NYC's taxi fleet sit idle while riders go unserved — and what does that cost?**

> **About this repository.** This is an extended version of
> [mahardisetyoso/nyc_taxi_supply_demand_analysis](https://github.com/mahardisetyoso/nyc_taxi_supply_demand_analysis)
> by Mahardi Setyoso (MIT licensed; original history and credits kept). It adds:
>
> - **Local mode:** the whole pipeline runs on a laptop from the public TLC files, with no Google Cloud or Supabase account ([details](#run-it-without-google-cloud-local-mode), D-062).
> - **Time-of-day heatmap and monthly seasonality:** business question 3 is answered on the dashboard (D-061).
> - **Corrected temporal rates:** `mart_temporal_patterns` divides totals instead of averaging ratios (D-055 applied, D-061).
> - **Per-zone fare pricing:** revenue loss uses each zone's own average fare, and the flat $18.50 method stays available as an option (D-061).

## Final Result (local mode, real 2023 data)

Built locally from all 12 months of 2023 TLC Yellow Taxi data: 34,955,847 enriched trips, the same count as the original BigQuery table.

![Dashboard overview: KPIs, zone map and key findings](asset/local_dashboard_overview.jpg)

![Time of day and seasonality: weekday × hour heatmap of unmet demand and monthly chart](asset/local_dashboard_temporal.jpg)

| | Original method (flat $18.50 fare) | Per-zone fare (this repo's default) |
|---|---|---|
| Estimated revenue loss | $81.6M | **$161.1M** |
| JFK Airport | $26.3M | **$88.4M** (average fare $62.15, 79.1% unmet) |
| LaGuardia Airport | $15.0M | **$34.5M** (average fare $42.43) |
| Queens / Manhattan | $44.0M / $37.6M | **$128.8M / $32.3M** |
| Zones: undersupplied / oversupplied | 13 / 159 | 13 / 159 |

- **When:** the gap is widest late at night (Monday 01:00: 46.1% of pickups unmet) and narrowest at midday (Thursday 13:00: 9.3%).
- **Seasonality is weak:** the monthly unmet rate stays between 13.2% and 14.6%, highest in July–August. May is the busiest month (3.22M pickups).

The original figures below (TL;DR, Key Findings) were computed with the flat fare. Reproduce them with `dbt build --vars '{revenue_fare_source: flat}'`.

---

## Original Project

An end-to-end geospatial data pipeline that quantifies the supply–demand mismatch across New York City at H3 hexagon resolution, using a full year of TLC Yellow Taxi trip records.

![Dashboard overview](asset/dashboard_kpi.jpg)
**[🚀 Live Dashboard →](https://nyctaxisupplydemandanalysis.streamlit.app)** (the original author's deployment)
---

## TL;DR

- **$81.6M/year** in estimated lost revenue, concentrated in just **13 undersupplied zones**.
- Meanwhile **159 zones are oversupplied** — taxis are in the wrong place, not in short supply.
- **The story is fleet *misallocation*, not a shortage.** Rebalancing beats expanding the fleet.
- **JFK Airport alone** accounts for **$26.3M (32% of total loss)** at a 79% unmet-demand rate. LaGuardia and the Garment District (Penn Station catchment) follow.

> The core takeaway is an operations decision, not a metric: where you move existing supply matters more than how much supply you add.

---

## The Problem

Most taxi/ride-hailing "demand heatmaps" stop at *where rides happen*. That answers nothing actionable — high-volume zones are obvious. The operationally useful question is the **gap**: where does demand systematically outrun the supply that actually shows up, and where does supply sit idle?

This project frames every H3 cell in NYC on a supply–demand axis and turns the gap into a dollar figure an operations team could act on.

### Questions this answers

1. **Which zones are consistently high-demand but low-supply?** → 13 undersupplied zones, isolated from 159 oversupplied ones.
2. **What is the estimated revenue loss from the gap?** → ~$81.6M/year (upper bound — see Limitations).
3. **What predictable temporal patterns exist by hour/day and by month?** → weekday × hour heatmap and monthly seasonality chart on the dashboard (`mart_temporal_patterns`, `mart_monthly_patterns`).

---

## What I Built

A production-shaped pipeline: ingestion → warehouse transform → spatial enrichment → serving.

![Architecture](asset/architecture.svg)

The same pipeline as an **interactive diagram** — a guided tour through ingest, warehouse and serving,
with every component linked to the code that implements it:

![Guided architecture tour](asset/architecture-guided-tour.gif)

> The tour above is a recording. For the real thing — pan/zoom, search, relationship tracing,
> per-node source references, light/dark and PNG/SVG export — open
> [`asset/architecture-interactive.html`](asset/architecture-interactive.html) locally.
> GitHub displays HTML files as source rather than rendering them.

| Stage | What happens |
|---|---|
| **Ingestion** | TLC trip Parquet pulled directly from CloudFront; OSM street network and taxi-zone geometries staged to object storage. Orchestrated with Kestra. |
| **Processing** | PySpark on ephemeral Dataproc clusters handles ~35M rows, schema-evolution across the 2023 mid-year format change, and H3 indexing. |
| **Warehouse** | BigQuery raw + dbt models (staging → intermediate → marts), materialization tuned per layer, with data tests as regression guardrails. |
| **Spatial layer** | PostGIS (Supabase) for `ST_Within` borough validation and `ST_Buffer` transit-hub proximity. |
| **Serving** | Streamlit dashboard — 2D/3D H3 hexagon map, KPIs, findings, and a zone detail table. |

---

## Data

| Source | Detail |
|---|---|
| **TLC Yellow Taxi 2023** | Full year, direct Parquet from the official TLC CloudFront endpoint (not the Socrata mirror). ~35M rows after filtering. |
| **NYC Taxi Zones** | GeoJSON (NYC Open Data) — dual purpose: H3 polyfill bounding + zone-name lookup. |
| **OSM street network** | Geofabrik NY State extract — 72,005 drivable segments. |
| **H3 grid** | Res-8, generated with `h3-py` — ~1,070 cells over NYC. |

Trip data is pulled directly from the official TLC endpoint (full year, not the 6-month Socrata mirror):

```
https://d37ci6vzurychx.cloudfront.net/trip-data/yellow_tripdata_2023-{01..12}.parquet
```

---

## Methodology

**Spatial unit.** Every metric is computed per H3 res-8 cell, then rolled up to TLC zone for reporting.

**Supply & demand (and its honest limit).** Demand = pickups per cell; supply = dropoffs per cell. This is a **pickup–dropoff asymmetry proxy**, *not* real-time driver availability — a dropoff is where a driver *became* available, not a guarantee they stayed. This proxy is stated plainly because pretending otherwise would be the dishonest move; the asymmetry is still a strong directional signal for where fleet sits relative to where it's hailed.

**The metric that almost shipped broken (D-055).** The first version averaged per-cell ratios up to the zone level. Sparse buckets (e.g. demand=1, supply=42) produced rates like **−41**, poisoning zone averages and surfacing nonsense. The fix: **aggregate totals, then divide once** — `unmet_rate = (Σdemand − Σsupply) / Σdemand` — never average ratios. dbt range and accepted-value tests now block this regression. This same trap is re-checked at the zone-summary layer.

**Filtering.** A 500-trip/year minimum drops low-volume cells that would otherwise game the gap rankings (243 → 185 reported cells).

**Classification.** A ±10% band: supply/demand ratio 0.9–1.1 = balanced, below = undersupplied, above = oversupplied. Revenue loss is attributed to **undersupplied zones only**.

**Revenue pricing.** Revenue loss = estimated unmet trips × the cell's own 2023 average `fare_amount` (total fare ÷ total pickups), falling back to a flat $18.50 where a cell has no fare data. Airport cells average far above the city mean, so a single flat fare understated them. The original flat-fare method is kept behind a dbt var: `dbt build --vars '{revenue_fare_source: flat}'`.

> The headline figures in the original sections of this README ($81.6M, JFK $26.3M, …) were computed with the flat $18.50 fare. With the default `cell_avg` pricing, the same data gives $161.1M (see [Final Result](#final-result-local-mode-real-2023-data)).

**Temporal patterns.** `mart_temporal_patterns` (weekday × hour) and `mart_monthly_patterns` (month) follow the same rule as D-055: totals first, divide once. Their unmet demand rate sums each cell's shortfall, `max(0, pickups − dropoffs)`, before dividing by total pickups, so oversupply in one zone never cancels undersupply in another. Months date demand by pickup and supply by dropoff.

---

## Key Findings

> 📊 **See findings interactively:** [nyctaxisupplydemandanalysis.streamlit.app](https://nyctaxisupplydemandanalysis.streamlit.app)
- **Fleet misallocation is the headline.** 159 oversupplied vs 13 undersupplied — the system has enough taxis, in the wrong cells.
- **JFK Airport:** $26.3M lost, 79% unmet demand — the single largest opportunity.
- **LaGuardia Airport:** ~$15.0M, surfaced only after the metric fix.
- **Garment District (within 800m of Penn Station):** ~$11.4M — a commuter-exit gap revealed by `ST_Buffer` proximity analysis.
- **By borough:** Queens ~$44.0M (airport-driven), Manhattan ~$37.6M (commuter-driven). Brooklyn and the Bronx show no undersupplied zones.
- **Road access is not the constraint.** Undersupplied zones average 113.8 road 
  segments vs 95.1 for oversupplied — taxis avoid the most accessible, 
  highest-demand zones. LaGuardia (9 segments, $15M lost) and JFK (192 segments, 
  $26M lost) are both severely undersupplied regardless of physical access. 
  This confirms a dispatch/positioning problem, not infrastructure.

---

## Honest Limitations

A portfolio that hides its caveats is less trustworthy, not more. The known boundaries of this analysis:

1. **Revenue loss is an estimated upper bound**, not observed lost revenue. It prices every estimated unmet trip at the cell's average fare; real captured revenue would be lower due to elasticity and substitution. `fare_amount` excludes tips, tolls and surcharges, which pulls the other way but does not offset the trip-count assumption.
2. **Supply/demand is a dropoff/pickup proxy** (see Methodology) — it approximates fleet position, not live driver state.
3. **One year, one mode.** 2023 Yellow Taxi only — no green cabs, no FHV/rideshare, no seasonality across years.
4. **Marble Hill anomaly:** labeled Manhattan administratively but spatially in the Bronx (Harlem Ship Canal, rerouted 1895). Both labels are correct in their own frame; $0 revenue impact. Surfaced by `ST_Within` validation — included to show the spatial check works.
5. **Spatial validation:** 181/185 cells matched a borough polygon; 180/181 label-correct; 4 cells sit on water/boundary edges with $0 loss.

---

## Tech Stack

| Layer | Tool |
|---|---|
| Orchestration | Kestra (Docker Compose) |
| Infrastructure | Terraform + GCP |
| Processing | PySpark on ephemeral Dataproc |
| Warehouse | BigQuery |
| Transformation | dbt (staging / intermediate / marts) + data tests |
| Spatial DB | PostGIS (Supabase) |
| Serving | Streamlit + pydeck |
| Spatial indexing | H3 (res-8) |
| Geospatial libs | GeoPandas, Shapely, h3-py, osmium-tool |

---

## Run It Locally

```bash
# 1. Clone + virtualenv
git clone https://github.com/mahardisetyoso/nyc_taxi_supply_demand_analysis
cd nyc_taxi_supply_demand_analysis
python -m venv .venv && source .venv/bin/activate    # Windows: .\.venv\Scripts\Activate.ps1
pip install -r requirements.txt

# 2. Configure env (.env in project root, gitignored)
#    SUPABASE_DB_URL=postgresql://...
#    NYC_APP_TOKEN=...

# 3. Auth GCP for dbt (ADC oauth) and verify
gcloud auth application-default login
cd dbt/nyc_taxi_supply_demand && dbt debug && dbt build

# 4. Publish the temporal marts to Supabase (heatmap + seasonality charts)
cd ../.. && python scripts/export_patterns_to_supabase.py

# 5. Launch dashboard
streamlit run streamlit/app.py
```

### Run it without Google Cloud (local mode)

Everything above needs the author's GCP project and Supabase database. Local mode rebuilds
the same warehouse on your laptop from the public TLC files: no cloud account, no credentials.

```bash
python3.12 -m venv .venv
.venv/bin/pip install -r streamlit/requirements.txt -r scripts/local/requirements.txt
bash scripts/local/run_local.sh        # download -> enrich -> dbt build -> dashboard
```

| Step | Production | Local mode |
|---|---|---|
| Ingest | Kestra flow_01 → GCS | `scripts/local/download_tlc.py` (~606 MB, same CloudFront files) |
| Enrich | Spark on Dataproc (flow_04) | `scripts/local/build_local_warehouse.py`: same casts, D-040 filters, H3 lookup |
| Warehouse | BigQuery + dbt | DuckDB + dbt (`--target local`, profile in `local/profiles.yml`) |
| Serving DB | Supabase / PostGIS | the DuckDB file; the dashboard picks it when `SUPABASE_DB_URL` is unset |

Local mode reproduces production exactly: **34,955,847 enriched trips**, and with
`--vars '{revenue_fare_source: flat}'` the published **$81.6M**, 13 undersupplied / 159
oversupplied zones, JFK $26.3M at 79.1% unmet. Not available locally: the OSM road-density
section (needs PostGIS). The transit-hub table uses a centroid-distance twin of the
PostGIS 800 m buffer. The whole build takes about a minute after the download. See D-062.

---

## Decisions Log

Every non-obvious technical choice is recorded in [`DECISIONS.md`](DECISIONS.md) (D-001 … D-058), including schema-evolution handling, the rate-aggregation fix (D-055), the local-dev migration (D-056), and the Supabase keepalive (D-058).

Component-by-component data flow, operations, and known gaps are in [`ARCHITECTURE.md`](ARCHITECTURE.md).

---

## About

Built by **Mahardi Setyoso** — 8 years in geospatial product operations, transitioning into geospatial data engineering. This project is original problem framing, not a course exercise: the supply–demand gap question, the H3 methodology, and the operations-oriented insight are the point.

The extensions in this repository (local mode, temporal heatmap and seasonality, per-zone fare pricing; D-061, D-062) are by **Amogh Naik**.
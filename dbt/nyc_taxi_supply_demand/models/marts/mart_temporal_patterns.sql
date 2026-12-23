{{ config(materialized='table') }}

-- GRAIN: one row per (day_of_week × hour_of_day) — 168 rows, city-wide.
--
-- D-055 applies here too: rates come from summed totals, never from
-- averaging bucket ratios. avg(bucket_supply_demand_ratio) — the previous
-- version — let a cell with demand=1, supply=42 count as much as JFK.
--
-- Why two different rates:
--   supply_demand_ratio = Σsupply / Σdemand across the whole city. Every trip
--     is one pickup and one dropoff, so city-wide this sits close to 1 in
--     every hour; it shows the city's net flow, not where the gaps are.
--   unmet_demand_rate   = Σ max(0, demand − supply) per cell / Σdemand.
--     Shortfalls are summed cell by cell first, so oversupply in Midtown
--     cannot cancel undersupply at JFK. This is the gap measure to plot.
-- Sparse cells contribute their (tiny) trip counts, not an extreme ratio.

with gap as (
    select * from {{ ref('int_supply_demand_gap') }}
),

totals as (
    select
        day_of_week,
        hour_of_day,
        sum(demand_trips)                                     as total_demand_trips,
        sum(supply_trips)                                     as total_supply_trips,
        sum(greatest(0, demand_trips - supply_trips))         as unmet_trips,

        -- Typical cell, for context. Median is robust to sparse outliers;
        -- APPROX_QUANTILES ignores the NULL ratios of demand=0 buckets.
        approx_quantiles(bucket_supply_demand_ratio, 2)[offset(1)]
                                                              as median_supply_demand_ratio,

        countif(demand_trips > 0 and supply_trips < demand_trips)
                                                              as undersupplied_cell_count,
        countif(demand_trips > 0)                             as active_cell_count
    from gap
    group by day_of_week, hour_of_day
)

select
    day_of_week,
    hour_of_day,
    total_demand_trips,
    total_supply_trips,
    unmet_trips,
    round(safe_divide(total_supply_trips, total_demand_trips), 4)
                                                              as supply_demand_ratio,
    round(safe_divide(unmet_trips, total_demand_trips), 4)    as unmet_demand_rate,
    median_supply_demand_ratio,
    undersupplied_cell_count,
    active_cell_count,
    round(safe_divide(undersupplied_cell_count, active_cell_count), 4)
                                                              as undersupply_cell_rate
from totals
order by day_of_week, hour_of_day

{{ config(materialized='table') }}

-- GRAIN: one row per month of var('analysis_year') — 12 rows, city-wide.
-- Answers the seasonality half of business question 3 (D-003a expanded the
-- scope to 12 months for exactly this).
--
-- Rates follow D-055: totals first, divide once. unmet_demand_rate sums
-- cell-level shortfalls before dividing, so one zone's oversupply never
-- cancels another's undersupply (see mart_temporal_patterns).

with cell_month as (
    select * from {{ ref('int_supply_demand_by_h3_month') }}
),

totals as (
    select
        year,
        month,
        sum(demand_trips)                                     as total_demand_trips,
        sum(supply_trips)                                     as total_supply_trips,
        sum(unmet_trips)                                      as unmet_trips,
        sum(total_fare)                                       as total_fare,

        -- Same ±10% band as mart_gap_zones, applied per month to cells above
        -- the monthly significance floor (the 500 trips/year floor ÷ 12).
        countif(
            demand_trips >= {{ var('min_monthly_demand_trips') }}
            and supply_trips < 0.9 * demand_trips
        )                                                     as undersupplied_cell_count,
        countif(demand_trips >= {{ var('min_monthly_demand_trips') }})
                                                              as significant_cell_count
    from cell_month
    group by year, month
)

select
    year,
    month,
    {{ month_start('year', 'month') }}                         as month_start,
    total_demand_trips,
    total_supply_trips,
    unmet_trips,
    round(safe_divide(total_supply_trips, total_demand_trips), 4)
                                                              as supply_demand_ratio,
    round(safe_divide(unmet_trips, total_demand_trips), 4)    as unmet_demand_rate,
    round(safe_divide(total_fare, total_demand_trips), 2)     as avg_fare_usd,
    undersupplied_cell_count,
    significant_cell_count
from totals
order by month

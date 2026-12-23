{{ config(materialized='table') }}

-- GRAIN: one row per (h3_cell × month) for var('analysis_year').
-- Demand = pickups dated by pickup month; supply = dropoffs dated by dropoff
-- month. A trip picked up 31 Dec and dropped off 1 Jan 2024 counts as 2023
-- demand but not as 2023 supply; stray out-of-year timestamps are dropped.

with trips as (
    select * from {{ ref('stg_yellow_trips') }}
),

demand as (
    select
        h3_pickup_res8              as h3_cell,
        pickup_month                as month,
        count(*)                    as demand_trips,
        sum(fare_amount)            as total_fare
    from trips
    where pickup_year = {{ var('analysis_year') }}
    group by 1, 2
),

supply as (
    select
        h3_dropoff_res8             as h3_cell,
        dropoff_month               as month,
        count(*)                    as supply_trips
    from trips
    where dropoff_year = {{ var('analysis_year') }}
    group by 1, 2
)

select
    coalesce(d.h3_cell, s.h3_cell)                  as h3_cell,
    {{ var('analysis_year') }}                       as year,
    coalesce(d.month, s.month)                      as month,
    coalesce(d.demand_trips, 0)                     as demand_trips,
    coalesce(s.supply_trips, 0)                     as supply_trips,
    coalesce(d.total_fare, 0)                       as total_fare,
    -- Cell-level shortfall; summed (never averaged) in mart_monthly_patterns.
    greatest(0, coalesce(d.demand_trips, 0) - coalesce(s.supply_trips, 0))
                                                    as unmet_trips
from demand d
full outer join supply s
    on  d.h3_cell = s.h3_cell
    and d.month   = s.month

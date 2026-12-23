{{ config(materialized='table') }}

-- Revenue loss = estimated unmet trips × fare, for UNDERSUPPLIED zones only.
--
-- Fare (var revenue_fare_source):
--   cell_avg (default) — the cell's own 2023 average fare_amount, rebuilt as
--     total fare / total pickups (never an average of averages). Airport
--     cells average far above the city mean, so one flat fare understated them.
--   flat — var flat_fare_usd ($18.50) everywhere: the original method, kept to
--     reproduce the published figures (dbt build --vars '{revenue_fare_source: flat}').
-- A cell with no fare data falls back to flat_fare_usd.
--
-- This is an UPPER-BOUND estimate (see README, Honest Limitations): it assumes
-- every unmet pickup was a fare lost, ignoring elasticity and substitution,
-- and the dropoff-based supply proxy. fare_amount excludes tips, tolls and
-- surcharges, which pulls the other way but does not offset the trip count.

{% set fare_source = var('revenue_fare_source') %}
{% if fare_source not in ['cell_avg', 'flat'] %}
    {{ exceptions.raise_compiler_error("revenue_fare_source must be 'cell_avg' or 'flat', got '" ~ fare_source ~ "'") }}
{% endif %}

with gap_zones as (
    select * from {{ ref('mart_gap_zones_named') }}
),

cell_fares as (
    select
        h3_cell,
        round(safe_divide(sum(total_fare), sum(demand_trips)), 2) as avg_fare_usd
    from {{ ref('int_demand_by_h3_hour') }}
    group by h3_cell
),

priced as (
    select
        g.*,
        f.avg_fare_usd,
        {% if fare_source == 'cell_avg' %}
        coalesce(f.avg_fare_usd, {{ var('flat_fare_usd') }})
        {% else %}
        {{ var('flat_fare_usd') }}
        {% endif %}                                   as fare_used_usd
    from gap_zones g
    left join cell_fares f
        on g.h3_cell = f.h3_cell
),

revenue as (
    select
        h3_cell,
        zone_name,
        borough,
        total_demand_trips,
        total_supply_trips,
        supply_demand_ratio,
        unmet_demand_rate,
        oversupply_ratio,
        zone_status,
        gap_rank,
        avg_fare_usd,
        fare_used_usd,

        -- BALANCED zones may have slight unmet_demand_rate > 0 but are
        -- within ±10% tolerance — not actionable, not counted as loss.
        case
            when zone_status = 'UNDERSUPPLIED'
            then round(total_demand_trips * unmet_demand_rate * fare_used_usd, 2)
            else 0
        end                                           as estimated_revenue_loss_usd,

        case
            when zone_status = 'UNDERSUPPLIED'
            then round(total_demand_trips * unmet_demand_rate)
            else 0
        end                                           as estimated_unmet_trips

    from priced
)

select
    *,
    sum(estimated_revenue_loss_usd) over ()           as total_revenue_loss_usd
from revenue
order by estimated_revenue_loss_usd desc

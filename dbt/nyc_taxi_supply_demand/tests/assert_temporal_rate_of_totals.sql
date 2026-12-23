-- D-055 regression guard for mart_temporal_patterns.
-- Fails if a rate is not the ratio of the row's own totals (e.g. someone
-- reintroduces avg(bucket_supply_demand_ratio)), or is out of range.
select day_of_week, hour_of_day, supply_demand_ratio, unmet_demand_rate
from {{ ref('mart_temporal_patterns') }}
where abs(supply_demand_ratio
          - round(safe_divide(total_supply_trips, total_demand_trips), 4)) > 0.0001
   or abs(unmet_demand_rate
          - round(safe_divide(unmet_trips, total_demand_trips), 4)) > 0.0001
   or unmet_demand_rate < 0 or unmet_demand_rate > 1
   or undersupply_cell_rate < 0 or undersupply_cell_rate > 1
   or unmet_trips > total_demand_trips

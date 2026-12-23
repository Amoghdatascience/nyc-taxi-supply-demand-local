-- mart_monthly_patterns: one row per month 1-12 of the analysis year, with
-- rates that are the ratio of the row's own totals and inside [0, 1].
select year, month, count(*) as n
from {{ ref('mart_monthly_patterns') }}
group by year, month
having count(*) > 1
    or month not between 1 and 12
    or year != {{ var('analysis_year') }}
    or max(abs(unmet_demand_rate
               - round(safe_divide(unmet_trips, total_demand_trips), 4))) > 0.0001
    or max(unmet_demand_rate) > 1
    or min(unmet_demand_rate) < 0

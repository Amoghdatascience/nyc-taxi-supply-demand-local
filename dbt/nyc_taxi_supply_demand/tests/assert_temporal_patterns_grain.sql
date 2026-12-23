-- One row per (day_of_week, hour_of_day), within 0-6 × 0-23.
select day_of_week, hour_of_day, count(*) as n
from {{ ref('mart_temporal_patterns') }}
group by day_of_week, hour_of_day
having count(*) > 1
    or day_of_week not between 0 and 6
    or hour_of_day not between 0 and 23

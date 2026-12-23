-- Revenue loss is attributed to UNDERSUPPLIED zones only, never negative,
-- and every undersupplied zone is priced with a positive fare.
select h3_cell, zone_status, fare_used_usd, estimated_revenue_loss_usd
from {{ ref('mart_revenue_loss') }}
where estimated_revenue_loss_usd < 0
   or (zone_status != 'UNDERSUPPLIED' and estimated_revenue_loss_usd != 0)
   or (zone_status = 'UNDERSUPPLIED' and (fare_used_usd is null or fare_used_usd <= 0))

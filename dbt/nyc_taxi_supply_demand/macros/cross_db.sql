{#
  Cross-database helpers so the same models run on BigQuery (the production
  warehouse) and DuckDB (local mode, scripts/local/). The default__ branch is
  the original BigQuery SQL, unchanged; duckdb__ is only used by dbt-duckdb.
#}

{% macro median_value(column) %}
    {{ return(adapter.dispatch('median_value')(column)) }}
{% endmacro %}

{% macro default__median_value(column) -%}
    approx_quantiles({{ column }}, 2)[offset(1)]
{%- endmacro %}

{% macro duckdb__median_value(column) -%}
    quantile_disc({{ column }}, 0.5)
{%- endmacro %}


{% macro month_start(year, month) %}
    {{ return(adapter.dispatch('month_start')(year, month)) }}
{% endmacro %}

{% macro default__month_start(year, month) -%}
    date({{ year }}, {{ month }}, 1)
{%- endmacro %}

{% macro duckdb__month_start(year, month) -%}
    make_date(cast({{ year }} as integer), cast({{ month }} as integer), 1)
{%- endmacro %}

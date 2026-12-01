---
status: accepted
---

# Raw sources, no cleanup: PuppyGraph gets no help

This repo exists to test what PuppyGraph can do on its own, so the ClickHouse source (Companies House) is stored exactly as published and is never changed to make PuppyGraph's job easier. Every column is `String`, column names keep their leading spaces (`" CompanyNumber"`), blanks stay `''`, malformed postcodes and `dd/mm/yyyy` dates stay as typed, and the table has no sort key. Any reshaping or fixing (postcode normalisation, date parsing, splitting the 4 SIC columns, merging Postcode across databases) happens only in the PuppyGraph schema mapping, where it is part of what we are testing. Do not "fix" this by adding ClickHouse views, typed columns, a sort key, or a cleaning step: that would hide exactly the behaviour we want to observe.

## Considered options

- **Clean in ClickHouse views** (typed dates, normalised postcodes, an unpivoted SIC table): faster, and pushed down to the database, but it measures ClickHouse, not PuppyGraph. Rejected.
- **Normalise during load**: classic ETL; defeats the point of a zero-ETL test. Rejected.

## Consequences

Findings on PuppyGraph 1.20.1 that this decision surfaced:

- `sourceExpression` runs inside PuppyGraph, not ClickHouse: ClickHouse receives only the raw columns, so filters on a computed field cannot be pushed down.
- `sourceExpression` allows only PuppyGraph's own functions (ClickHouse functions are rejected), allows neither `"` nor `\"` (quote odd column names with backticks), and needs regex backreferences double-escaped: `'\\1'` in the expression (`"\\\\1"` in JSON). `'\1'` and `'$1'` are accepted but produce wrong values or NULL with no error. One wrong date expression returned `0003-02-01`, which Bolt shows as `1677-09-22`.
- Mapping a `dd/mm/yyyy` string straight to `DATE` is rejected at upload; a plain `cast(... as date)` uploads but returns NULL for every row.
- Edges cannot use `unionDataSource`, so the 4 SIC columns are 4 edges (`IN_INDUSTRY_1`–`IN_INDUSTRY_4`). Vertices can, across databases: Postcode merges Postgres and ClickHouse.
- Edges to keys that are not vertices (blank, malformed, or unknown postcodes) are accepted silently and simply do not reach the other side.
- Even one exception was needed at load time: the 2026-12 file has a stray blank line after a record with an embedded line break. The CSV parser skips that one unreadable line (`input_format_allow_errors_num`); all 5,707,444 records load unchanged.

The Postgres side predates this decision: it loads PPD into typed columns and exposes vertices through views (`db/init/02-graph-views.sql`). It does not yet follow this ADR.

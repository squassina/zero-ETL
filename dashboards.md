# Dashboard tiles

PuppyGraph dashboards are UI-only (no file or API import). Open http://localhost:8081 → Dashboard → `+`, paste each query, pick the display type. Tiles persist in the `puppy-data` volume.

## Median price by county (Table)

```cypher
MATCH (s:Sale)-[:SALE_OF]->(:Property)-[:IN_POSTCODE]->(:Postcode)-[:IN_DISTRICT]->(:District)-[:IN_COUNTY]->(c:County)
WHERE s.date_of_transfer >= date('2025-01-01')
RETURN c.name AS county, percentileCont(s.price, 0.5) AS median_price, count(s) AS sales
ORDER BY median_price DESC
```

## Sales per month (Table)

```cypher
MATCH (s:Sale)
WHERE s.date_of_transfer >= date('2025-01-01')
RETURN substring(toString(s.date_of_transfer), 0, 7) AS month, count(s) AS sales
ORDER BY month
```

## Sale history of one postcode (Graph)

```cypher
MATCH path = (s:Sale)-[:SALE_OF]->(p:Property)-[:IN_POSTCODE]->(:Postcode)-[:IN_TOWN]->(:Town)
WHERE p.postcode = 'NW7 1SP'
RETURN path
```

# Cross-database tiles (Postgres + ClickHouse)

`Company` and `Industry` live in ClickHouse, raw ([ADR 0001](docs/adr/0001-raw-sources-no-cleanup.md)). Timings measured on 5.7M companies, 1.09M sales.

## Top industries in the priciest postcodes (Table, ~20 s)

Median sale price per postcode (Postgres), top 200 with ≥5 sales, then the primary SIC of companies registered there (ClickHouse).

```cypher
MATCH (s:Sale)-[:SALE_OF]->(:Property)-[:IN_POSTCODE]->(pc:Postcode)
WITH pc, percentileCont(s.price, 0.5) AS median_price, count(s) AS sales
WHERE sales >= 5
WITH pc ORDER BY median_price DESC LIMIT 200
MATCH (pc)<-[:REGISTERED_IN]-(c:Company)-[:IN_INDUSTRY_1]->(i:Industry)
RETURN i.name AS industry, count(c) AS companies
ORDER BY companies DESC LIMIT 10
```

## Companies vs sales per county (Table, ~19 s)

```cypher
MATCH (s:Sale)-[:SALE_OF]->(:Property)-[:IN_POSTCODE]->(:Postcode)-[:IN_DISTRICT]->(:District)-[:IN_COUNTY]->(co:County)
WITH co, count(s) AS sales
MATCH (c:Company)-[:REGISTERED_IN]->(:Postcode)-[:IN_DISTRICT]->(:District)-[:IN_COUNTY]->(co)
RETURN co.name AS county, sales, count(c) AS companies
ORDER BY companies DESC
```

## One postcode across both databases (Graph, ~21 s)

```cypher
MATCH path = (s:Sale)-[:SALE_OF]->(:Property)-[:IN_POSTCODE]->(pc:Postcode)<-[:REGISTERED_IN]-(c:Company)-[:IN_INDUSTRY_1]->(:Industry)
WHERE pc.name = 'NW7 1SP'
RETURN path
```

## Data quality (Text tiles, one query each)

| Tile | Query | Result (2026-12) | Time |
|---|---|---|---|
| Companies reaching a sale, raw postcode | `MATCH (c:Company)-[:REGISTERED_IN_RAW]->(:Postcode)<-[:IN_POSTCODE]-(:Property) RETURN count(DISTINCT c)` | 2,074,203 | ~20 s |
| Companies reaching a sale, fixed in mapping | `MATCH (c:Company)-[:REGISTERED_IN]->(:Postcode)<-[:IN_POSTCODE]-(:Property) RETURN count(DISTINCT c)` | 2,074,747 | ~19 s |
| Companies with blank postcode | `MATCH (c:Company)-[:REGISTERED_IN_RAW]->(pc:Postcode) WHERE pc.name = '' RETURN count(c)` | 91,999 | ~34 s |
| Companies with unparsed incorporation date | `MATCH (c:Company) WHERE c.incorporation_date IS NULL RETURN count(c)` | 0 | ~18 s |
| Blank 2nd SIC code (edges to Industry `''`) | `MATCH (c:Company)-[:IN_INDUSTRY_2]->(i:Industry) WHERE i.name = '' RETURN count(c)` | 4,514,099 | ~19 s |

The unparsed-date tile is the alarm for the date mapping: a wrong `sourceExpression` turns dates into NULL or garbage without any error.

# zero-ETL: PostgreSQL + ClickHouse as one graph with PuppyGraph

Two sources, queried as one graph in place (no copy) by PuppyGraph:

- **PostgreSQL**: HM Land Registry Price Paid Data (house sales, 2025 + monthly updates).
- **ClickHouse**: Companies House basic company data (5.7M companies), stored **raw**, exactly as published. Deliberate: this repo tests what PuppyGraph can do with unprepared data, so nothing is cleaned for it. See [ADR 0001](docs/adr/0001-raw-sources-no-cleanup.md) before "fixing" anything there.

## Quick start

Needs Linux with Docker Engine + compose plugin. Nothing else is installed on the host. A GPU is optional: the script picks GPU or CPU mode for the LLM (see [PuppyGraph AI](#puppygraph-ai-with-a-local-llm)).

```sh
./quick-start.sh
```

Safe to re-run. It does, in order:

1. **Creates `.env`** from `.env.example` (only if missing): random `PUPPYGRAPH_SECURITY_KEY`, host `RENDER_GID`/`VIDEO_GID`. Then **detects a GPU** (`/dev/dri/renderD*`) on every run: without one it adds `COMPOSE_FILE=docker-compose.yml:docker-compose.cpu.yml` to `.env`.
2. **Starts llama.cpp and waits for the model to load.** First run downloads the model (GPU: Qwen3-14B, ~9 GB; CPU: Qwen3-4B, ~2.5 GB) into the `llama-models` volume; this is the slow step. PuppyGraph does not start until the model answers `/health`.
3. **Starts Postgres, ClickHouse and PuppyGraph.** First run downloads any missing file into `./data` (`pp-2025.csv`, `pp-monthly-update-new-version.csv`, `BasicCompanyDataAsOneFile-YYYY-MM-01.zip`, ~670 MB total), loads `pp-2025.csv` into Postgres `price_paid` (~1 min) and the zip into ClickHouse `companies.company` (~30 s). On an existing `.env`, the script adds any key that `.env.example` gained (e.g. `CLICKHOUSE_PASSWORD`).
4. **Uploads `puppygraph/schema.json`** to PuppyGraph and prints the URLs.

### Manual steps

Same order, by hand:

```sh
cp .env.example .env        # then set PUPPYGRAPH_SECURITY_KEY and your render/video GIDs
                            # no GPU: also add COMPOSE_FILE=docker-compose.yml:docker-compose.cpu.yml
docker compose up -d llama  # wait until healthy: docker compose ps llama
docker compose up -d        # blocks until Postgres and ClickHouse have loaded and llama is healthy
docker compose logs schema-init   # empty output + exit 0 = schema uploaded
```

- PuppyGraph UI: http://localhost:8081 (user `puppygraph`, password from `.env`)
- Bolt / openCypher: `bolt://localhost:7687`, Gremlin: `localhost:8182`
- Postgres: `localhost:5432`, db/user `ppd`
- ClickHouse: http://localhost:8123, db `companies`, user `ch`
- llama.cpp (PuppyGraph AI backend): http://localhost:8080

All ports listen on this computer only (`127.0.0.1`). To reach them from another machine, use an SSH tunnel, or change the addresses in `docker-compose.yml` and set strong passwords in `.env` first.

Dashboard queries: [dashboards.md](dashboards.md).

## PuppyGraph AI with a local LLM
PuppyGraph AI talks to the `llama` service (llama.cpp server, OpenAI-compatible) instead of a cloud API, so no real API key is needed. Configured on the `puppygraph` service in `docker-compose.yml`:

| Variable | Value |
|---|---|
| `AI_API_STRUCTURE` | `openai_style` |
| `AI_BASE_URL` | `http://llama:8080/v1` |
| `AI_API_KEY` | `local` (any value; llama.cpp does not check it) |
| `AI_MODELS` | `local-llm` (the `--alias` given to llama.cpp, same in both modes) |

| Mode | When | Image | Model |
|---|---|---|---|
| GPU | `/dev/dri/renderD*` exists | `llama.cpp:server-vulkan` (AMD/Intel/NVIDIA) | Qwen3-14B Q4_K_M, ~9 GB, ~14 GB VRAM at 32k context |
| CPU | no GPU | `llama.cpp:server`, via `docker-compose.cpu.yml` | Qwen3-4B Q4_K_M, ~2.5 GB, answers ~3x slower |

- Models download from Hugging Face on first start into the `llama-models` volume.
- GPU mode: `RENDER_GID`/`VIDEO_GID` in `.env` must match your host (`getent group render video`).
- `--jinja` enables tool calling, which PuppyGraph AI requires.
- Set `PUPPYGRAPH_SECURITY_KEY` in `.env` (`openssl rand -hex 32`): it encrypts AI keys users save in the UI.

Check the model is up: `curl -s localhost:8080/health`. Then open http://localhost:8081 → AI.

Less VRAM: change the `-hf` model in `docker-compose.yml` (e.g. `Qwen/Qwen3-8B-GGUF:Q4_K_M`) and keep `--alias local-llm`. Force CPU mode on a GPU host: add `COMPOSE_FILE=docker-compose.yml:docker-compose.cpu.yml` to `.env` and run `docker compose up -d` (re-running `quick-start.sh` re-detects and removes it).

**Destructive reset warning:** `docker compose down -v` removes the project's named Docker volumes and permanently deletes their contents:
- `pg-data`: PostgreSQL database.
- `ch-data`: ClickHouse database.
- `puppy-data`: PuppyGraph persisted data.
- `llama-models`: downloaded local LLM model cache.

This operation cannot be undone. Back up any data you need before running it. The host bind-mounted `./data` directory is not removed by this command. If you only want to stop and remove containers while preserving named volumes, use `docker compose down` (without `-v`).

Only run the reset when you intentionally want to erase the persisted databases, PuppyGraph data, and model cache. The next startup must reload the databases and may need to download the model again.

## Monthly update

Land Registry publishes A (add), C (change) and D (delete) rows monthly. Replace the file and merge it:

```sh
rm data/pp-monthly-update-new-version.csv && docker compose run --rm fetch
docker compose exec postgres psql -U ppd -d ppd -v ON_ERROR_STOP=1 \
  -v file=/data/pp-monthly-update-new-version.csv -f /sql/monthly-update.sql
```

PuppyGraph sees the change immediately: vertices and edges are views over `price_paid` (`db/init/02-graph-views.sql`).

### Companies House (monthly, full file)

Companies House republishes the whole file monthly (no add/change/delete feed) and keeps only the current month online. Reload it:

```sh
rm data/BasicCompanyDataAsOneFile-*.zip && docker compose run --rm fetch
docker compose exec clickhouse sh -c 'clickhouse-client --user ch --password "$CLICKHOUSE_PASSWORD" \
  -q "DROP TABLE companies.company; DROP VIEW companies.loaded" \
  && clickhouse-client --user ch --password "$CLICKHOUSE_PASSWORD" --queries-file /docker-entrypoint-initdb.d/01-load.sql'
```

The fetch builds the dated filename (this month, else last month) because the Companies House index page is often down.

## Graph

Postgres (via views): `Sale -SALE_OF-> Property -IN_POSTCODE-> Postcode`, then `Postcode -IN_TOWN-> Town`, `Postcode -IN_DISTRICT-> District -IN_COUNTY-> County`. Property = postcode + PAON + SAON + street.

ClickHouse (raw table, all shaping in `puppygraph/schema.json`):

| Element | Mapping |
|---|---|
| `Company` | one per row; `incorporation_date` parsed from `dd/mm/yyyy` by a `sourceExpression`, raw value kept as `incorporation_date_raw` |
| `Postcode` | **union** of the Postgres view and raw ClickHouse postcodes, deduped on `id`: blank and malformed postcodes become vertices too |
| `Company -REGISTERED_IN_RAW-> Postcode` | postcode exactly as typed |
| `Company -REGISTERED_IN-> Postcode` | postcode normalised in the mapping (`sourceExpression`), not in the database |
| `Industry` | union of the 4 raw SIC columns, deduped (blank SIC = Industry `''`) |
| `Company -IN_INDUSTRY_1..4-> Industry` | one edge per SIC column: PuppyGraph edges cannot be unions |

## PuppyGraph findings (1.20.1)

Measured on 5.7M companies + 1.09M sales; details in [ADR 0001](docs/adr/0001-raw-sources-no-cleanup.md).

- Cross-database edges and cross-database vertex unions work.
- Tiles crossing both databases run in ~18-34 s; a single company lookup ~2.5 s.
- Postcode normalisation in the mapping reaches only 544 more companies than raw (2,074,747 vs 2,074,203): most raw postcodes are already clean; 91,999 are blank.
- `sourceExpression` is evaluated by PuppyGraph, not pushed to ClickHouse; only PuppyGraph's own functions; backticks for odd column names; regex backreferences must be `'\\1'`. Wrong escaping gives wrong values or NULL **without an error**.
- Edges to keys with no vertex (blank/unknown postcodes) are silently dangling.

## Query from the shell (no local install)

```sh
docker run --rm --network zero-etl_default neo4j:5 cypher-shell -a bolt://puppygraph:7687 \
  -u puppygraph -p puppygraph123 "MATCH (s:Sale) RETURN count(s)"
```

Data: HM Land Registry and Companies House, Open Government Licence v3.0. Contains address data.

## License

The source code in this repository is licensed under the MIT License; see [LICENSE](LICENSE). Datasets, source data, third-party software, dependencies, and other externally supplied materials are not relicensed by this repository's MIT License and remain subject to their respective licenses and terms.

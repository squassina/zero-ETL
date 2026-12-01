-- Raw Companies House basic company data, exactly as published: column names and values as in the CSV
-- (leading spaces kept, every column String, blanks stay '', no NULLs, no sort key).
-- Deliberate: this source tests PuppyGraph on unprepared data. See docs/adr/0001-raw-sources-no-cleanup.md.
CREATE TABLE companies.company ENGINE = MergeTree ORDER BY tuple() AS
SELECT * FROM file('BasicCompanyDataAsOneFile-*.zip :: *.csv', CSVWithNames)
SETTINGS schema_inference_make_columns_nullable = 0,
         input_format_csv_use_best_effort_in_schema_inference = 0,
         input_format_csv_trim_whitespaces = 0,
         -- The published file has a stray blank line after one record (2026-12 edition); the parser cannot
         -- read an empty line as a 55-column row. Skips unparseable lines only; record count checked in README.
         input_format_allow_errors_num = 10;

-- Marker for the compose healthcheck: exists only once the load above has finished.
CREATE VIEW companies.loaded AS SELECT 1;

-- Apply a Land Registry monthly update: A/C upsert, D delete, keyed on transaction_id.
-- Usage: psql -U ppd -d ppd -v ON_ERROR_STOP=1 -v file=/data/pp-monthly-update-new-version.csv -f /sql/monthly-update.sql
BEGIN;

CREATE TEMP TABLE staging (LIKE price_paid) ON COMMIT DROP;
COPY staging FROM :'file' (FORMAT csv, FORCE_NOT_NULL (postcode, paon, saon, street, locality, town_city, district, county));

MERGE INTO price_paid t
USING staging s ON t.transaction_id = s.transaction_id
WHEN MATCHED AND s.record_status = 'D' THEN DELETE
WHEN MATCHED THEN UPDATE SET
  price = s.price, date_of_transfer = s.date_of_transfer, postcode = s.postcode,
  property_type = s.property_type, old_new = s.old_new, duration = s.duration,
  paon = s.paon, saon = s.saon, street = s.street, locality = s.locality,
  town_city = s.town_city, district = s.district, county = s.county,
  ppd_category_type = s.ppd_category_type, record_status = s.record_status
-- C for a Transaction outside the base year inserts it; D for one we never had is a no-op.
WHEN NOT MATCHED AND s.record_status <> 'D' THEN INSERT VALUES (s.*);

COMMIT;
ANALYZE price_paid;

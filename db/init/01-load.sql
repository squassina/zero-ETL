-- Raw HM Land Registry Price Paid Data, one row per Transaction, columns in file order.
CREATE TABLE price_paid (
  transaction_id    text PRIMARY KEY,
  price             bigint NOT NULL,
  date_of_transfer  date   NOT NULL,
  postcode          text   NOT NULL,
  property_type     text   NOT NULL,
  old_new           text   NOT NULL,
  duration          text   NOT NULL,
  paon              text   NOT NULL,
  saon              text   NOT NULL,
  street            text   NOT NULL,
  locality          text   NOT NULL,
  town_city         text   NOT NULL,
  district          text   NOT NULL,
  county            text   NOT NULL,
  ppd_category_type text   NOT NULL,
  record_status     text   NOT NULL
);

-- FORCE_NOT_NULL: blanks load as '' so composite Property ids never contain NULL.
COPY price_paid FROM '/data/pp-2025.csv' (FORMAT csv, FORCE_NOT_NULL (postcode, paon, saon, street, locality, town_city, district, county));

CREATE INDEX ON price_paid (postcode);
ANALYZE price_paid;

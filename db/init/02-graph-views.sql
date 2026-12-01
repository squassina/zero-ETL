-- Graph shape for PuppyGraph: every vertex and edge is a view over price_paid, so nothing is copied.
-- Property = postcode + PAON + SAON + street.

CREATE VIEW v_sale AS
SELECT transaction_id, price, date_of_transfer, property_type, old_new, duration, ppd_category_type
FROM price_paid;

CREATE VIEW v_property AS
SELECT DISTINCT concat_ws('|', postcode, paon, saon, street) AS property_id, postcode, paon, saon, street
FROM price_paid;

CREATE VIEW v_postcode AS SELECT DISTINCT postcode AS name FROM price_paid WHERE postcode <> '';
CREATE VIEW v_town     AS SELECT DISTINCT town_city AS name FROM price_paid;
CREATE VIEW v_district AS SELECT DISTINCT district AS name FROM price_paid;
CREATE VIEW v_county   AS SELECT DISTINCT county AS name FROM price_paid;

CREATE VIEW e_sale_of AS
SELECT transaction_id, concat_ws('|', postcode, paon, saon, street) AS property_id
FROM price_paid;

CREATE VIEW e_in_postcode AS
SELECT DISTINCT concat_ws('|', postcode, paon, saon, street) AS property_id, postcode
FROM price_paid WHERE postcode <> '';

-- Postcode links to Town and District directly: a Town can span several Districts (e.g. LONDON),
-- so a Town -> District hop would double-count sales per County.
CREATE VIEW e_in_town AS
SELECT DISTINCT postcode, town_city AS town FROM price_paid WHERE postcode <> '';

CREATE VIEW e_in_district AS
SELECT DISTINCT postcode, district FROM price_paid WHERE postcode <> '';

CREATE VIEW e_in_county AS
SELECT DISTINCT district, county FROM price_paid;

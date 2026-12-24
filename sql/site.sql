CREATE TABLE gempa (
  id text PRIMARY KEY, waktu timestamptz,
  lat double precision, lon double precision,
  depth double precision, mag double precision
);
CREATE PUBLICATION pub_gempa FOR TABLE gempa;

CREATE TABLE gempa (
  id text PRIMARY KEY, waktu timestamptz,
  lat double precision, lon double precision,
  depth double precision, mag double precision
);
CREATE SUBSCRIPTION sub1 CONNECTION 'host=site1 dbname=gempa user=postgres password=rahasia' PUBLICATION pub_gempa;
CREATE SUBSCRIPTION sub2 CONNECTION 'host=site2 dbname=gempa user=postgres password=rahasia' PUBLICATION pub_gempa WITH (slot_name = 'sub2');
CREATE SUBSCRIPTION sub3 CONNECTION 'host=site3 dbname=gempa user=postgres password=rahasia' PUBLICATION pub_gempa;

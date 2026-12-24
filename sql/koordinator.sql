CREATE EXTENSION postgres_fdw;
CREATE TABLE gempa (
  id text, waktu timestamptz,
  lat double precision, lon double precision,
  depth double precision, mag double precision
) PARTITION BY RANGE (lon);

DO $$
DECLARE i int; batas text[] := ARRAY['MINVALUE','110','125','MAXVALUE'];
BEGIN
  FOR i IN 1..3 LOOP
    EXECUTE format('CREATE SERVER s%s FOREIGN DATA WRAPPER postgres_fdw OPTIONS (host ''site%s'', dbname ''gempa'')', i, i);
    EXECUTE format('CREATE USER MAPPING FOR postgres SERVER s%s OPTIONS (user ''postgres'', password ''rahasia'')', i);
    EXECUTE format('CREATE FOREIGN TABLE gempa_%s PARTITION OF gempa FOR VALUES FROM (%s) TO (%s) SERVER s%s OPTIONS (table_name ''gempa'')', i, batas[i], batas[i+1], i);
  END LOOP;
END $$;

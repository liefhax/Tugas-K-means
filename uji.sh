#!/usr/bin/env bash
# Uji replikasi dan kegagalan site2 (jalankan setelah setup.sh)
docker info >/dev/null || { echo "ERROR: Tidak bisa mengakses Docker. Pastikan user sudah di grup docker (newgrp docker) dan daemon berjalan."; exit 1; }
q() { docker compose exec -T "$1" psql -U postgres -d gempa -c "$2"; }
echo "== 1. Sisipkan baris uji 'uji-1' (lon=117.6 -> masuk fragmen site2) =="
q koordinator "INSERT INTO gempa VALUES ('uji-1', now(), -6.9, 117.6, 10, 5.0)"
for i in $(seq 1 15); do
  found=$(docker compose exec -T replika psql -U postgres -d gempa -tAc "SELECT count(*) FROM gempa WHERE id='uji-1'")
  if [ "$found" = "1" ]; then break; fi
  sleep 1
done
echo "== 2. Baris uji di replika (bukti replikasi logis berjalan) =="
q replika "SELECT * FROM gempa WHERE id='uji-1'"
echo "== 3. Matikan site2 untuk simulasi kegagalan fragmen =="
docker compose stop site2
echo "== 4. Query koordinator saat site2 mati (diharapkan GAGAL) =="
q koordinator "SELECT count(*) FROM gempa" || echo "(Sesuai harapan: koordinator gagal karena fragmen site2 mati)"
echo "== 5. Query replika saat site2 mati (tetap BISA menjawab!) =="
q replika "SELECT count(*) FROM gempa"
echo "== 6. Hidupkan kembali site2 dan tunggu siap =="
docker compose start site2
until docker compose exec -T site2 pg_isready -h 127.0.0.1 -U postgres -d gempa >/dev/null 2>&1; do sleep 2; done
echo "== 7. Bersihkan baris uji 'uji-1' dari koordinator =="
q koordinator "DELETE FROM gempa WHERE id='uji-1'"
for i in $(seq 1 15); do
  found=$(docker compose exec -T replika psql -U postgres -d gempa -tAc "SELECT count(*) FROM gempa WHERE id='uji-1'")
  if [ "$found" = "0" ]; then break; fi
  sleep 1
done
echo "== 8. Pastikan penghapusan juga tereplikasi ke replika =="
q replika "SELECT count(*) AS sisa_uji_di_replika FROM gempa WHERE id='uji-1'"

#!/usr/bin/env bash
# Jalankan sekali setelah "docker compose up -d". Ulang dari awal: docker compose down -v
set -e
[ -f gempa.csv ] || { echo "gempa.csv belum ada: jalankan python3 ambil_data.py"; exit 1; }
docker info >/dev/null || { echo "ERROR: Tidak bisa mengakses Docker. Jalankan: sudo usermod -aG docker \$USER && newgrp docker (dan pastikan docker berjalan)."; exit 1; }
q() { docker compose exec -T "$1" psql -v ON_ERROR_STOP=1 -U postgres -d gempa "${@:2}"; }
echo "== Menunggu semua node PostgreSQL siap =="
for s in koordinator site1 site2 site3 replika; do
  siap=0
  for i in $(seq 1 30); do
    if docker compose exec -T "$s" pg_isready -h 127.0.0.1 -U postgres -d gempa >/dev/null 2>&1; then
      siap=1; break
    fi
    sleep 2
  done
  if [ "$siap" -ne 1 ]; then
    echo "ERROR: Node '$s' belum siap setelah 60 detik. Cek 'docker compose ps' dan 'docker compose logs $s'."
    exit 1
  fi
done
echo "== Membuat tabel & publikasi di site1, site2, site3 =="
for s in site1 site2 site3; do q "$s" < sql/site.sql; done
echo "== Membuat fragmentasi horizontal di koordinator =="
q koordinator < sql/koordinator.sql
echo "== Membuat langganan replikasi logis di replika =="
q replika < sql/replika.sql
echo "== Memuat gempa.csv melalui koordinator =="
q koordinator -c "\copy gempa FROM STDIN CSV HEADER" < gempa.csv
echo "== Jumlah per fragmen =="
for s in site1 site2 site3; do echo "--- $s ---"; q "$s" -c "SELECT count(*), min(lon), max(lon) FROM gempa"; done
echo "== Koordinator (rekonstruksi) =="
kc=$(q koordinator -tAc "SELECT count(*) FROM gempa")
q koordinator -c "SELECT count(*), count(DISTINCT id) AS id_unik FROM gempa"
echo "== Deteksi outlier di luar batas Indonesia (lat -11..6, lon 95..141) =="
q koordinator -c "SELECT id, lat, lon, mag FROM gempa WHERE NOT (lat BETWEEN -11 AND 6 AND lon BETWEEN 95 AND 141);"
echo "== Menunggu sinkronisasi replikasi logis ke replika =="
for i in $(seq 1 30); do
  rc=$(q replika -tAc "SELECT count(*) FROM gempa")
  if [ "$rc" = "$kc" ]; then break; fi
  sleep 2
done
echo "== Replika =="
q replika -c "SELECT count(*) FROM gempa"
echo "== Mengekspor data.csv bersih dari SQL (outlier disaring) =="
q koordinator -c "\copy (SELECT lat, lon FROM gempa WHERE lat BETWEEN -11 AND 6 AND lon BETWEEN 95 AND 141 ORDER BY id) TO STDOUT CSV HEADER" > data.csv
echo "data.csv siap ($(($(wc -l < data.csv) - 1)) baris data)"

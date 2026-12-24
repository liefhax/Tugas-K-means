import csv, io, random, sys, time, urllib.request

def sintetis(n):
    random.seed(1)
    pusat = [(-7.5, 106), (-8.5, 115), (1, 126), (-3, 101), (-6, 130), (-2, 139)]
    with open("sintetis.csv", "w") as f:
        f.write("lat,lon\n")
        for _ in range(n):
            a, b = random.choice(pusat)
            f.write(f"{random.gauss(a, 1):.6f},{random.gauss(b, 1.5):.6f}\n")

def gempa():
    data = {}
    for th in range(2000, 2026):
        url = ("https://earthquake.usgs.gov/fdsnws/event/1/query?format=csv"
               f"&starttime={th}-01-01&endtime={th+1}-01-01&minmagnitude=4"
               "&minlatitude=-11&maxlatitude=6&minlongitude=95&maxlongitude=141")
        with urllib.request.urlopen(url, timeout=120) as r:
            for x in csv.DictReader(io.StringIO(r.read().decode("utf-8"))):
                data[x["id"]] = [x["id"], x["time"], x["latitude"], x["longitude"], x["depth"], x["mag"]]
        print(th, "total", len(data))
        time.sleep(1)
    with open("gempa.csv", "w", newline="") as f:
        w = csv.writer(f)
        w.writerow(["id", "waktu", "lat", "lon", "depth", "mag"])
        w.writerows(data.values())

if len(sys.argv) > 1 and sys.argv[1] == "sintetis":
    sintetis(int(sys.argv[2]) if len(sys.argv) > 2 else 1000000)
else:
    gempa()

import csv
import matplotlib.pyplot as plt
with open("hasil.csv", newline="") as f:
    r = list(csv.DictReader(f))
lat = [float(x["lat"]) for x in r]
lon = [float(x["lon"]) for x in r]
c = [int(x["cluster"]) for x in r]
plt.figure(figsize=(14, 6))
plt.scatter(lon, lat, c=c, cmap="tab10", vmin=0, vmax=9, s=2, alpha=0.6)
for k in sorted(set(c)):
    idx = [i for i, v in enumerate(c) if v == k]
    x, y = sum(lon[i] for i in idx) / len(idx), sum(lat[i] for i in idx) / len(idx)
    plt.plot(x, y, "kX", markersize=12, markeredgecolor="white", markeredgewidth=1)
    plt.text(x, y + 0.6, f"K{k} ({len(idx)})", fontsize=9, fontweight="bold", ha="center",
             bbox=dict(boxstyle="round,pad=0.2", fc="white", ec="black", alpha=0.85))
plt.xlabel("Bujur (Longitude)")
plt.ylabel("Lintang (Latitude)")
plt.title(f"K-Means Clustering Gempa Indonesia 2000–2025 (n={len(r):,}, K={len(set(c))})")
plt.grid(True, alpha=0.3)
plt.axis("equal")
plt.tight_layout()
plt.savefig("peta.png", dpi=150)
print(f"peta.png selesai disimpan ({len(r)} titik, {len(set(c))} kluster)")

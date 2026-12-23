"""Forensic breakdown of Q1 (2025-12 to 2026-04) vs H2 (2026-05 to 2026-12) in ea_ib_v15_12m report."""
import re
import pandas as pd

path = r"e:\trading-platform\gold_mining\results\ea_ib_v15_12m_1000lev_report.htm"
raw = open(path, "rb").read()
text = raw.decode("utf-16-le", errors="ignore")
rows = re.findall(r"<tr[^>]*>(.*?)</tr>", text, flags=re.S | re.I)

in_deals = False
open_cmt = {}
deals = []
for r in rows:
    cells = [re.sub(r"<[^>]+>", "", c).replace("&nbsp;", " ").strip() for c in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", r, flags=re.S | re.I)]
    if not cells:
        continue
    if cells[0] == "Deals":
        in_deals = True
        continue
    if in_deals and len(cells) >= 13 and re.match(r"202\d\.\d\d\.\d\d", cells[0]):
        direction = cells[4].lower()
        order_id = cells[7]
        cmt = cells[12]
        if direction == "in":
            open_cmt[order_id] = (cells[3].lower(), cmt)
        elif "out" in direction:
            try:
                comm = float(cells[8].replace(" ", "") or 0)
                swap = float(cells[9].replace(" ", "") or 0)
                prof = float(cells[10].replace(" ", "") or 0)
                vol = float(cells[5].replace(" ", "") or 0)
                deals.append({
                    "time": cells[0], "type": cells[3].lower(), "pnl": prof + swap + comm,
                    "vol": vol, "cmt": cmt, "price": float(cells[6].replace(" ", "") or 0)
                })
            except Exception:
                pass

df = pd.DataFrame(deals)
df["dt"] = pd.to_datetime(df["time"], format="%Y.%m.%d %H:%M:%S")
df["hr"] = df["dt"].dt.hour
df["q1"] = df["dt"] < "2026-05-01"

print(f"Total closed deals: {len(df):,} | Q1 (Dec25-Apr26): {df['q1'].sum():,} | H2 (May26-Dec26): {(~df['q1']).sum():,}")

print("\n=== Q1 (Dec 2025 - Apr 2026) BY HOUR ===")
q1 = df[df["q1"]]
for hr, g in q1.groupby("hr"):
    print(f"  Hr {hr:02d} | n={len(g):3d} | Net=${g['pnl'].sum():+8.2f} | WR={(g['pnl']>0).mean()*100:5.1f}% | avgPrice=${g['price'].mean():.0f}")

print("\n=== Q1 BY EXIT TYPE (TP vs SL vs Other) ===")
q1_ex = q1["cmt"].apply(lambda s: "TP" if "tp" in s.lower() else ("SL" if "sl" in s.lower() else s[:15]))
for k, g in q1.groupby(q1_ex):
    print(f"  {k:15s} | n={len(g):4d} | Net=${g['pnl'].sum():+8.2f}")

print("\n=== Q1 BY DIRECTION (close buy = was SHORT, close sell = was LONG) ===")
for k, g in q1.groupby("type"):
    side = "SHORT" if k == "buy" else "LONG"
    print(f"  {side:6s} | n={len(g):4d} | Net=${g['pnl'].sum():+8.2f} | WR={(g['pnl']>0).mean()*100:5.1f}%")

print("\n=== Q1 WORST 10 DAYS ===")
by_d = q1.groupby(q1["dt"].dt.date).agg(n=("pnl", "count"), net=("pnl", "sum"), avg_p=("price", "mean"))
for dt, row in by_d.sort_values("net").head(10).iterrows():
    print(f"  {dt} | n={int(row['n']):3d} | Net=${row['net']:+8.2f} | Gold=${row['avg_p']:.0f}")

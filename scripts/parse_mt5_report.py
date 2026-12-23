"""Parse MT5 Strategy Tester HTML report (UTF-16LE) and print full summary + Monthly/Weekly/Daily breakdown."""
import re
import sys
import pandas as pd

path = sys.argv[1]
raw = open(path, "rb").read()
text = raw.decode("utf-16-le", errors="ignore") if b"\x00" in raw[:200] else raw.decode("utf-8", errors="ignore")

rows = re.findall(r"<tr[^>]*>(.*?)</tr>", text, flags=re.S | re.I)
print("=== MT5 STRATEGY TESTER SUMMARY ===")
in_deals = False
deals = []
for r in rows:
    cells = [re.sub(r"<[^>]+>", "", c).replace("&nbsp;", " ").strip() for c in re.findall(r"<t[dh][^>]*>(.*?)</t[dh]>", r, flags=re.S | re.I)]
    if not cells:
        continue
    if cells[0] == "Deals":
        in_deals = True
        continue
    if not in_deals:
        joined = " | ".join([c for c in cells if c])
        for kw in [
            "Symbol:", "Period:", "History Quality:", "Initial Deposit:", "Total Net Profit:",
            "Gross Profit:", "Gross Loss:", "Profit Factor:", "Expected Payoff:", "Recovery Factor:",
            "Sharpe Ratio:", "Balance Drawdown", "Equity Drawdown", "Total Trades:", "Total Deals:",
            "Short Trades", "Long Trades", "Profit Trades", "Loss Trades", "Largest", "Average",
            "Maximum consecutive", "Ticks:", "Minimal position"
        ]:
            if kw in joined:
                print(" ", joined)
                break
    else:
        if len(cells) >= 12 and re.match(r"202\d\.\d\d\.\d\d", cells[0]):
            direction = cells[4].lower()
            if "out" in direction:
                try:
                    comm = float(cells[8].replace(" ", "") or 0)
                    swap = float(cells[9].replace(" ", "") or 0)
                    prof = float(cells[10].replace(" ", "") or 0)
                    vol = float(cells[5].replace(" ", "") or 0)
                    deals.append({"time": cells[0], "pnl": prof + swap + comm, "vol": vol})
                except Exception:
                    pass

if deals:
    df = pd.DataFrame(deals)
    df["dt"] = pd.to_datetime(df["time"], format="%Y.%m.%d %H:%M:%S")
    df["day"] = df["dt"].dt.date
    df["week"] = df["dt"].dt.to_period("W")
    df["month"] = df["dt"].dt.to_period("M")

    dp = df.groupby("day")["pnl"].sum()
    wp = df.groupby("week")["pnl"].sum()
    mp = df.groupby("month")["pnl"].agg(["count", "sum"])

    print(f"\n=== DEALS BREAKDOWN ({len(df):,} closed deals | {len(df)/max(len(dp),1):.1f} deals/day | Total Lots: {df['vol'].sum():,.2f}) ===")
    print(f"  Green Days  : {(dp>0).sum()}/{len(dp)} ({(dp>0).mean()*100:.1f}%)")
    print(f"  Green Weeks : {(wp>0).sum()}/{len(wp)} ({(wp>0).mean()*100:.1f}%)")
    print(f"  Green Months: {(mp['sum']>0).sum()}/{len(mp)}")
    print("\n  --- Monthly PnL ---")
    for m, row in mp.iterrows():
        sub = df[df["month"] == m]
        wr = (sub["pnl"] > 0).mean() * 100
        print(f"    {str(m):7s} : Net=${row['sum']:+15,.2f} | Trades={int(row['count']):5d} | WR={wr:5.1f}% | Lots={sub['vol'].sum():10.2f}")

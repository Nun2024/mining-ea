import warnings
warnings.filterwarnings("ignore")
import os, numpy as np, pandas as pd
os.environ["MT5_DAYS"] = "240"
from backtest_engine import prepare_data
from research_100_day_miner import sim_confirmed_microsplit
from verify_hyper100_v3 import apply_daily_cap

d = prepare_data()
n = len(d["t_sec"])
base_ms = (d["t_sec"], d["bid"], d["ask"], d["day_id"], d["hour"], d["idx_m1"], d["idx_m15"], d["m1_rsi7"], d["m1_atr14"], d["m15_rsi14"])
p1, t1 = sim_confirmed_microsplit(*base_ms, 0, n, 15, 1.3, 32.0,  0.0, 0.0, 15, 4.5, 5, 1.15, 0.20, 12.0, 0, 15, 1800, 7, 19, 14)
p2, t2 = sim_confirmed_microsplit(*base_ms, 0, n,  8, 1.3, 35.0, 32.0, 0.0, 15, 4.5, 5, 1.15, 0.20, 12.0, 0, 15,    0, 1, 19, 14)
p3, t3 = sim_confirmed_microsplit(*base_ms, 0, n, 15, 1.3, 32.0, 32.0, 0.0, 15, 4.5, 5, 1.15, 0.20, 12.0, 0, 15, 1800, 7, 19, 14)
p, t = np.concatenate([p1, p2, p3]), np.concatenate([t1, t2, t3])
o = np.argsort(t)
p, t = p[o], t[o]

pc, tc = apply_daily_cap(p, t, 120)
df = pd.DataFrame({"pnl": pc, "ts": pd.to_datetime(tc, unit="s", utc=True)})
nov = df[df["ts"].dt.to_period("M") == "2026-11"]
print(f"Nov 2026 exact: Net=${nov['pnl'].sum():+.2f} | Orders={len(nov)} | WR={(nov['pnl']>0).mean()*100:.2f}%")
by_day = nov.groupby(nov["ts"].dt.date)["pnl"].agg(["count", "sum"])
for dt, row in by_day.iterrows():
    flag = " <-- DAILY CAP HIT" if row["sum"] <= -120 else ""
    print(f"  {dt}: {int(row['count']):3d} orders | ${row['sum']:+7.2f}{flag}")

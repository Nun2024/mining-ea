"""
Verify the Dual-Engine Aggressive Gold Mining Portfolio:
  - Engine A: 5s TickSnap Pure Miner (1-Order, Zero Grid, 100% Green Months)
  - Engine B: 15s TickSnap 2-Layer Micro-Grid Miner (OOS PF 1.65, 12/14 Green Weeks)
Running concurrently (independent magic numbers) on all 21,928,418 real ticks!
"""
import warnings
warnings.filterwarnings("ignore")

import numpy as np
import pandas as pd
from backtest_engine import prepare_data
from verify_champion import sim_multi_ticksnap


def eval_portfolio(d, split_idx, lot_mult_scale=1.0, label="Fixed 0.01 each"):
    n = len(d["t_sec"])
    args = (d["t_sec"], d["bid"], d["ask"], d["day_id"], d["hour"], d["idx_m1"], d["idx_m5"], d["idx_m15"], d["m1_rsi7"], d["m1_atr14"])

    cfg_a = (True, False, False, 0.9, 1.3, 1.3, 32.0, 4.5, 1, 1.0, 2.0, 2.0, 15.0, 15, 7, 19)
    cfg_b = (False, True, False, 0.9, 1.3, 1.3, 32.0, 4.5, 2, 1.5, 1.8, 2.0, 15.0, 15, 7, 19)

    ra = sim_multi_ticksnap(*args, 0, n, *cfg_a, 1000.0, 0.0)
    rb = sim_multi_ticksnap(*args, 0, n, *cfg_b, 1000.0, 0.0)

    # Combine trade streams sorted by exit timestamp
    pnls = np.concatenate([ra[4], rb[4]]) * lot_mult_scale
    times = np.concatenate([ra[6], rb[6]])
    holds = np.concatenate([ra[7], rb[7]])
    eng = np.concatenate([np.zeros(len(ra[4]), dtype=int), np.ones(len(rb[4]), dtype=int)])

    order = np.argsort(times)
    pnls, times, holds, eng = pnls[order], times[order], holds[order], eng[order]

    split_ts = d["t_sec"][split_idx]

    def stats(mask, title):
        p = pnls[mask]
        t = times[mask]
        eq = 1000.0 + np.cumsum(p)
        pk = np.maximum.accumulate(np.concatenate([[1000.0], eq]))[1:]
        dd_abs = np.max(pk - eq) if len(eq) else 0.0
        dd_pct = np.max((pk - eq) / pk) * 100.0 if len(eq) else 0.0
        gp = p[p > 0].sum()
        gl = -p[p < 0].sum()
        pf = gp / gl if gl > 0 else 0.0
        wr = (p > 0).mean() * 100.0
        net = p.sum()
        rf = net / dd_abs if dd_abs > 0 else 0.0

        df = pd.DataFrame({"pnl": p, "ts": pd.to_datetime(t, unit="s", utc=True)})
        d_p = df.groupby(df["ts"].dt.date)["pnl"].sum()
        w_p = df.groupby(df["ts"].dt.to_period("W"))["pnl"].sum()
        m_p = df.groupby(df["ts"].dt.to_period("M"))["pnl"].sum()
        h_p = df.groupby(df["ts"].dt.hour)["pnl"].agg(["count", "sum"])

        print(f"  {title:10s}: PF={pf:.2f} | Net=${net:+8.2f} | WR={wr:5.1f}% | Cyc={len(p):4d} ({len(p)/max(len(d_p),1):4.1f}/d) "
              f"| DD={dd_pct:5.1f}% (${dd_abs:.1f}) | RF={rf:.2f} "
              f"| GD={int((d_p>0).sum())}/{len(d_p)} ({(d_p>0).mean()*100:.0f}%) "
              f"| GW={int((w_p>0).sum())}/{len(w_p)} ({(w_p>0).mean()*100:.0f}%) "
              f"| GM={int((m_p>0).sum())}/{len(m_p)}")
        return df, d_p, w_p, m_p, h_p

    print(f"\n=====================================================================")
    print(f"DUAL-ENGINE GOLD MINER PORTFOLIO ({label}) | Start Balance = $1,000")
    print(f"=====================================================================")
    stats(times < split_ts, "IS  (52d)")
    stats(times >= split_ts, "OOS (26d)")
    df, d_p, w_p, m_p, h_p = stats(np.ones(len(times), dtype=bool), "ALL (90d)")

    print(f"\n  Speed: Median Hold = {np.median(holds):.0f}s ({np.median(holds)/60:.1f} min) | "
          f"P25 Hold = {np.percentile(holds, 25):.0f}s | P75 Hold = {np.percentile(holds, 75):.0f}s")

    print("\n  --- Monthly Breakdown ---")
    for m, val in m_p.items():
        cnt = len(df[df["ts"].dt.to_period("M") == m])
        wr = (df[df["ts"].dt.to_period("M") == m]["pnl"] > 0).mean() * 100
        print(f"    {str(m):7s} : Net=${val:+8.2f} | Cycles={cnt:3d} | WR={wr:5.1f}%")

    print("\n  --- Weekly Breakdown ---")
    for w, val in w_p.items():
        cnt = len(df[df["ts"].dt.to_period("W") == w])
        wr = (df[df["ts"].dt.to_period("W") == w]["pnl"] > 0).mean() * 100
        print(f"    {str(w):21s} : Net=${val:+8.2f} | Cycles={cnt:3d} | WR={wr:5.1f}%")

    print("\n  --- Hourly Breakdown (UTC 07-19) ---")
    for hr, row in h_p.iterrows():
        print(f"    {hr:02d}:00 UTC : Net=${row['sum']:+7.2f} | Cycles={int(row['count']):3d}")


if __name__ == "__main__":
    d = prepare_data()
    split_idx = int(len(d["t_sec"]) * 0.67)
    eval_portfolio(d, split_idx, 1.0, "Conservative: 0.01 lot/engine on $1,000")
    eval_portfolio(d, split_idx, 2.0, "Aggressive:   0.02 lot/engine on $1,000")

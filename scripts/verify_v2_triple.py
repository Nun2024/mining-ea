"""
Final 8-Month (55,025,743 Real Ticks) Verification of GoldMiner_TickSnap_Pro_v2:
Triple-Engine Zero-Martingale Aggressive Gold Miner:
  - Engine A: 15s TickSnap + 30m LossPause (Fixed $1.50/$12.00, 07-19 UTC, skip 14)
  - Engine B: 8s TickSnap + AntiRunM15 + ATR-Scaled (0.9x/6.0x M1 ATR, 01-19 UTC, skip 14)
  - Engine C: 8s TickSnap + AntiRunM15 (Fixed $1.50/$12.00, 01-19 UTC, skip 14)
"""
import warnings
warnings.filterwarnings("ignore")

import os
import numpy as np
import pandas as pd
from backtest_engine import prepare_data
from research_v2_8m import calc_stats, sim_compounding
from upgrade_8m_edge import sim_guarded_engine


def main():
    os.environ["MT5_DAYS"] = "240"
    d = prepare_data()
    n = len(d["t_sec"])
    split_idx = int(n * 0.60)
    split_ts = d["t_sec"][split_idx]

    base = (
        d["t_sec"], d["bid"], d["ask"], d["day_id"], d["hour"],
        d["idx_m1"], d["idx_m5"], d["idx_m15"],
        d["m1_rsi7"], d["m1_atr14"],
        d["m5_ema9"], d["m5_ema21"], d["m5_atr14"],
        d["m15_ema20"], d["m15_ema50"], d["m15_rsi14"],
    )

    # Run all 3 engines on full 8 months (55M ticks)
    pa, ta, ha = sim_guarded_engine(*base, 0, n, 15, 1.3, 32.0, 0.5, 4.5, 0, 0, 1, 1.0, 1.8, 1.5, 12.0, 15, 1800, 7, 19, 14)
    pb, tb, hb = sim_guarded_engine(*base, 0, n,  8, 1.3, 35.0, 0.5, 4.5, 3, 1, 1, 1.0, 1.8, 0.9,  6.0, 15,    0, 1, 19, 14)
    pc, tc, hc = sim_guarded_engine(*base, 0, n,  8, 1.3, 35.0, 0.5, 4.5, 3, 0, 1, 1.0, 1.8, 1.5, 12.0, 15,    0, 1, 19, 14)

    for name, p, t, h in [("Engine A (15s Fixed + LossPause)", pa, ta, ha),
                          ("Engine B (8s AntiRunM15 ATR-Scaled)", pb, tb, hb),
                          ("Engine C (8s AntiRunM15 Fixed)", pc, tc, hc)]:
        si = calc_stats(p[t < split_ts], t[t < split_ts])
        so = calc_stats(p[t >= split_ts], t[t >= split_ts])
        sa = calc_stats(p, t)
        print(f"{name:38s} | IS PF={si['pf']:.2f} ${si['net']:+6.1f} | OOS PF={so['pf']:.2f} ${so['net']:+6.1f} "
              f"| 8M PF={sa['pf']:.2f} ${sa['net']:+7.1f} DD={sa['dd_pct']:4.1f}% RF={sa['rf']:4.1f} Tr={sa['tr']} ({sa['tpd']:.1f}/d) GM={sa['gm']}/{sa['tm']}")

    p = np.concatenate([pa, pb, pc])
    t = np.concatenate([ta, tb, tc])
    h = np.concatenate([ha, hb, hc])
    o = np.argsort(t)
    p, t, h = p[o], t[o], h[o]

    s_is = calc_stats(p[t < split_ts], t[t < split_ts])
    s_oos = calc_stats(p[t >= split_ts], t[t >= split_ts])
    s_all = calc_stats(p, t)

    print("\n========================================================================")
    print("GOLDMINER PRO v2 — TRIPLE-ENGINE ZERO-MARTINGALE PORTFOLIO (55M TICKS)")
    print("========================================================================")
    print(f"  IS  (5M): PF={s_is['pf']:.2f} | Net=${s_is['net']:+8.2f} | WR={s_is['wr']:5.1f}% | Tr={s_is['tr']:4d} ({s_is['tpd']:4.1f}/d) | DD={s_is['dd_pct']:4.1f}% | GM={s_is['gm']}/{s_is['tm']}")
    print(f"  OOS (3M): PF={s_oos['pf']:.2f} | Net=${s_oos['net']:+8.2f} | WR={s_oos['wr']:5.1f}% | Tr={s_oos['tr']:4d} ({s_oos['tpd']:4.1f}/d) | DD={s_oos['dd_pct']:4.1f}% | GM={s_oos['gm']}/{s_oos['tm']}")
    print(f"  ALL (8M): PF={s_all['pf']:.2f} | Net=${s_all['net']:+8.2f} | WR={s_all['wr']:5.1f}% | Tr={s_all['tr']:4d} ({s_all['tpd']:4.1f}/d) | DD={s_all['dd_pct']:4.1f}% (${s_all['dd_abs']:.1f}) | RF={s_all['rf']:.2f}")
    print(f"  Consistency: Green Days={s_all['gd']}/{s_all['td']} ({s_all['gd']/s_all['td']*100:.1f}%) | "
          f"Green Weeks={s_all['gw']}/{s_all['tw']} ({s_all['gw']/s_all['tw']*100:.1f}%) | Green Months={s_all['gm']}/{s_all['tm']}")
    print(f"  Speed: Median Hold={np.median(h):.0f}s ({np.median(h)/60:.1f} min) | P25={np.percentile(h,25):.0f}s | P75={np.percentile(h,75):.0f}s")

    df = pd.DataFrame({"pnl": p, "ts": pd.to_datetime(t, unit="s", utc=True)})
    print("\n  --- 8-Month Calendar Breakdown (Fixed 0.01/engine) ---")
    for m, grp in df.groupby(df["ts"].dt.to_period("M")):
        print(f"    {str(m):7s} : Net=${grp['pnl'].sum():+8.2f} | Trades={len(grp):4d} | WR={(grp['pnl']>0).mean()*100:5.1f}%")

    print("\n  --- Auto-Lot Compounding ($100 & $1,000 Accounts over Full 8 Months) ---")
    # Test $100 with Engine A only (0.01) vs Triple-Engine
    for label, stream, start_bal, bpls in [
        ("$100 (Engine A+C Dual)", np.concatenate([pa, pc])[np.argsort(np.concatenate([ta, tc]))], 100.0, [250.0, 350.0, 500.0]),
        ("$100 (Triple Engine)", p, 100.0, [300.0, 500.0]),
        ("$1,000 (Triple Engine)", p, 1000.0, [250.0, 400.0, 500.0, 750.0, 1000.0]),
    ]:
        t_st = np.sort(np.concatenate([ta, tc])) if "Dual" in label else t
        for bpl in bpls:
            end_bal, dd_abs, dd_pct, _ = sim_compounding(stream, t_st, start_bal, bpl, 5.0)
            ret = (end_bal - start_bal) / start_bal * 100.0
            print(f"  {label:24s} | 0.01/${bpl:4.0f} -> End=${end_bal:10.2f} ({ret:+8.1f}%) | MaxDD={dd_pct:5.1f}% (${dd_abs:8.2f})")


if __name__ == "__main__":
    main()

"""
Systematic real-tick strategy discovery for Aggressive Gold Mining on XAUUSDm.
Splits 78 trading days into:
  - In-Sample (IS): first 67% of ticks (~52 trading days)
  - Out-of-Sample (OOS): last 33% of ticks (~26 trading days)
"""
import time
import numpy as np
import pandas as pd
from backtest_engine import prepare_data, sim_single_position, summarize_trades

STRAT_NAMES = {
    0: "TrendPullback",
    1: "MeanReversion",
    2: "MomentumBurst",
    3: "TickSnapMR",
}


def run_grid():
    d = prepare_data()
    n = len(d["t_sec"])
    split_idx = int(n * 0.67)

    args_base = (
        d["t_sec"], d["bid"], d["ask"], d["day_id"], d["hour"],
        d["idx_m1"], d["idx_m5"], d["idx_m15"],
        d["m1_c"], d["m1_ema9"], d["m1_ema21"], d["m1_rsi7"], d["m1_rsi14"], d["m1_atr14"], d["m1_z20"],
        d["m5_c"], d["m5_ema9"], d["m5_ema21"], d["m5_ema50"], d["m5_rsi14"], d["m5_atr14"],
        d["m15_c"], d["m15_ema20"], d["m15_ema50"], d["m15_rsi14"],
    )

    # Warm up Numba JIT
    _ = sim_single_position(*args_base, 0, 50000, 0, 1.0, 2.0, 0.5, 0.3, 35.0, 0.2, 60, 0.30, 0, 20, 600, 20.0, 0.01, 1000.0)
    print("Numba JIT compiled. Starting strategy sweep across 4 families...")

    configs = []
    # Family 0: TrendPullback (param1=RSI7 thresh, param2=EMA9 offset ATR mult)
    for tp, sl, be, tr in [
        (0.8, 1.6, 0.5, 0.3), (1.0, 2.0, 0.6, 0.4), (1.5, 2.5, 0.8, 0.5),
        (2.0, 3.0, 1.0, 0.6), (2.5, 3.5, 1.2, 0.8), (1.2, 1.8, 0.0, 0.0),
        (2.0, 2.0, 0.0, 0.0), (3.0, 3.0, 1.5, 0.8), (4.0, 4.0, 2.0, 1.0),
    ]:
        for p1 in [30.0, 38.0, 45.0]:
            for p2 in [0.0, 0.3, 0.6]:
                for cd in [30, 90]:
                    configs.append((0, tp, sl, be, tr, p1, p2, cd, 0.30, 0, 20, 900))

    # Family 1: MeanReversion (param1=Z-score thresh, param2=RSI7 thresh)
    for tp, sl, be, tr in [
        (0.8, 2.0, 0.5, 0.3), (1.2, 2.5, 0.7, 0.4), (1.5, 3.0, 0.8, 0.5),
        (2.0, 3.5, 1.0, 0.6), (2.5, 4.0, 1.2, 0.7), (1.5, 2.0, 0.0, 0.0),
        (2.5, 2.5, 0.0, 0.0), (3.5, 3.5, 1.5, 0.8),
    ]:
        for p1 in [1.6, 2.0, 2.4]:
            for p2 in [20.0, 28.0]:
                for cd in [30, 90]:
                    configs.append((1, tp, sl, be, tr, p1, p2, cd, 0.30, 0, 20, 900))

    # Family 2: MomentumBurst (param1=lookback sec, param2=ATR mult)
    for tp, sl, be, tr in [
        (0.8, 1.2, 0.4, 0.25), (1.2, 1.8, 0.6, 0.35), (1.8, 2.2, 0.9, 0.5),
        (2.5, 3.0, 1.2, 0.7), (3.5, 3.5, 1.5, 0.8), (1.5, 1.5, 0.0, 0.0),
    ]:
        for p1 in [10.0, 25.0, 45.0]:
            for p2 in [0.5, 0.8, 1.2]:
                for cd in [30, 90]:
                    configs.append((2, tp, sl, be, tr, p1, p2, cd, 0.30, 0, 20, 600))

    # Family 3: TickSnapMR (param1=lookback sec, param2=ATR mult)
    for tp, sl, be, tr in [
        (0.8, 1.6, 0.5, 0.3), (1.2, 2.2, 0.7, 0.4), (1.8, 2.8, 0.9, 0.5),
        (2.5, 3.5, 1.2, 0.7), (1.5, 1.8, 0.0, 0.0), (2.5, 2.5, 0.0, 0.0),
    ]:
        for p1 in [15.0, 30.0, 60.0]:
            for p2 in [0.6, 1.0, 1.4]:
                for cd in [30, 90]:
                    configs.append((3, tp, sl, be, tr, p1, p2, cd, 0.30, 0, 20, 600))

    print(f"Total single-position configs to evaluate on IS ({split_idx:,} ticks): {len(configs)}")
    t0 = time.time()
    results = []

    for idx, cfg in enumerate(configs):
        sid, tp, sl, be, tr, p1, p2, cd, ms, sh, eh, mh = cfg
        res = sim_single_position(
            *args_base, 0, split_idx,
            sid, tp, sl, be, tr, p1, p2, cd, ms, sh, eh, mh, 0.0, 0.01, 1000.0
        )
        s = summarize_trades(*res)
        if s["trades"] >= 300:  # must be active aggressive miner (>= ~6/day)
            s["cfg"] = cfg
            s["strat"] = STRAT_NAMES[sid]
            results.append(s)

    print(f"Completed IS sweep in {time.time() - t0:.1f}s. Qualified (>=300 IS trades): {len(results)}")

    df = pd.DataFrame(results)
    if df.empty:
        print("No configs met trade threshold!")
        return

    print("\n=== BEST BY STRATEGY FAMILY (IN-SAMPLE, sorted by PF) ===")
    for name in STRAT_NAMES.values():
        sub = df[df["strat"] == name].sort_values("pf", ascending=False).head(5)
        print(f"\n--- {name} ---")
        for _, r in sub.iterrows():
            print(f"  PF={r['pf']:.3f} | Net=${r['net']:+7.2f} | WR={r['wr']:5.1f}% | "
                  f"Tr={r['trades']:4d} ({r['trades_per_day']:4.1f}/d) | "
                  f"DD={r['dd_pct']:4.1f}% | GD={r['green_days']}/{r['tot_days']} ({r['green_day_pct']:.0f}%) | "
                  f"GW={r['green_weeks']}/{r['tot_weeks']} | cfg={r['cfg'][1:8]}")

    # Validate top 25 IS configs on Out-of-Sample (OOS)
    top_is = df[df["pf"] > 1.0].sort_values(["pf", "green_day_pct"], ascending=False).head(25)
    print(f"\n=== OUT-OF-SAMPLE VALIDATION (Top {len(top_is)} IS configs on unseen last 26 days) ===")
    oos_rows = []
    for _, r in top_is.iterrows():
        cfg = r["cfg"]
        sid, tp, sl, be, tr, p1, p2, cd, ms, sh, eh, mh = cfg
        res_oos = sim_single_position(
            *args_base, split_idx, n,
            sid, tp, sl, be, tr, p1, p2, cd, ms, sh, eh, mh, 0.0, 0.01, 1000.0
        )
        so = summarize_trades(*res_oos)
        oos_rows.append((r, so))

    for r, so in oos_rows:
        print(f"  [{r['strat']:13s}] IS: PF={r['pf']:.3f} Net=${r['net']:+6.1f} Tr={r['trades']:4d} GD={r['green_day_pct']:4.0f}% "
              f"|| OOS: PF={so['pf']:.3f} Net=${so['net']:+6.1f} Tr={so['trades']:4d} ({so['trades_per_day']:4.1f}/d) "
              f"GD={so['green_days']}/{so['tot_days']} ({so['green_day_pct']:4.0f}%) GW={so['green_weeks']}/{so['tot_weeks']} | cfg={r['cfg'][1:8]}")


if __name__ == "__main__":
    run_grid()

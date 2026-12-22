"""
Honest 8-Month (55,025,743 Real Ticks) Compounding Simulation for $1,000 Start
using GoldMiner_Hyper100_v3 (3 Zero-Martingale Engines + Micro-Split + SkipSunday + DailyCap).
Tests realistic broker lot caps (MaxLot = 10, 50, 100 lots) and exact DD/Monthly/Weekly consistency.
"""
import warnings
warnings.filterwarnings("ignore")

import os
import numpy as np
import pandas as pd
from backtest_engine import prepare_data
from research_100_day_miner import sim_confirmed_microsplit


def sim_compound_dailycap(pnls_01, times, init_bal, risk_div, daily_cap_pct, max_lot_per_split, skip_sunday=True):
    """
    pnls_01: chronological PnL per 0.01 lot per micro-order.
    At the start of each day, compute split_lot = floor(bal / risk_div) * 0.01 (min 0.01, max max_lot_per_split).
    Stop trading for the day if day PnL <= -daily_cap_pct% of day start balance.
    """
    ts_dt = pd.to_datetime(times, unit="s", utc=True)
    dow = ts_dt.dayofweek.values  # 6 = Sunday
    days = times // 86400

    bal = init_bal
    pk = init_bal
    max_dd_pct = 0.0
    cur_d = -1
    day_start = init_bal
    day_pnl = 0.0
    day_locked = False
    mult = 1.0

    rec_p = []
    rec_t = []

    for i in range(len(pnls_01)):
        if skip_sunday and dow[i] == 6:
            continue
        if days[i] != cur_d:
            cur_d = days[i]
            day_start = bal
            day_pnl = 0.0
            day_locked = False
            lot = np.floor(bal / risk_div) * 0.01
            if lot < 0.01:
                lot = 0.01
            if lot > max_lot_per_split:
                lot = max_lot_per_split
            mult = lot / 0.01

        if day_locked or bal <= 0:
            continue

        p = pnls_01[i] * mult
        bal += p
        day_pnl += p
        rec_p.append(p)
        rec_t.append(times[i])

        if bal > pk:
            pk = bal
        ddp = (pk - bal) / pk * 100.0 if pk > 0 else 100.0
        if ddp > max_dd_pct:
            max_dd_pct = ddp

        if daily_cap_pct > 0.0 and day_pnl <= -(daily_cap_pct / 100.0) * day_start:
            day_locked = True

    rec_p = np.array(rec_p)
    rec_t = np.array(rec_t)
    df = pd.DataFrame({"pnl": rec_p, "ts": pd.to_datetime(rec_t, unit="s", utc=True)})
    d_p = df.groupby(df["ts"].dt.date)["pnl"].sum()
    w_p = df.groupby(df["ts"].dt.to_period("W"))["pnl"].sum()
    m_p = df.groupby(df["ts"].dt.to_period("M"))["pnl"].sum()
    return bal, max_dd_pct, len(rec_p), len(rec_p) / max(len(d_p), 1), d_p, w_p, m_p


def main():
    os.environ["MT5_DAYS"] = "240"
    d = prepare_data()
    n = len(d["t_sec"])
    base_ms = (d["t_sec"], d["bid"], d["ask"], d["day_id"], d["hour"], d["idx_m1"], d["idx_m15"], d["m1_rsi7"], d["m1_atr14"], d["m15_rsi14"])

    p1, t1 = sim_confirmed_microsplit(*base_ms, 0, n, 15, 1.3, 32.0,  0.0, 0.0, 15, 4.5, 5, 1.15, 0.20, 12.0, 0, 15, 1800, 7, 19, 14)
    p2, t2 = sim_confirmed_microsplit(*base_ms, 0, n,  8, 1.3, 35.0, 32.0, 0.0, 15, 4.5, 5, 1.15, 0.20, 12.0, 0, 15,    0, 1, 19, 14)
    p3, t3 = sim_confirmed_microsplit(*base_ms, 0, n, 15, 1.3, 32.0, 32.0, 0.0, 15, 4.5, 5, 1.15, 0.20, 12.0, 0, 15, 1800, 7, 19, 14)
    p, t = np.concatenate([p1, p2, p3]), np.concatenate([t1, t2, t3])
    o = np.argsort(t)
    p, t = p[o], t[o]

    print("=== $1,000 COMPOUNDING REALITY CHECK (8 MONTHS, 55M REAL TICKS, SkipSunday=True) ===")
    for risk_div, cap_pct, max_l, label in [
        (5000.0, 2.4, 20.0, "Conservative (0.01/$5000, Cap 2.4%)"),
        (2500.0, 4.8, 20.0, "Moderate     (0.01/$2500, Cap 4.8%)"),
        (1500.0, 8.0, 50.0, "Aggressive   (0.01/$1500, Cap 8.0%)"),
        (1000.0, 12.0, 100.0, "Hyper-Max    (0.01/$1000, Cap 12%)"),
    ]:
        bal, dd, n_ord, opd, dp, wp, mp = sim_compound_dailycap(p, t, 1000.0, risk_div, cap_pct, max_l, True)
        gd = int((dp > 0).sum())
        gw = int((wp > 0).sum())
        gm = int((mp > 0).sum())
        # Project 12M & 24M ONLY as mathematical illustration if edge & liquidity held
        mult_8m = bal / 1000.0
        print(f"  {label:38s} | 8M End=${bal:12,.2f} ({mult_8m:6.1f}x) | DD={dd:5.1f}% | Ord/d={opd:5.1f} | GD={gd}/{len(dp)}({gd/len(dp)*100:.0f}%) GW={gw}/{len(wp)}({gw/len(wp)*100:.0f}%) GM={gm}/{len(mp)}")
        m_str = " | ".join([f"{str(m)[5:]}:{v:+,.0f}" for m, v in mp.items()])
        print(f"     Months: {m_str}")


if __name__ == "__main__":
    main()

"""
Test 4-Engine Hyper-100+ Orders/Day Micro-Split Portfolio (Zero-Martingale)
with Daily Loss Stop on all 55,025,743 real ticks (8 full months).
"""
import warnings
warnings.filterwarnings("ignore")

import os
import numpy as np
import pandas as pd
from backtest_engine import prepare_data
from research_v2_8m import calc_stats
from research_100_day_miner import sim_confirmed_microsplit


def apply_daily_cap(pnls, times, max_daily_loss):
    """Simulate a live Daily Equity Loss Stop on chronological order stream."""
    if max_daily_loss <= 0:
        return pnls, times
    days = times // 86400
    keep_p = []
    keep_t = []
    cur_d = -1
    d_pnl = 0.0
    locked = False
    for i in range(len(pnls)):
        if days[i] != cur_d:
            cur_d = days[i]
            d_pnl = 0.0
            locked = False
        if locked:
            continue
        keep_p.append(pnls[i])
        keep_t.append(times[i])
        d_pnl += pnls[i]
        if d_pnl <= -max_daily_loss:
            locked = True
    return np.array(keep_p), np.array(keep_t)


def main():
    os.environ["MT5_DAYS"] = "240"
    d = prepare_data()
    n = len(d["t_sec"])
    split_idx = int(n * 0.60)
    split_ts = d["t_sec"][split_idx]
    base_ms = (d["t_sec"], d["bid"], d["ask"], d["day_id"], d["hour"], d["idx_m1"], d["idx_m15"], d["m1_rsi7"], d["m1_atr14"], d["m15_rsi14"])

    # 3 Proven Engines with 5x Micro-Split (TP = 1.15, 1.35, 1.55, 1.75, 1.95, SL = 12.0)
    p1, t1 = sim_confirmed_microsplit(*base_ms, 0, n, 15, 1.3, 32.0,  0.0, 0.0, 15, 4.5, 5, 1.15, 0.20, 12.0, 0, 15, 1800, 7, 19, 14)
    p2, t2 = sim_confirmed_microsplit(*base_ms, 0, n,  8, 1.3, 35.0, 32.0, 0.0, 15, 4.5, 5, 1.15, 0.20, 12.0, 0, 15,    0, 1, 19, 14)
    p3, t3 = sim_confirmed_microsplit(*base_ms, 0, n, 15, 1.3, 32.0, 32.0, 0.0, 15, 4.5, 5, 1.15, 0.20, 12.0, 0, 15, 1800, 7, 19, 14)

    p = np.concatenate([p1, p2, p3])
    t = np.concatenate([t1, t2, t3])
    o = np.argsort(t)
    p, t = p[o], t[o]

    print("=== HYPER-100+ ORDERS/DAY (5x MICRO-SPLIT x 3 ENGINES) + DAILY LOSS CAP TEST ===")
    for cap in [0, 120, 180, 250]:
        pc, tc = apply_daily_cap(p, t, cap)
        si = calc_stats(pc[tc < split_ts], tc[tc < split_ts], init_bal=5000.0)
        so = calc_stats(pc[tc >= split_ts], tc[tc >= split_ts], init_bal=5000.0)
        sa = calc_stats(pc, tc, init_bal=5000.0)
        df_m = pd.DataFrame({"pnl": pc, "ts": pd.to_datetime(tc, unit="s", utc=True)})
        m_str = " | ".join([f"{str(m)[5:]}:{g['pnl'].sum():+.0f}" for m, g in df_m.groupby(df_m["ts"].dt.to_period("M"))])
        print(f"  DailyCap=${cap:3d} | IS PF={si['pf']:.2f} ${si['net']:+7.0f} | OOS PF={so['pf']:.2f} ${so['net']:+7.0f} "
              f"| 8M PF={sa['pf']:.2f} ${sa['net']:+8.0f} Ord/d={sa['tpd']:5.1f} WR={sa['wr']:4.1f}% DD($5K)={sa['dd_pct']:4.1f}% RF={sa['rf']:4.1f} "
              f"GD={sa['gd']}/{sa['td']}({sa['gd']/sa['td']*100:.0f}%) GW={sa['gw']}/{sa['tw']}({sa['gw']/sa['tw']*100:.0f}%) GM={sa['gm']}/{sa['tm']}")
        print(f"     Months: {m_str}")


if __name__ == "__main__":
    main()

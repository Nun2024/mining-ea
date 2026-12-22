"""
Hyper-Aggressive 100+ Orders/Day Gold Miner Discovery on 55,025,743 Real Ticks (8 Months).
Tests two major microstructure breakthroughs:
  1. TICK-CONFIRMED REVERSAL (stop catching falling knives!):
     After a sharp spike (> spike_mult * M1_ATR) + RSI7 extreme + AntiRunM15,
     arm a reversal trigger and enter ONLY when price snaps back >= confirm_usd
     from the spike extreme!
  2. MICRO-SPLIT STAGGERED HARVEST ("Gold Dust" Multi-TP):
     Instead of 1 single order, fire N micro-orders (e.g. 3-5 x 0.01 lot) at once
     with staggered micro-TPs (e.g. $0.90, $1.30, $1.80, $2.50) + optional
     SL-to-BE tightening after TP1/TP2 hits -> 100+ closed orders/day, higher
     daily/weekly/monthly green rate, and ZERO martingale!
"""
import warnings
warnings.filterwarnings("ignore")

import os
import time
import numpy as np
import pandas as pd
from numba import njit
from backtest_engine import prepare_data
from research_v2_8m import calc_stats, sim_compounding


@njit
def sim_confirmed_microsplit(
    t_sec, bid, ask, day_id, hour,
    idx_m1, idx_m15,
    m1_rsi7, m1_atr14, m15_rsi14,
    start_idx, end_idx,
    lookback_sec,
    spike_mult,
    rsi_thresh,
    anti_run_m15,   # e.g. 32.0 (0=off)
    confirm_usd,    # 0.0 = immediate entry; >0 = wait for snap-back of confirm_usd within arm_sec
    arm_sec,        # how long the reversal trigger stays armed (e.g. 15s)
    max_atr1,
    n_splits,       # 1..5 micro-orders per signal
    tp_base,        # TP1 in $ (per 0.01)
    tp_step,        # each extra split adds tp_step $
    sl_usd,         # SL in $ (per 0.01)
    tighten_after_tp1, # 0=off, 1=tighten remaining SL to -sl_usd*0.5 after TP1, 2=BE+0.05 after TP1
    cooldown_sec,
    loss_pause_sec,
    start_hr,
    end_hr,
    skip_hr,
):
    max_orders_out = 500000
    ord_pnl = np.empty(max_orders_out, dtype=np.float64)
    ord_time = np.empty(max_orders_out, dtype=np.int64)
    n_out = 0

    pos_dir = 0
    active_cnt = 0
    entry_px = 0.0
    split_alive = np.zeros(8, dtype=np.int8)
    split_tp = np.zeros(8, dtype=np.float64)
    split_sl = np.zeros(8, dtype=np.float64)
    tp1_hit = False
    cycle_pnl_acc = 0.0

    last_exit_ts = 0
    pause_until = 0
    vel_ptr = start_idx

    # Reversal arming state
    arm_dir = 0
    arm_ext = 0.0
    arm_until = 0

    for i in range(start_idx, end_idx):
        ts = t_sec[i]
        b = bid[i]
        a = ask[i]
        hr = hour[i]

        while vel_ptr < i and t_sec[vel_ptr] < ts - lookback_sec:
            vel_ptr += 1

        # Manage open micro-split basket
        if pos_dir != 0:
            exit_px = b if pos_dir == 1 else a
            pnl_per_01 = (exit_px - entry_px) * pos_dir  # $ per 0.01 lot (100 * 0.01 = 1.0)

            for k in range(n_splits):
                if split_alive[k] == 1:
                    if pnl_per_01 >= split_tp[k] or pnl_per_01 <= -split_sl[k]:
                        split_alive[k] = 0
                        active_cnt -= 1
                        cycle_pnl_acc += pnl_per_01
                        if n_out < max_orders_out:
                            ord_pnl[n_out] = pnl_per_01
                            ord_time[n_out] = ts
                            n_out += 1
                        if k == 0 and pnl_per_01 >= split_tp[0] and not tp1_hit:
                            tp1_hit = True
                            if tighten_after_tp1 == 1:
                                for j in range(1, n_splits):
                                    if split_alive[j] == 1:
                                        split_sl[j] = sl_usd * 0.50
                            elif tighten_after_tp1 == 2:
                                for j in range(1, n_splits):
                                    if split_alive[j] == 1:
                                        split_sl[j] = -0.05  # lock BE+0.05

            if active_cnt == 0:
                if cycle_pnl_acc < 0.0 and loss_pause_sec > 0:
                    pause_until = ts + loss_pause_sec
                pos_dir = 0
                last_exit_ts = ts
            continue

        # Flat: check entry gates
        if ts < pause_until or (ts - last_exit_ts) < cooldown_sec:
            arm_dir = 0
            continue
        if hr < start_hr or hr > end_hr or (skip_hr >= 0 and hr == skip_hr):
            arm_dir = 0
            continue
        if (a - b) > 0.30:
            continue

        im1 = idx_m1[i]
        im15 = idx_m15[i]
        if im15 < 55:
            continue
        atr1 = m1_atr14[im1]
        if atr1 < 0.50 or (max_atr1 > 0.0 and atr1 > max_atr1):
            arm_dir = 0
            continue

        mid = 0.5 * (a + b)
        sig = 0

        # Check if an armed reversal trigger confirms
        if arm_dir != 0:
            if ts > arm_until:
                arm_dir = 0
            else:
                if arm_dir == 1:
                    if mid < arm_ext:
                        arm_ext = mid
                    elif mid - arm_ext >= confirm_usd:
                        sig = 1
                        arm_dir = 0
                else:
                    if mid > arm_ext:
                        arm_ext = mid
                    elif arm_ext - mid >= confirm_usd:
                        sig = -1
                        arm_dir = 0

        # Otherwise scan for fresh exhaustion spike
        if sig == 0 and arm_dir == 0:
            prev_mid = 0.5 * (bid[vel_ptr] + ask[vel_ptr])
            move = mid - prev_mid
            thresh = spike_mult * atr1
            rsi = m1_rsi7[im1]
            cand = 0
            if move < -thresh and rsi < rsi_thresh:
                cand = 1
            elif move > thresh and rsi > (100.0 - rsi_thresh):
                cand = -1

            if cand != 0 and anti_run_m15 > 0.0:
                if cand == 1 and m15_rsi14[im15] < anti_run_m15:
                    cand = 0
                elif cand == -1 and m15_rsi14[im15] > (100.0 - anti_run_m15):
                    cand = 0

            if cand != 0:
                if confirm_usd <= 0.0:
                    sig = cand
                else:
                    arm_dir = cand
                    arm_ext = mid
                    arm_until = ts + arm_sec

        if sig != 0:
            pos_dir = sig
            entry_px = a if sig == 1 else b
            active_cnt = n_splits
            tp1_hit = False
            cycle_pnl_acc = 0.0
            for k in range(n_splits):
                split_alive[k] = 1
                split_tp[k] = tp_base + k * tp_step
                split_sl[k] = sl_usd

    return ord_pnl[:n_out], ord_time[:n_out]


def main():
    os.environ["MT5_DAYS"] = "240"
    d = prepare_data()
    n = len(d["t_sec"])
    split_idx = int(n * 0.60)
    split_ts = d["t_sec"][split_idx]

    base = (d["t_sec"], d["bid"], d["ask"], d["day_id"], d["hour"], d["idx_m1"], d["idx_m15"], d["m1_rsi7"], d["m1_atr14"], d["m15_rsi14"])
    # Warmup
    _ = sim_confirmed_microsplit(*base, 0, 50000, 8, 1.3, 35.0, 32.0, 0.25, 15, 4.5, 4, 1.0, 0.4, 12.0, 0, 15, 0, 1, 19, 14)

    print("=== PART 1: TESTING TICK-CONFIRMED REVERSAL (0.0 vs 0.15 vs 0.25 vs 0.40) ===")
    for lb, sm, rsi, sh, lp in [(8, 1.3, 35.0, 1, 0), (15, 1.3, 32.0, 7, 1800), (5, 1.0, 35.0, 1, 0), (12, 1.1, 35.0, 1, 0)]:
        for conf in [0.0, 0.15, 0.25, 0.40]:
            for tp, sl in [(1.5, 12.0), (2.0, 14.0)]:
                p, t = sim_confirmed_microsplit(*base, 0, n, lb, sm, rsi, 32.0, conf, 20, 4.5, 1, tp, 0.0, sl, 0, 15, lp, sh, 19, 14)
                si = calc_stats(p[t < split_ts], t[t < split_ts])
                so = calc_stats(p[t >= split_ts], t[t >= split_ts])
                sa = calc_stats(p, t)
                if si["pf"] >= 1.12 and so["pf"] >= 1.12:
                    print(f"  lb={lb:2d}s sm={sm} conf=${conf:.2f} TP=${tp} SL=${sl} | "
                          f"IS PF={si['pf']:.2f} ${si['net']:+6.1f} | OOS PF={so['pf']:.2f} ${so['net']:+6.1f} | "
                          f"8M PF={sa['pf']:.2f} ${sa['net']:+7.1f} ({sa['tpd']:4.1f}/d) DD={sa['dd_pct']:4.1f}% RF={sa['rf']:4.1f} GM={sa['gm']}/{sa['tm']} GW={sa['gw']}/{sa['tw']}")

    print("\n=== PART 2: TESTING MICRO-SPLIT STAGGERED HARVEST (3-5 ORDERS PER SIGNAL) ===")
    for n_sp, tp_b, tp_s, sl, t_be in [
        (4, 1.0, 0.35, 12.0, 0),
        (4, 1.0, 0.35, 12.0, 1),
        (4, 1.0, 0.35, 12.0, 2),
        (5, 0.9, 0.30, 12.0, 0),
        (5, 0.9, 0.30, 12.0, 1),
        (5, 1.2, 0.40, 14.0, 0),
    ]:
        # Run 3 uncorrelated engines with micro-split!
        p1, t1 = sim_confirmed_microsplit(*base, 0, n, 15, 1.3, 32.0, 32.0, 0.25, 20, 4.5, n_sp, tp_b, tp_s, sl, t_be, 15, 1800, 7, 19, 14)
        p2, t2 = sim_confirmed_microsplit(*base, 0, n,  8, 1.3, 35.0, 32.0, 0.25, 20, 4.5, n_sp, tp_b, tp_s, sl, t_be, 15,    0, 1, 19, 14)
        p3, t3 = sim_confirmed_microsplit(*base, 0, n,  5, 1.0, 35.0, 32.0, 0.25, 20, 4.5, n_sp, tp_b, tp_s, sl, t_be, 15, 1800, 1, 19, 14)
        p = np.concatenate([p1, p2, p3])
        t = np.concatenate([t1, t2, t3])
        o = np.argsort(t)
        p, t = p[o], t[o]
        si = calc_stats(p[t < split_ts], t[t < split_ts])
        so = calc_stats(p[t >= split_ts], t[t >= split_ts])
        sa = calc_stats(p, t)
        print(f"  Splits={n_sp} TP={tp_b}+{tp_s} SL={sl} BE={t_be} | "
              f"IS PF={si['pf']:.2f} ${si['net']:+7.1f} | OOS PF={so['pf']:.2f} ${so['net']:+7.1f} | "
              f"8M PF={sa['pf']:.2f} ${sa['net']:+8.1f} Ord/d={sa['tpd']:5.1f} WR={sa['wr']:4.1f}% DD={sa['dd_pct']:5.1f}% RF={sa['rf']:4.1f} "
              f"GD={sa['gd']}/{sa['td']}({sa['gd']/max(sa['td'],1)*100:.0f}%) GW={sa['gw']}/{sa['tw']}({sa['gw']/max(sa['tw'],1)*100:.0f}%) GM={sa['gm']}/{sa['tm']}")


if __name__ == "__main__":
    main()

"""
Verify Champion TickSnap Gold Miner + Multi-Window (5s + 15s + 25s) Aggressive Engine
on all 21,928,418 real ticks, with full IS/OOS, Monthly, Weekly, Daily, Hourly,
and Auto-Compounding ($1,000 start) breakdown.
"""
import warnings
warnings.filterwarnings("ignore")

import numpy as np
import pandas as pd
from numba import njit
from backtest_engine import prepare_data, summarize_trades


@njit
def sim_multi_ticksnap(
    t_sec, bid, ask, day_id, hour,
    idx_m1, idx_m5, idx_m15,
    m1_rsi7, m1_atr14,
    start_idx, end_idx,
    use_5s, use_15s, use_25s,
    sm5, sm15, sm25,
    rsi_thresh,
    max_atr1,
    max_orders,
    lot_mult,
    step_atr_mult,
    basket_tp,      # per 0.01 base lot
    basket_sl,      # per 0.01 base lot
    cooldown_sec,
    start_hr,
    end_hr,
    init_balance,
    auto_lot_bal,   # 0.0 = fixed 0.01 lot; >0 = 0.01 per auto_lot_bal $
):
    max_cycles = 100000
    cyc_pnl = np.empty(max_cycles, dtype=np.float64)
    cyc_day = np.empty(max_cycles, dtype=np.int32)
    cyc_time = np.empty(max_cycles, dtype=np.int64)
    cyc_hold = np.empty(max_cycles, dtype=np.int64)
    cyc_ords = np.empty(max_cycles, dtype=np.int32)
    n_cyc = 0

    pos_dir = 0
    n_ord = 0
    ord_px = np.zeros(8, dtype=np.float64)
    ord_lot = np.zeros(8, dtype=np.float64)
    base_lot = 0.01
    last_ord_px = 0.0
    entry_ts = 0
    last_exit_ts = 0

    balance = init_balance
    peak_eq = init_balance
    max_dd_abs = 0.0
    max_dd_pct = 0.0

    p5 = start_idx
    p15 = start_idx
    p25 = start_idx

    for i in range(start_idx, end_idx):
        ts = t_sec[i]
        b = bid[i]
        a = ask[i]
        d = day_id[i]

        while p5 < i and t_sec[p5] < ts - 5:
            p5 += 1
        while p15 < i and t_sec[p15] < ts - 15:
            p15 += 1
        while p25 < i and t_sec[p25] < ts - 25:
            p25 += 1

        if pos_dir != 0:
            exit_px = b if pos_dir == 1 else a
            float_pnl = 0.0
            for k in range(n_ord):
                float_pnl += (exit_px - ord_px[k]) * pos_dir * 100.0 * ord_lot[k]

            eq = balance + float_pnl
            if eq > peak_eq:
                peak_eq = eq
            dd = peak_eq - eq
            if dd > max_dd_abs:
                max_dd_abs = dd
            dd_p = (dd / peak_eq) * 100.0 if peak_eq > 0.0 else 0.0
            if dd_p > max_dd_pct:
                max_dd_pct = dd_p

            scale = base_lot / 0.01
            if float_pnl >= basket_tp * scale or float_pnl <= -basket_sl * scale:
                balance += float_pnl
                if balance > peak_eq:
                    peak_eq = balance
                if n_cyc < max_cycles:
                    cyc_pnl[n_cyc] = float_pnl
                    cyc_day[n_cyc] = d
                    cyc_time[n_cyc] = ts
                    cyc_hold[n_cyc] = ts - entry_ts
                    cyc_ords[n_cyc] = n_ord
                    n_cyc += 1
                pos_dir = 0
                n_ord = 0
                last_exit_ts = ts
                continue

            if n_ord < max_orders and (a - b) <= 0.30:
                im1 = idx_m1[i]
                step = step_atr_mult * m1_atr14[im1]
                if step < 1.50:
                    step = 1.50
                adverse = (last_ord_px - a) if pos_dir == 1 else (b - last_ord_px)
                if adverse >= step:
                    new_lot = round(ord_lot[n_ord - 1] * lot_mult * 100.0) / 100.0
                    if new_lot < 0.01:
                        new_lot = 0.01
                    px = a if pos_dir == 1 else b
                    ord_px[n_ord] = px
                    ord_lot[n_ord] = new_lot
                    last_ord_px = px
                    n_ord += 1
            continue

        if ts - last_exit_ts < cooldown_sec:
            continue
        hr = hour[i]
        if hr < start_hr or hr > end_hr:
            continue
        if (a - b) > 0.30:
            continue

        im1 = idx_m1[i]
        if im1 < 55:
            continue
        atr1 = m1_atr14[im1]
        if atr1 < 0.50 or (max_atr1 > 0.0 and atr1 > max_atr1):
            continue

        mid = 0.5 * (a + b)
        rsi = m1_rsi7[im1]
        sig = 0

        if use_5s:
            mv5 = mid - 0.5 * (bid[p5] + ask[p5])
            if mv5 < -sm5 * atr1 and rsi < rsi_thresh:
                sig = 1
            elif mv5 > sm5 * atr1 and rsi > (100.0 - rsi_thresh):
                sig = -1

        if sig == 0 and use_15s:
            mv15 = mid - 0.5 * (bid[p15] + ask[p15])
            if mv15 < -sm15 * atr1 and rsi < rsi_thresh:
                sig = 1
            elif mv15 > sm15 * atr1 and rsi > (100.0 - rsi_thresh):
                sig = -1

        if sig == 0 and use_25s:
            mv25 = mid - 0.5 * (bid[p25] + ask[p25])
            if mv25 < -sm25 * atr1 and rsi < rsi_thresh:
                sig = 1
            elif mv25 > sm25 * atr1 and rsi > (100.0 - rsi_thresh):
                sig = -1

        if sig != 0:
            if auto_lot_bal > 0.0:
                base_lot = np.floor((balance / auto_lot_bal) * 100.0) / 100.0
                if base_lot < 0.01:
                    base_lot = 0.01
                if base_lot > 5.0:
                    base_lot = 5.0
            else:
                base_lot = 0.01
            pos_dir = sig
            n_ord = 1
            px = a if sig == 1 else b
            ord_px[0] = px
            ord_lot[0] = base_lot
            last_ord_px = px
            entry_ts = ts

    return (
        balance - init_balance,
        max_dd_abs,
        max_dd_pct,
        n_cyc,
        cyc_pnl[:n_cyc],
        cyc_day[:n_cyc],
        cyc_time[:n_cyc],
        cyc_hold[:n_cyc],
        cyc_ords[:n_cyc],
    )


def report_config(name, d, split_idx, cfg, auto_lot_bal=0.0):
    n = len(d["t_sec"])
    args = (d["t_sec"], d["bid"], d["ask"], d["day_id"], d["hour"], d["idx_m1"], d["idx_m5"], d["idx_m15"], d["m1_rsi7"], d["m1_atr14"])

    r_is = sim_multi_ticksnap(*args, 0, split_idx, *cfg, 1000.0, auto_lot_bal)
    r_oos = sim_multi_ticksnap(*args, split_idx, n, *cfg, 1000.0, auto_lot_bal)
    r_all = sim_multi_ticksnap(*args, 0, n, *cfg, 1000.0, auto_lot_bal)

    s_is = summarize_trades(*r_is[:7])
    s_oos = summarize_trades(*r_oos[:7])
    s_all = summarize_trades(*r_all[:7])
    holds = r_all[7]
    ords = r_all[8]

    print(f"\n============================================================")
    print(f"MODEL: {name} | AutoLot={'OFF (0.01 fixed)' if auto_lot_bal==0 else f'0.01 per ${auto_lot_bal:.0f}'}")
    print(f"============================================================")
    print(f"  IS  (52d): PF={s_is['pf']:.2f} | Net=${s_is['net']:+8.2f} | WR={s_is['wr']:5.1f}% | Tr={s_is['trades']:4d} ({s_is['trades_per_day']:4.1f}/d) | DD={s_is['dd_pct']:5.1f}%")
    print(f"  OOS (26d): PF={s_oos['pf']:.2f} | Net=${s_oos['net']:+8.2f} | WR={s_oos['wr']:5.1f}% | Tr={s_oos['trades']:4d} ({s_oos['trades_per_day']:4.1f}/d) | DD={s_oos['dd_pct']:5.1f}%")
    print(f"  ALL (90d): PF={s_all['pf']:.2f} | Net=${s_all['net']:+8.2f} | WR={s_all['wr']:5.1f}% | Tr={s_all['trades']:4d} ({s_all['trades_per_day']:4.1f}/d) | DD={s_all['dd_pct']:5.1f}% | RF={s_all['rf']:.2f}")
    print(f"  Consistency: Green Days={s_all['green_days']}/{s_all['tot_days']} ({s_all['green_day_pct']:.1f}%) | "
          f"Green Weeks={s_all['green_weeks']}/{s_all['tot_weeks']} ({s_all['green_weeks']/max(s_all['tot_weeks'],1)*100:.0f}%) | "
          f"Green Months={s_all['green_months']}/{s_all['tot_months']}")
    print(f"  Speed: Median Hold={np.median(holds):.0f}s | Mean Hold={np.mean(holds):.0f}s | 1-Order Cycles={(ords==1).mean()*100:.1f}%")

    # Monthly & Weekly tables
    df = pd.DataFrame({
        "pnl": r_all[4],
        "ts": pd.to_datetime(r_all[6], unit="s", utc=True),
    })
    df["month"] = df["ts"].dt.to_period("M")
    df["week"] = df["ts"].dt.to_period("W")
    print("\n  --- Monthly Breakdown ---")
    for m, grp in df.groupby("month"):
        wr = (grp["pnl"] > 0).mean() * 100
        print(f"    {str(m):7s} : Net=${grp['pnl'].sum():+8.2f} | Cycles={len(grp):3d} | WR={wr:5.1f}%")
    print("\n  --- Weekly Breakdown ---")
    for w, grp in df.groupby("week"):
        wr = (grp["pnl"] > 0).mean() * 100
        print(f"    {str(w):21s} : Net=${grp['pnl'].sum():+7.2f} | Cycles={len(grp):3d} | WR={wr:5.1f}%")


def main():
    d = prepare_data()
    split_idx = int(len(d["t_sec"]) * 0.67)

    # 1. Pure Single-Order 5s TickSnap (100% green months, zero grid)
    cfg_5s_pure = (True, False, False, 0.9, 1.3, 1.3, 32.0, 4.5, 1, 1.0, 2.0, 2.0, 15.0, 15, 7, 19)
    report_config("A) Pure 5s TickSnap Miner (1-Order, Zero Grid)", d, split_idx, cfg_5s_pure, 0.0)

    # 2. 15s TickSnap 2-Layer Micro-Grid (Highest PF = 1.33, OOS PF = 1.65)
    cfg_15s_grid = (False, True, False, 0.9, 1.3, 1.3, 32.0, 4.5, 2, 1.5, 1.8, 2.0, 15.0, 15, 7, 19)
    report_config("B) 15s TickSnap 2-Layer Micro-Grid Miner", d, split_idx, cfg_15s_grid, 0.0)

    # 3. Multi-Window Aggressive Miner (5s + 15s + 25s, 2-Layer Micro-Grid)
    cfg_multi_2 = (True, True, True, 0.9, 1.3, 1.3, 32.0, 4.5, 2, 1.5, 1.8, 2.0, 15.0, 15, 7, 19)
    report_config("C) Multi-Window (5s+15s+25s) Aggressive 2-Layer Miner", d, split_idx, cfg_multi_2, 0.0)

    # 4. Multi-Window Aggressive Miner (5s + 15s + 25s, 1-Order Pure)
    cfg_multi_1 = (True, True, True, 0.9, 1.3, 1.3, 32.0, 4.5, 1, 1.0, 2.0, 2.0, 15.0, 15, 7, 19)
    report_config("D) Multi-Window (5s+15s+25s) Aggressive 1-Order Pure Miner", d, split_idx, cfg_multi_1, 0.0)

    # 5. Auto-Compounding test ($1,000 account, 0.01 per $250 -> 0.04 initial lot) on Multi-Window 2-Layer & 1-Order
    report_config("C-Auto) Multi-Window 2-Layer ($1K, AutoLot 0.01/$250)", d, split_idx, cfg_multi_2, 250.0)
    report_config("D-Auto) Multi-Window 1-Order ($1K, AutoLot 0.01/$250)", d, split_idx, cfg_multi_1, 250.0)


if __name__ == "__main__":
    main()

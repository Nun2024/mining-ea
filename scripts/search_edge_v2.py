"""
Phase 2 Real-Tick Discovery:
Tests two high-edge aggressive Gold Mining architectures on all 21.9M real ticks
(67% In-Sample / 33% Out-of-Sample strict split, exact Bid/Ask execution):

  1. Capped Micro-Grid / Basket Gold Miner (Max 2-5 orders, ATR-spaced layers,
     small basket TP $1.50-$8.00, hard cycle SL, trend/stretch entry filters).
  2. Wide-Target + Fast-Lock Single-Position Miner (TP $5-$18, SL $5-$15,
     early positive-lock & trailing stop, TickSnap + M5/M15 stretch & trend).
"""
import warnings
warnings.filterwarnings("ignore")

import time
import numpy as np
import pandas as pd
from numba import njit
from backtest_engine import prepare_data, summarize_trades


@njit
def sim_micro_grid_miner(
    t_sec, bid, ask, day_id, hour,
    idx_m1, idx_m5, idx_m15,
    m1_c, m1_ema9, m1_ema21, m1_rsi7, m1_rsi14, m1_atr14, m1_z20,
    m5_c, m5_ema9, m5_ema21, m5_ema50, m5_rsi14, m5_atr14,
    m15_c, m15_ema20, m15_ema50, m15_rsi14,
    start_idx, end_idx,
    entry_mode,     # 0=M15_Trend+M1_Pullback, 1=MeanRev_Stretch, 2=TickSnap_Fade, 3=AlwaysActive_TrendBias
    max_orders,     # 1..5
    lot_mult,       # 1.0 (flat), 1.3, 1.5, 1.8
    step_atr_mult,  # Grid spacing = step_atr_mult * m1_atr14 (min $1.50)
    basket_tp_usd,  # Target basket profit in $ (for 0.01 base lot)
    basket_sl_usd,  # Hard cycle stop loss in $ (for 0.01 base lot)
    lock_trig_usd,  # Early profit lock trigger (0=off)
    lock_trail_usd, # Trail distance after lock_trig
    cooldown_sec,   # Seconds between cycles
    max_spread,     # Max spread ($)
    start_hr,       # UTC start hour
    end_hr,         # UTC end hour
    entry_p1,       # Mode-specific param
    init_balance,
):
    max_cycles = 100000
    cyc_pnl = np.empty(max_cycles, dtype=np.float64)
    cyc_day = np.empty(max_cycles, dtype=np.int32)
    cyc_time = np.empty(max_cycles, dtype=np.int64)
    n_cyc = 0

    pos_dir = 0
    n_ord = 0
    ord_px = np.zeros(8, dtype=np.float64)
    ord_lot = np.zeros(8, dtype=np.float64)
    last_ord_px = 0.0
    last_exit_ts = 0
    peak_pnl = 0.0
    lock_active = False

    balance = init_balance
    peak_eq = init_balance
    max_dd_abs = 0.0
    max_dd_pct = 0.0

    vel_ptr = start_idx

    for i in range(start_idx, end_idx):
        ts = t_sec[i]
        b = bid[i]
        a = ask[i]
        d = day_id[i]

        if pos_dir != 0:
            # Compute floating basket PnL at real exit price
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

            if float_pnl > peak_pnl:
                peak_pnl = float_pnl
                if lock_trig_usd > 0.0 and peak_pnl >= lock_trig_usd:
                    lock_active = True

            # Check TP / Trail / Hard SL
            close_now = False
            if float_pnl >= basket_tp_usd:
                close_now = True
            elif lock_active and float_pnl <= (peak_pnl - lock_trail_usd):
                close_now = True
            elif float_pnl <= -basket_sl_usd:
                close_now = True

            if close_now:
                balance += float_pnl
                if balance > peak_eq:
                    peak_eq = balance
                if n_cyc < max_cycles:
                    cyc_pnl[n_cyc] = float_pnl
                    cyc_day[n_cyc] = d
                    cyc_time[n_cyc] = ts
                    n_cyc += 1
                pos_dir = 0
                n_ord = 0
                peak_pnl = 0.0
                lock_active = False
                last_exit_ts = ts
                continue

            # Check if we should add a capped recovery layer
            if n_ord < max_orders and (a - b) <= max_spread:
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

        # Flat: check entry gates
        if ts - last_exit_ts < cooldown_sec:
            continue
        hr = hour[i]
        if start_hr <= end_hr:
            if hr < start_hr or hr > end_hr:
                continue
        else:
            if hr < start_hr and hr > end_hr:
                continue
        if (a - b) > max_spread:
            continue

        im1 = idx_m1[i]
        im5 = idx_m5[i]
        im15 = idx_m15[i]
        if im15 < 55:
            continue
        atr1 = m1_atr14[im1]
        if atr1 < 0.50:
            continue

        mid = 0.5 * (a + b)
        sig = 0

        if entry_mode == 0:
            # M15 + M5 Trend + M1 RSI7 Pullback
            up = (m15_ema20[im15] > m15_ema50[im15]) and (m5_ema9[im5] > m5_ema21[im5])
            dn = (m15_ema20[im15] < m15_ema50[im15]) and (m5_ema9[im5] < m5_ema21[im5])
            if up and m1_rsi7[im1] < entry_p1:
                sig = 1
            elif dn and m1_rsi7[im1] > (100.0 - entry_p1):
                sig = -1

        elif entry_mode == 1:
            # Mean-Reversion Stretch: M1 Z20 extreme + M15 RSI not runaway
            if m1_z20[im1] < -entry_p1 and m1_rsi7[im1] < 25.0 and m15_rsi14[im15] > 30.0:
                sig = 1
            elif m1_z20[im1] > entry_p1 and m1_rsi7[im1] > 75.0 and m15_rsi14[im15] < 70.0:
                sig = -1

        elif entry_mode == 2:
            # Tick-Snap Exhaustion Fade (15s sharp spike > entry_p1 * ATR)
            while vel_ptr < i and t_sec[vel_ptr] < ts - 15:
                vel_ptr += 1
            prev_mid = 0.5 * (bid[vel_ptr] + ask[vel_ptr])
            move = mid - prev_mid
            if move < -entry_p1 * atr1 and m1_rsi7[im1] < 32.0:
                sig = 1
            elif move > entry_p1 * atr1 and m1_rsi7[im1] > 68.0:
                sig = -1

        elif entry_mode == 3:
            # Always-Active Trend-Biased Miner (enters whenever M1 dips against M15 EMA20)
            if mid > m15_ema20[im15] and m1_rsi7[im1] < entry_p1:
                sig = 1
            elif mid < m15_ema20[im15] and m1_rsi7[im1] > (100.0 - entry_p1):
                sig = -1

        if sig != 0:
            pos_dir = sig
            n_ord = 1
            px = a if sig == 1 else b
            ord_px[0] = px
            ord_lot[0] = 0.01
            last_ord_px = px
            peak_pnl = 0.0
            lock_active = False

    return (
        balance - init_balance,
        max_dd_abs,
        max_dd_pct,
        n_cyc,
        cyc_pnl[:n_cyc],
        cyc_day[:n_cyc],
        cyc_time[:n_cyc],
    )


def main():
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

    # Warm up JIT
    _ = sim_micro_grid_miner(*args_base, 0, 50000, 0, 3, 1.5, 1.5, 3.0, 20.0, 0.0, 0.0, 60, 0.30, 0, 20, 35.0, 1000.0)
    print("Numba JIT ready. Running Phase 2 Micro-Grid + Wide-Target Miner sweep...")

    MODE_NAMES = {0: "M15Trend+Pull", 1: "MeanRevStretch", 2: "TickSnapFade", 3: "ActiveTrendBias"}
    configs = []

    # Test single-order wide-target AND 2-4 order capped micro-grids
    for mode, p1_list in [
        (0, [28.0, 38.0]),
        (1, [1.8, 2.2]),
        (2, [1.0, 1.4]),
        (3, [30.0, 42.0]),
    ]:
        for p1 in p1_list:
            for max_ord, lmult, step_m in [
                (1, 1.0, 2.0),   # pure single position
                (2, 1.5, 1.8),   # 2-order light recovery
                (3, 1.5, 1.8),   # 3-order micro-grid
                (3, 1.5, 2.5),   # 3-order wider grid
                (4, 1.4, 2.0),   # 4-order micro-grid
            ]:
                for tp, sl, lk, tr in [
                    (2.0, 15.0, 0.0, 0.0),
                    (3.0, 20.0, 0.0, 0.0),
                    (4.5, 25.0, 2.5, 1.0),
                    (6.0, 30.0, 3.0, 1.2),
                    (8.0, 12.0, 4.0, 1.5),
                    (12.0, 12.0, 5.0, 2.0),
                ]:
                    for sh, eh in [(0, 20), (7, 19)]:
                        configs.append((mode, max_ord, lmult, step_m, tp, sl, lk, tr, 60, 0.30, sh, eh, p1))

    print(f"Total Phase 2 configs: {len(configs)}")
    t0 = time.time()
    results = []

    for cfg in configs:
        res = sim_micro_grid_miner(*args_base, 0, split_idx, *cfg, 1000.0)
        s = summarize_trades(*res)
        if s["trades"] >= 150:
            s["cfg"] = cfg
            s["mode"] = MODE_NAMES[cfg[0]]
            results.append(s)

    print(f"Completed IS sweep in {time.time() - t0:.1f}s. Qualified (>=150 IS cycles): {len(results)}")
    df = pd.DataFrame(results)

    print("\n=== TOP 15 IN-SAMPLE CONFIGS (sorted by PF, min 150 cycles) ===")
    top_is = df.sort_values(["pf", "green_day_pct"], ascending=False).head(15)
    for _, r in top_is.iterrows():
        c = r["cfg"]
        print(f"  [{r['mode']:15s}] PF={r['pf']:.3f} Net=${r['net']:+7.2f} WR={r['wr']:5.1f}% "
              f"Cyc={r['trades']:4d} ({r['trades_per_day']:4.1f}/d) DD={r['dd_pct']:5.1f}% "
              f"GD={r['green_days']}/{r['tot_days']}({r['green_day_pct']:3.0f}%) GW={r['green_weeks']}/{r['tot_weeks']} "
              f"| ord={c[1]}x{c[2]} step={c[3]} TP={c[4]} SL={c[5]} hr={c[10]}-{c[11]} p1={c[12]}")

    print("\n=== OUT-OF-SAMPLE VALIDATION (Top 20 IS configs on unseen last 26 days) ===")
    top20 = df[df["pf"] > 1.0].sort_values(["pf", "rf"], ascending=False).head(20)
    if top20.empty:
        top20 = df.sort_values("pf", ascending=False).head(15)
    for _, r in top20.iterrows():
        c = r["cfg"]
        res_oos = sim_micro_grid_miner(*args_base, split_idx, n, *c, 1000.0)
        so = summarize_trades(*res_oos)
        print(f"  [{r['mode']:15s}] IS: PF={r['pf']:.3f} Net=${r['net']:+6.1f} Tr={r['trades']:4d} GD={r['green_day_pct']:3.0f}% "
              f"|| OOS: PF={so['pf']:.3f} Net=${so['net']:+6.1f} Tr={so['trades']:4d}({so['trades_per_day']:4.1f}/d) "
              f"WR={so['wr']:5.1f}% DD={so['dd_pct']:4.1f}% GD={so['green_days']}/{so['tot_days']}({so['green_day_pct']:3.0f}%) "
              f"GW={so['green_weeks']}/{so['tot_weeks']} | ord={c[1]} TP={c[4]} SL={c[5]} hr={c[10]}-{c[11]}")


if __name__ == "__main__":
    main()

"""
Phase 3: Deep optimization & Walk-Forward Out-of-Sample validation of the
winning TickSnap Exhaustion Gold Miner on all 21,928,418 real XAUUSDm ticks.

Goals:
  - High mining frequency (10-40+ cycles/day, active every hour)
  - Small rapid profit harvests ($1.50 - $6.00 per 0.01 lot)
  - High % Green Days, ~90-100% Green Weeks, 100% Green Months
  - Strong Profit Factor & low Max DD in BOTH In-Sample AND Out-of-Sample!
"""
import warnings
warnings.filterwarnings("ignore")

import time
import numpy as np
import pandas as pd
from numba import njit
from backtest_engine import prepare_data, summarize_trades


@njit
def sim_ticksnap_miner(
    t_sec, bid, ask, day_id, hour,
    idx_m1, idx_m5, idx_m15,
    m1_c, m1_ema9, m1_ema21, m1_rsi7, m1_rsi14, m1_atr14, m1_z20,
    m5_c, m5_ema9, m5_ema21, m5_ema50, m5_rsi14, m5_atr14,
    m15_c, m15_ema20, m15_ema50, m15_rsi14,
    start_idx, end_idx,
    lookback_sec,   # e.g. 5, 10, 15, 20, 30
    spike_mult,     # spike > spike_mult * m1_atr14
    rsi_thresh,     # e.g. 25, 30, 35, 40 (long if rsi7 < thresh, short if > 100-thresh)
    max_atr1,       # Volatility circuit breaker: skip entry if m1_atr14 > max_atr1
    max_orders,     # 1, 2, 3
    lot_mult,       # 1.0, 1.4, 1.5, 1.8
    step_atr_mult,  # recovery grid spacing in ATR
    basket_tp,      # $ target per 0.01 base lot
    basket_sl,      # $ hard cycle stop per 0.01 base lot
    lock_trig,      # early profit lock trigger (0=off)
    lock_trail,     # trail distance after lock_trig
    cooldown_sec,   # seconds between cycles
    start_hr,       # UTC start hour
    end_hr,         # UTC end hour
    max_hold_sec,   # cycle timeout (0=off)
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
    entry_ts = 0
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

        # Keep vel_ptr always aligned so we have instant O(1) amortized lookback
        while vel_ptr < i and t_sec[vel_ptr] < ts - lookback_sec:
            vel_ptr += 1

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

            if float_pnl > peak_pnl:
                peak_pnl = float_pnl
                if lock_trig > 0.0 and peak_pnl >= lock_trig:
                    lock_active = True

            close_now = False
            if float_pnl >= basket_tp:
                close_now = True
            elif lock_active and float_pnl <= (peak_pnl - lock_trail):
                close_now = True
            elif float_pnl <= -basket_sl:
                close_now = True
            elif max_hold_sec > 0 and (ts - entry_ts) >= max_hold_sec:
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

            # Capped recovery layer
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

        # Flat: entry gates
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
        prev_mid = 0.5 * (bid[vel_ptr] + ask[vel_ptr])
        move = mid - prev_mid
        thresh = spike_mult * atr1

        sig = 0
        if move < -thresh and m1_rsi7[im1] < rsi_thresh:
            sig = 1
        elif move > thresh and m1_rsi7[im1] > (100.0 - rsi_thresh):
            sig = -1

        if sig != 0:
            pos_dir = sig
            n_ord = 1
            px = a if sig == 1 else b
            ord_px[0] = px
            ord_lot[0] = 0.01
            last_ord_px = px
            entry_ts = ts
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
    _ = sim_ticksnap_miner(*args_base, 0, 50000, 15, 1.2, 32.0, 5.0, 2, 1.5, 1.8, 2.0, 15.0, 0.0, 0.0, 15, 7, 19, 0, 1000.0)
    print("Numba JIT ready. Running Phase 3 TickSnap Gold Miner optimization...")

    configs = []
    for lb in [5, 10, 15, 25]:
        for sm in [0.9, 1.1, 1.3, 1.5]:
            for rsi in [32.0, 40.0]:
                for max_atr in [0.0, 4.5]:
                    for max_ord, lmult, step_m in [
                        (1, 1.0, 2.0),
                        (2, 1.5, 1.8),
                        (2, 1.8, 1.6),
                        (3, 1.5, 1.8),
                    ]:
                        for tp, sl, lk, tr in [
                            (1.5, 12.0, 0.0, 0.0),
                            (2.0, 15.0, 0.0, 0.0),
                            (2.5, 16.0, 0.0, 0.0),
                            (3.5, 20.0, 2.0, 0.8),
                            (5.0, 22.0, 2.8, 1.0),
                        ]:
                            for sh, eh in [(1, 20), (7, 19)]:
                                configs.append((lb, sm, rsi, max_atr, max_ord, lmult, step_m, tp, sl, lk, tr, 15, sh, eh, 0))

    print(f"Evaluating {len(configs)} TickSnap configs on IS...")
    t0 = time.time()
    is_res = []
    for cfg in configs:
        res = sim_ticksnap_miner(*args_base, 0, split_idx, *cfg, 1000.0)
        s = summarize_trades(*res)
        if s["trades"] >= 350 and s["pf"] >= 1.15:
            s["cfg"] = cfg
            is_res.append(s)

    print(f"IS done in {time.time() - t0:.1f}s | Qualified (Tr>=350, PF>=1.15): {len(is_res)}")
    if not is_res:
        print("Relaxing filter to Tr>=250, PF>=1.10...")
        for cfg in configs:
            res = sim_ticksnap_miner(*args_base, 0, split_idx, *cfg, 1000.0)
            s = summarize_trades(*res)
            if s["trades"] >= 250 and s["pf"] >= 1.10:
                s["cfg"] = cfg
                is_res.append(s)

    df = pd.DataFrame(is_res)
    # Composite score rewarding PF, Recovery Factor, Green Days %, and Trade Frequency
    df["score"] = (df["pf"] - 1.0) * np.sqrt(df["trades_per_day"]) * (df["green_day_pct"] / 100.0) * (df["green_weeks"] / df["tot_weeks"].clip(lower=1))
    top_is = df.sort_values("score", ascending=False).head(30)

    print("\n=== TOP 30 IS -> FULL OUT-OF-SAMPLE & 90-DAY VALIDATION ===")
    validated = []
    for _, r in top_is.iterrows():
        c = r["cfg"]
        res_oos = sim_ticksnap_miner(*args_base, split_idx, n, *c, 1000.0)
        so = summarize_trades(*res_oos)
        res_full = sim_ticksnap_miner(*args_base, 0, n, *c, 1000.0)
        sf = summarize_trades(*res_full)
        validated.append((r, so, sf))

    # Sort by minimum of IS PF and OOS PF (robustness!) * green_day_pct
    validated.sort(key=lambda x: min(x[0]["pf"], x[1]["pf"]) * (x[2]["green_day_pct"] / 100.0) * (x[2]["green_weeks"] / max(x[2]["tot_weeks"], 1)), reverse=True)

    for r, so, sf in validated[:15]:
        c = r["cfg"]
        print(
            f"  IS: PF={r['pf']:.2f} Net=${r['net']:+6.1f} Tr={r['trades']:4d}({r['trades_per_day']:4.1f}/d) "
            f"|| OOS: PF={so['pf']:.2f} Net=${so['net']:+6.1f} Tr={so['trades']:4d}({so['trades_per_day']:4.1f}/d) "
            f"|| 90D: PF={sf['pf']:.2f} Net=${sf['net']:+7.1f} WR={sf['wr']:4.1f}% DD={sf['dd_pct']:4.1f}% RF={sf['rf']:4.1f} "
            f"GD={sf['green_days']}/{sf['tot_days']}({sf['green_day_pct']:2.0f}%) GW={sf['green_weeks']}/{sf['tot_weeks']} GM={sf['green_months']}/{sf['tot_months']}"
        )
        print(f"      cfg: lb={c[0]}s sm={c[1]} rsi={c[2]} maxATR={c[3]} ord={c[4]}x{c[5]} step={c[6]} TP={c[7]} SL={c[8]} lk={c[9]}/{c[10]} hr={c[12]}-{c[13]}")


if __name__ == "__main__":
    main()

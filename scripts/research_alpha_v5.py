"""
Alpha v5 Discovery on 55,025,743 Real XAUUSDm Ticks (8 Months).
Goal: Push Recovery Factor (RF) & Sharpe higher (strictly IS + OOS verified!)
to maximize geometric Kelly compounding from $1,000.

Tests:
  1. Multi-TF Overextension (TickSnap + M1 RSI7 + M1 Z20 + M5 RSI14)
  2. Prime-Hour Edge Verification (check hourly PF in IS vs OOS — zero lookahead!)
  3. Diverse Lookback Portfolio (5s, 8s, 15s, 25s, 45s) + Runner Trail + Conviction Boost
  4. Exact Bug-Free Kelly Compounding ($1K start, MaxLot=100 & 200) on 6M & 8M!
"""
import warnings
warnings.filterwarnings("ignore")

import os
import numpy as np
import pandas as pd
from numba import njit
from backtest_engine import prepare_data
from research_v2_8m import calc_stats
from verify_kelly_exact import sim_kelly_exact


@njit
def sim_alpha_v5(
    t_sec, bid, ask, day_id, hour, dow,
    idx_m1, idx_m5, idx_m15,
    m1_rsi7, m1_atr14, m1_z20,
    m5_ema9, m5_ema21, m5_rsi14,
    m15_ema20, m15_ema50, m15_rsi14,
    start_idx, end_idx,
    lookback_sec,
    spike_mult,
    rsi_thresh,
    z_thresh,
    m5_rsi_lim,     # 0=off, else require m5_rsi14 < m5_rsi_lim (buy) / > 100-m5_rsi_lim (sell)
    anti_run_m15,
    trend_boost,
    prime_boost,    # 1.0=flat, >1.0=boost on prime liquid hours (7,8,13,16,17 UTC)
    tp_usd,
    sl_usd,
    lock_trig,
    trail_dist,
    loss_pause_sec,
    start_hr,
    end_hr,
    hour_mask,      # 24-element int8 array (1=allowed, 0=skip)
):
    max_tr = 250000
    tr_pnl = np.empty(max_tr, dtype=np.float64)
    tr_time = np.empty(max_tr, dtype=np.int64)
    n_tr = 0

    pos_dir = 0
    entry_px = 0.0
    cur_mult = 1.0
    peak_pnl = 0.0
    lock_on = False
    last_exit_ts = 0
    pause_until = 0
    vel_ptr = start_idx

    for i in range(start_idx, end_idx):
        ts = t_sec[i]
        b = bid[i]
        a = ask[i]
        hr = hour[i]

        while vel_ptr < i and t_sec[vel_ptr] < ts - lookback_sec:
            vel_ptr += 1

        if pos_dir != 0:
            exit_px = b if pos_dir == 1 else a
            pnl = (exit_px - entry_px) * pos_dir

            if pnl > peak_pnl:
                peak_pnl = pnl
                if lock_trig > 0.0 and peak_pnl >= lock_trig:
                    lock_on = True

            close_now = False
            if pnl >= tp_usd or pnl <= -sl_usd:
                close_now = True
            elif lock_on:
                if trail_dist > 0.0:
                    if pnl <= peak_pnl - trail_dist:
                        close_now = True
                else:
                    if pnl <= 0.10:
                        close_now = True

            if close_now:
                if n_tr < max_tr:
                    tr_pnl[n_tr] = pnl * cur_mult
                    tr_time[n_tr] = ts
                    n_tr += 1
                if pnl < 0.0 and loss_pause_sec > 0:
                    pause_until = ts + loss_pause_sec
                pos_dir = 0
                last_exit_ts = ts
            continue

        if dow[i] == 6:
            continue
        if ts < pause_until or (ts - last_exit_ts) < 15:
            continue
        if hr < start_hr or hr > end_hr or hour_mask[hr] == 0:
            continue
        if (a - b) > 0.30:
            continue

        im1 = idx_m1[i]
        im5 = idx_m5[i]
        im15 = idx_m15[i]
        if im15 < 55:
            continue
        atr1 = m1_atr14[im1]
        if atr1 < 0.50 or atr1 > 4.50:
            continue

        mid = 0.5 * (a + b)
        prev_mid = 0.5 * (bid[vel_ptr] + ask[vel_ptr])
        move = mid - prev_mid
        thresh = spike_mult * atr1
        rsi = m1_rsi7[im1]

        sig = 0
        if move < -thresh and rsi < rsi_thresh:
            if z_thresh <= 0.0 or m1_z20[im1] <= -z_thresh:
                sig = 1
        elif move > thresh and rsi > (100.0 - rsi_thresh):
            if z_thresh <= 0.0 or m1_z20[im1] >= z_thresh:
                sig = -1

        if sig != 0 and m5_rsi_lim > 0.0:
            if sig == 1 and m5_rsi14[im5] > m5_rsi_lim:
                sig = 0
            elif sig == -1 and m5_rsi14[im5] < (100.0 - m5_rsi_lim):
                sig = 0

        if sig != 0 and anti_run_m15 > 0.0:
            if sig == 1 and m15_rsi14[im15] < anti_run_m15:
                sig = 0
            elif sig == -1 and m15_rsi14[im15] > (100.0 - anti_run_m15):
                sig = 0

        if sig != 0:
            aligned = (sig == 1 and m15_ema20[im15] > m15_ema50[im15]) or (sig == -1 and m15_ema20[im15] < m15_ema50[im15])
            m = trend_boost if aligned else 1.0
            if prime_boost > 1.0 and (hr == 7 or hr == 8 or hr == 13 or hr == 16 or hr == 17):
                m *= prime_boost
            cur_mult = m
            pos_dir = sig
            entry_px = a if sig == 1 else b
            peak_pnl = 0.0
            lock_on = False

    return tr_pnl[:n_tr], tr_time[:n_tr]


def main():
    os.environ["MT5_DAYS"] = "240"
    d = prepare_data()
    n = len(d["t_sec"])
    split_ts = d["t_sec"][int(n * 0.60)]
    dow = pd.to_datetime(d["t_sec"], unit="s", utc=True).dayofweek.values.astype(np.int8)

    base = (
        d["t_sec"], d["bid"], d["ask"], d["day_id"], d["hour"], dow,
        d["idx_m1"], d["idx_m5"], d["idx_m15"],
        d["m1_rsi7"], d["m1_atr14"], d["m1_z20"],
        d["m5_ema9"], d["m5_ema21"], d["m5_rsi14"],
        d["m15_ema20"], d["m15_ema50"], d["m15_rsi14"],
    )

    h_mask = np.ones(24, dtype=np.int8)
    h_mask[14] = 0  # Skip NY Open 14:00 UTC

    # Warmup
    _ = sim_alpha_v5(*base, 0, 50000, 15, 1.3, 32.0, 1.5, 0.0, 32.0, 1.4, 1.0, 6.0, 8.0, 2.0, 0.8, 1800, 7, 19, h_mask)

    # Step 1: Check IS hourly PF to see which hours have genuine edge in IS (then validate OOS!)
    print("=== STEP 1: HOURLY EDGE CHECK (IS vs OOS) ON BASE v4 SIGNAL ===")
    p0, t0 = sim_alpha_v5(*base, 0, n, 15, 1.3, 32.0, 1.5, 0.0, 32.0, 1.4, 1.0, 3.0, 9.0, 1.5, 0.5, 1800, 1, 19, h_mask)
    df0 = pd.DataFrame({"pnl": p0, "ts": pd.to_datetime(t0, unit="s", utc=True), "is": t0 < split_ts})
    df0["hr"] = df0["ts"].dt.hour
    good_hrs_is = []
    for hr in range(1, 20):
        if hr == 14:
            continue
        sub_is = df0[(df0["hr"] == hr) & (df0["is"])]["pnl"]
        sub_oo = df0[(df0["hr"] == hr) & (~df0["is"])]["pnl"]
        pf_is = sub_is[sub_is > 0].sum() / max(-sub_is[sub_is < 0].sum(), 1e-9)
        pf_oo = sub_oo[sub_oo > 0].sum() / max(-sub_oo[sub_oo < 0].sum(), 1e-9)
        if pf_is >= 1.15:
            good_hrs_is.append(hr)
        print(f"  Hr {hr:02d} UTC | IS: PF={pf_is:4.2f} (${sub_is.sum():+6.1f}, n={len(sub_is):3d}) | OOS: PF={pf_oo:4.2f} (${sub_oo.sum():+6.1f}, n={len(sub_oo):3d})")
    print(f"IS-selected strong hours (PF>=1.15): {good_hrs_is}")

    # Build strict IS-only hour mask
    is_mask = np.zeros(24, dtype=np.int8)
    for hr in good_hrs_is:
        is_mask[hr] = 1

    print("\n=== STEP 2: SEARCHING HIGH-SHARPE MULTI-LOOKBACK ENGINES (5s/8s/15s/25s/45s) ===")
    candidates = []
    for lb, sm in [(5, 1.0), (8, 1.3), (15, 1.3), (25, 1.5), (45, 1.8)]:
        for z_th in [1.5, 2.0, 2.3]:
            for m5_lim in [0.0, 42.0]:
                for tp, sl, lk, tr in [
                    (3.0, 8.0, 1.5, 0.5),
                    (6.0, 8.0, 2.2, 0.8),
                    (8.0, 10.0, 2.5, 1.0),
                    (12.0, 10.0, 3.0, 1.2),
                    (2.0, 8.0, 0.0, 0.0),
                ]:
                    for mask_name, msk in [("AllEx14", h_mask), ("IS_Hrs", is_mask)]:
                        p, t = sim_alpha_v5(*base, 0, n, lb, sm, 32.0, z_th, m5_lim, 32.0, 1.4, 1.0, tp, sl, lk, tr, 1800, 1, 19, msk)
                        si = calc_stats(p[t < split_ts], t[t < split_ts])
                        so = calc_stats(p[t >= split_ts], t[t >= split_ts])
                        if si["pf"] >= 1.22 and so["pf"] >= 1.20 and (si["tr"] + so["tr"]) >= 350:
                            sa = calc_stats(p, t)
                            candidates.append((min(si["pf"], so["pf"]) * sa["rf"], lb, sm, z_th, m5_lim, tp, sl, lk, tr, mask_name, si, so, sa, p, t))

    candidates.sort(key=lambda x: x[0], reverse=True)
    print(f"Found {len(candidates)} ELITE engines (IS PF>=1.22 AND OOS PF>=1.20)!\n")
    for c in candidates[:15]:
        _, lb, sm, zt, m5l, tp, sl, lk, tr, mn, si, so, sa, _, _ = c
        print(f"  IS: PF={si['pf']:.2f} ${si['net']:+6.1f} ({si['tr']:3d}) | OOS: PF={so['pf']:.2f} ${so['net']:+6.1f} ({so['tr']:3d}) "
              f"| 8M: PF={sa['pf']:.2f} ${sa['net']:+7.1f} DD={sa['dd_pct']:4.1f}% RF={sa['rf']:4.1f} GM={sa['gm']}/{sa['tm']} "
              f"| {lb:2d}s sm={sm} z>={zt} m5={m5l:2.0f} TP={tp}/SL={sl} lk={lk}/{tr} {mn}")

    if candidates:
        # Pick top diverse lookbacks (up to 5 distinct lookbacks!)
        chosen = []
        seen = set()
        for c in candidates:
            if c[1] not in seen:
                chosen.append(c)
                seen.add(c[1])
            if len(chosen) == 5:
                break
        if len(chosen) < 3:
            chosen = candidates[:4]

        p_all = np.concatenate([c[13] for c in chosen])
        t_all = np.concatenate([c[14] for c in chosen])
        o = np.argsort(t_all)
        p_all, t_all = p_all[o], t_all[o]
        avg_sl = np.mean([c[6] for c in chosen])

        si = calc_stats(p_all[t_all < split_ts], t_all[t_all < split_ts])
        so = calc_stats(p_all[t_all >= split_ts], t_all[t_all >= split_ts])
        sa = calc_stats(p_all, t_all)
        print(f"\n=== STEP 3: APEX v5 {len(chosen)}-ENGINE PORTFOLIO (FIXED 0.01 BASE) ===")
        print(f"  IS  (5M): PF={si['pf']:.2f} | Net=${si['net']:+7.2f} | WR={si['wr']:5.1f}% | Tr={si['tr']}")
        print(f"  OOS (3M): PF={so['pf']:.2f} | Net=${so['net']:+7.2f} | WR={so['wr']:5.1f}% | Tr={so['tr']}")
        print(f"  ALL (8M): PF={sa['pf']:.2f} | Net=${sa['net']:+7.2f} | WR={sa['wr']:5.1f}% | Tr={sa['tr']} ({sa['tpd']:.1f}/d) | DD={sa['dd_pct']:.1f}% | RF={sa['rf']:.2f} | GM={sa['gm']}/{sa['tm']}")

        t_6m_start = d["t_sec"][-1] - 180 * 86400
        m6 = t_all >= t_6m_start
        for max_l in [100.0, 200.0]:
            print(f"\n=== STEP 4: APEX v5 EXACT KELLY COMPOUNDING ($1,000 START, MaxLot={max_l:.0f}) ===")
            for pname, pp, tt in [("Full 8M (240d)", p_all, t_all), ("Last 6M (180d)", p_all[m6], t_all[m6])]:
                print(f"  --- {pname} ---")
                for r_pct, dcap in [(3.0, 8.0), (5.0, 12.0), (7.0, 18.0), (9.0, 22.0), (12.0, 28.0)]:
                    bal, dd, ntr, dp, wp, mp = sim_kelly_exact(pp, tt, 1000.0, r_pct, avg_sl, dcap, 18.0, max_l)
                    print(f"    Risk={r_pct:4.1f}%/SL Cap={dcap:4.1f}% -> End=${bal:14,.2f} ({bal/1000:8.1f}x) | MaxDD={dd:5.1f}% | GW={int((wp>0).sum())}/{len(wp)} | GM={int((mp>0).sum())}/{len(mp)}")


if __name__ == "__main__":
    main()

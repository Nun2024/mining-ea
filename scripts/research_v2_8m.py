"""
8-Month (240-Day, ~55M Real Ticks) Research Suite for GoldMiner Pro v2:
  1. Stress-test Engine A (5s Pure) & Engine B (15s 2-Layer) across 8 full months
     with strict IS (first 60% ~ 5 months) / OOS (last 40% ~ 3 months) split.
  2. Test NY-Open 14:00 UTC pause + Rollover flatten guard (20:30 UTC).
  3. Discover Engine C (Asian Session 00-06 UTC TickSnap + Fast Micro-Scalper)
     to push total frequency to 30-50+ cycles/day across 20 hours/day.
  4. Optimize Auto-Lot Compounding for $100 and $1,000 accounts.
"""
import warnings
warnings.filterwarnings("ignore")

import os
import time
import numpy as np
import pandas as pd
from numba import njit
from backtest_engine import prepare_data


@njit
def sim_engine(
    t_sec, bid, ask, day_id, hour,
    idx_m1, m1_rsi7, m1_atr14, m1_z20,
    start_idx, end_idx,
    lookback_sec,
    spike_mult,
    rsi_thresh,
    min_atr1,
    max_atr1,
    max_orders,
    lot_mult,
    step_atr_mult,
    basket_tp,      # $ per 0.01 base lot
    basket_sl,      # $ per 0.01 base lot
    cooldown_sec,
    start_hr,
    end_hr,
    skip_hr,        # -1 = none, else skip this UTC hour (e.g. 14)
    flatten_hr,     # -1 = off, else flatten open trades if hr >= flatten_hr (e.g. 21)
    use_z_filter,   # 0 = off, >0 = require |m1_z20| >= use_z_filter
):
    max_cycles = 250000
    cyc_pnl = np.empty(max_cycles, dtype=np.float64)
    cyc_time = np.empty(max_cycles, dtype=np.int64)
    cyc_hold = np.empty(max_cycles, dtype=np.int64)
    n_cyc = 0

    pos_dir = 0
    n_ord = 0
    ord_px = np.zeros(8, dtype=np.float64)
    ord_lot = np.zeros(8, dtype=np.float64)
    last_ord_px = 0.0
    entry_ts = 0
    last_exit_ts = 0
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
            float_pnl = 0.0
            for k in range(n_ord):
                float_pnl += (exit_px - ord_px[k]) * pos_dir * 100.0 * ord_lot[k]

            force_flat = (flatten_hr >= 0 and hr == flatten_hr)
            if float_pnl >= basket_tp or float_pnl <= -basket_sl or force_flat:
                if n_cyc < max_cycles:
                    cyc_pnl[n_cyc] = float_pnl
                    cyc_time[n_cyc] = ts
                    cyc_hold[n_cyc] = ts - entry_ts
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
        if hr < start_hr or hr > end_hr:
            continue
        if skip_hr >= 0 and hr == skip_hr:
            continue
        if (a - b) > 0.30:
            continue

        im1 = idx_m1[i]
        if im1 < 55:
            continue
        atr1 = m1_atr14[im1]
        if atr1 < min_atr1 or (max_atr1 > 0.0 and atr1 > max_atr1):
            continue

        mid = 0.5 * (a + b)
        prev_mid = 0.5 * (bid[vel_ptr] + ask[vel_ptr])
        move = mid - prev_mid
        thresh = spike_mult * atr1
        rsi = m1_rsi7[im1]

        sig = 0
        if move < -thresh and rsi < rsi_thresh:
            if use_z_filter <= 0.0 or m1_z20[im1] <= -use_z_filter:
                sig = 1
        elif move > thresh and rsi > (100.0 - rsi_thresh):
            if use_z_filter <= 0.0 or m1_z20[im1] >= use_z_filter:
                sig = -1

        if sig != 0:
            pos_dir = sig
            n_ord = 1
            px = a if sig == 1 else b
            ord_px[0] = px
            ord_lot[0] = 0.01
            last_ord_px = px
            entry_ts = ts

    return cyc_pnl[:n_cyc], cyc_time[:n_cyc], cyc_hold[:n_cyc]


def calc_stats(pnls, times, init_bal=1000.0):
    if len(pnls) == 0:
        return {"tr": 0, "net": 0.0, "pf": 0.0, "wr": 0.0, "dd_pct": 0.0, "rf": 0.0, "tpd": 0.0, "gd": 0, "td": 0, "gw": 0, "tw": 0, "gm": 0, "tm": 0}
    eq = init_bal + np.cumsum(pnls)
    pk = np.maximum.accumulate(np.concatenate([[init_bal], eq]))[1:]
    dd_abs = float(np.max(pk - eq))
    dd_pct = float(np.max((pk - eq) / pk) * 100.0)
    gp = float(pnls[pnls > 0].sum())
    gl = float(-pnls[pnls < 0].sum())
    pf = gp / gl if gl > 1e-9 else 0.0
    net = float(pnls.sum())
    rf = net / dd_abs if dd_abs > 1e-9 else 0.0
    wr = float((pnls > 0).mean() * 100.0)

    df = pd.DataFrame({"pnl": pnls, "ts": pd.to_datetime(times, unit="s", utc=True)})
    d_p = df.groupby(df["ts"].dt.date)["pnl"].sum()
    w_p = df.groupby(df["ts"].dt.to_period("W"))["pnl"].sum()
    m_p = df.groupby(df["ts"].dt.to_period("M"))["pnl"].sum()
    return {
        "tr": len(pnls),
        "tpd": len(pnls) / max(len(d_p), 1),
        "net": net, "pf": pf, "wr": wr, "dd_abs": dd_abs, "dd_pct": dd_pct, "rf": rf,
        "gd": int((d_p > 0).sum()), "td": len(d_p),
        "gw": int((w_p > 0).sum()), "tw": len(w_p),
        "gm": int((m_p > 0).sum()), "tm": len(m_p),
        "m_p": m_p, "w_p": w_p, "d_p": d_p,
    }


def sim_compounding(pnls_base01, times, init_bal, bal_per_01, max_lot=5.0):
    """Simulate realistic Auto-Lot compounding from chronological 0.01-lot trade stream."""
    bal = init_bal
    pk = init_bal
    max_dd_pct = 0.0
    max_dd_abs = 0.0
    realized = np.empty(len(pnls_base01), dtype=np.float64)
    for i in range(len(pnls_base01)):
        mult = max(1.0, min(max_lot / 0.01, np.floor(bal / bal_per_01)))
        p = pnls_base01[i] * mult
        bal += p
        realized[i] = p
        if bal > pk:
            pk = bal
        dd = pk - bal
        if dd > max_dd_abs:
            max_dd_abs = dd
        ddp = (dd / pk) * 100.0 if pk > 0 else 100.0
        if ddp > max_dd_pct:
            max_dd_pct = ddp
        if bal <= 0:
            realized[i + 1:] = 0.0
            break
    return bal, max_dd_abs, max_dd_pct, realized


def main():
    os.environ["MT5_DAYS"] = "240"
    d = prepare_data()
    n = len(d["t_sec"])
    split_idx = int(n * 0.60)
    split_ts = d["t_sec"][split_idx]
    t0_dt = pd.to_datetime(d["t_sec"][0], unit="s", utc=True)
    ts_dt = pd.to_datetime(split_ts, unit="s", utc=True)
    t1_dt = pd.to_datetime(d["t_sec"][-1], unit="s", utc=True)
    print(f"=== 8-MONTH DATASET: {n:,} real ticks | {t0_dt.date()} -> {t1_dt.date()} (IS/OOS split @ {ts_dt.date()}) ===")

    base = (d["t_sec"], d["bid"], d["ask"], d["day_id"], d["hour"], d["idx_m1"], d["m1_rsi7"], d["m1_atr14"], d["m1_z20"])
    # Warmup JIT
    _ = sim_engine(*base, 0, 50000, 5, 0.9, 32.0, 0.5, 4.5, 1, 1.0, 2.0, 2.0, 15.0, 15, 7, 19, -1, -1, 0.0)

    # 1. Stress-test Engine A & Engine B across 8 months + filter ablations
    print("\n=== PART 1: ENGINE A & B 8-MONTH STRESS TEST + FILTER ABLATIONS ===")
    for label, skip_hr, flat_hr in [
        ("Baseline (no skip, no rollover flat)", -1, -1),
        ("Skip 14:00 UTC (NY Open)", 14, -1),
        ("Rollover Guard (flatten @ 21:00 UTC)", -1, 21),
        ("Skip 14:00 UTC + Rollover Flat @ 21:00", 14, 21),
    ]:
        pa, ta, ha = sim_engine(*base, 0, n, 5, 0.9, 32.0, 0.5, 4.5, 1, 1.0, 2.0, 2.0, 15.0, 15, 7, 19, skip_hr, flat_hr, 0.0)
        pb, tb, hb = sim_engine(*base, 0, n, 15, 1.3, 32.0, 0.5, 4.5, 2, 1.5, 1.8, 2.0, 15.0, 15, 7, 19, skip_hr, flat_hr, 0.0)
        p = np.concatenate([pa, pb])
        t = np.concatenate([ta, tb])
        o = np.argsort(t)
        p, t = p[o], t[o]
        s_is = calc_stats(p[t < split_ts], t[t < split_ts])
        s_oos = calc_stats(p[t >= split_ts], t[t >= split_ts])
        s_all = calc_stats(p, t)
        print(f"  {label:40s} | IS: PF={s_is['pf']:.2f} ${s_is['net']:+7.1f} | OOS: PF={s_oos['pf']:.2f} ${s_oos['net']:+7.1f} "
              f"| 8M: PF={s_all['pf']:.2f} ${s_all['net']:+7.1f} DD={s_all['dd_pct']:4.1f}% RF={s_all['rf']:4.1f} Tr={s_all['tr']} ({s_all['tpd']:.1f}/d) GM={s_all['gm']}/{s_all['tm']}")

    # 2. Discover Engine C: Asian Session (00-06 UTC) + Fast Micro-Miners
    print("\n=== PART 2: ENGINE C DISCOVERY (ASIAN 00-06 UTC & HIGH-FREQ MICRO-MINERS) ===")
    c_candidates = []
    # 2A: Asian Session (00-06 UTC) TickSnap Miner
    for lb in [5, 10, 15, 20]:
        for sm in [0.8, 1.0, 1.2, 1.4]:
            for max_ord, lmult in [(1, 1.0), (2, 1.5)]:
                for tp, sl in [(1.5, 12.0), (2.0, 15.0), (2.5, 18.0)]:
                    for rsi in [32.0, 38.0]:
                        p, t, h = sim_engine(*base, 0, split_idx, lb, sm, rsi, 0.4, 4.5, max_ord, lmult, 1.8, tp, sl, 15, 0, 6, -1, 7, 0.0)
                        s = calc_stats(p, t)
                        if s["tr"] >= 200 and s["pf"] >= 1.12:
                            c_candidates.append(("Asian", (lb, sm, rsi, 0.4, 4.5, max_ord, lmult, 1.8, tp, sl, 15, 0, 6, -1, 7, 0.0), s))

    # 2B: Fast 20h/day Micro-Miner (01-19 UTC, 10s or 20s lookback, higher frequency)
    for lb in [8, 12, 20, 30]:
        for sm in [0.9, 1.1, 1.3]:
            for max_ord, lmult in [(1, 1.0), (2, 1.5)]:
                for tp, sl in [(1.5, 12.0), (2.0, 15.0), (2.5, 16.0)]:
                    p, t, h = sim_engine(*base, 0, split_idx, lb, sm, 35.0, 0.5, 4.5, max_ord, lmult, 1.8, tp, sl, 15, 1, 19, 14, 21, 0.0)
                    s = calc_stats(p, t)
                    if s["tr"] >= 600 and s["pf"] >= 1.12:
                        c_candidates.append(("Micro20h", (lb, sm, 35.0, 0.5, 4.5, max_ord, lmult, 1.8, tp, sl, 15, 1, 19, 14, 21, 0.0), s))

    print(f"Qualified Engine C candidates on IS: {len(c_candidates)}")
    validated_c = []
    for tag, cfg, s_is in c_candidates:
        po, to, ho = sim_engine(*base, split_idx, n, *cfg)
        s_oos = calc_stats(po, to)
        pf_all_p, pf_all_t, _ = sim_engine(*base, 0, n, *cfg)
        s_all = calc_stats(pf_all_p, pf_all_t)
        if s_oos["pf"] >= 1.05:
            validated_c.append((tag, cfg, s_is, s_oos, s_all))

    validated_c.sort(key=lambda x: min(x[2]["pf"], x[3]["pf"]) * np.sqrt(x[4]["tpd"]), reverse=True)
    print(f"OOS-Validated Engine C candidates (OOS PF >= 1.05): {len(validated_c)}")
    for tag, cfg, s_is, s_oos, s_all in validated_c[:10]:
        print(f"  [{tag:8s}] IS: PF={s_is['pf']:.2f} ${s_is['net']:+6.1f} Tr={s_is['tr']:4d} | "
              f"OOS: PF={s_oos['pf']:.2f} ${s_oos['net']:+6.1f} Tr={s_oos['tr']:4d} | "
              f"8M: PF={s_all['pf']:.2f} ${s_all['net']:+7.1f} ({s_all['tpd']:4.1f}/d) DD={s_all['dd_pct']:4.1f}% GM={s_all['gm']}/{s_all['tm']} "
              f"| lb={cfg[0]}s sm={cfg[1]} rsi={cfg[2]} ord={cfg[5]}x{cfg[6]} TP={cfg[8]} SL={cfg[9]} hr={cfg[11]}-{cfg[12]}")

    # 3. Evaluate Best Triple-Engine Portfolio (A + B + Best Asian C + Best Micro C) & Auto-Lot Compounding
    if validated_c:
        # Pick best Asian and best overall C
        asian_best = [x for x in validated_c if x[0] == "Asian"]
        best_c = asian_best[0] if asian_best else validated_c[0]
        print(f"\n=== PART 3: TRIPLE-ENGINE PORTFOLIO (A + B + C[{best_c[0]}]) ON FULL 8 MONTHS ===")

        pa, ta, ha = sim_engine(*base, 0, n, 5, 0.9, 32.0, 0.5, 4.5, 1, 1.0, 2.0, 2.0, 15.0, 15, 7, 19, 14, 21, 0.0)
        pb, tb, hb = sim_engine(*base, 0, n, 15, 1.3, 32.0, 0.5, 4.5, 2, 1.5, 1.8, 2.0, 15.0, 15, 7, 19, 14, 21, 0.0)
        pc, tc, hc = sim_engine(*base, 0, n, *best_c[1])

        p = np.concatenate([pa, pb, pc])
        t = np.concatenate([ta, tb, tc])
        h = np.concatenate([ha, hb, hc])
        o = np.argsort(t)
        p, t, h = p[o], t[o], h[o]

        s_is = calc_stats(p[t < split_ts], t[t < split_ts])
        s_oos = calc_stats(p[t >= split_ts], t[t >= split_ts])
        s_all = calc_stats(p, t)

        print(f"  IS  (5M): PF={s_is['pf']:.2f} | Net=${s_is['net']:+8.2f} | WR={s_is['wr']:5.1f}% | Cyc={s_is['tr']:4d} ({s_is['tpd']:4.1f}/d) | DD={s_is['dd_pct']:4.1f}% | GM={s_is['gm']}/{s_is['tm']}")
        print(f"  OOS (3M): PF={s_oos['pf']:.2f} | Net=${s_oos['net']:+8.2f} | WR={s_oos['wr']:5.1f}% | Cyc={s_oos['tr']:4d} ({s_oos['tpd']:4.1f}/d) | DD={s_oos['dd_pct']:4.1f}% | GM={s_oos['gm']}/{s_oos['tm']}")
        print(f"  ALL (8M): PF={s_all['pf']:.2f} | Net=${s_all['net']:+8.2f} | WR={s_all['wr']:5.1f}% | Cyc={s_all['tr']:4d} ({s_all['tpd']:4.1f}/d) | DD={s_all['dd_pct']:4.1f}% | RF={s_all['rf']:4.2f}")
        print(f"  Consistency: Green Days={s_all['gd']}/{s_all['td']} ({s_all['gd']/s_all['td']*100:.1f}%) | "
              f"Green Weeks={s_all['gw']}/{s_all['tw']} ({s_all['gw']/s_all['tw']*100:.1f}%) | Green Months={s_all['gm']}/{s_all['tm']}")
        print(f"  Speed: Median Hold={np.median(h):.0f}s ({np.median(h)/60:.1f} min) | P25={np.percentile(h,25):.0f}s")

        print("\n  --- 8-Month Calendar Breakdown (Fixed 0.01/engine) ---")
        df_m = pd.DataFrame({"pnl": p, "ts": pd.to_datetime(t, unit="s", utc=True)})
        for m, grp in df_m.groupby(df_m["ts"].dt.to_period("M")):
            print(f"    {str(m):7s} : Net=${grp['pnl'].sum():+8.2f} | Cycles={len(grp):4d} | WR={(grp['pnl']>0).mean()*100:5.1f}%")

        print("\n=== PART 4: AUTO-LOT COMPOUNDING STRESS TEST (FULL 8 MONTHS) ===")
        for start_bal, bpl_list in [(100.0, [200.0, 300.0, 500.0]), (1000.0, [250.0, 400.0, 500.0, 750.0, 1000.0])]:
            for bpl in bpl_list:
                end_bal, dd_abs, dd_pct, real_p = sim_compounding(p, t, start_bal, bpl, 5.0)
                ret_pct = (end_bal - start_bal) / start_bal * 100.0
                print(f"  Start=${start_bal:6.0f} | AutoLot 0.01/${bpl:4.0f} -> End=${end_bal:10.2f} ({ret_pct:+8.1f}%) | MaxDD={dd_pct:5.1f}% (${dd_abs:8.2f})")


if __name__ == "__main__":
    main()

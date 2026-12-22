"""
Ultra-fast Numba real-tick backtester for XAUUSDm (21.9M ticks).
Strictly zero-lookahead: all bar indicators use the last CLOSED bar prior to tick time.
Exact real Bid/Ask execution:
  - BUY  opens at Ask, closes at Bid
  - SELL opens at Bid, closes at Ask
PnL ($) = (exit_price - entry_price) * dir * 100.0 * lot_size
"""
import os
import time
import numpy as np
import pandas as pd
from numba import njit

DATA_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "data")
DAYS = int(os.environ.get("MT5_DAYS", "240"))
TICK_FILE = os.path.join(DATA_DIR, f"XAUUSDm_ticks_{DAYS}d.parquet")
M1_FILE = os.path.join(DATA_DIR, f"XAUUSDm_M1_{DAYS}d.parquet")
CACHE_FILE = os.path.join(DATA_DIR, f"prepared_tick_arrays_{DAYS}d.npz")


def compute_ema(arr, period):
    alpha = 2.0 / (period + 1.0)
    out = np.empty_like(arr, dtype=np.float64)
    out[0] = arr[0]
    for i in range(1, len(arr)):
        out[i] = alpha * arr[i] + (1.0 - alpha) * out[i - 1]
    return out


def compute_rsi(close, period=14):
    diff = np.diff(close, prepend=close[0])
    gain = np.where(diff > 0, diff, 0.0)
    loss = np.where(diff < 0, -diff, 0.0)
    avg_g = np.zeros_like(close, dtype=np.float64)
    avg_l = np.zeros_like(close, dtype=np.float64)
    if len(close) > period:
        avg_g[period] = np.mean(gain[1:period + 1])
        avg_l[period] = np.mean(loss[1:period + 1])
        for i in range(period + 1, len(close)):
            avg_g[i] = (avg_g[i - 1] * (period - 1) + gain[i]) / period
            avg_l[i] = (avg_l[i - 1] * (period - 1) + loss[i]) / period
    rs = np.divide(avg_g, avg_l, out=np.full_like(avg_g, 100.0), where=avg_l > 1e-12)
    return 100.0 - (100.0 / (1.0 + rs))


def compute_atr(high, low, close, period=14):
    prev_c = np.roll(close, 1)
    prev_c[0] = close[0]
    tr = np.maximum(high - low, np.maximum(np.abs(high - prev_c), np.abs(low - prev_c)))
    atr = np.zeros_like(tr, dtype=np.float64)
    if len(tr) > period:
        atr[period] = np.mean(tr[1:period + 1])
        for i in range(period + 1, len(tr)):
            atr[i] = (atr[i - 1] * (period - 1) + tr[i]) / period
    return atr


def prepare_data(force=False):
    if os.path.exists(CACHE_FILE) and not force:
        return np.load(CACHE_FILE)

    print("Preparing aligned real-tick + M1/M5/M15 indicator arrays...")
    t0 = time.time()
    ticks = pd.read_parquet(TICK_FILE)
    m1 = pd.read_parquet(M1_FILE).sort_values("time").reset_index(drop=True)

    # Resample M1 to M5 and M15 cleanly
    m1_dt = pd.to_datetime(m1["time"], unit="s", utc=True)
    m1_idx = m1.set_index(m1_dt)

    m5 = m1_idx.resample("5min").agg({
        "open": "first", "high": "max", "low": "min", "close": "last"
    }).dropna()
    m15 = m1_idx.resample("15min").agg({
        "open": "first", "high": "max", "low": "min", "close": "last"
    }).dropna()

    # M1 indicators (indexed by CLOSED bar close_time = bar_open_time + 60)
    m1_close_ts = m1["time"].values.astype(np.int64) + 60
    m1_c = m1["close"].values.astype(np.float64)
    m1_h = m1["high"].values.astype(np.float64)
    m1_l = m1["low"].values.astype(np.float64)
    m1_ema9 = compute_ema(m1_c, 9)
    m1_ema21 = compute_ema(m1_c, 21)
    m1_rsi7 = compute_rsi(m1_c, 7)
    m1_rsi14 = compute_rsi(m1_c, 14)
    m1_atr14 = compute_atr(m1_h, m1_l, m1_c, 14)
    # Bollinger Z-score on M1(20)
    m1_sma20 = pd.Series(m1_c).rolling(20).mean().bfill().values
    m1_std20 = pd.Series(m1_c).rolling(20).std().bfill().values
    m1_z20 = np.divide(m1_c - m1_sma20, m1_std20, out=np.zeros_like(m1_c), where=m1_std20 > 1e-9)

    # M5 indicators (closed at bar_open_time + 300)
    m5_close_ts = (m5.index.astype("int64") // 10**9).values + 300
    m5_c = m5["close"].values.astype(np.float64)
    m5_ema9 = compute_ema(m5_c, 9)
    m5_ema21 = compute_ema(m5_c, 21)
    m5_ema50 = compute_ema(m5_c, 50)
    m5_rsi14 = compute_rsi(m5_c, 14)
    m5_atr14 = compute_atr(m5["high"].values, m5["low"].values, m5_c, 14)

    # M15 indicators (closed at bar_open_time + 900)
    m15_close_ts = (m15.index.astype("int64") // 10**9).values + 900
    m15_c = m15["close"].values.astype(np.float64)
    m15_ema20 = compute_ema(m15_c, 20)
    m15_ema50 = compute_ema(m15_c, 50)
    m15_rsi14 = compute_rsi(m15_c, 14)

    t_sec = ticks["time"].values.astype(np.int64)
    bid = ticks["bid"].values.astype(np.float64)
    ask = ticks["ask"].values.astype(np.float64)

    # Map each tick to its latest CLOSED bar index (searchsorted right - 1)
    idx_m1 = np.clip(np.searchsorted(m1_close_ts, t_sec, side="right") - 1, 0, len(m1_c) - 1).astype(np.int32)
    idx_m5 = np.clip(np.searchsorted(m5_close_ts, t_sec, side="right") - 1, 0, len(m5_c) - 1).astype(np.int32)
    idx_m15 = np.clip(np.searchsorted(m15_close_ts, t_sec, side="right") - 1, 0, len(m15_c) - 1).astype(np.int32)

    # Day index (0..N-1) and hour (0..23)
    day_id = (t_sec // 86400).astype(np.int32)
    hour = ((t_sec % 86400) // 3600).astype(np.int8)

    np.savez(
        CACHE_FILE,
        t_sec=t_sec, bid=bid, ask=ask, day_id=day_id, hour=hour,
        idx_m1=idx_m1, idx_m5=idx_m5, idx_m15=idx_m15,
        m1_c=m1_c, m1_ema9=m1_ema9, m1_ema21=m1_ema21, m1_rsi7=m1_rsi7,
        m1_rsi14=m1_rsi14, m1_atr14=m1_atr14, m1_z20=m1_z20,
        m5_c=m5_c, m5_ema9=m5_ema9, m5_ema21=m5_ema21, m5_ema50=m5_ema50,
        m5_rsi14=m5_rsi14, m5_atr14=m5_atr14,
        m15_c=m15_c, m15_ema20=m15_ema20, m15_ema50=m15_ema50, m15_rsi14=m15_rsi14,
    )
    print(f"Prepared & cached arrays in {time.time() - t0:.1f}s -> {CACHE_FILE}")
    return np.load(CACHE_FILE)


@njit
def sim_single_position(
    t_sec, bid, ask, day_id, hour,
    idx_m1, idx_m5, idx_m15,
    m1_c, m1_ema9, m1_ema21, m1_rsi7, m1_rsi14, m1_atr14, m1_z20,
    m5_c, m5_ema9, m5_ema21, m5_ema50, m5_rsi14, m5_atr14,
    m15_c, m15_ema20, m15_ema50, m15_rsi14,
    start_idx, end_idx,
    strat_id,       # 0=TrendPullback, 1=MeanReversion, 2=MomentumBurst, 3=M1_EMA_Bounce
    tp_usd,         # TP in $ price move (e.g. 0.80 = $0.80 per 0.01 lot)
    sl_usd,         # SL in $ price move
    be_trigger,     # Move SL to breakeven+0.05 after this $ favorable move (0=off)
    trail_dist,     # Trailing distance in $ after be_trigger (0=off)
    param1,         # Strategy-specific threshold 1
    param2,         # Strategy-specific threshold 2
    cooldown_sec,   # Min seconds between trades
    max_spread,     # Max spread in $ to enter
    start_hr,       # UTC start hour inclusive
    end_hr,         # UTC end hour inclusive
    max_hold_sec,   # Time stop in seconds (0=off)
    daily_dd_limit, # Stop trading for day if daily PnL < -daily_dd_limit (per 0.01 lot)
    lot_size,       # e.g. 0.01
    init_balance,   # e.g. 1000.0
):
    """
    Returns summary metrics + per-trade arrays (pnls, exit_day, exit_time).
    """
    max_trades = 100000
    trade_pnl = np.empty(max_trades, dtype=np.float64)
    trade_day = np.empty(max_trades, dtype=np.int32)
    trade_time = np.empty(max_trades, dtype=np.int64)
    n_trades = 0

    pos_dir = 0       # 0=flat, 1=long, -1=short
    entry_px = 0.0
    entry_ts = 0
    sl_px = 0.0
    tp_px = 0.0
    peak_fav = 0.0
    last_exit_ts = 0

    balance = init_balance
    peak_eq = init_balance
    max_dd_abs = 0.0
    max_dd_pct = 0.0

    cur_day = day_id[start_idx]
    day_pnl = 0.0
    day_locked = False

    # Rolling tick buffer for MomentumBurst (last ~15 sec price via simple pointer)
    vel_ptr = start_idx

    mult = 100.0 * lot_size

    for i in range(start_idx, end_idx):
        ts = t_sec[i]
        b = bid[i]
        a = ask[i]
        d = day_id[i]
        if d != cur_day:
            cur_day = d
            day_pnl = 0.0
            day_locked = False

        # Manage open position
        if pos_dir != 0:
            if pos_dir == 1:
                cur_px = b
                fav = cur_px - entry_px
            else:
                cur_px = a
                fav = entry_px - cur_px

            if fav > peak_fav:
                peak_fav = fav
                if be_trigger > 0.0 and peak_fav >= be_trigger:
                    if trail_dist > 0.0:
                        new_sl = entry_px + (peak_fav - trail_dist) if pos_dir == 1 else entry_px - (peak_fav - trail_dist)
                        if pos_dir == 1 and new_sl > sl_px:
                            sl_px = new_sl
                        elif pos_dir == -1 and new_sl < sl_px:
                            sl_px = new_sl
                    else:
                        be_px = entry_px + 0.05 if pos_dir == 1 else entry_px - 0.05
                        if pos_dir == 1 and be_px > sl_px:
                            sl_px = be_px
                        elif pos_dir == -1 and be_px < sl_px:
                            sl_px = be_px

            # Check TP / SL / Time stop
            closed = False
            pnl_pts = 0.0
            if pos_dir == 1:
                if b >= tp_px:
                    pnl_pts = b - entry_px
                    closed = True
                elif b <= sl_px:
                    pnl_pts = b - entry_px
                    closed = True
            else:
                if a <= tp_px:
                    pnl_pts = entry_px - a
                    closed = True
                elif a >= sl_px:
                    pnl_pts = entry_px - a
                    closed = True

            if not closed and max_hold_sec > 0 and (ts - entry_ts) >= max_hold_sec:
                pnl_pts = fav
                closed = True

            if closed:
                pnl_usd = pnl_pts * mult
                balance += pnl_usd
                day_pnl += pnl_usd
                if balance > peak_eq:
                    peak_eq = balance
                dd = peak_eq - balance
                if dd > max_dd_abs:
                    max_dd_abs = dd
                dd_p = (dd / peak_eq) * 100.0 if peak_eq > 0.0 else 0.0
                if dd_p > max_dd_pct:
                    max_dd_pct = dd_p

                if n_trades < max_trades:
                    trade_pnl[n_trades] = pnl_usd
                    trade_day[n_trades] = d
                    trade_time[n_trades] = ts
                    n_trades += 1

                if daily_dd_limit > 0.0 and day_pnl <= -daily_dd_limit * (lot_size / 0.01):
                    day_locked = True

                pos_dir = 0
                last_exit_ts = ts
            continue

        # Flat: check entry gates
        if day_locked:
            continue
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
        if atr1 < 0.40:
            continue

        sig = 0
        mid = 0.5 * (a + b)

        if strat_id == 0:
            # Strategy 0: Micro-Trend Pullback Miner
            # M5 & M15 trend aligned + M1 RSI7 pullback + price near/below M1 EMA9
            up_trend = (m5_ema9[im5] > m5_ema21[im5]) and (m15_ema20[im15] > m15_ema50[im15])
            dn_trend = (m5_ema9[im5] < m5_ema21[im5]) and (m15_ema20[im15] < m15_ema50[im15])
            if up_trend and m1_rsi7[im1] < param1 and mid < m1_ema9[im1] - param2 * atr1:
                sig = 1
            elif dn_trend and m1_rsi7[im1] > (100.0 - param1) and mid > m1_ema9[im1] + param2 * atr1:
                sig = -1

        elif strat_id == 1:
            # Strategy 1: Mean-Reversion Rubber-Band Miner
            # Price stretched away from M1 EMA21 & extreme M1 Z-score & RSI7, with M5 not in extreme runaway
            dist_ema = mid - m1_ema21[im1]
            if m1_z20[im1] < -param1 and m1_rsi7[im1] < param2 and dist_ema < -0.8 * atr1:
                sig = 1
            elif m1_z20[im1] > param1 and m1_rsi7[im1] > (100.0 - param2) and dist_ema > 0.8 * atr1:
                sig = -1

        elif strat_id == 2:
            # Strategy 2: Tick-Velocity Momentum Burst Scalper
            # Advance vel_ptr so t_sec[vel_ptr] >= ts - int(param1)
            lookback = int(param1)
            while vel_ptr < i and t_sec[vel_ptr] < ts - lookback:
                vel_ptr += 1
            prev_mid = 0.5 * (bid[vel_ptr] + ask[vel_ptr])
            move = mid - prev_mid
            thresh = param2 * atr1
            if move > thresh and m5_ema9[im5] > m5_ema21[im5]:
                sig = 1
            elif move < -thresh and m5_ema9[im5] < m5_ema21[im5]:
                sig = -1

        elif strat_id == 3:
            # Strategy 3: Tick-Snap Mean-Reversion (fade sudden X-second spike against M15 EMA)
            lookback = int(param1)
            while vel_ptr < i and t_sec[vel_ptr] < ts - lookback:
                vel_ptr += 1
            prev_mid = 0.5 * (bid[vel_ptr] + ask[vel_ptr])
            move = mid - prev_mid
            thresh = param2 * atr1
            # Fade sharp spike when M1 RSI7 also confirms overextension
            if move < -thresh and m1_rsi7[im1] < 30.0:
                sig = 1
            elif move > thresh and m1_rsi7[im1] > 70.0:
                sig = -1

        if sig != 0:
            pos_dir = sig
            entry_ts = ts
            peak_fav = 0.0
            if sig == 1:
                entry_px = a
                tp_px = entry_px + tp_usd
                sl_px = entry_px - sl_usd
            else:
                entry_px = b
                tp_px = entry_px - tp_usd
                sl_px = entry_px + sl_usd

    return (
        balance - init_balance,
        max_dd_abs,
        max_dd_pct,
        n_trades,
        trade_pnl[:n_trades],
        trade_day[:n_trades],
        trade_time[:n_trades],
    )


def summarize_trades(net_pnl, max_dd_abs, max_dd_pct, n_trades, pnls, days, times):
    if n_trades == 0:
        return {
            "trades": 0, "net": 0.0, "pf": 0.0, "wr": 0.0, "dd_pct": 0.0,
            "rf": 0.0, "green_days": 0, "tot_days": 0, "green_day_pct": 0.0,
            "green_weeks": 0, "tot_weeks": 0, "green_months": 0, "tot_months": 0,
            "trades_per_day": 0.0,
        }
    wins = pnls[pnls > 0]
    losses = pnls[pnls < 0]
    gross_p = wins.sum() if len(wins) else 0.0
    gross_l = -losses.sum() if len(losses) else 1e-9
    pf = gross_p / gross_l
    wr = (len(wins) / n_trades) * 100.0
    rf = net_pnl / max_dd_abs if max_dd_abs > 1e-9 else 0.0

    df = pd.DataFrame({"pnl": pnls, "ts": pd.to_datetime(times, unit="s", utc=True)})
    df["day"] = df["ts"].dt.date
    df["week"] = df["ts"].dt.to_period("W")
    df["month"] = df["ts"].dt.to_period("M")

    d_pnl = df.groupby("day")["pnl"].sum()
    w_pnl = df.groupby("week")["pnl"].sum()
    m_pnl = df.groupby("month")["pnl"].sum()

    return {
        "trades": int(n_trades),
        "trades_per_day": n_trades / max(len(d_pnl), 1),
        "net": float(net_pnl),
        "pf": float(pf),
        "wr": float(wr),
        "dd_abs": float(max_dd_abs),
        "dd_pct": float(max_dd_pct),
        "rf": float(rf),
        "green_days": int((d_pnl > 0).sum()),
        "tot_days": int(len(d_pnl)),
        "green_day_pct": float((d_pnl > 0).mean() * 100.0),
        "green_weeks": int((w_pnl > 0).sum()),
        "tot_weeks": int(len(w_pnl)),
        "green_months": int((m_pnl > 0).sum()),
        "tot_months": int(len(m_pnl)),
    }


if __name__ == "__main__":
    data = prepare_data()
    print(f"Loaded {len(data['t_sec']):,} ticks ready for Numba simulation.")

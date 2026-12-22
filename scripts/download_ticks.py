"""
Download real tick data for XAUUSDm from MetaTrader 5 day-by-day and save to Parquet.
"""
import os
import sys
import time
from datetime import datetime, timedelta, timezone

import MetaTrader5 as mt5
import numpy as np
import pandas as pd

SYMBOL = os.environ.get("MT5_SYMBOL", "XAUUSDm")
DAYS = int(os.environ.get("MT5_DAYS", "240"))
OUT_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "data")
os.makedirs(OUT_DIR, exist_ok=True)


def main():
    if not mt5.initialize():
        print(f"ERROR: mt5.initialize() failed: {mt5.last_error()}", file=sys.stderr)
        sys.exit(1)

    if not mt5.symbol_select(SYMBOL, True):
        print(f"ERROR: symbol_select({SYMBOL}) failed: {mt5.last_error()}", file=sys.stderr)
        mt5.shutdown()
        sys.exit(1)

    info = mt5.symbol_info(SYMBOL)
    print(f"Connected to MT5 | Symbol: {SYMBOL} | Digits: {info.digits} | "
          f"Point: {info.point} | Contract: {info.trade_contract_size} | "
          f"MinLot: {info.volume_min} | CurrentSpread: {info.spread}")

    now_utc = datetime.now(timezone.utc)
    end_dt = now_utc
    start_dt = (now_utc - timedelta(days=DAYS)).replace(hour=0, minute=0, second=0, microsecond=0)

    print(f"Downloading real ticks from {start_dt.strftime('%Y-%m-%d %H:%M UTC')} "
          f"to {end_dt.strftime('%Y-%m-%d %H:%M UTC')} ({DAYS} days)...")

    chunks = []
    cur = start_dt
    total_ticks = 0
    t_start = time.time()

    while cur < end_dt:
        nxt = min(cur + timedelta(days=1), end_dt)
        ticks = mt5.copy_ticks_range(SYMBOL, cur, nxt, mt5.COPY_TICKS_ALL)
        if ticks is not None and len(ticks) > 0:
            df = pd.DataFrame(ticks)
            # Keep only essential columns for speed & disk efficiency
            df = df[["time", "time_msc", "bid", "ask", "flags"]]
            # Filter out invalid zero quotes
            df = df[(df["bid"] > 0) & (df["ask"] > 0) & (df["ask"] >= df["bid"])]
            if len(df) > 0:
                chunks.append(df)
                total_ticks += len(df)
                if len(chunks) % 20 == 0:
                    print(f"  ... {len(chunks)} trading days | {total_ticks:,} ticks ({cur.strftime('%Y-%m-%d')})", flush=True)
        cur = nxt

    elapsed = time.time() - t_start
    print(f"Downloaded {total_ticks:,} valid real ticks in {elapsed:.1f}s across {len(chunks)} trading days.")

    if not chunks:
        print("ERROR: No ticks downloaded!", file=sys.stderr)
        mt5.shutdown()
        sys.exit(1)

    full = pd.concat(chunks, ignore_index=True)
    # Deduplicate exact duplicate time_msc + bid + ask
    before = len(full)
    full.drop_duplicates(subset=["time_msc", "bid", "ask"], inplace=True)
    full.sort_values("time_msc", inplace=True)
    full.reset_index(drop=True, inplace=True)
    print(f"After dedup & sort: {len(full):,} ticks (removed {before - len(full):,} dupes)")

    parquet_path = os.path.join(OUT_DIR, f"{SYMBOL}_ticks_{DAYS}d.parquet")
    full.to_parquet(parquet_path, index=False, compression="snappy")
    size_mb = os.path.getsize(parquet_path) / (1024 * 1024)
    print(f"Saved Parquet: {parquet_path} ({size_mb:.1f} MB)")

    # Print date coverage
    t_min = pd.to_datetime(full["time"].iloc[0], unit="s", utc=True)
    t_max = pd.to_datetime(full["time"].iloc[-1], unit="s", utc=True)
    spread = full["ask"] - full["bid"]
    print(f"Coverage: {t_min} -> {t_max}")
    print(f"Spread stats ($): median={spread.median():.3f}, mean={spread.mean():.3f}, "
          f"p90={spread.quantile(0.90):.3f}, p99={spread.quantile(0.99):.3f}")

    # Also download M1 bars for the same period for fast indicator cross-checks
    rates_m1 = mt5.copy_rates_range(SYMBOL, mt5.TIMEFRAME_M1, start_dt, end_dt)
    if rates_m1 is not None and len(rates_m1) > 0:
        df_m1 = pd.DataFrame(rates_m1)
        m1_path = os.path.join(OUT_DIR, f"{SYMBOL}_M1_{DAYS}d.parquet")
        df_m1.to_parquet(m1_path, index=False, compression="snappy")
        print(f"Saved M1 bars: {m1_path} ({len(df_m1):,} bars)")

    mt5.shutdown()


if __name__ == "__main__":
    main()

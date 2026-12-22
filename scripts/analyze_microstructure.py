"""
Analyze real-tick XAUUSDm microstructure:
- Hourly spread, volatility, tick density
- M1/M5 return autocorrelation (mean-reversion vs momentum by hour & regime)
- Excursion analysis for small-profit gold mining targets ($0.30 - $2.00 move)
"""
import os
import numpy as np
import pandas as pd

DATA_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "data")
TICK_FILE = os.path.join(DATA_DIR, "XAUUSDm_ticks_90d.parquet")
M1_FILE = os.path.join(DATA_DIR, "XAUUSDm_M1_90d.parquet")


def main():
    print("Loading real tick data...")
    ticks = pd.read_parquet(TICK_FILE)
    ticks["dt"] = pd.to_datetime(ticks["time"], unit="s", utc=True)
    ticks["hour"] = ticks["dt"].dt.hour
    ticks["date"] = ticks["dt"].dt.date
    ticks["spread"] = ticks["ask"] - ticks["bid"]
    ticks["mid"] = 0.5 * (ticks["bid"] + ticks["ask"])

    n_days = ticks["date"].nunique()
    print(f"\n=== DATASET SUMMARY ===")
    print(f"Total real ticks : {len(ticks):,}")
    print(f"Date range (UTC) : {ticks['dt'].iloc[0]} -> {ticks['dt'].iloc[-1]}")
    print(f"Trading days     : {n_days}")
    print(f"Avg ticks/day    : {len(ticks)/n_days:,.0f}")
    print(f"Avg ticks/min    : {len(ticks)/(n_days*23*60):.1f}")
    print(f"Price range      : ${ticks['mid'].min():.2f} - ${ticks['mid'].max():.2f}")
    print(f"Spread ($)       : p10={ticks['spread'].quantile(0.1):.3f}, "
          f"median={ticks['spread'].median():.3f}, mean={ticks['spread'].mean():.3f}, "
          f"p90={ticks['spread'].quantile(0.9):.3f}, p99={ticks['spread'].quantile(0.99):.3f}")

    # Hourly microstructure profile
    print("\n=== HOURLY PROFILE (UTC) ===")
    print(f"{'Hr':>2} | {'Ticks/d':>8} | {'MedSprd':>7} | {'P90Sprd':>7} | {'M1Range$':>8} | {'M1_AC1':>7} | {'M1_MR_Win':>9}")
    print("-" * 68)

    # Load M1 bars for hourly range & autocorrelation
    m1 = pd.read_parquet(M1_FILE)
    m1["dt"] = pd.to_datetime(m1["time"], unit="s", utc=True)
    m1["hour"] = m1["dt"].dt.hour
    m1["ret"] = m1["close"] - m1["open"]
    m1["next_ret"] = m1["ret"].shift(-1)
    m1["rng"] = m1["high"] - m1["low"]

    hr_ticks = ticks.groupby("hour").agg(
        cnt=("bid", "count"),
        med_sprd=("spread", "median"),
        p90_sprd=("spread", lambda s: s.quantile(0.9)),
    )
    for hr in range(24):
        if hr not in hr_ticks.index:
            continue
        tpd = hr_ticks.loc[hr, "cnt"] / n_days
        ms = hr_ticks.loc[hr, "med_sprd"]
        p90 = hr_ticks.loc[hr, "p90_sprd"]
        sub = m1[m1["hour"] == hr].dropna(subset=["ret", "next_ret"])
        rng = sub["rng"].mean() if len(sub) else 0.0
        ac1 = sub["ret"].corr(sub["next_ret"]) if len(sub) > 30 else 0.0
        # Mean reversion hit rate after a strong M1 bar (> 1.5x median range)
        big = sub[sub["ret"].abs() > sub["rng"].median() * 1.2]
        mr_win = ((big["ret"] * big["next_ret"]) < 0).mean() * 100 if len(big) > 20 else 0.0
        print(f"{hr:02d} | {tpd:8.0f} | {ms:7.3f} | {p90:7.3f} | {rng:8.3f} | {ac1:+7.3f} | {mr_win:8.1f}%")

    # Multi-timeframe autocorrelation check
    print("\n=== RETURN AUTOCORRELATION (Mean-Reversion < 0, Momentum > 0) ===")
    for tf, rule in [("1m", "1min"), ("3m", "3min"), ("5m", "5min"), ("15m", "15min")]:
        r = m1.set_index("dt")["close"].resample(rule).last().dropna().diff()
        ac1 = r.autocorr(1)
        ac2 = r.autocorr(2)
        print(f"TF {tf:>3}: AC(1)={ac1:+.4f}, AC(2)={ac2:+.4f}, avg|move|=${r.abs().mean():.3f}")


if __name__ == "__main__":
    main()

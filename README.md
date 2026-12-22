# Gold Mining EA — Real-Tick Research & Production Suite

Self-contained workspace for downloading real MT5 tick data (`XAUUSDm`), researching aggressive high-frequency gold mining strategies in Python/Numba, and compiling production `.mq5`/`.ex5` Expert Advisors.

## Folder Structure
```text
gold_mining/
├── data/        # 55M real-tick (240d) & 21.9M (90d) Parquet files + Numba caches
├── scripts/     # Python download, microstructure, backtest & optimization pipeline
├── ea/          # MT5 Expert Advisors (.mq5, compiled .ex5) & .set presets
└── results/     # Full 8-month report (report_v2.md) & compile logs
```

## Flagship EA: `GoldMiner_TickSnap_Pro_v2` (8-Month / 55M Real Ticks Verified)
- **EA & Compiled Binary**: `ea/GoldMiner_TickSnap_Pro_v2.mq5` & `ea/GoldMiner_TickSnap_Pro_v2.ex5`
- **Ready-to-Use Presets**:
  - `ea/GoldMiner_Pro_v2_1K_Safe.set` — `$1,000` → **`$2,469` (`+147%`)**, **Max DD `16.7%`**
  - `ea/GoldMiner_Pro_v2_1K_Growth.set` — `$1,000` → **`$4,705` (`+371%`)**, **Max DD `30.9%`**
  - `ea/GoldMiner_Pro_v2_100_Starter.set` — `$100` → **`$741` (`+641%`)**, Engine A+C Dual
- **Architecture**: **Triple-Engine Zero-Martingale** (`24.3 trades/day`, `18h/day` Asian+London+NY, median hold **`1.8 min`**, **89.4% WR**, **RF 5.09**, built-in **MT5 USD News Filter** & **14:00 UTC NY-Open Pause**).
- **Full Benchmark Report**: See `results/report_v2.md`.

## Quick Commands (PowerShell)
```powershell
# Download 240 days (8 months) of real XAUUSDm ticks from MT5
python scripts/download_ticks.py

# Run 8-month Triple-Engine verification & compounding table
python scripts/verify_v2_triple.py

# Run 8-month guarded engine sweep
python scripts/upgrade_8m_edge.py
```

# Gold Mining EA — Real-Tick Research & Production Suite

Self-contained workspace for downloading real MT5 tick data (`XAUUSDm`), researching aggressive high-frequency gold mining strategies in Python/Numba, and compiling & backtesting production `.mq5`/`.ex5` Expert Advisors.

## Folder Structure
```text
gold_mining/
├── data/        # Real-tick & M1 Parquet files + Numba caches (gitignored; run scripts/download_ticks.py)
├── scripts/     # Python download, microstructure, Numba backtest, MT5 report parser & forensic tools
├── ea/          # Compiled MT5 Expert Advisors (.mq5, .ex5) & .set presets
└── results/     # Markdown benchmark reports (raw 25-50 MB MT5 HTML reports are gitignored)
```

## Included EAs & Verified Benchmarks (`XAUUSDm`, `M1`, Real Ticks)

| EA File | Strategy Architecture | Test Window | Key Verified Result |
| :--- | :--- | :---: | :--- |
| **`ea/GoldMiner_TickSnap_Dual.mq5`** | 2-Engine `5s` Pure + `15s` 2-Layer Grid | 90d (`21.9M` ticks) | PF `1.29` (OOS `1.44`), `20.2/day`, `8.3%` DD |
| **`ea/GoldMiner_TickSnap_Pro_v2.mq5`** | 3-Engine Zero-Martingale + USD News Filter | 8M (`55.0M` ticks) | PF `1.18` (OOS `1.23`), `24.3/day`, `RF 5.09` |
| **`ea/GoldMiner_Hyper100_v3.mq5`** | 5–6× Micro-Split + `2.4%` Daily Cap | 8M (`55.0M` ticks) | PF `1.24` (OOS `1.37`), **`96–116/day`**, **`RF 7.3`**, `9.9%` DD |
| **`ea/GoldMiner_KellyRunner_v4.mq5`** | Z-Score Runner + DD-Throttled Kelly | 8M (`55.0M` ticks) | IS PF `1.22` = OOS PF `1.22`, `8/9` Green Months |
| **`ea/GoldMiner_Apex_v5.mq5`** | 4-Tier Prime-Hour Runner + Kelly | 8M (`55.0M` ticks) | **IS PF `1.41` / OOS PF `1.39`**, **`RF 7.59`** |
| **`ea/ea_ib_v16_12m_pro.mq5`** | IB v15 + `H1 EMA50` Short Guard + `10%` Cap | 12M MT5 (`96.5M` ticks) | `$1K → $288K`, **PF `2.84`**, **`RF 8.72`**, **`10.3%` Max DD**, **`11/13` GM** |
| **`ea/ea_ib_v17_12m_titan.mq5`** | IB v15 + `<$2.5K` Shield → Full Engine | 12M MT5 (`96.5M` ticks) | **`$1K → $3.44M`**, **Sharpe `13.20`**, **`$135` Abs DD**, **`11/13` GM** |

## Quick Commands (PowerShell)
```powershell
# Download 240 days (8 months) of real XAUUSDm ticks from MT5
python scripts/download_ticks.py

# Parse any MT5 Strategy Tester HTML report
python scripts/parse_mt5_report.py results/<report>.htm

# Run Alpha v5 real-tick Kelly research
python scripts/research_alpha_v5.py
```

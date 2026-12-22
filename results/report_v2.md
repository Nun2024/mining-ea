# GoldMiner TickSnap Pro v2 — 8-Month Real-Tick Verification Report

**Symbol:** `XAUUSDm` (`Exness-MT5Trial7`) | **Data:** **55,025,743 Real Ticks** (`2026-04-26` → `2026-12-22`, 207 trading days) | **Execution:** Exact Real Bid/Ask (median spread `$0.240`, zero lookahead, closed-bar M1/M15 indicators)

---

## 1. Architecture: Triple-Engine Zero-Martingale Gold Miner

Every engine trades **1 single order at a time (ZERO grid, ZERO martingale)** with its own independent magic number:

| Engine | Lookback & Trigger | Guard / Exit | Active Hours (UTC) | IS PF (5M) | OOS PF (3M) | 8M Net (`0.01`) | 8M Max DD | Green Months |
| :--- | :--- | :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **Engine A** | `15s` > `1.3× M1 ATR` + `RSI7 <32/>68` | `30m` Loss-Pause, Fixed `$1.50/$12.00` | `07–19` (skip `14`) | `1.15` | **`1.28`** | `+$346.8` | `7.3%` | `7/9` |
| **Engine B** | `8s` > `1.3× M1 ATR` + `RSI7 <35/>65` | `AntiRunM15`, **ATR TP `0.9×` / SL `6.0×`** | `01–19` (skip `14`) | `1.14` | **`1.27`** | `+$364.6` | `9.8%` | `7/9` |
| **Engine C** | `8s` > `1.3× M1 ATR` + `RSI7 <35/>65` | `AntiRunM15`, Fixed `$1.50/$12.00` | `01–19` (skip `14`) | **`1.20`** | `1.13` | `+$294.3` | **`6.9%`** | `7/9` |

---

## 2. Combined Triple-Engine Performance (Fixed `0.01` Lot/Engine on `$1,000`)

| Split | Profit Factor | Net Profit | Win Rate | Trades (Freq) | Max DD | Recovery Factor |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| **In-Sample (May–Sep, 5M)** | `1.16` | `+$584.79` | `89.1%` | `2,748` (`25.2/d`) | `14.2%` | — |
| **Out-of-Sample (Oct–Dec, 3M)** | **`1.23`** | **`+$420.90`** | **`89.9%`** | `1,536` (`22.6/d`) | **`13.1%`** | — |
| **Full 8 Months Combined** | **`1.18`** | **`+$1,005.68`** (`+100.6%`) | **`89.4%`** | **`4,284` (`24.3/d`)** | **`14.2%`** (`$197.5`) | **`5.09`** |

- **Mining Speed**: Median hold = **`108 seconds` (`1.8 min`)**, 25% of trades close in under **`29 seconds`**.
- **Consistency**: `106/176` Green Days (`60.2%`), `22/35` Green Weeks (`62.9%`), `6/9` Green Months.

### Monthly Calendar Breakdown (Fixed `0.01`/Engine)
| Month | Net Profit | Trades | Win Rate |
| :--- | :---: | :---: | :---: |
| `2026-04` (partial) | `-$9.07` | `71` | `87.3%` |
| `2026-05` | **`+$214.25`** | `435` | `89.7%` |
| `2026-06` | **`+$194.52`** | `564` | `90.4%` |
| `2026-07` | `-$28.12` | `666` | `87.5%` |
| `2026-08` | **`+$177.69`** | `610` | `90.0%` |
| `2026-09` | **`+$63.35`** | `562` | `88.4%` |
| `2026-10` | **`+$311.14`** | `532` | `92.1%` |
| `2026-11` | `-$80.57` | `427` | `86.7%` |
| `2026-12` (partial) | **`+$162.49`** | `417` | `90.9%` |

---

## 3. Auto-Lot Compounding Stress Test (Full 8 Months, 55M Real Ticks)

| Preset | Start Balance | Engines | Auto-Lot Setting | 8-Month End Balance | Return | Max DD |
| :--- | :---: | :---: | :---: | :---: | :---: | :---: |
| `GoldMiner_Pro_v2_1K_Safe.set` | `$1,000` | `A + B + C` | `0.01 / $750` | **`$2,469.29`** | **`+146.9%`** | **`16.7%`** |
| `GoldMiner_Pro_v2_1K_Growth.set` | `$1,000` | `A + B + C` | `0.01 / $500` | **`$4,705.31`** | **`+370.5%`** | **`30.9%`** |
| *(Aggressive Custom)* | `$1,000` | `A + B + C` | `0.01 / $400` | `$7,291.30` | `+629.1%` | `38.3%` |
| *(Turbo Custom)* | `$1,000` | `A + B + C` | `0.01 / $250` | `$24,512.57` | `+2,351.3%` | `57.5%` |
| `GoldMiner_Pro_v2_100_Starter.set` | `$100` | `A + C` | `0.01 / $500` | **`$741.11`** | **`+641.1%`** | `89.1%` |

---

## 4. Live Safety Features Built into `GoldMiner_TickSnap_Pro_v2.mq5`
- **MT5 Economic Calendar USD High-Impact News Filter** (`NewsBeforeMin=25`, `NewsAfterMin=25`, optional `CloseBeforeNews`).
- **NY-Open Volatility Pause** (`SkipHourUTC=14`, proven `+53%` 8-month profit boost).
- **Anti-Runaway M15 RSI Guard** (`AntiRunM15_RSI=32.0`) — blocks fading spikes into extreme macro trends.
- **M1 ATR Circuit Breaker** (`MaxM1_ATR=4.50`) + **Max Spread Guard** (`$0.30`) + **Daily Equity Loss Lock**.

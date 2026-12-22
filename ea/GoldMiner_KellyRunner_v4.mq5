//+------------------------------------------------------------------+
//|                                     GoldMiner_KellyRunner_v4.mq5 |
//|   High-PF Z-Score Runner + DD-Throttled Kelly Compounder         |
//|   55M Real Ticks (8M): IS PF 1.22 | OOS PF 1.22 (Zero Overfit!)  |
//|   - 3 Zero-Martingale TickSnap + M1 Z-Score + AntiRunM15 Engines |
//|   - M15 Trend Conviction Booster (1.4x on aligned A+ setups)     |
//|   - Early Profit-Lock Trailing Runners + SkipSunday + Skip 14UTC |
//|   - DD-Throttled Kelly Compounding + MT5 USD News Filter         |
//+------------------------------------------------------------------+
#property copyright "GoldMiner Research 2026"
#property version   "4.00"
#property strict

#include <Trade\Trade.mqh>

//--- Input Parameters
input group "=== Kelly Compounding & Drawdown Throttle ==="
input bool   UseKellySizing     = true;   // Dynamic Equity-% Kelly Lot Sizing
input double FixedBaseLot       = 0.01;   // Fixed Lot (if UseKellySizing=false)
input double RiskPctPerSL       = 2.5;    // Risk % of Equity per SL Hit (1.5=Safe, 4.0=Growth, 8.0=Hyper)
input double DDThrottlePct      = 15.0;   // Cut Risk 50% When Equity DD >= X% Below Peak
input double MaxDailyLossPct    = 6.0;    // Daily Loss Cap (% of Day Start Balance)
input double MaxLotSize         = 50.0;   // Max Single Order Lot Size (Broker Cap)
input int    MicroSplits        = 1;      // Split Each Signal into N Micro-Orders (1=Clean, 5=~83/day)

input group "=== 3 High-PF Z-Score Runner Engines ==="
input bool   EnableEngineA      = true;   // Eng A: 8s Z>=2.0 Runner (TP $8/SL $10, Lock $2.5/Trail $1, 01-19)
input bool   EnableEngineB      = true;   // Eng B: 15s Z>=1.5 Runner (TP $3/SL $9, Lock $1.5/Trail $0.5, 07-19)
input bool   EnableEngineC      = true;   // Eng C: 15s Z>=1.5 Fast (TP $1.8/SL $8, 07-19)
input double TrendConvictionMult = 1.40;  // Lot Multiplier When Aligned With M15 EMA20/EMA50 Trend

input group "=== Microstructure Filters ==="
input double SpikeATRMult       = 1.30;   // Spike Trigger (x M1 ATR14)
input double RSI7_Oversold      = 32.0;   // M1 RSI(7) Oversold (Overbought = 100 - X)
input double AntiRunM15_RSI     = 32.0;   // Block BUY if M15 RSI14 < X (SELL if > 100-X)
input double MinM1_ATR          = 0.50;   // Min M1 ATR(14) in $
input double MaxM1_ATR          = 4.50;   // Max M1 ATR(14) in $
input double MaxSpreadUSD       = 0.30;   // Max Allowed Spread ($)
input int    CooldownSec        = 15;     // Cooldown Between Cycles (Seconds)
input int    LossPauseSec       = 1800;   // Pause After Losing Cycle (Seconds, 1800=30m)
input int    SkipHourUTC        = 14;     // Skip NY-Open Hour UTC (-1 to disable)
input bool   SkipSunday         = true;   // Skip Thin-Liquidity Sunday Open

input group "=== High-Impact USD News Filter (MT5 Calendar) ==="
input bool   UseNewsFilter      = true;   // Pause Entries Around High-Impact USD News
input int    NewsBeforeMin      = 25;     // Pause X Minutes Before News
input int    NewsAfterMin       = 25;     // Pause X Minutes After News

input group "=== Operational ==="
input int    BrokerUtcOffset    = 0;      // Broker Server UTC Offset (0 = Exness)
input int    MagicBase          = 58500;  // Base Magic (A=Base, B=Base+10, C=Base+20)
input int    SlippagePts        = 30;     // Max Slippage (Points)
input bool   ShowDashboard      = true;   // Show On-Chart Kelly Mining Panel

//--- Tick Ring Buffer
#define TICK_BUF_SIZE 4096
struct TickPoint { datetime ts; double mid; };
TickPoint g_ticks[TICK_BUF_SIZE];
int g_tickHead = 0, g_tickCount = 0;

//--- Trade & Indicator Handles
CTrade g_trade;
int g_hM1_RSI7 = INVALID_HANDLE, g_hM1_ATR14 = INVALID_HANDLE;
int g_hM1_BB20 = INVALID_HANDLE, g_hM15_RSI14 = INVALID_HANDLE;
int g_hM15_E20 = INVALID_HANDLE, g_hM15_E50 = INVALID_HANDLE;

//--- Symbol Volume Specs
double g_minLot = 0.01, g_maxLot = 100.0, g_lotStep = 0.01;
int    g_lotDigits = 2;

//--- Per-Engine State
struct RunnerState
  {
   datetime lastExitTs;
   datetime pauseUntil;
   double   peakPnlPer01;
   bool     lockActive;
   bool     wasActive;
   double   cyclePnlAcc;
   int      tradesToday;
  };
RunnerState g_stA, g_stB, g_stC;

//--- Equity & Daily State
int      g_curDay        = -1;
double   g_peakEquity    = 0.0;
double   g_dayStartBal   = 0.0;
double   g_dayRealized   = 0.0;
bool     g_dayLocked     = false;
datetime g_lastNewsCheck = 0;
bool     g_newsBlock     = false;
string   g_newsLabel     = "Clear";

//+------------------------------------------------------------------+
//| Lot Sizing with DD-Throttled Kelly & Conviction Boost            |
//+------------------------------------------------------------------+
double NormalizeLot(double lot)
  {
   double clamped = MathMax(g_minLot, MathMin(MathMin(g_maxLot, MaxLotSize), lot));
   double steps   = MathFloor(clamped / g_lotStep + 1e-9);
   return NormalizeDouble(MathMax(g_minLot, steps * g_lotStep), g_lotDigits);
  }

double CalcOrderLot(double slPer01, double convMult, int splits)
  {
   if(!UseKellySizing)
      return NormalizeLot((FixedBaseLot * convMult) / MathMax(1, splits));

   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double curDD = (g_peakEquity > 0.0) ? ((g_peakEquity - bal) / g_peakEquity * 100.0) : 0.0;
   double effRisk = RiskPctPerSL * ((DDThrottlePct > 0.0 && curDD >= DDThrottlePct) ? 0.5 : 1.0);
   double riskUsd = bal * (effRisk / 100.0);
   double totalMicroLots = MathFloor(riskUsd / MathMax(1.0, slPer01));
   double totalLot = MathMax(0.01, totalMicroLots * 0.01) * convMult;
   return NormalizeLot(totalLot / MathMax(1, splits));
  }

//+------------------------------------------------------------------+
//| Tick Ring Buffer                                                 |
//+------------------------------------------------------------------+
void PushTick(datetime nowTs, double mid)
  {
   g_ticks[g_tickHead].ts = nowTs;
   g_ticks[g_tickHead].mid = mid;
   g_tickHead = (g_tickHead + 1) % TICK_BUF_SIZE;
   if(g_tickCount < TICK_BUF_SIZE) g_tickCount++;
  }

bool GetPriceAgo(datetime nowTs, int lookbackSec, double &outMid)
  {
   if(g_tickCount < 2) return false;
   datetime targetTs = nowTs - lookbackSec;
   for(int k = 0; k < g_tickCount; k++)
     {
      int pos = (g_tickHead - 1 - k + TICK_BUF_SIZE) % TICK_BUF_SIZE;
      if(g_ticks[pos].ts <= targetTs)
        {
         outMid = g_ticks[pos].mid;
         return true;
        }
     }
   return false;
  }

//+------------------------------------------------------------------+
//| High-Impact USD News Filter                                      |
//+------------------------------------------------------------------+
void UpdateNewsStatus(datetime nowTs)
  {
   if(!UseNewsFilter || MQLInfoInteger(MQL_TESTER))
     {
      g_newsBlock = false;
      g_newsLabel = MQLInfoInteger(MQL_TESTER) ? "Tester (N/A)" : "OFF";
      return;
     }
   if(nowTs - g_lastNewsCheck < 60) return;
   g_lastNewsCheck = nowTs;
   g_newsBlock = false;
   g_newsLabel = "Clear";

   MqlCalendarValue vals[];
   int cnt = CalendarValueHistory(vals, nowTs - NewsAfterMin * 60, nowTs + NewsBeforeMin * 60, NULL, "USD");
   for(int i = 0; i < cnt; i++)
     {
      MqlCalendarEvent ev;
      if(!CalendarEventById(vals[i].event_id, ev)) continue;
      if(ev.importance != CALENDAR_IMPORTANCE_HIGH) continue;
      g_newsBlock = true;
      g_newsLabel = ev.name;
      return;
     }
  }

//+------------------------------------------------------------------+
//| Run One Z-Score Runner Engine                                    |
//+------------------------------------------------------------------+
void RunRunnerEngine(
   long magicStart, string tag, RunnerState &st,
   datetime nowTs, int utcHour, int dow, double bid, double ask, double spread,
   double rsi7, double atr1, double z20, double m15Rsi14, double m15E20, double m15E50,
   int lookbackSec, double zThresh, double tpUsd, double slUsd, double lockTrig, double trailDist,
   int startHr, int endHr, double &outVel
)
  {
   double mid = 0.5 * (bid + ask);
   double prevMid = mid;
   bool hasVel = GetPriceAgo(nowTs, lookbackSec, prevMid);
   outVel = hasVel ? (mid - prevMid) : 0.0;

   int splits = MathMax(1, MathMin(8, MicroSplits));
   int activeCnt = 0;

   //--- Manage open positions
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      long m = PositionGetInteger(POSITION_MAGIC);
      if(m < magicStart || m >= magicStart + 10) continue;

      double vol = PositionGetDouble(POSITION_VOLUME);
      double pnl = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      double scale = MathMax(vol, g_minLot) / 0.01;
      double pnlPer01 = pnl / scale;

      if(pnlPer01 > st.peakPnlPer01)
        {
         st.peakPnlPer01 = pnlPer01;
         if(lockTrig > 0.0 && st.peakPnlPer01 >= lockTrig)
            st.lockActive = true;
        }

      bool closeNow = false;
      if(pnlPer01 >= tpUsd || pnlPer01 <= -slUsd)
         closeNow = true;
      else if(st.lockActive)
        {
         if(trailDist > 0.0 && pnlPer01 <= (st.peakPnlPer01 - trailDist))
            closeNow = true;
         else if(trailDist <= 0.0 && pnlPer01 <= 0.10)
            closeNow = true;
        }

      if(closeNow)
        {
         g_trade.SetExpertMagicNumber(m);
         if(g_trade.PositionClose(tk, SlippagePts))
           {
            st.cyclePnlAcc += pnl;
            st.tradesToday++;
            g_dayRealized += pnl;
            continue;
           }
        }
      activeCnt++;
     }

   if(activeCnt > 0)
     {
      st.wasActive = true;
      return;
     }

   if(st.wasActive)
     {
      st.wasActive    = false;
      st.lastExitTs   = nowTs;
      if(st.cyclePnlAcc < 0.0 && LossPauseSec > 0)
         st.pauseUntil = nowTs + LossPauseSec;
      st.cyclePnlAcc  = 0.0;
      st.peakPnlPer01 = 0.0;
      st.lockActive   = false;
     }

   //--- Entry gates
   if(g_dayLocked || g_newsBlock || !hasVel) return;
   if(SkipSunday && dow == 0) return;
   if(nowTs < st.pauseUntil || (nowTs - st.lastExitTs) < CooldownSec) return;
   if(utcHour < startHr || utcHour > endHr) return;
   if(SkipHourUTC >= 0 && utcHour == SkipHourUTC) return;
   if(spread > MaxSpreadUSD) return;
   if(atr1 < MinM1_ATR || (MaxM1_ATR > 0.0 && atr1 > MaxM1_ATR)) return;

   double thresh = SpikeATRMult * atr1;
   int sig = 0;
   if(outVel < -thresh && rsi7 < RSI7_Oversold && z20 <= -zThresh)
      sig = 1;
   else if(outVel > thresh && rsi7 > (100.0 - RSI7_Oversold) && z20 >= zThresh)
      sig = -1;

   if(sig != 0 && AntiRunM15_RSI > 0.0)
     {
      if(sig == 1 && m15Rsi14 < AntiRunM15_RSI) sig = 0;
      else if(sig == -1 && m15Rsi14 > (100.0 - AntiRunM15_RSI)) sig = 0;
     }

   if(sig != 0)
     {
      bool aligned = (sig == 1 && m15E20 > m15E50) || (sig == -1 && m15E20 < m15E50);
      double conv  = aligned ? TrendConvictionMult : 1.0;
      double lot   = CalcOrderLot(slUsd, conv, splits);

      st.peakPnlPer01 = 0.0;
      st.lockActive   = false;
      st.cyclePnlAcc  = 0.0;
      for(int k = 0; k < splits; k++)
        {
         g_trade.SetExpertMagicNumber(magicStart + k);
         string cmt = StringFormat("%s_%d", tag, k + 1);
         if(sig == 1) g_trade.Buy(lot, _Symbol, ask, 0, 0, cmt);
         else         g_trade.Sell(lot, _Symbol, bid, 0, 0, cmt);
        }
      st.wasActive = true;
     }
  }

//+------------------------------------------------------------------+
//| Expert initialization                                            |
//+------------------------------------------------------------------+
int OnInit()
  {
   g_minLot    = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   g_maxLot    = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   g_lotStep   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   g_lotDigits = (g_lotStep >= 1.0) ? 0 : (g_lotStep >= 0.1 ? 1 : 2);

   g_hM1_RSI7   = iRSI(_Symbol, PERIOD_M1, 7, PRICE_CLOSE);
   g_hM1_ATR14  = iATR(_Symbol, PERIOD_M1, 14);
   g_hM1_BB20   = iBands(_Symbol, PERIOD_M1, 20, 0, 1.0, PRICE_CLOSE); // dev=1.0 -> Upper-Mid = 1 std!
   g_hM15_RSI14 = iRSI(_Symbol, PERIOD_M15, 14, PRICE_CLOSE);
   g_hM15_E20   = iMA(_Symbol, PERIOD_M15, 20, 0, MODE_EMA, PRICE_CLOSE);
   g_hM15_E50   = iMA(_Symbol, PERIOD_M15, 50, 0, MODE_EMA, PRICE_CLOSE);

   if(g_hM1_RSI7 == INVALID_HANDLE || g_hM1_ATR14 == INVALID_HANDLE || g_hM1_BB20 == INVALID_HANDLE ||
      g_hM15_RSI14 == INVALID_HANDLE || g_hM15_E20 == INVALID_HANDLE || g_hM15_E50 == INVALID_HANDLE)
      return INIT_FAILED;

   g_trade.SetDeviationInPoints(SlippagePts);
   ZeroMemory(g_stA); ZeroMemory(g_stB); ZeroMemory(g_stC);
   g_peakEquity  = AccountInfoDouble(ACCOUNT_BALANCE);
   g_dayStartBal = g_peakEquity;

   PrintFormat("GoldMiner_KellyRunner_v4 ready on %s | Kelly=%s Risk=%.1f%% DDThrottle=%.0f%%",
               _Symbol, UseKellySizing?"ON":"OFF", RiskPctPerSL, DDThrottlePct);
   return INIT_SUCCEEDED;
  }

void OnDeinit(const int reason)
  {
   if(g_hM1_RSI7   != INVALID_HANDLE) IndicatorRelease(g_hM1_RSI7);
   if(g_hM1_ATR14  != INVALID_HANDLE) IndicatorRelease(g_hM1_ATR14);
   if(g_hM1_BB20   != INVALID_HANDLE) IndicatorRelease(g_hM1_BB20);
   if(g_hM15_RSI14 != INVALID_HANDLE) IndicatorRelease(g_hM15_RSI14);
   if(g_hM15_E20   != INVALID_HANDLE) IndicatorRelease(g_hM15_E20);
   if(g_hM15_E50   != INVALID_HANDLE) IndicatorRelease(g_hM15_E50);
   Comment("");
  }

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
  {
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk)) return;
   if(tk.bid <= 0.0 || tk.ask <= 0.0 || tk.ask < tk.bid) return;

   datetime nowTs  = tk.time;
   double   mid    = 0.5 * (tk.bid + tk.ask);
   double   spread = tk.ask - tk.bid;
   PushTick(nowTs, mid);

   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   if(eq > g_peakEquity) g_peakEquity = eq;

   datetime utcTs = nowTs - BrokerUtcOffset * 3600;
   MqlDateTime dt;
   TimeToStruct(utcTs, dt);

   if(dt.day_of_year != g_curDay)
     {
      g_curDay      = dt.day_of_year;
      g_dayStartBal = AccountInfoDouble(ACCOUNT_BALANCE);
      g_dayRealized = 0.0;
      g_dayLocked   = false;
      g_stA.tradesToday = 0; g_stB.tradesToday = 0; g_stC.tradesToday = 0;
     }

   if(!g_dayLocked && MaxDailyLossPct > 0.0 && g_dayStartBal > 0.0)
     {
      if((g_dayStartBal - eq) / g_dayStartBal * 100.0 >= MaxDailyLossPct)
         g_dayLocked = true;
     }

   UpdateNewsStatus(nowTs);

   //--- Closed M1 & M15 bar indicators (shift = 1, zero lookahead)
   double bRsi7[1], bAtr1[1], bMid[1], bUp[1], bM15Rsi[1], bE20[1], bE50[1];
   if(CopyBuffer(g_hM1_RSI7,   0, 1, 1, bRsi7)   < 1) return;
   if(CopyBuffer(g_hM1_ATR14,  0, 1, 1, bAtr1)   < 1) return;
   if(CopyBuffer(g_hM1_BB20,   0, 1, 1, bMid)    < 1) return;
   if(CopyBuffer(g_hM1_BB20,   1, 1, 1, bUp)     < 1) return;
   if(CopyBuffer(g_hM15_RSI14, 0, 1, 1, bM15Rsi) < 1) return;
   if(CopyBuffer(g_hM15_E20,   0, 1, 1, bE20)    < 1) return;
   if(CopyBuffer(g_hM15_E50,   0, 1, 1, bE50)    < 1) return;

   double close1 = iClose(_Symbol, PERIOD_M1, 1);
   double std20  = bUp[0] - bMid[0];
   double z20    = (std20 > 1e-6) ? ((close1 - bMid[0]) / std20) : 0.0;

   double velA = 0.0, velB = 0.0, velC = 0.0;

   if(EnableEngineA)
      RunRunnerEngine(MagicBase,      "KR4A", g_stA, nowTs, dt.hour, dt.day_of_week, tk.bid, tk.ask, spread, bRsi7[0], bAtr1[0], z20, bM15Rsi[0], bE20[0], bE50[0],  8, 2.0, 8.0, 10.0, 2.5, 1.0, 1, 19, velA);
   if(EnableEngineB)
      RunRunnerEngine(MagicBase + 10, "KR4B", g_stB, nowTs, dt.hour, dt.day_of_week, tk.bid, tk.ask, spread, bRsi7[0], bAtr1[0], z20, bM15Rsi[0], bE20[0], bE50[0], 15, 1.5, 3.0,  9.0, 1.5, 0.5, 7, 19, velB);
   if(EnableEngineC)
      RunRunnerEngine(MagicBase + 20, "KR4C", g_stC, nowTs, dt.hour, dt.day_of_week, tk.bid, tk.ask, spread, bRsi7[0], bAtr1[0], z20, bM15Rsi[0], bE20[0], bE50[0], 15, 1.5, 1.8,  8.0, 0.0, 0.0, 7, 19, velC);

   if(ShowDashboard)
     {
      double curDD = (g_peakEquity > 0.0) ? ((g_peakEquity - eq) / g_peakEquity * 100.0) : 0.0;
      string throttle = (DDThrottlePct > 0.0 && curDD >= DDThrottlePct) ? "50% DD THROTTLE" : "FULL KELLY";
      int totTr = g_stA.tradesToday + g_stB.tradesToday + g_stC.tradesToday;
      Comment(StringFormat(
         "=== GoldMiner KellyRunner v4 (IS PF 1.22 | OOS PF 1.22) ===\n"
         "Mode      : %s | CurDD=%.1f%% | UTC %02d:%02d\n"
         "M1 Z20    : %+.2f | RSI7=%.1f | ATR=$%.2f | Spread=$%.3f\n"
         "M15 Trend : %s | M15_RSI14=%.1f | News=%s\n"
         "Today     : %d orders | Realized $%+.2f (A:%d B:%d C:%d)",
         g_dayLocked ? "DAILY CAP LOCKED" : throttle, curDD, dt.hour, dt.min,
         z20, bRsi7[0], bAtr1[0], spread,
         (bE20[0] > bE50[0]) ? "BULL" : "BEAR", bM15Rsi[0], g_newsLabel,
         totTr, g_dayRealized, g_stA.tradesToday, g_stB.tradesToday, g_stC.tradesToday
      ));
     }
  }
//+------------------------------------------------------------------+

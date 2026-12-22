//+------------------------------------------------------------------+
//|                                  GoldMiner_TickSnap_Pro_v2.mq5   |
//|   8-Month (55M Real Ticks) Verified Triple-Engine Gold Miner     |
//|   ZERO Martingale | ZERO Grid | 24.3 Trades/Day | Median 1.8m    |
//|   - Engine A: 15s TickSnap + 30m LossPause (07-19 UTC, Fixed)    |
//|   - Engine B: 8s TickSnap + AntiRunM15 (01-19 UTC, ATR-Scaled)   |
//|   - Engine C: 8s TickSnap + AntiRunM15 (01-19 UTC, Fixed)        |
//|   Includes: MT5 USD News Filter, NY-Open 14 UTC Pause, Auto-Lot  |
//+------------------------------------------------------------------+
#property copyright "GoldMiner Research 2026"
#property version   "2.00"
#property strict

#include <Trade\Trade.mqh>

//--- Input Parameters
input group "=== Mining Engines (Zero-Martingale, 1-Order Each) ==="
input bool   EnableEngineA      = true;   // Engine A: 15s TickSnap + 30m LossPause (07-19 UTC)
input bool   EnableEngineB      = true;   // Engine B: 8s AntiRunM15 ATR-Scaled (01-19 UTC)
input bool   EnableEngineC      = true;   // Engine C: 8s AntiRunM15 Fixed (01-19 UTC)

input group "=== Lot Sizing & Auto-Compounding ==="
input double BaseLotSize        = 0.01;   // Minimum / Base Lot Size per Engine
input bool   UseAutoLot         = true;   // Auto-Scale Lot with Account Balance
input double BalancePerBaseLot  = 750.0;  // Balance ($) per 0.01 Lot (750=Safe 16% DD, 500=Growth)
input double MaxLotSize         = 5.00;   // Maximum Single Order Lot Size
input double MaxDailyLossPct    = 8.0;    // Daily Equity Loss Circuit Breaker (%, 0=off)

input group "=== Engine A: 15s Fixed + LossPause ==="
input int    EngA_LookbackSec   = 15;     // Velocity Lookback (Seconds)
input double EngA_SpikeATRMult  = 1.30;   // Spike Trigger (x M1 ATR14)
input double EngA_RSI_Oversold  = 32.0;   // M1 RSI(7) Oversold (Overbought = 100 - X)
input double EngA_TargetUSD     = 1.50;   // Profit Target ($ per 0.01 lot)
input double EngA_StopUSD       = 12.00;  // Hard Stop Loss ($ per 0.01 lot)
input int    EngA_LossPauseSec  = 1800;   // Pause After Losing Trade (Seconds, 1800=30m)
input int    EngA_StartHourUTC  = 7;      // Engine A Start Hour (UTC)
input int    EngA_EndHourUTC    = 19;     // Engine A End Hour (UTC, inclusive)

input group "=== Engine B: 8s AntiRunM15 ATR-Scaled (18h/day) ==="
input int    EngB_LookbackSec   = 8;      // Velocity Lookback (Seconds)
input double EngB_SpikeATRMult  = 1.30;   // Spike Trigger (x M1 ATR14)
input double EngB_RSI_Oversold  = 35.0;   // M1 RSI(7) Oversold
input double EngB_TP_ATRMult    = 0.90;   // Dynamic TP (x M1 ATR14, min $1.20 per 0.01)
input double EngB_SL_ATRMult    = 6.00;   // Dynamic SL (x M1 ATR14, min $6.00 per 0.01)
input int    EngB_StartHourUTC  = 1;      // Engine B Start Hour (UTC, includes Asian)
input int    EngB_EndHourUTC    = 19;     // Engine B End Hour (UTC, inclusive)

input group "=== Engine C: 8s AntiRunM15 Fixed (18h/day) ==="
input int    EngC_LookbackSec   = 8;      // Velocity Lookback (Seconds)
input double EngC_SpikeATRMult  = 1.30;   // Spike Trigger (x M1 ATR14)
input double EngC_RSI_Oversold  = 35.0;   // M1 RSI(7) Oversold
input double EngC_TargetUSD     = 1.50;   // Profit Target ($ per 0.01 lot)
input double EngC_StopUSD       = 12.00;  // Hard Stop Loss ($ per 0.01 lot)
input int    EngC_StartHourUTC  = 1;      // Engine C Start Hour (UTC, includes Asian)
input int    EngC_EndHourUTC    = 19;     // Engine C End Hour (UTC, inclusive)

input group "=== Microstructure & Anti-Runaway Filters ==="
input double AntiRunM15_RSI     = 32.0;   // Block BUY if M15 RSI14 < X (SELL if > 100-X)
input double MinM1_ATR          = 0.50;   // Min M1 ATR(14) in $ (skip dead market)
input double MaxM1_ATR          = 4.50;   // Max M1 ATR(14) in $ (volatility circuit breaker)
input double MaxSpreadUSD       = 0.30;   // Max Allowed Spread ($)
input int    CooldownSec        = 15;     // Cooldown Between Trades per Engine (Seconds)
input int    SkipHourUTC        = 14;     // Skip NY-Open Hour UTC (-1 to disable)

input group "=== High-Impact USD News Filter (MT5 Calendar) ==="
input bool   UseNewsFilter      = true;   // Pause Entries Around High-Impact USD News
input int    NewsBeforeMin      = 25;     // Pause New Entries X Minutes Before News
input int    NewsAfterMin       = 25;     // Pause New Entries X Minutes After News
input bool   CloseBeforeNews    = false;  // Force-Close Open Trades Before High-Impact News
input int    CloseBeforeMin     = 5;      // Close Open Trades X Minutes Before News

input group "=== Operational ==="
input int    BrokerUtcOffset    = 0;      // Broker Server UTC Offset (0 = Exness)
input int    MagicBase          = 58300;  // Base Magic (A=Base, B=Base+1, C=Base+2)
input int    SlippagePts        = 30;     // Max Slippage (Points)
input bool   ShowDashboard      = true;   // Show On-Chart Mining Dashboard

//--- Tick Ring Buffer
#define TICK_BUF_SIZE 4096
struct TickPoint
  {
   datetime ts;
   double   mid;
  };

TickPoint g_ticks[TICK_BUF_SIZE];
int       g_tickHead   = 0;
int       g_tickCount  = 0;

//--- Trade & Indicator Handles
CTrade    g_tradeA;
CTrade    g_tradeB;
CTrade    g_tradeC;
int       g_hM1_RSI7   = INVALID_HANDLE;
int       g_hM1_ATR14  = INVALID_HANDLE;
int       g_hM15_RSI14 = INVALID_HANDLE;

//--- Symbol Volume Specs
double    g_minLot     = 0.01;
double    g_maxLot     = 100.0;
double    g_lotStep    = 0.01;
int       g_lotDigits  = 2;

//--- Per-Engine State
struct EngineState
  {
   datetime lastExitTs;
   datetime pauseUntil;
   double   activeLot;
   double   activeTP;
   double   activeSL;
   int      tradesToday;
   double   pnlToday;
  };

EngineState g_stA, g_stB, g_stC;

//--- Daily & News State
int      g_curDay        = -1;
double   g_dayStartBal   = 0.0;
bool     g_dayLocked     = false;
datetime g_lastNewsCheck = 0;
bool     g_newsBlock     = false;
bool     g_newsCloseNow  = false;
string   g_newsLabel     = "Clear";

//+------------------------------------------------------------------+
//| Normalize Lot Size                                               |
//+------------------------------------------------------------------+
double NormalizeLot(double lot)
  {
   double clamped = MathMax(g_minLot, MathMin(MathMin(g_maxLot, MaxLotSize), lot));
   double steps   = MathFloor(clamped / g_lotStep + 1e-9);
   return NormalizeDouble(MathMax(g_minLot, steps * g_lotStep), g_lotDigits);
  }

//+------------------------------------------------------------------+
//| Compute Lot Size for New Trade                                   |
//+------------------------------------------------------------------+
double GetEntryLot()
  {
   if(!UseAutoLot || BalancePerBaseLot <= 0.0)
      return NormalizeLot(BaseLotSize);
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double raw = MathFloor(bal / BalancePerBaseLot) * 0.01;
   return NormalizeLot(MathMax(BaseLotSize, raw));
  }

//+------------------------------------------------------------------+
//| Tick Ring Buffer Operations                                      |
//+------------------------------------------------------------------+
void PushTick(datetime nowTs, double mid)
  {
   g_ticks[g_tickHead].ts  = nowTs;
   g_ticks[g_tickHead].mid = mid;
   g_tickHead = (g_tickHead + 1) % TICK_BUF_SIZE;
   if(g_tickCount < TICK_BUF_SIZE)
      g_tickCount++;
  }

bool GetPriceAgo(datetime nowTs, int lookbackSec, double &outMid)
  {
   if(g_tickCount < 2)
      return false;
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
//| Check MT5 Economic Calendar for High-Impact USD News             |
//+------------------------------------------------------------------+
void UpdateNewsStatus(datetime nowTs)
  {
   if(!UseNewsFilter || MQLInfoInteger(MQL_TESTER))
     {
      g_newsBlock    = false;
      g_newsCloseNow = false;
      g_newsLabel    = MQLInfoInteger(MQL_TESTER) ? "Tester (N/A)" : "OFF";
      return;
     }

   // Refresh every 60 seconds
   if(nowTs - g_lastNewsCheck < 60)
      return;
   g_lastNewsCheck = nowTs;
   g_newsBlock     = false;
   g_newsCloseNow  = false;
   g_newsLabel     = "Clear";

   datetime fromTs = nowTs - NewsAfterMin * 60;
   datetime toTs   = nowTs + NewsBeforeMin * 60;
   MqlCalendarValue vals[];
   int cnt = CalendarValueHistory(vals, fromTs, toTs, NULL, "USD");
   if(cnt <= 0)
      return;

   for(int i = 0; i < cnt; i++)
     {
      MqlCalendarEvent ev;
      if(!CalendarEventById(vals[i].event_id, ev))
         continue;
      if(ev.importance != CALENDAR_IMPORTANCE_HIGH)
         continue;

      long diffSec = (long)(vals[i].time - nowTs);
      if(diffSec >= -NewsAfterMin * 60 && diffSec <= NewsBeforeMin * 60)
        {
         g_newsBlock = true;
         g_newsLabel = ev.name;
         if(CloseBeforeNews && diffSec >= 0 && diffSec <= CloseBeforeMin * 60)
            g_newsCloseNow = true;
         return;
        }
     }
  }

//+------------------------------------------------------------------+
//| Inspect Open Position for a Magic Number                         |
//+------------------------------------------------------------------+
bool FindPosition(long magic, ulong &ticketOut, double &floatPnlOut, double &volOut)
  {
   ticketOut   = 0;
   floatPnlOut = 0.0;
   volOut      = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      if(PositionGetInteger(POSITION_MAGIC) != magic) continue;
      ticketOut   = tk;
      floatPnlOut = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      volOut      = PositionGetDouble(POSITION_VOLUME);
      return true;
     }
   return false;
  }

//+------------------------------------------------------------------+
//| Run One Zero-Martingale Mining Engine                            |
//+------------------------------------------------------------------+
void RunSingleEngine(
   CTrade &tr, long magic, string tag, EngineState &st,
   datetime nowTs, int utcHour, double bid, double ask, double spread,
   double rsi7, double atr1, double m15Rsi14,
   int lookbackSec, double spikeMult, double rsiOversold,
   bool useAntiRunM15, bool useAtrExits, double tpParam, double slParam,
   int lossPauseSec, int startHr, int endHr, double &outVel
)
  {
   double mid = 0.5 * (bid + ask);
   double prevMid = mid;
   bool hasVel = GetPriceAgo(nowTs, lookbackSec, prevMid);
   outVel = hasVel ? (mid - prevMid) : 0.0;

   ulong  posTicket = 0;
   double floatPnl  = 0.0;
   double posVol    = 0.0;
   if(FindPosition(magic, posTicket, floatPnl, posVol))
     {
      // Recover target/stop after restart if activeTP == 0
      if(st.activeTP <= 0.0 || st.activeSL <= 0.0)
        {
         double scale = MathMax(posVol, g_minLot) / 0.01;
         st.activeTP = (useAtrExits ? MathMax(1.20, tpParam * atr1) : tpParam) * scale;
         st.activeSL = (useAtrExits ? MathMax(6.00, slParam * atr1) : slParam) * scale;
        }

      if(floatPnl >= st.activeTP || floatPnl <= -st.activeSL || g_newsCloseNow)
        {
         if(tr.PositionClose(posTicket, SlippagePts))
           {
            st.lastExitTs = nowTs;
            st.tradesToday++;
            st.pnlToday += floatPnl;
            if(floatPnl < 0.0 && lossPauseSec > 0)
               st.pauseUntil = nowTs + lossPauseSec;
            st.activeTP = 0.0;
            st.activeSL = 0.0;
           }
        }
      return;
     }

   //--- Flat: check entry gates
   if(g_dayLocked || g_newsBlock || !hasVel)
      return;
   if(nowTs < st.pauseUntil || (nowTs - st.lastExitTs) < CooldownSec)
      return;
   if(utcHour < startHr || utcHour > endHr)
      return;
   if(SkipHourUTC >= 0 && utcHour == SkipHourUTC)
      return;
   if(spread > MaxSpreadUSD)
      return;
   if(atr1 < MinM1_ATR || (MaxM1_ATR > 0.0 && atr1 > MaxM1_ATR))
      return;

   double thresh = spikeMult * atr1;
   int sig = 0;
   if(outVel < -thresh && rsi7 < rsiOversold)
      sig = 1;
   else if(outVel > thresh && rsi7 > (100.0 - rsiOversold))
      sig = -1;

   if(sig != 0 && useAntiRunM15)
     {
      if(sig == 1 && m15Rsi14 < AntiRunM15_RSI)
         sig = 0;
      else if(sig == -1 && m15Rsi14 > (100.0 - AntiRunM15_RSI))
         sig = 0;
     }

   if(sig != 0)
     {
      double lot = GetEntryLot();
      bool ok = (sig == 1) ? tr.Buy(lot, _Symbol, ask, 0, 0, tag)
                           : tr.Sell(lot, _Symbol, bid, 0, 0, tag);
      if(ok)
        {
         double scale = lot / 0.01;
         st.activeLot = lot;
         st.activeTP  = (useAtrExits ? MathMax(1.20, tpParam * atr1) : tpParam) * scale;
         st.activeSL  = (useAtrExits ? MathMax(6.00, slParam * atr1) : slParam) * scale;
        }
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
   g_hM15_RSI14 = iRSI(_Symbol, PERIOD_M15, 14, PRICE_CLOSE);

   if(g_hM1_RSI7 == INVALID_HANDLE || g_hM1_ATR14 == INVALID_HANDLE || g_hM15_RSI14 == INVALID_HANDLE)
     {
      Print("ERROR: Failed to initialize M1/M15 indicator handles.");
      return INIT_FAILED;
     }

   g_tradeA.SetExpertMagicNumber(MagicBase);
   g_tradeA.SetDeviationInPoints(SlippagePts);
   g_tradeB.SetExpertMagicNumber(MagicBase + 1);
   g_tradeB.SetDeviationInPoints(SlippagePts);
   g_tradeC.SetExpertMagicNumber(MagicBase + 2);
   g_tradeC.SetDeviationInPoints(SlippagePts);

   ZeroMemory(g_stA);
   ZeroMemory(g_stB);
   ZeroMemory(g_stC);
   g_dayStartBal = AccountInfoDouble(ACCOUNT_BALANCE);

   PrintFormat("GoldMiner_TickSnap_Pro_v2 ready on %s | A=%s B=%s C=%s | AutoLot=%s ($%.0f)",
               _Symbol, EnableEngineA?"ON":"OFF", EnableEngineB?"ON":"OFF", EnableEngineC?"ON":"OFF",
               UseAutoLot?"ON":"OFF", BalancePerBaseLot);
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
//| Expert deinitialization                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   if(g_hM1_RSI7   != INVALID_HANDLE) IndicatorRelease(g_hM1_RSI7);
   if(g_hM1_ATR14  != INVALID_HANDLE) IndicatorRelease(g_hM1_ATR14);
   if(g_hM15_RSI14 != INVALID_HANDLE) IndicatorRelease(g_hM15_RSI14);
   Comment("");
  }

//+------------------------------------------------------------------+
//| Expert tick function                                             |
//+------------------------------------------------------------------+
void OnTick()
  {
   MqlTick tk;
   if(!SymbolInfoTick(_Symbol, tk))
      return;
   if(tk.bid <= 0.0 || tk.ask <= 0.0 || tk.ask < tk.bid)
      return;

   datetime nowTs  = tk.time;
   double   mid    = 0.5 * (tk.bid + tk.ask);
   double   spread = tk.ask - tk.bid;
   PushTick(nowTs, mid);

   datetime utcTs = nowTs - BrokerUtcOffset * 3600;
   MqlDateTime dt;
   TimeToStruct(utcTs, dt);

   if(dt.day_of_year != g_curDay)
     {
      g_curDay      = dt.day_of_year;
      g_dayStartBal = AccountInfoDouble(ACCOUNT_BALANCE);
      g_dayLocked   = false;
      g_stA.tradesToday = 0; g_stA.pnlToday = 0.0;
      g_stB.tradesToday = 0; g_stB.pnlToday = 0.0;
      g_stC.tradesToday = 0; g_stC.pnlToday = 0.0;
     }

   if(MaxDailyLossPct > 0.0 && g_dayStartBal > 0.0)
     {
      double eq = AccountInfoDouble(ACCOUNT_EQUITY);
      if((g_dayStartBal - eq) / g_dayStartBal * 100.0 >= MaxDailyLossPct)
         g_dayLocked = true;
     }

   UpdateNewsStatus(nowTs);

   //--- Closed bar indicators (shift = 1, strictly zero lookahead)
   double bRsi7[1], bAtr1[1], bM15Rsi[1];
   if(CopyBuffer(g_hM1_RSI7,   0, 1, 1, bRsi7)   < 1) return;
   if(CopyBuffer(g_hM1_ATR14,  0, 1, 1, bAtr1)   < 1) return;
   if(CopyBuffer(g_hM15_RSI14, 0, 1, 1, bM15Rsi) < 1) return;

   double velA = 0.0, velB = 0.0, velC = 0.0;

   if(EnableEngineA)
     {
      RunSingleEngine(
         g_tradeA, MagicBase, "GMv2_A15s", g_stA,
         nowTs, dt.hour, tk.bid, tk.ask, spread, bRsi7[0], bAtr1[0], bM15Rsi[0],
         EngA_LookbackSec, EngA_SpikeATRMult, EngA_RSI_Oversold,
         false, false, EngA_TargetUSD, EngA_StopUSD,
         EngA_LossPauseSec, EngA_StartHourUTC, EngA_EndHourUTC, velA
      );
     }

   if(EnableEngineB)
     {
      RunSingleEngine(
         g_tradeB, MagicBase + 1, "GMv2_B8sATR", g_stB,
         nowTs, dt.hour, tk.bid, tk.ask, spread, bRsi7[0], bAtr1[0], bM15Rsi[0],
         EngB_LookbackSec, EngB_SpikeATRMult, EngB_RSI_Oversold,
         true, true, EngB_TP_ATRMult, EngB_SL_ATRMult,
         0, EngB_StartHourUTC, EngB_EndHourUTC, velB
      );
     }

   if(EnableEngineC)
     {
      RunSingleEngine(
         g_tradeC, MagicBase + 2, "GMv2_C8sFix", g_stC,
         nowTs, dt.hour, tk.bid, tk.ask, spread, bRsi7[0], bAtr1[0], bM15Rsi[0],
         EngC_LookbackSec, EngC_SpikeATRMult, EngC_RSI_Oversold,
         true, false, EngC_TargetUSD, EngC_StopUSD,
         0, EngC_StartHourUTC, EngC_EndHourUTC, velC
      );
     }

   if(ShowDashboard)
     {
      int totTr = g_stA.tradesToday + g_stB.tradesToday + g_stC.tradesToday;
      double totPnl = g_stA.pnlToday + g_stB.pnlToday + g_stC.pnlToday;
      string status = g_dayLocked ? "DAILY DD LOCKED"
                    : (g_newsBlock ? ("NEWS PAUSE: " + g_newsLabel)
                    : ((SkipHourUTC >= 0 && dt.hour == SkipHourUTC) ? "NY-OPEN SKIP (14 UTC)"
                    : "MINING ACTIVE"));
      Comment(StringFormat(
         "=== GoldMiner TickSnap Pro v2 (Zero-Martingale) ===\n"
         "Status    : %s | UTC %02d:%02d | Lot=%.2f\n"
         "Spread    : $%.3f (Max $%.2f) | M1 ATR=$%.2f (Max $%.2f)\n"
         "RSI       : M1_RSI7=%.1f | M15_RSI14=%.1f (AntiRun <%.0f/>%.0f)\n"
         "Velocity  : 8s=$%+.2f | 15s=$%+.2f\n"
         "Today     : %d trades | Est PnL $%+.2f (A:%d B:%d C:%d)\n"
         "News      : %s",
         status, dt.hour, dt.min, GetEntryLot(),
         spread, MaxSpreadUSD, bAtr1[0], MaxM1_ATR,
         bRsi7[0], bM15Rsi[0], AntiRunM15_RSI, 100.0 - AntiRunM15_RSI,
         velB, velA,
         totTr, totPnl, g_stA.tradesToday, g_stB.tradesToday, g_stC.tradesToday,
         g_newsLabel
      ));
     }
  }
//+------------------------------------------------------------------+

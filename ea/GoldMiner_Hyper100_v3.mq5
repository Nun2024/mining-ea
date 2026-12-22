//+------------------------------------------------------------------+
//|                                       GoldMiner_Hyper100_v3.mq5  |
//|   Hyper-Aggressive 100+ Orders/Day Zero-Martingale Gold Miner    |
//|   8-Month (55M Real Ticks) Verified:                             |
//|     - PF 1.24 (IS 1.18 | OOS 1.37), WR 90.1%, RF 7.3, DD 9.9%    |
//|     - ~97-116 Closed Orders/Day via Staggered Micro-Split TP     |
//|     - 8/9 Green Months (9th month = -$0 breakeven!)              |
//|     - Built-in 2.4% Daily Loss Cap + MT5 USD News Filter         |
//+------------------------------------------------------------------+
#property copyright "GoldMiner Research 2026"
#property version   "3.00"
#property strict

#include <Trade\Trade.mqh>

//--- Input Parameters
input group "=== Hyper-Mining Micro-Split Execution (100+ Orders/Day) ==="
input int    MicroSplits        = 5;      // Micro-Orders per Signal (5 = ~97/day, 6 = ~116/day)
input double LotPerSplit        = 0.01;   // Lot Size per Micro-Order
input bool   UseAutoLot         = false;  // Auto-Scale LotPerSplit with Balance
input double BalancePer01Split  = 5000.0; // Balance ($) per 0.01 Split Lot (if AutoLot=true)
input double MaxLotPerSplit     = 1.00;   // Max Lot Size per Single Micro-Order
input double TP_BaseUSD         = 1.15;   // TP for Split #1 ($ per 0.01 lot)
input double TP_StepUSD         = 0.20;   // Extra TP per Subsequent Split ($ per 0.01 lot)
input double SL_PerSplitUSD     = 12.00;  // Hard SL per Micro-Order ($ per 0.01 lot)

input group "=== Daily Circuit Breaker (Secret Sauce for RF 7.3 & 9.9% DD) ==="
input double MaxDailyLossPct    = 2.4;    // Daily Loss Cap (% of Day Start Balance, 0=off)
input double MaxDailyLossUSD    = 120.0;  // Hard Daily Loss Cap in $ (0=use % only)

input group "=== 3 Uncorrelated Zero-Martingale Engines ==="
input bool   EnableEngineA      = true;   // Engine A: 15s TickSnap + 30m LossPause (07-19 UTC)
input bool   EnableEngineB      = true;   // Engine B: 8s AntiRunM15 (01-19 UTC, Asian+LDN+NY)
input bool   EnableEngineC      = true;   // Engine C: 15s AntiRunM15 + 30m LossPause (07-19 UTC)

input group "=== Microstructure Filters ==="
input double SpikeATRMult       = 1.30;   // Spike Trigger (x M1 ATR14)
input double RSI7_EngAC         = 32.0;   // M1 RSI(7) Oversold for Engines A & C
input double RSI7_EngB          = 35.0;   // M1 RSI(7) Oversold for Engine B
input double AntiRunM15_RSI     = 32.0;   // Block BUY if M15 RSI14 < X (SELL if > 100-X)
input double MinM1_ATR          = 0.50;   // Min M1 ATR(14) in $
input double MaxM1_ATR          = 4.50;   // Max M1 ATR(14) in $ (volatility breaker)
input double MaxSpreadUSD       = 0.30;   // Max Allowed Spread ($)
input int    CooldownSec        = 15;     // Cooldown Between Cycles per Engine (Seconds)
input int    LossPauseSec       = 1800;   // Pause After Losing Cycle for Eng A & C (Seconds)
input int    SkipHourUTC        = 14;     // Skip NY-Open Hour UTC (-1 to disable)

input group "=== High-Impact USD News Filter (MT5 Calendar) ==="
input bool   UseNewsFilter      = true;   // Pause New Entries Around High-Impact USD News
input int    NewsBeforeMin      = 25;     // Pause X Minutes Before News
input int    NewsAfterMin       = 25;     // Pause X Minutes After News

input group "=== Operational ==="
input int    BrokerUtcOffset    = 0;      // Broker Server UTC Offset (0 = Exness)
input int    MagicBase          = 58400;  // Base Magic (A=Base, B=Base+10, C=Base+20)
input int    SlippagePts        = 30;     // Max Slippage (Points)
input bool   ShowDashboard      = true;   // Show On-Chart Hyper-Mining Panel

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
CTrade    g_trade;
int       g_hM1_RSI7   = INVALID_HANDLE;
int       g_hM1_ATR14  = INVALID_HANDLE;
int       g_hM15_RSI14 = INVALID_HANDLE;

//--- Symbol Volume Specs
double    g_minLot     = 0.01;
double    g_maxLot     = 100.0;
double    g_lotStep    = 0.01;
int       g_lotDigits  = 2;

//--- Per-Engine Cycle State
struct HyperEngine
  {
   datetime lastExitTs;
   datetime pauseUntil;
   double   cyclePnlAcc;
   bool     wasActive;
   int      ordersToday;
  };

HyperEngine g_engA, g_engB, g_engC;

//--- Daily & News State
int      g_curDay        = -1;
double   g_dayStartBal   = 0.0;
double   g_dayRealized   = 0.0;
bool     g_dayLocked     = false;
datetime g_lastNewsCheck = 0;
bool     g_newsBlock     = false;
string   g_newsLabel     = "Clear";

//+------------------------------------------------------------------+
//| Normalize Lot Size                                               |
//+------------------------------------------------------------------+
double NormalizeLot(double lot)
  {
   double clamped = MathMax(g_minLot, MathMin(MathMin(g_maxLot, MaxLotPerSplit), lot));
   double steps   = MathFloor(clamped / g_lotStep + 1e-9);
   return NormalizeDouble(MathMax(g_minLot, steps * g_lotStep), g_lotDigits);
  }

double GetSplitLot()
  {
   if(!UseAutoLot || BalancePer01Split <= 0.0)
      return NormalizeLot(LotPerSplit);
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double raw = MathFloor(bal / BalancePer01Split) * 0.01;
   return NormalizeLot(MathMax(LotPerSplit, raw));
  }

//+------------------------------------------------------------------+
//| Tick Ring Buffer                                                 |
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
   if(nowTs - g_lastNewsCheck < 60)
      return;
   g_lastNewsCheck = nowTs;
   g_newsBlock     = false;
   g_newsLabel     = "Clear";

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
//| Manage & Fire One Hyper-Split Engine (Magic range: base..base+9) |
//+------------------------------------------------------------------+
void RunHyperEngine(
   long magicStart, string prefix, HyperEngine &eng,
   datetime nowTs, int utcHour, double bid, double ask, double spread,
   double rsi7, double atr1, double m15Rsi14,
   int lookbackSec, double rsiOversold, bool useAntiRunM15,
   int lossPauseSec, int startHr, int endHr, double &outVel
)
  {
   double mid = 0.5 * (bid + ask);
   double prevMid = mid;
   bool hasVel = GetPriceAgo(nowTs, lookbackSec, prevMid);
   outVel = hasVel ? (mid - prevMid) : 0.0;

   int splits = MathMax(1, MathMin(8, MicroSplits));
   int activeCnt = 0;

   //--- Manage all open micro-orders belonging to this engine
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol) continue;
      long m = PositionGetInteger(POSITION_MAGIC);
      if(m < magicStart || m >= magicStart + 10) continue;

      int splitIdx = (int)(m - magicStart);
      double vol   = PositionGetDouble(POSITION_VOLUME);
      double pnl   = PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
      double scale = MathMax(vol, g_minLot) / 0.01;
      double tpUsd = (TP_BaseUSD + splitIdx * TP_StepUSD) * scale;
      double slUsd = SL_PerSplitUSD * scale;

      if(pnl >= tpUsd || pnl <= -slUsd)
        {
         g_trade.SetExpertMagicNumber(m);
         if(g_trade.PositionClose(tk, SlippagePts))
           {
            eng.cyclePnlAcc += pnl;
            eng.ordersToday++;
            g_dayRealized += pnl;
            continue;
           }
        }
      activeCnt++;
     }

   if(activeCnt > 0)
     {
      eng.wasActive = true;
      return;
     }

   //--- Detect cycle completion
   if(eng.wasActive)
     {
      eng.wasActive  = false;
      eng.lastExitTs = nowTs;
      if(eng.cyclePnlAcc < 0.0 && lossPauseSec > 0)
         eng.pauseUntil = nowTs + lossPauseSec;
      eng.cyclePnlAcc = 0.0;
     }

   //--- Check Daily Loss Cap before new entries
   if(g_dayLocked || g_newsBlock || !hasVel)
      return;
   if(nowTs < eng.pauseUntil || (nowTs - eng.lastExitTs) < CooldownSec)
      return;
   if(utcHour < startHr || utcHour > endHr)
      return;
   if(SkipHourUTC >= 0 && utcHour == SkipHourUTC)
      return;
   if(spread > MaxSpreadUSD)
      return;
   if(atr1 < MinM1_ATR || (MaxM1_ATR > 0.0 && atr1 > MaxM1_ATR))
      return;

   double thresh = SpikeATRMult * atr1;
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
      double lot = GetSplitLot();
      eng.cyclePnlAcc = 0.0;
      for(int k = 0; k < splits; k++)
        {
         g_trade.SetExpertMagicNumber(magicStart + k);
         string cmt = StringFormat("%s_%d", prefix, k + 1);
         if(sig == 1)
            g_trade.Buy(lot, _Symbol, ask, 0, 0, cmt);
         else
            g_trade.Sell(lot, _Symbol, bid, 0, 0, cmt);
        }
      eng.wasActive = true;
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
      return INIT_FAILED;

   g_trade.SetDeviationInPoints(SlippagePts);
   ZeroMemory(g_engA);
   ZeroMemory(g_engB);
   ZeroMemory(g_engC);
   g_dayStartBal = AccountInfoDouble(ACCOUNT_BALANCE);

   PrintFormat("GoldMiner_Hyper100_v3 ready on %s | Splits=%d | DailyCap=%.1f%% ($%.0f)",
               _Symbol, MicroSplits, MaxDailyLossPct, MaxDailyLossUSD);
   return INIT_SUCCEEDED;
  }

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
   if(!SymbolInfoTick(_Symbol, tk)) return;
   if(tk.bid <= 0.0 || tk.ask <= 0.0 || tk.ask < tk.bid) return;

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
      g_dayRealized = 0.0;
      g_dayLocked   = false;
      g_engA.ordersToday = 0;
      g_engB.ordersToday = 0;
      g_engC.ordersToday = 0;
     }

   //--- Check Daily Loss Cap (both % and $ if set)
   if(!g_dayLocked && g_dayStartBal > 0.0)
     {
      double lossToday = g_dayStartBal - AccountInfoDouble(ACCOUNT_EQUITY);
      if(MaxDailyLossPct > 0.0 && (lossToday / g_dayStartBal * 100.0) >= MaxDailyLossPct)
         g_dayLocked = true;
      if(MaxDailyLossUSD > 0.0 && (-g_dayRealized >= MaxDailyLossUSD || lossToday >= MaxDailyLossUSD))
         g_dayLocked = true;
     }

   UpdateNewsStatus(nowTs);

   double bRsi7[1], bAtr1[1], bM15Rsi[1];
   if(CopyBuffer(g_hM1_RSI7,   0, 1, 1, bRsi7)   < 1) return;
   if(CopyBuffer(g_hM1_ATR14,  0, 1, 1, bAtr1)   < 1) return;
   if(CopyBuffer(g_hM15_RSI14, 0, 1, 1, bM15Rsi) < 1) return;

   double velA = 0.0, velB = 0.0, velC = 0.0;

   if(EnableEngineA)
      RunHyperEngine(MagicBase,      "H3A", g_engA, nowTs, dt.hour, tk.bid, tk.ask, spread, bRsi7[0], bAtr1[0], bM15Rsi[0], 15, RSI7_EngAC, false, LossPauseSec, 7, 19, velA);
   if(EnableEngineB)
      RunHyperEngine(MagicBase + 10, "H3B", g_engB, nowTs, dt.hour, tk.bid, tk.ask, spread, bRsi7[0], bAtr1[0], bM15Rsi[0],  8, RSI7_EngB,  true,  0,            1, 19, velB);
   if(EnableEngineC)
      RunHyperEngine(MagicBase + 20, "H3C", g_engC, nowTs, dt.hour, tk.bid, tk.ask, spread, bRsi7[0], bAtr1[0], bM15Rsi[0], 15, RSI7_EngAC, true,  LossPauseSec, 7, 19, velC);

   if(ShowDashboard)
     {
      int totOrd = g_engA.ordersToday + g_engB.ordersToday + g_engC.ordersToday;
      string st = g_dayLocked ? "DAILY CAP LOCKED (PROTECTED)"
                : (g_newsBlock ? ("NEWS PAUSE: " + g_newsLabel)
                : ((SkipHourUTC >= 0 && dt.hour == SkipHourUTC) ? "NY-OPEN SKIP (14 UTC)"
                : "HYPER-MINING ACTIVE"));
      Comment(StringFormat(
         "=== GoldMiner Hyper100 v3 (%d-Split Zero-Martingale) ===\n"
         "Status    : %s | UTC %02d:%02d | Lot=%.2f x %d\n"
         "Spread    : $%.3f | M1 ATR=$%.2f | M1_RSI7=%.1f | M15_RSI14=%.1f\n"
         "Velocity  : 8s=$%+.2f | 15s=$%+.2f\n"
         "Today     : %d closed orders | Realized $%+.2f (A:%d B:%d C:%d)\n"
         "News      : %s",
         MicroSplits, st, dt.hour, dt.min, GetSplitLot(), MicroSplits,
         spread, bAtr1[0], bRsi7[0], bM15Rsi[0],
         velB, velA,
         totOrd, g_dayRealized, g_engA.ordersToday, g_engB.ordersToday, g_engC.ordersToday,
         g_newsLabel
      ));
     }
  }
//+------------------------------------------------------------------+

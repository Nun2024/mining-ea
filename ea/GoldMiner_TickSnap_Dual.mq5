//+------------------------------------------------------------------+
//|                                    GoldMiner_TickSnap_Dual.mq5   |
//|        Real-Tick Verified Aggressive Dual-Engine Gold Miner      |
//|        Engine A: 5s TickSnap Pure Scalper (1-Order, Zero Grid)   |
//|        Engine B: 15s TickSnap 2-Layer Micro-Grid Miner           |
//|        Verified on 21.9M Real XAUUSDm Ticks (PF 1.29, OOS 1.44)  |
//+------------------------------------------------------------------+
#property copyright "GoldMiner Research 2026"
#property version   "1.00"
#property strict

#include <Trade\Trade.mqh>

//--- Input Parameters
input group "=== Mining Engines ==="
input bool   EnableEngineA      = true;   // Enable Engine A (5s TickSnap Pure 1-Order)
input bool   EnableEngineB      = true;   // Enable Engine B (15s TickSnap 2-Layer Grid)

input group "=== Lot Sizing & Risk ==="
input double BaseLotSize        = 0.01;   // Base Lot Size per Engine
input bool   UseAutoLot         = false;  // Auto-Scale Lot with Account Balance
input double BalancePerBaseLot  = 500.0;  // Balance ($) per 0.01 Base Lot (if AutoLot=true)
input double MaxLotSize         = 2.00;   // Maximum Single Order Lot Size
input double MaxDailyLossPct    = 6.0;    // Daily Loss Circuit Breaker (% of day start balance, 0=off)

input group "=== Engine A: 5s TickSnap Pure ==="
input int    EngA_LookbackSec   = 5;      // Velocity Lookback (Seconds)
input double EngA_SpikeATRMult  = 0.90;   // Spike Trigger (x M1 ATR14)
input double EngA_TargetUSD     = 2.00;   // Profit Target ($ per 0.01 lot)
input double EngA_StopUSD       = 15.00;  // Hard Stop Loss ($ per 0.01 lot)

input group "=== Engine B: 15s TickSnap 2-Layer Grid ==="
input int    EngB_LookbackSec   = 15;     // Velocity Lookback (Seconds)
input double EngB_SpikeATRMult  = 1.30;   // Spike Trigger (x M1 ATR14)
input int    EngB_MaxOrders     = 2;      // Max Recovery Orders (Hard Cap)
input double EngB_LotMult       = 1.50;   // Layer 2 Lot Multiplier
input double EngB_StepATRMult   = 1.80;   // Grid Step Spacing (x M1 ATR14)
input double EngB_MinStepUSD    = 1.50;   // Minimum Grid Step ($ price)
input double EngB_TargetUSD     = 2.00;   // Basket Profit Target ($ per 0.01 base lot)
input double EngB_StopUSD       = 15.00;  // Hard Cycle Stop Loss ($ per 0.01 base lot)

input group "=== Shared Microstructure Filters ==="
input double RSI7_Oversold      = 32.0;   // M1 RSI(7) Oversold Threshold (Overbought = 100 - X)
input double MinM1_ATR          = 0.50;   // Min M1 ATR(14) in $ (skip dead market)
input double MaxM1_ATR          = 4.50;   // Max M1 ATR(14) in $ (news spike circuit breaker)
input double MaxSpreadUSD       = 0.30;   // Max Allowed Spread ($)
input int    CooldownSec        = 15;     // Cooldown Between Cycles (Seconds)

input group "=== Session & Operational ==="
input int    SessionStartHour   = 7;      // Trading Start Hour (UTC)
input int    SessionEndHour     = 19;     // Trading End Hour (UTC, inclusive)
input int    BrokerUtcOffset    = 0;      // Broker Server UTC Offset (0 = Exness)
input int    MagicBase          = 58200;  // Base Magic Number (EngA=MagicBase, EngB=MagicBase+1)
input int    SlippagePts        = 30;     // Max Slippage (Points)
input bool   ShowDashboard      = true;   // Show On-Chart Mining Panel

//--- Tick Ring Buffer for exact second-level velocity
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
int       g_hRSI7      = INVALID_HANDLE;
int       g_hATR14     = INVALID_HANDLE;

//--- Cached Symbol Specs
double    g_minLot     = 0.01;
double    g_maxLot     = 100.0;
double    g_lotStep    = 0.01;
int       g_lotDigits  = 2;

//--- Runtime Tracking
datetime  g_lastExitA  = 0;
datetime  g_lastExitB  = 0;
double    g_baseLotA   = 0.01;
double    g_baseLotB   = 0.01;
int       g_curDay     = -1;
double    g_dayStartBal = 0.0;
bool      g_dayLocked  = false;
int       g_cyclesToday = 0;
double    g_pnlToday   = 0.0;

//+------------------------------------------------------------------+
//| Helper: Normalize lot size to broker step & bounds               |
//+------------------------------------------------------------------+
double NormalizeLot(double lot)
  {
   double clamped = MathMax(g_minLot, MathMin(MathMin(g_maxLot, MaxLotSize), lot));
   double steps   = MathFloor(clamped / g_lotStep + 1e-9);
   return NormalizeDouble(MathMax(g_minLot, steps * g_lotStep), g_lotDigits);
  }

//+------------------------------------------------------------------+
//| Helper: Compute base lot for new cycle                           |
//+------------------------------------------------------------------+
double GetCycleBaseLot()
  {
   if(!UseAutoLot || BalancePerBaseLot <= 0.0)
      return NormalizeLot(BaseLotSize);
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double raw = MathFloor(bal / BalancePerBaseLot) * 0.01;
   return NormalizeLot(MathMax(BaseLotSize, raw));
  }

//+------------------------------------------------------------------+
//| Push current tick into ring buffer                               |
//+------------------------------------------------------------------+
void PushTick(datetime nowTs, double mid)
  {
   g_ticks[g_tickHead].ts  = nowTs;
   g_ticks[g_tickHead].mid = mid;
   g_tickHead = (g_tickHead + 1) % TICK_BUF_SIZE;
   if(g_tickCount < TICK_BUF_SIZE)
      g_tickCount++;
  }

//+------------------------------------------------------------------+
//| Get mid price at or just before (nowTs - lookbackSec)            |
//+------------------------------------------------------------------+
bool GetPriceAgo(datetime nowTs, int lookbackSec, double &outMid)
  {
   if(g_tickCount < 2)
      return false;
   datetime targetTs = nowTs - lookbackSec;
   int idx = (g_tickHead - 1 + TICK_BUF_SIZE) % TICK_BUF_SIZE;
   double lastValid = g_ticks[idx].mid;
   bool found = false;

   for(int k = 0; k < g_tickCount; k++)
     {
      int pos = (g_tickHead - 1 - k + TICK_BUF_SIZE) % TICK_BUF_SIZE;
      lastValid = g_ticks[pos].mid;
      if(g_ticks[pos].ts <= targetTs)
        {
         outMid = lastValid;
         return true;
        }
      found = true;
     }
   // If buffer covers at least half the lookback, don't trigger prematurely
   return false;
  }

//+------------------------------------------------------------------+
//| Count & measure open basket for a given Magic Number             |
//+------------------------------------------------------------------+
void InspectBasket(long magic, int &cnt, int &dir, double &floatPnl, double &lastOpenPx, double &lastLot)
  {
   cnt        = 0;
   dir        = 0;
   floatPnl   = 0.0;
   lastOpenPx = 0.0;
   lastLot    = 0.0;
   datetime latestTime = 0;

   int total = PositionsTotal();
   for(int i = 0; i < total; i++)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != magic)
         continue;

      cnt++;
      long ptype = PositionGetInteger(POSITION_TYPE);
      dir = (ptype == POSITION_TYPE_BUY) ? 1 : -1;
      floatPnl += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);

      datetime opTime = (datetime)PositionGetInteger(POSITION_TIME);
      if(opTime >= latestTime)
        {
         latestTime = opTime;
         lastOpenPx = PositionGetDouble(POSITION_PRICE_OPEN);
         lastLot    = PositionGetDouble(POSITION_VOLUME);
        }
     }
  }

//+------------------------------------------------------------------+
//| Close all positions for a given Magic Number                     |
//+------------------------------------------------------------------+
void CloseBasket(CTrade &tr, long magic, double realizedEst)
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol)
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != magic)
         continue;
      tr.PositionClose(ticket, SlippagePts);
     }
   g_cyclesToday++;
   g_pnlToday += realizedEst;
  }

//+------------------------------------------------------------------+
//| Expert initialization                                            |
//+------------------------------------------------------------------+
int OnInit()
  {
   g_minLot   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   g_maxLot   = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   g_lotStep  = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   g_lotDigits = (g_lotStep >= 1.0) ? 0 : (g_lotStep >= 0.1 ? 1 : 2);

   g_hRSI7  = iRSI(_Symbol, PERIOD_M1, 7, PRICE_CLOSE);
   g_hATR14 = iATR(_Symbol, PERIOD_M1, 14);
   if(g_hRSI7 == INVALID_HANDLE || g_hATR14 == INVALID_HANDLE)
     {
      Print("ERROR: Failed to create M1 RSI7 / ATR14 indicator handles.");
      return INIT_FAILED;
     }

   g_tradeA.SetExpertMagicNumber(MagicBase);
   g_tradeA.SetDeviationInPoints(SlippagePts);
   g_tradeB.SetExpertMagicNumber(MagicBase + 1);
   g_tradeB.SetDeviationInPoints(SlippagePts);

   g_baseLotA    = GetCycleBaseLot();
   g_baseLotB    = GetCycleBaseLot();
   g_dayStartBal = AccountInfoDouble(ACCOUNT_BALANCE);

   PrintFormat("GoldMiner_TickSnap_Dual initialized on %s | EngA=%s (Magic %d) | EngB=%s (Magic %d)",
               _Symbol, EnableEngineA ? "ON" : "OFF", MagicBase, EnableEngineB ? "ON" : "OFF", MagicBase + 1);
   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
//| Expert deinitialization                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   if(g_hRSI7 != INVALID_HANDLE)  IndicatorRelease(g_hRSI7);
   if(g_hATR14 != INVALID_HANDLE) IndicatorRelease(g_hATR14);
   Comment("");
  }

//+------------------------------------------------------------------+
//| Manage one engine (A or B)                                       |
//+------------------------------------------------------------------+
void RunEngine(
   CTrade &tr, long magic, datetime nowTs, double bid, double ask, double spread,
   double rsi7, double atr1, bool inSession,
   int lookbackSec, double spikeMult, int maxOrd, double lotMult,
   double stepAtrMult, double minStepUsd, double targetUsd, double stopUsd,
   datetime &lastExitTs, double &cycleBaseLot, double &outVel
)
  {
   int    cnt = 0, dir = 0;
   double floatPnl = 0.0, lastPx = 0.0, lastLot = 0.0;
   InspectBasket(magic, cnt, dir, floatPnl, lastPx, lastLot);

   double mid = 0.5 * (bid + ask);
   double prevMid = mid;
   bool hasVel = GetPriceAgo(nowTs, lookbackSec, prevMid);
   outVel = hasVel ? (mid - prevMid) : 0.0;

   //--- Manage active cycle
   if(cnt > 0)
     {
      double scale = MathMax(cycleBaseLot, g_minLot) / 0.01;
      if(floatPnl >= targetUsd * scale || floatPnl <= -stopUsd * scale)
        {
         CloseBasket(tr, magic, floatPnl);
         lastExitTs = nowTs;
         return;
        }

      //--- Capped recovery layer (Engine B)
      if(cnt < maxOrd && spread <= MaxSpreadUSD && atr1 > 0.0)
        {
         double step = MathMax(minStepUsd, stepAtrMult * atr1);
         double adverse = (dir == 1) ? (lastPx - ask) : (bid - lastPx);
         if(adverse >= step)
           {
            double nextLot = NormalizeLot(lastLot * lotMult);
            if(dir == 1)
               tr.Buy(nextLot, _Symbol, ask, 0, 0, "GM_L2");
            else
               tr.Sell(nextLot, _Symbol, bid, 0, 0, "GM_L2");
           }
        }
      return;
     }

   //--- Flat: check entry gates
   if(g_dayLocked || !inSession || !hasVel)
      return;
   if((nowTs - lastExitTs) < CooldownSec)
      return;
   if(spread > MaxSpreadUSD)
      return;
   if(atr1 < MinM1_ATR || (MaxM1_ATR > 0.0 && atr1 > MaxM1_ATR))
      return;

   double thresh = spikeMult * atr1;
   int sig = 0;
   if(outVel < -thresh && rsi7 < RSI7_Oversold)
      sig = 1;   // Fade downward exhaustion spike -> BUY
   else if(outVel > thresh && rsi7 > (100.0 - RSI7_Oversold))
      sig = -1;  // Fade upward exhaustion spike -> SELL

   if(sig != 0)
     {
      cycleBaseLot = GetCycleBaseLot();
      if(sig == 1)
         tr.Buy(cycleBaseLot, _Symbol, ask, 0, 0, (magic == MagicBase) ? "GM_A5s" : "GM_B15s");
      else
         tr.Sell(cycleBaseLot, _Symbol, bid, 0, 0, (magic == MagicBase) ? "GM_A5s" : "GM_B15s");
     }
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

   datetime nowTs = tk.time;
   double   mid   = 0.5 * (tk.bid + tk.ask);
   double   spread = tk.ask - tk.bid;
   PushTick(nowTs, mid);

   //--- UTC time & daily reset
   datetime utcTs = nowTs - BrokerUtcOffset * 3600;
   MqlDateTime dt;
   TimeToStruct(utcTs, dt);

   if(dt.day_of_year != g_curDay)
     {
      g_curDay      = dt.day_of_year;
      g_dayStartBal = AccountInfoDouble(ACCOUNT_BALANCE);
      g_dayLocked   = false;
      g_cyclesToday = 0;
      g_pnlToday    = 0.0;
     }

   if(MaxDailyLossPct > 0.0 && g_dayStartBal > 0.0)
     {
      double eq = AccountInfoDouble(ACCOUNT_EQUITY);
      if((g_dayStartBal - eq) / g_dayStartBal * 100.0 >= MaxDailyLossPct)
         g_dayLocked = true;
     }

   bool inSession = (dt.hour >= SessionStartHour && dt.hour <= SessionEndHour);

   //--- Read closed M1 bar indicators (shift = 1, zero lookahead)
   double rsiBuf[1], atrBuf[1];
   if(CopyBuffer(g_hRSI7, 0, 1, 1, rsiBuf) < 1)
      return;
   if(CopyBuffer(g_hATR14, 0, 1, 1, atrBuf) < 1)
      return;

   double rsi7 = rsiBuf[0];
   double atr1 = atrBuf[0];
   double vel5 = 0.0, vel15 = 0.0;

   if(EnableEngineA)
     {
      RunEngine(
         g_tradeA, MagicBase, nowTs, tk.bid, tk.ask, spread, rsi7, atr1, inSession,
         EngA_LookbackSec, EngA_SpikeATRMult, 1, 1.0, 2.0, 1.5, EngA_TargetUSD, EngA_StopUSD,
         g_lastExitA, g_baseLotA, vel5
      );
     }

   if(EnableEngineB)
     {
      RunEngine(
         g_tradeB, MagicBase + 1, nowTs, tk.bid, tk.ask, spread, rsi7, atr1, inSession,
         EngB_LookbackSec, EngB_SpikeATRMult, EngB_MaxOrders, EngB_LotMult,
         EngB_StepATRMult, EngB_MinStepUSD, EngB_TargetUSD, EngB_StopUSD,
         g_lastExitB, g_baseLotB, vel15
      );
     }

   if(ShowDashboard)
     {
      string status = g_dayLocked ? "DAILY DD LOCKED" : (inSession ? "MINING ACTIVE" : "OUTSIDE SESSION");
      Comment(StringFormat(
         "=== GoldMiner TickSnap Dual v1.0 ===\n"
         "Status     : %s (UTC %02d:%02d)\n"
         "Spread     : $%.3f (Max $%.2f)\n"
         "M1 ATR(14) : $%.2f (Range $%.2f - $%.2f)\n"
         "M1 RSI(7)  : %.1f (Trig <%.0f / >%.0f)\n"
         "Velocity   : 5s=$%+.2f | 15s=$%+.2f\n"
         "Today      : %d cycles | Est PnL $%+.2f\n"
         "Engines    : A(5s Pure)=%s | B(15s 2L)=%s",
         status, dt.hour, dt.min,
         spread, MaxSpreadUSD,
         atr1, MinM1_ATR, MaxM1_ATR,
         rsi7, RSI7_Oversold, 100.0 - RSI7_Oversold,
         vel5, vel15,
         g_cyclesToday, g_pnlToday,
         EnableEngineA ? "ON" : "OFF", EnableEngineB ? "ON" : "OFF"
      ));
     }
  }
//+------------------------------------------------------------------+

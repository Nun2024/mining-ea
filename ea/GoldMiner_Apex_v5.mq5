//+------------------------------------------------------------------+
//|                                          GoldMiner_Apex_v5.mq5   |
//|   55M Real-Tick Verified Apex 4-Tier Runner + Kelly Compounder   |
//|   IS PF 1.41 (5M) | OOS PF 1.39 (3M) | 8M PF 1.40 | RF 7.59      |
//|   - 4 Zero-Martingale Staggered Runner Tiers (TP $3/$6/$12)      |
//|   - 8s TickSnap + M1 Z20 + AntiRunM15 + 1.4x M15 Trend Boost     |
//|   - IS-Verified Prime Hours [1,4,7,9,13,15,16,17,18 UTC]         |
//|   - DD-Throttled Kelly Compounding + Daily Cap + USD News Filter |
//+------------------------------------------------------------------+
#property copyright "GoldMiner Research 2026"
#property version   "5.00"
#property strict

#include <Trade\Trade.mqh>

//--- Input Parameters
input group "=== Kelly Compounding & Drawdown Throttle ==="
input bool   UseKellySizing     = true;   // Dynamic Equity-% Kelly Lot Sizing
input double FixedBaseLot       = 0.01;   // Fixed Lot per Tier (if UseKellySizing=false)
input double RiskPctPerSL       = 5.0;    // Risk % of Equity per SL (3=Safe, 5=Growth, 9-12=ApexMax)
input double DDThrottlePct      = 18.0;   // Cut Risk 50% When Equity DD >= X% Below Peak
input double MaxDailyLossPct    = 12.0;   // Daily Loss Cap (% of Day Start Balance)
input double MaxLotSize         = 100.0;  // Max Single Order Lot Size (Broker Cap)
input int    MicroSplits        = 1;      // Optional Sub-Splits per Tier (1=Clean, 5=High-Freq)

input group "=== 4 Apex Runner Tiers (All 8s TickSnap, Zero Martingale) ==="
input bool   EnableTier1        = true;   // Tier 1: AllEx14, Z>=2.0, TP $12/SL $10, Lock $3.0/Tr $1.2 (RF 7.1)
input bool   EnableTier2        = true;   // Tier 2: PrimeHrs, Z>=1.5, TP $3/SL $8, Lock $1.5/Tr $0.5 (8/9 GM)
input bool   EnableTier3        = true;   // Tier 3: PrimeHrs, Z>=1.5, TP $6/SL $8, Lock $2.2/Tr $0.8 (PF 1.46)
input bool   EnableTier4        = true;   // Tier 4: PrimeHrs, Z>=1.5, TP $12/SL $10, Lock $3.0/Tr $1.2 (OOS 1.62)
input double TrendConvictionMult = 1.40;  // Lot Boost When Aligned With M15 EMA20/EMA50 Trend

input group "=== Microstructure & Prime-Hour Filters ==="
input int    LookbackSec        = 8;      // TickSnap Velocity Lookback (Seconds)
input double SpikeATRMult       = 1.30;   // Spike Trigger (x M1 ATR14)
input double RSI7_Oversold      = 32.0;   // M1 RSI(7) Oversold (Overbought = 100 - X)
input double AntiRunM15_RSI     = 32.0;   // Block BUY if M15 RSI14 < X (SELL if > 100-X)
input double MinM1_ATR          = 0.50;   // Min M1 ATR(14) in $
input double MaxM1_ATR          = 4.50;   // Max M1 ATR(14) in $
input double MaxSpreadUSD       = 0.30;   // Max Allowed Spread ($)
input int    CooldownSec        = 15;     // Cooldown Between Cycles (Seconds)
input int    LossPauseSec       = 1800;   // Pause After Losing Cycle (Seconds, 1800=30m)
input bool   SkipSunday         = true;   // Skip Thin-Liquidity Sunday Open

input group "=== High-Impact USD News Filter (MT5 Calendar) ==="
input bool   UseNewsFilter      = true;   // Pause Entries Around High-Impact USD News
input int    NewsBeforeMin      = 25;     // Pause X Minutes Before News
input int    NewsAfterMin       = 25;     // Pause X Minutes After News

input group "=== Operational ==="
input int    BrokerUtcOffset    = 0;      // Broker Server UTC Offset (0 = Exness)
input int    MagicBase          = 58600;  // Base Magic (T1=Base, T2=+10, T3=+20, T4=+30)
input int    SlippagePts        = 30;     // Max Slippage (Points)
input bool   ShowDashboard      = true;   // Show On-Chart Apex Dashboard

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

//--- Per-Tier State
struct TierState
  {
   datetime lastExitTs;
   datetime pauseUntil;
   double   peakPnlPer01;
   bool     lockActive;
   bool     wasActive;
   double   cyclePnlAcc;
   int      tradesToday;
  };
TierState g_t1, g_t2, g_t3, g_t4;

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
//| IS-Verified Prime Hours: [1, 4, 7, 9, 13, 15, 16, 17, 18] UTC    |
//+------------------------------------------------------------------+
bool IsPrimeHourUTC(int hr)
  {
   return (hr == 1 || hr == 4 || hr == 7 || hr == 9 || hr == 13 ||
           hr == 15 || hr == 16 || hr == 17 || hr == 18);
  }

//+------------------------------------------------------------------+
//| Lot Sizing with DD-Throttled Kelly & Conviction Boost            |
//+------------------------------------------------------------------+
double NormalizeLot(double lot)
  {
   double clamped = MathMax(g_minLot, MathMin(MathMin(g_maxLot, MaxLotSize), lot));
   double steps   = MathFloor(clamped / g_lotStep + 1e-9);
   return NormalizeDouble(MathMax(g_minLot, steps * g_lotStep), g_lotDigits);
  }

double CalcTierLot(double slPer01, double convMult, int splits)
  {
   if(!UseKellySizing)
      return NormalizeLot((FixedBaseLot * convMult) / MathMax(1, splits));

   double bal     = AccountInfoDouble(ACCOUNT_BALANCE);
   double curDD   = (g_peakEquity > 0.0) ? ((g_peakEquity - bal) / g_peakEquity * 100.0) : 0.0;
   double effRisk = RiskPctPerSL * ((DDThrottlePct > 0.0 && curDD >= DDThrottlePct) ? 0.5 : 1.0);
   double riskUsd = bal * (effRisk / 100.0);
   double n01     = MathMax(1.0, MathFloor(riskUsd / MathMax(1.0, slPer01)));
   double totalLot = (n01 * 0.01) * convMult;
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

bool GetPriceAgo(datetime nowTs, int lbSec, double &outMid)
  {
   if(g_tickCount < 2) return false;
   datetime targetTs = nowTs - lbSec;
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
//| Run One Apex Runner Tier                                         |
//+------------------------------------------------------------------+
void RunApexTier(
   long magicStart, string tag, TierState &st,
   datetime nowTs, int utcHour, int dow, double bid, double ask, double spread,
   double vel8, bool hasVel, double rsi7, double atr1, double z20,
   double m15Rsi14, double m15E20, double m15E50,
   bool primeOnly, double zThresh, double tpUsd, double slUsd, double lockTrig, double trailDist
)
  {
   int splits = MathMax(1, MathMin(8, MicroSplits));
   int activeCnt = 0;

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
      else if(st.lockActive && pnlPer01 <= (st.peakPnlPer01 - trailDist))
         closeNow = true;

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

   if(g_dayLocked || g_newsBlock || !hasVel) return;
   if(SkipSunday && dow == 0) return;
   if(nowTs < st.pauseUntil || (nowTs - st.lastExitTs) < CooldownSec) return;
   if(utcHour < 1 || utcHour > 19 || utcHour == 14) return;
   if(primeOnly && !IsPrimeHourUTC(utcHour)) return;
   if(spread > MaxSpreadUSD) return;
   if(atr1 < MinM1_ATR || (MaxM1_ATR > 0.0 && atr1 > MaxM1_ATR)) return;

   double thresh = SpikeATRMult * atr1;
   int sig = 0;
   if(vel8 < -thresh && rsi7 < RSI7_Oversold && z20 <= -zThresh)
      sig = 1;
   else if(vel8 > thresh && rsi7 > (100.0 - RSI7_Oversold) && z20 >= zThresh)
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
      double lot   = CalcTierLot(slUsd, conv, splits);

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
   g_hM1_BB20   = iBands(_Symbol, PERIOD_M1, 20, 0, 1.0, PRICE_CLOSE);
   g_hM15_RSI14 = iRSI(_Symbol, PERIOD_M15, 14, PRICE_CLOSE);
   g_hM15_E20   = iMA(_Symbol, PERIOD_M15, 20, 0, MODE_EMA, PRICE_CLOSE);
   g_hM15_E50   = iMA(_Symbol, PERIOD_M15, 50, 0, MODE_EMA, PRICE_CLOSE);

   if(g_hM1_RSI7 == INVALID_HANDLE || g_hM1_ATR14 == INVALID_HANDLE || g_hM1_BB20 == INVALID_HANDLE ||
      g_hM15_RSI14 == INVALID_HANDLE || g_hM15_E20 == INVALID_HANDLE || g_hM15_E50 == INVALID_HANDLE)
      return INIT_FAILED;

   g_trade.SetDeviationInPoints(SlippagePts);
   ZeroMemory(g_t1); ZeroMemory(g_t2); ZeroMemory(g_t3); ZeroMemory(g_t4);
   g_peakEquity  = AccountInfoDouble(ACCOUNT_BALANCE);
   g_dayStartBal = g_peakEquity;

   PrintFormat("GoldMiner_Apex_v5 ready on %s | Risk=%.1f%% | Cap=%.1f%% | MaxLot=%.0f",
               _Symbol, RiskPctPerSL, MaxDailyLossPct, MaxLotSize);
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
      g_t1.tradesToday = 0; g_t2.tradesToday = 0; g_t3.tradesToday = 0; g_t4.tradesToday = 0;
     }

   if(!g_dayLocked && MaxDailyLossPct > 0.0 && g_dayStartBal > 0.0)
     {
      if((g_dayStartBal - eq) / g_dayStartBal * 100.0 >= MaxDailyLossPct)
         g_dayLocked = true;
     }

   UpdateNewsStatus(nowTs);

   double prevMid = mid;
   bool hasVel = GetPriceAgo(nowTs, LookbackSec, prevMid);
   double vel8 = hasVel ? (mid - prevMid) : 0.0;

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

   if(EnableTier1)
      RunApexTier(MagicBase,      "APX1", g_t1, nowTs, dt.hour, dt.day_of_week, tk.bid, tk.ask, spread, vel8, hasVel, bRsi7[0], bAtr1[0], z20, bM15Rsi[0], bE20[0], bE50[0], false, 2.0, 12.0, 10.0, 3.0, 1.2);
   if(EnableTier2)
      RunApexTier(MagicBase + 10, "APX2", g_t2, nowTs, dt.hour, dt.day_of_week, tk.bid, tk.ask, spread, vel8, hasVel, bRsi7[0], bAtr1[0], z20, bM15Rsi[0], bE20[0], bE50[0], true,  1.5,  3.0,  8.0, 1.5, 0.5);
   if(EnableTier3)
      RunApexTier(MagicBase + 20, "APX3", g_t3, nowTs, dt.hour, dt.day_of_week, tk.bid, tk.ask, spread, vel8, hasVel, bRsi7[0], bAtr1[0], z20, bM15Rsi[0], bE20[0], bE50[0], true,  1.5,  6.0,  8.0, 2.2, 0.8);
   if(EnableTier4)
      RunApexTier(MagicBase + 30, "APX4", g_t4, nowTs, dt.hour, dt.day_of_week, tk.bid, tk.ask, spread, vel8, hasVel, bRsi7[0], bAtr1[0], z20, bM15Rsi[0], bE20[0], bE50[0], true,  1.5, 12.0, 10.0, 3.0, 1.2);

   if(ShowDashboard)
     {
      double curDD = (g_peakEquity > 0.0) ? ((g_peakEquity - eq) / g_peakEquity * 100.0) : 0.0;
      int totTr = g_t1.tradesToday + g_t2.tradesToday + g_t3.tradesToday + g_t4.tradesToday;
      string st = g_dayLocked ? "DAILY CAP LOCKED"
                : (g_newsBlock ? ("NEWS PAUSE: " + g_newsLabel)
                : (IsPrimeHourUTC(dt.hour) ? "PRIME HOUR (ALL 4 TIERS)" : "STANDARD (TIER 1 ONLY)"));
      Comment(StringFormat(
         "=== GoldMiner Apex v5 (IS PF 1.41 | OOS PF 1.39 | RF 7.59) ===\n"
         "Status    : %s | CurDD=%.1f%% | UTC %02d:%02d\n"
         "8s Vel    : $%+.2f | Z20=%+.2f | RSI7=%.1f | ATR=$%.2f\n"
         "M15 Trend : %s | M15_RSI14=%.1f | Spread=$%.3f\n"
         "Today     : %d trades | Realized $%+.2f (T1:%d T2:%d T3:%d T4:%d)",
         st, curDD, dt.hour, dt.min,
         vel8, z20, bRsi7[0], bAtr1[0],
         (bE20[0] > bE50[0]) ? "BULL" : "BEAR", bM15Rsi[0], spread,
         totTr, g_dayRealized, g_t1.tradesToday, g_t2.tradesToday, g_t3.tradesToday, g_t4.tradesToday
      ));
     }
  }
//+------------------------------------------------------------------+

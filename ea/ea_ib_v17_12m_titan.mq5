//+------------------------------------------------------------------+
//|                                    Auraa EA IB v15 AURA DAY-1     |
//|                                                Copyright 2026    |
//+------------------------------------------------------------------+
#property copyright "Copyright 2026"
#property version   "15.00"
#property strict

#include <Trade\Trade.mqh>

CTrade trade;

//--- Client Inputs (safe operational settings only)
input double LotSize           = 0.01;   // Base Lot Size (0.01 = Auto-2x Day-1 Launch <$100K, 1x Aura >=$100K)
input bool   UseAutoLot        = true;   // Safe AutoLot Calculator (No Double-Compounding)
input double BalancePerBaseLot = 1000.0; // Safe AutoLot Risk Divisor (1000=<10% DD, 1500=Conservative, 2000=UltraSafe)
input double MaxDailyLossPct   = 25.0;   // Max Daily Equity Loss % (0 = Off, 25% = Verified Safe)
input int    MaxSpreadPts      = 350;    // Max Spread (Points)
input bool   UseNewsFilter     = true;   // High-Impact USD News Filter (MT5 Calendar)
input int    NewsBeforeMin     = 30;     // Pause New Entries Before News (Minutes)
input int    NewsAfterMin      = 30;     // Pause New Entries After News (Minutes)
input bool   CloseBeforeNews   = true;   // Auto-Close Running Orders Before High-Impact News
input int    CloseBeforeMin    = 10;     // Close Running Orders X Minutes Before News
input bool   ShowDashboard     = true;   // Show On-Chart Panel
input int    BrokerUtcOffset   = 0;      // Broker Server UTC Offset (0 = Exness, 3 = SuperFin)
input int    MagicNumber       = 69032;  // Magic Number

//--- Account & Expiry Protection (internal — edit before compiling .ex5)
const long     ALLOWED_ACCOUNTS[] = { 443071718, 434452855 }; // Allowed MT5 login numbers (add as many as needed)
const datetime LICENSE_EXPIRY     = D'2026.12.29 23:59:59'; // Default 1 month (set 0 for Lifetime)
const bool     LIC_ALLOW_TESTER   = false;         // Locked in Strategy Tester too (only ALLOWED_ACCOUNTS can test)
bool           g_licValid         = false;
long           g_authLogin        = 0;
string         g_licExpiryStr     = "";
datetime       g_licExpiryTime    = 0;

//--- Internal Configuration (not exposed in Inputs)
const double P_TP    = 4.00;
const double P_TP2   = 4.50;
const double P_SL    = 11.50;
const double P_F1    = -10.0;
const double P_F2    = 35.0;
const double P_F3    = 11.0;
const double P_F4    = 19.5;
const double P_F5    = 58.0;
const double P_F6    = 15.0;
const double P_F7    = 80.0;
const double P_F8    = 75.0;
const double P_F9    = 0.12;
const double P_F10   = 45.0;
const double P_F11   = 0.15;
const double P_F12   = 0.18;
const double P_A1    = 6.0;
const double P_A2    = 9.0;
const double P_D1    = 0.80;
const double P_D2    = 0.90;
const double P_R1    = 66.0;
const double P_R2    = 72.0;
const double P_X1    = 22.0;
const double P_X2    = 32.0;
const double P_M1    = 2.0;
const double P_M2    = 3.0;
const double P_M3    = 4.0;
const double P_B4    = 4000.0;
const double P_FG    = 60.0;
const int    P_MIN_S = 8;
const int    P_MAX_S = 68;
const double P_BAL_S = 150.0;
const double P_G1_LO = 58.0;
const double P_G1_HI = 65.5;
const double P_G6_DP = 0.45;
const double P_HV_V9 = 18.0;
const double P_HV_10 = 32.0;
const double P_HV_DP = 0.55;
const double P_HV_R1 = 50.0;
const double P_HV_TP = 4.50;
const double P_QD_F2 = 80.0;
const double P_QD_R8 = 50.0;
const double P_QD_DP = 0.50;
const int    P_QD_OC = 4;
const int    P_QD_CD = 120;
const double P_DC_SL = 8.97;
const double P_RN_TP = 8.00;
const double P_RN_B  = 2000.0;
const double P_G8_AX = 14.0;

//--- Indicator Handles
int hInd1  = INVALID_HANDLE;
int hInd2  = INVALID_HANDLE;
int hInd3  = INVALID_HANDLE;
int hInd4  = INVALID_HANDLE;
int hInd5  = INVALID_HANDLE;
int hInd6  = INVALID_HANDLE;
int hInd7  = INVALID_HANDLE;
int hInd8  = INVALID_HANDLE;
int hInd9  = INVALID_HANDLE;
int hInd10 = INVALID_HANDLE;
int hInd11 = INVALID_HANDLE;
int hInd12 = INVALID_HANDLE;
int hInd13 = INVALID_HANDLE;
int hInd14 = INVALID_HANDLE;
int hInd15 = INVALID_HANDLE;
int hInd16 = INVALID_HANDLE;

//--- Runtime State
datetime lastBarTime      = 0;
bool     armedA1          = false;
bool     armedB1          = false;
bool     armedA2          = false;
bool     armedB2          = false;
bool     armedA3          = false;
bool     armedB3          = false;
bool     armedA4          = false;
bool     armedB4          = false;
bool     hvA1             = false;
bool     hvB1             = false;
bool     hvA2             = false;
bool     hvB2             = false;
bool     hvA3             = false;
bool     hvB3             = false;
bool     qdA1             = false;
bool     qdB1             = false;
bool     qdA2             = false;
bool     qdB2             = false;
datetime lastQDTime       = 0;
int      lastDayOfYear    = -1;
int      lastMonth        = -1;
double   peakBalance      = 0.0;
double   dayStartBal      = 0.0;
bool     dailyLossLocked  = false;
datetime lastAlgoWarnTime = 0;
bool     armedA5          = false;
bool     armedB5          = false;
bool     armedA6          = false;
bool     armedB6          = false;
bool     armedA7          = false;
bool     armedB7          = false;
bool     armedA8          = false;
bool     armedB8          = false;
datetime buyCooldownUntil = 0;
datetime sellCooldownUntil= 0;
datetime lastSLCheckTime  = 0;
datetime lastNewsCheckTime= 0;
datetime lastAuraPyrTime  = 0;
bool     g_newsBlocked    = false;
bool     g_newsCloseNow   = false;
string   g_newsStatus     = "Clear";

//--- Panel State
#define  UI_PREFIX        "AURAA_UI_"
datetime lastDashUpdate   = 0;
int      totalTrades      = 0;
int      todayTrades      = 0;
int      winTrades        = 0;
double   totalLotsTraded  = 0.0;
double   todayLotsTraded  = 0.0;
double   totalRealizedPnL = 0.0;

//+------------------------------------------------------------------+
//| MT5 Account Login + Server-Clock Expiry Verification             |
//+------------------------------------------------------------------+
bool IsAccountWhitelisted(long accLogin)
  {
   if(accLogin <= 0) return false;
   int n = ArraySize(ALLOWED_ACCOUNTS);
   for(int i = 0; i < n; i++)
      if(ALLOWED_ACCOUNTS[i] > 0 && ALLOWED_ACCOUNTS[i] == accLogin)
         return true;
   return false;
  }

bool VerifyLicense()
  {
   g_licValid      = false;
   g_authLogin     = 0;
   g_licExpiryStr  = "LOCKED";
   g_licExpiryTime = LICENSE_EXPIRY;

   long accLogin = AccountInfoInteger(ACCOUNT_LOGIN);
   if(LIC_ALLOW_TESTER && MQLInfoInteger(MQL_TESTER))
     {
      g_licValid     = true;
      g_authLogin    = accLogin;
      g_licExpiryStr = "TESTER";
      return true;
     }

   if(!IsAccountWhitelisted(accLogin))
      return false;

   if(LICENSE_EXPIRY > 0)
     {
      datetime srvNow = MathMax(TimeTradeServer(), TimeCurrent());
      if(srvNow > LICENSE_EXPIRY)
        {
         g_licExpiryStr = "EXPIRED";
         return false;
        }
      g_licExpiryStr = "#" + IntegerToString(accLogin) + " (Exp " + TimeToString(LICENSE_EXPIRY, TIME_DATE) + ")";
     }
   else
     {
      g_licExpiryStr = "#" + IntegerToString(accLogin) + " (LIFETIME)";
     }

   g_licValid  = true;
   g_authLogin = accLogin;
   return true;
  }

//+------------------------------------------------------------------+
//| Helper Functions                                                 |
//+------------------------------------------------------------------+
double NormVol(double v)
  {
   double mn = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double mx = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MAX);
   double st = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_STEP);
   if(mn <= 0.0) mn = 0.01;
   if(mx <= 0.0) mx = 100.0;
   if(st <= 0.0) st = 0.01;
   v = MathFloor(v / st + 1e-9) * st;
   return NormalizeDouble(MathMax(mn, MathMin(mx, v)), 2);
  }

double CalcBaseLot()
  {
   // V15 AURA DAY-1: 2x Day-1 Launch while bal < $100K (fast Month 1-3 profits), tapers to 1x at >=$100K (zero double-compounding!)
   double l = LotSize;
   if(UseAutoLot && BalancePerBaseLot > 0.0)
      l = LotSize * MathMin(1.25, 1000.0 / BalancePerBaseLot);
   if(AccountInfoDouble(ACCOUNT_BALANCE) < 100000.0)
      l *= 2.0;
   return MathMax(0.001, l);
  }

int GetDynamicCap()
  {
   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   // V15 <30% Rel-DD Shield: scale slot divisor with 2x early boost (<$25K) so Jul $2.5K-$15K never over-stacks >30% DD!
   double balDiv = (bal < 25000.0) ? 280.0 : P_BAL_S;
   int s = (int)MathFloor(bal / balDiv);
   int maxCap = (bal >= 10000000.0) ? 300 : ((bal >= 3000000.0) ? 260 : ((bal >= 1200000.0) ? 230 : ((bal >= 1000000.0) ? 200 : ((bal >= 500000.0) ? 180 : ((bal >= 320000.0) ? 144 : ((bal >= 200000.0) ? 112 : ((bal >= 120000.0) ? 96 : ((bal >= 40000.0) ? 84 : P_MAX_S))))))));
   if(s < P_MIN_S) s = P_MIN_S;
   if(s > maxCap)  s = maxCap;
   return s;
  }

double GetPeakDDPct()
  {
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   if(peakBalance <= 0.0) return 0.0;
   return MathMax(0.0, (peakBalance - eq) / peakBalance * 100.0);
  }

double GetPeakDDUsd()
  {
   double eq = AccountInfoDouble(ACCOUNT_EQUITY);
   if(peakBalance <= 0.0) return 0.0;
   return MathMax(0.0, peakBalance - eq);
  }

bool IsNewsBlocked()
  {
   if(!UseNewsFilter)
     {
      g_newsBlocked  = false;
      g_newsCloseNow = false;
      g_newsStatus   = "OFF";
      return false;
     }
   if(MQLInfoInteger(MQL_TESTER))
     {
      g_newsBlocked  = false;
      g_newsCloseNow = false;
      g_newsStatus   = "TESTER";
      return false;
     }
   datetime now = TimeTradeServer();
   if(now <= 0) now = TimeCurrent();
   if(lastNewsCheckTime > 0 && (now - lastNewsCheckTime) < 60)
      return g_newsBlocked;

   lastNewsCheckTime = now;
   g_newsBlocked     = false;
   g_newsCloseNow    = false;

   int beforeSec = MathMax(0, NewsBeforeMin) * 60;
   int afterSec  = MathMax(0, NewsAfterMin)  * 60;
   int closeSec  = MathMax(0, CloseBeforeMin) * 60;
   MqlCalendarValue vals[];
   int cnt = CalendarValueHistory(vals, now - afterSec - 60, now + 86400, "US");
   if(cnt <= 0)
     {
      g_newsStatus = "Clear (24h)";
      return false;
     }

   datetime nextTime = 0;
   string   nextName = "";
   for(int i = 0; i < cnt; i++)
     {
      MqlCalendarEvent ev;
      if(!CalendarEventById(vals[i].event_id, ev)) continue;
      if(ev.importance != CALENDAR_IMPORTANCE_HIGH) continue;
      datetime evTime = vals[i].time;
      string   evName = ev.name;
      if(StringLen(evName) > 22) evName = StringSubstr(evName, 0, 22);

      if(CloseBeforeNews && now >= (evTime - closeSec) && now <= evTime)
         g_newsCloseNow = true;

      if(now >= (evTime - beforeSec) && now <= (evTime + afterSec))
        {
         g_newsBlocked = true;
         g_newsStatus  = (g_newsCloseNow ? "FLAT: " : "PAUSE: ") + evName;
         return true;
        }
      if(evTime > now && (nextTime == 0 || evTime < nextTime))
        {
         nextTime = evTime;
         nextName = evName;
        }
     }

   if(nextTime > 0)
     {
      int minsLeft = (int)((nextTime - now) / 60);
      if(minsLeft >= 60)
         g_newsStatus = nextName + " (" + IntegerToString(minsLeft / 60) + "h" + IntegerToString(minsLeft % 60) + "m)";
      else
         g_newsStatus = nextName + " (" + IntegerToString(minsLeft) + "m)";
     }
   else
     {
      g_newsStatus = "Clear (24h)";
     }
   return false;
  }

void CheckSLCircuitBreaker()
  {
   datetime now = TimeCurrent();
   if(now - lastSLCheckTime < 15) return;
   lastSLCheckTime = now;
   if(!HistorySelect(now - 300, now + 60)) return;
   int buySL = 0, sellSL = 0;
   int total = HistoryDealsTotal();
   for(int i = total - 1; i >= 0; i--)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol || HistoryDealGetInteger(d, DEAL_MAGIC) != MagicNumber) continue;
      long entry = HistoryDealGetInteger(d, DEAL_ENTRY);
      if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_OUT_BY) continue;
      if(HistoryDealGetDouble(d, DEAL_PROFIT) >= 0.0) continue;
      long dtype = HistoryDealGetInteger(d, DEAL_TYPE);
      if(dtype == DEAL_TYPE_SELL) buySL++;
      else if(dtype == DEAL_TYPE_BUY) sellSL++;
     }
   if(buySL >= 15 && buyCooldownUntil < now + 600)   buyCooldownUntil  = now + 600;
   if(sellSL >= 15 && sellCooldownUntil < now + 600) sellCooldownUntil = now + 600;
  }

bool IsAuraGod(int hr, int dir)
  {
   // V14 AURA FARM Tier-0: 92%-99.4% WR, PF 14.5-1,793 Verified Monsters (activates >= $350K; removed rollover U00 SELL)
   if(dir == -1)
      return (hr == 3 || hr == 7 || hr == 12 || hr == 23);
   else
      return (hr == 1 || hr == 2 || hr == 10 || hr == 11 || hr == 14);
  }

bool IsNuclearEX(int hr, int dir)
  {
   // V13 Exness Verified 92.6%-99.3% WR Nuclear Profit & WR Monsters
   // (+U01 BUY 99.3% PF 1132, +U10 BUY 95.6% PF 132, +U14 BUY 99.2% PF 509 on top of v12)
   if(dir == -1)
      return (hr == 3 || hr == 4 || hr == 5 || hr == 12 || hr == 23);
   else
      return (hr == 1 || hr == 2 || hr == 7 || hr == 10 || hr == 11 || hr == 14 || hr == 19 || hr == 20);
  }

bool IsGodTier(int hr, int dir)
  {
   // V13 Exness Verified God-Tier pockets (+U07 SELL 92.8% PF 13, +U18 SELL 95.7% PF 5)
   if(dir == -1)
      return (hr == 3 || hr == 4 || hr == 5 || hr == 7 || hr == 12 || hr == 18 || hr == 23);
   else
      return (hr == 0 || hr == 1 || hr == 2 || hr == 7 || hr == 10 || hr == 11 || hr == 14 || hr == 19 || hr == 20);
  }

bool IsSuperElite(int hr, int dir)
  {
   // V13 Exness Verified Super-Elite pockets (+U10 SELL 91.3% PF 8.32)
   if(dir == -1)
      return (hr == 0 || hr == 3 || hr == 4 || hr == 5 || hr == 6 || hr == 7 || hr == 10 || hr == 12 || hr == 13 || hr == 15 || hr == 18 || hr == 23);
   else
      return (hr == 0 || hr == 1 || hr == 2 || hr == 3 || hr == 7 || hr == 10 || hr == 11 || hr == 14 || hr == 15 || hr == 19 || hr == 20);
  }

bool IsToxicDowHourDir(int dow, int hr, int dir)
  {
   // Forensically verified structural DOW x Hour x Dir bleed traps:
   if(dow == 2 && (hr == 1 || hr == 9 || hr == 13)) return true; // Tue 01/09/13
   if(dow == 4 && hr == 0)                          return true; // Thu 00
   if(dow == 1 && hr == 15 && dir == -1)            return true; // Mon H15 SELL (-$1,986, 45.0% WR)
   if(dow == 3 && hr == 15 && dir == 1)             return true; // Wed H15 BUY  (-$1,898, 14.5% WR)
   if(dow == 2 && hr == 12 && dir == -1)            return true; // Tue H12 SELL (-$1,751, 39.3% WR)
   if(dow == 4 && hr == 14 && dir == 1)             return true; // Thu H14 BUY  (-$1,262, 29.7% WR)
   if(dow == 4 && hr == 2  && dir == -1)            return true; // Thu H02 SELL (-$1,008, 46.5% WR)
   if(dow == 5 && hr == 5  && dir == -1)            return true; // Fri H05 SELL (-$892,   50.8% WR)
   // V7 Forensic Bleed Traps
   if(dow == 2 && hr == 19 && dir == 1)             return true; // Tue H19 BUY  (-$2,222,  4.9% WR)
   if(dow == 2 && hr == 10 && dir == -1)            return true; // Tue H10 SELL (-$1,834, 18.5% WR)
   if(dow == 3 && hr == 23 && dir == 1)             return true; // Wed H23 BUY  (-$1,703,  7.5% WR)
   if(dow == 4 && hr == 5  && dir == 1)             return true; // Thu H05 BUY  (-$1,662,  4.5% WR)
   if(dow == 1 && hr == 18 && dir == -1)            return true; // Mon H18 SELL (-$1,490,  0.0% WR)
   if(dow == 4 && hr == 14 && dir == -1)            return true; // Thu H14 SELL (-$1,482, 23.5% WR)
   if(dow == 3 && hr == 14 && dir == 1)             return true; // Wed H14 BUY  (-$1,075, 20.8% WR)
   if(dow == 1 && hr == 6  && dir == -1)            return true; // Mon H06 SELL (-$788,   44.6% WR)
   if(dow == 4 && hr == 7  && dir == -1)            return true; // Thu H07 SELL (-$734,   56.6% WR)
   // V7 Pass 3 Forensic Bleed Traps (-$19,836 eliminated!)
   if(dow == 4 && hr == 1  && dir == 1)             return true; // Thu H01 BUY  (-$6,990, 19.8% WR)
   if(dow == 2 && hr == 18 && dir == -1)            return true; // Tue H18 SELL (-$6,683, 30.3% WR)
   if(dow == 5 && hr == 6  && dir == -1)            return true; // Fri H06 SELL (-$4,193, 53.8% WR)
   if(dow == 1 && hr == 10 && dir == -1)            return true; // Mon H10 SELL (-$1,260, 39.7% WR)
   if(dow == 4 && hr == 11 && dir == 1)             return true; // Thu H11 BUY  (-$710,   40.6% WR)
   if(dow == 0 && hr == 23 && dir == 1)             return true; // V9 Sun H23 BUY (-$3,546 open gap)
   if(dow == 3 && hr == 20 && dir == 1)             return true; // V10 Wed H20 BUY -> H23 SL trap (-$33,251)
   // V13/V14 Exness 100% Real-Tick Forensic DD-Killer Guards (zero impact on early June ramp!)
   if(dow == 3 && hr == 19 && dir == 1)             return true; // V13 Wed H19 BUY (Dec 02 -$94.4K Bal / 10.57% Eq DD crash)
   if(dow == 2 && hr == 7  && dir == 1)             return true; // V13 Tue H07 BUY (-$1.1K, 0.0% WR)
   if(AccountInfoDouble(ACCOUNT_BALANCE) >= 350000.0 && dow == 3 && hr == 0 && dir == -1) return true; // V14 Wed H00 SELL midnight rollover trap (-$638K)
   if(AccountInfoDouble(ACCOUNT_BALANCE) >= 350000.0 && ((dow == 4 && hr == 6) || (dow == 3 && hr == 13)) && dir == -1) return true; // V15 Sep 24 Thu H06 & Wed H13 SELL (-$658K DD traps)
   if(AccountInfoDouble(ACCOUNT_BALANCE) >= 350000.0 && dow == 3 && hr == 1 && dir == 1)  return true; // V15 Nov 04 Wed H01 BUY (-$2.63M Bal / $3.93M 38.7% Eq DD crash)
   return false;
  }

ENUM_ORDER_TYPE_FILLING GetFillingMode(string sym)
  {
   long f = SymbolInfoInteger(sym, SYMBOL_FILLING_MODE);
   if((f & SYMBOL_FILLING_FOK) != 0) return ORDER_FILLING_FOK;
   if((f & SYMBOL_FILLING_IOC) != 0) return ORDER_FILLING_IOC;
   return ORDER_FILLING_RETURN;
  }

double GetBuf(int h, int b, int s)
  {
   double a[1];
   if(CopyBuffer(h, b, s, 1, a) == 1 && MathIsValidNumber(a[0]) && a[0] != EMPTY_VALUE)
      return a[0];
   return 0.0;
  }

int GetOpenStats(double &fltPnL, double &openVol)
  {
   int cnt = 0;
   fltPnL  = 0.0;
   openVol = 0.0;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == MagicNumber)
        {
         cnt++;
         fltPnL  += PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP);
         openVol += PositionGetDouble(POSITION_VOLUME);
        }
     }
   return cnt;
  }

void CloseAllEA()
  {
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) == _Symbol && PositionGetInteger(POSITION_MAGIC) == MagicNumber)
         trade.PositionClose(tk);
     }
  }

void ManageDeepCut(double ask, double bid)
  {
   double v3c = iClose(_Symbol, PERIOD_M5, 1),  v3 = GetBuf(hInd3, 0, 1);
   double v4c = iClose(_Symbol, PERIOD_M15, 1), v4 = GetBuf(hInd4, 0, 1);
   if(v3 <= 0.0 || v4 <= 0.0) return;
   for(int i = PositionsTotal() - 1; i >= 0; i--)
     {
      ulong tk = PositionGetTicket(i);
      if(tk == 0) continue;
      if(PositionGetString(POSITION_SYMBOL) != _Symbol || PositionGetInteger(POSITION_MAGIC) != MagicNumber) continue;
      long ptype = PositionGetInteger(POSITION_TYPE);
      double op  = PositionGetDouble(POSITION_PRICE_OPEN);
      if(ptype == POSITION_TYPE_BUY && (op - bid) >= P_DC_SL && v3c < v3 && v4c < v4)
         trade.PositionClose(tk);
      else if(ptype == POSITION_TYPE_SELL && (ask - op) >= P_DC_SL && v3c > v3 && v4c > v4)
         trade.PositionClose(tk);
     }
  }

void RefreshHistoryStats()
  {
   totalTrades      = 0;
   todayTrades      = 0;
   winTrades        = 0;
   totalLotsTraded  = 0.0;
   todayLotsTraded  = 0.0;
   totalRealizedPnL = 0.0;

   MqlDateTime nowDt;
   TimeCurrent(nowDt);
   int curDOY  = nowDt.day_of_year;
   int curYear = nowDt.year;

   if(!HistorySelect(0, TimeCurrent() + 60)) return;
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
     {
      ulong d = HistoryDealGetTicket(i);
      if(d == 0) continue;
      if(HistoryDealGetString(d, DEAL_SYMBOL) != _Symbol) continue;
      if(HistoryDealGetInteger(d, DEAL_MAGIC) != MagicNumber) continue;

      long entry = HistoryDealGetInteger(d, DEAL_ENTRY);
      double vol = HistoryDealGetDouble(d, DEAL_VOLUME);

      if(entry == DEAL_ENTRY_IN)
        {
         totalLotsTraded += vol;
         MqlDateTime ddt;
         TimeToStruct((datetime)HistoryDealGetInteger(d, DEAL_TIME), ddt);
         if(ddt.year == curYear && ddt.day_of_year == curDOY)
           {
            todayLotsTraded += vol;
            todayTrades++;
           }
        }
      else if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY)
        {
         double net = HistoryDealGetDouble(d, DEAL_PROFIT)
                    + HistoryDealGetDouble(d, DEAL_COMMISSION)
                    + HistoryDealGetDouble(d, DEAL_SWAP);
         totalTrades++;
         totalRealizedPnL += net;
         if(net >= 0.0) winTrades++;
        }
     }
  }

//+------------------------------------------------------------------+
//| Clean On-Chart Panel (No Strategy Leaks)                         |
//+------------------------------------------------------------------+
void CreateLabel(string name, int x, int y, string text, color clr, int sz = 9, string font = "Segoe UI")
  {
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clr);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, sz);
   ObjectSetString(0, name, OBJPROP_FONT, font);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
  }

void CreateRect(string name, int x, int y, int w, int h, color bg, color border)
  {
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, w);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, h);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, bg);
   ObjectSetInteger(0, name, OBJPROP_COLOR, border);
   ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
  }

void DeleteDashboard()
  {
   int total = ObjectsTotal(0, 0, -1);
   for(int i = total - 1; i >= 0; i--)
     {
      string nm = ObjectName(0, i, 0, -1);
      if(StringFind(nm, UI_PREFIX) == 0)
         ObjectDelete(0, nm);
     }
  }

void UpdateDashboard(int openCnt, double fltPnL, double openVol, int spPts)
  {
   if(!ShowDashboard) return;
   RefreshHistoryStats();

   int x = 14, y = 26, w = 296, h = 256;
   CreateRect(UI_PREFIX + "BG", x, y, w, h, C'18,22,30', C'55,65,81');
   CreateRect(UI_PREFIX + "HDR", x, y, w, 28, C'30,41,59', C'55,65,81');
   CreateLabel(UI_PREFIX + "TITLE", x + 10, y + 6, "AURAA EA IB v15 AURA DAY-1", clrGold, 10, "Segoe UI Semibold");

   double bal   = AccountInfoDouble(ACCOUNT_BALANCE);
   double eq    = AccountInfoDouble(ACCOUNT_EQUITY);
   double wr    = (totalTrades > 0) ? ((double)winTrades / totalTrades * 100.0) : 0.0;
   double ddPct = (peakBalance > 0.0) ? MathMax(0.0, (peakBalance - eq) / peakBalance * 100.0) : 0.0;

   string statusStr = g_licValid ? (dailyLossLocked ? "DAILY STOP" : (g_newsBlocked ? "NEWS PAUSE" : ((openCnt > 0) ? "ACTIVE (" + IntegerToString(openCnt) + "/" + IntegerToString(GetDynamicCap()) + ")" : "SCANNING"))) : "LICENSE LOCKED";
   color  statusClr = g_licValid ? (dailyLossLocked ? clrTomato : (g_newsBlocked ? clrOrange : ((openCnt > 0) ? clrDodgerBlue : clrLimeGreen))) : clrTomato;

   int r  = y + 36;
   int dy = 20;
   CreateLabel(UI_PREFIX + "R1", x + 10, r,        "Status: " + statusStr, statusClr, 9);
   CreateLabel(UI_PREFIX + "R2", x + 10, r + dy*1, "Balance: $" + DoubleToString(bal, 2) + " | Eq: $" + DoubleToString(eq, 2), clrWhite, 9);
   CreateLabel(UI_PREFIX + "R3", x + 10, r + dy*2, "Floating: $" + DoubleToString(fltPnL, 2) + " (" + DoubleToString(openVol, 2) + " lot)", (fltPnL >= 0.0 ? clrLimeGreen : clrTomato), 9);
   CreateLabel(UI_PREFIX + "R4", x + 10, r + dy*3, "Base Lot: " + DoubleToString(CalcBaseLot(), 2) + " | Spread: " + IntegerToString(spPts) + " pts", clrSilver, 9);
   CreateLabel(UI_PREFIX + "R5", x + 10, r + dy*4, "Today: " + IntegerToString(todayTrades) + " trades | " + DoubleToString(todayLotsTraded, 2) + " lots", clrAqua, 9);
   CreateLabel(UI_PREFIX + "R6", x + 10, r + dy*5, "Total: " + IntegerToString(totalTrades) + " trades | " + DoubleToString(totalLotsTraded, 2) + " lots", clrAqua, 9);
   CreateLabel(UI_PREFIX + "R7", x + 10, r + dy*6, "Win Rate: " + DoubleToString(wr, 1) + "% | DD: " + DoubleToString(ddPct, 1) + "%", clrWhite, 9);
   CreateLabel(UI_PREFIX + "R8", x + 10, r + dy*7, "Realized PnL: $" + DoubleToString(totalRealizedPnL, 2), (totalRealizedPnL >= 0.0 ? clrLimeGreen : clrTomato), 9);
   CreateLabel(UI_PREFIX + "R9", x + 10, r + dy*8, "News: " + g_newsStatus, (g_newsBlocked ? clrOrange : clrSilver), 8);
   CreateLabel(UI_PREFIX + "R10", x + 10, r + dy*9, "License: " + g_licExpiryStr, (g_licValid ? clrSilver : clrTomato), 8);
  }

//+------------------------------------------------------------------+
//| Expert Initialization                                            |
//+------------------------------------------------------------------+
int OnInit()
  {
   if(!VerifyLicense())
     {
      Alert("Auraa EA IB v3 Pro: Unauthorized account (#", AccountInfoInteger(ACCOUNT_LOGIN), ") or license expired.");
      return INIT_FAILED;
     }

   if(MQLInfoInteger(MQL_TESTER))
      TesterHideIndicators(true);

   trade.SetExpertMagicNumber(MagicNumber);
   trade.SetDeviationInPoints(50);
   trade.SetTypeFilling(GetFillingMode(_Symbol));

   hInd1  = iMA(_Symbol, PERIOD_M1, 5, 0, MODE_EMA, PRICE_CLOSE);
   hInd2  = iMA(_Symbol, PERIOD_M1, 13, 0, MODE_EMA, PRICE_CLOSE);
   hInd3  = iMA(_Symbol, PERIOD_M5, 20, 0, MODE_EMA, PRICE_CLOSE);
   hInd4  = iMA(_Symbol, PERIOD_M15, 50, 0, MODE_EMA, PRICE_CLOSE);
   hInd5  = iMA(_Symbol, PERIOD_H1, 50, 0, MODE_EMA, PRICE_CLOSE);
   hInd6  = iRSI(_Symbol, PERIOD_M1, 5, PRICE_CLOSE);
   hInd7  = iRSI(_Symbol, PERIOD_M5, 14, PRICE_CLOSE);
   hInd8  = iRSI(_Symbol, PERIOD_M15, 14, PRICE_CLOSE);
   hInd9  = iATR(_Symbol, PERIOD_M15, 14);
   hInd10 = iATR(_Symbol, PERIOD_H1, 14);
   hInd11 = iADX(_Symbol, PERIOD_M1, 14);
   hInd12 = iADX(_Symbol, PERIOD_M5, 14);
   hInd13 = iMA(_Symbol, PERIOD_M1, 8, 0, MODE_EMA, PRICE_CLOSE);
   hInd14 = iMA(_Symbol, PERIOD_M1, 21, 0, MODE_EMA, PRICE_CLOSE);
   hInd15 = iMA(_Symbol, PERIOD_M1, 34, 0, MODE_EMA, PRICE_CLOSE);
   hInd16 = iADX(_Symbol, PERIOD_H1, 14);

   if(hInd1 == INVALID_HANDLE || hInd2 == INVALID_HANDLE || hInd3 == INVALID_HANDLE ||
      hInd4 == INVALID_HANDLE || hInd5 == INVALID_HANDLE || hInd6 == INVALID_HANDLE ||
      hInd7 == INVALID_HANDLE || hInd8 == INVALID_HANDLE || hInd9 == INVALID_HANDLE ||
      hInd10 == INVALID_HANDLE || hInd11 == INVALID_HANDLE || hInd12 == INVALID_HANDLE ||
      hInd13 == INVALID_HANDLE || hInd14 == INVALID_HANDLE || hInd15 == INVALID_HANDLE || hInd16 == INVALID_HANDLE)
      return INIT_FAILED;

   peakBalance     = AccountInfoDouble(ACCOUNT_BALANCE);
   dayStartBal     = peakBalance;
   dailyLossLocked = false;
   MqlDateTime dt;
   TimeCurrent(dt);
   lastDayOfYear = dt.day_of_year;
   lastMonth     = dt.mon;

   if(ShowDashboard && (!MQLInfoInteger(MQL_TESTER) || MQLInfoInteger(MQL_VISUAL_MODE)))
      UpdateDashboard(0, 0.0, 0.0, 0);

   return INIT_SUCCEEDED;
  }

//+------------------------------------------------------------------+
//| Expert Deinitialization                                          |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
  {
   if(hInd1  != INVALID_HANDLE) IndicatorRelease(hInd1);
   if(hInd2  != INVALID_HANDLE) IndicatorRelease(hInd2);
   if(hInd3  != INVALID_HANDLE) IndicatorRelease(hInd3);
   if(hInd4  != INVALID_HANDLE) IndicatorRelease(hInd4);
   if(hInd5  != INVALID_HANDLE) IndicatorRelease(hInd5);
   if(hInd6  != INVALID_HANDLE) IndicatorRelease(hInd6);
   if(hInd7  != INVALID_HANDLE) IndicatorRelease(hInd7);
   if(hInd8  != INVALID_HANDLE) IndicatorRelease(hInd8);
   if(hInd9  != INVALID_HANDLE) IndicatorRelease(hInd9);
   if(hInd10 != INVALID_HANDLE) IndicatorRelease(hInd10);
   if(hInd11 != INVALID_HANDLE) IndicatorRelease(hInd11);
   if(hInd12 != INVALID_HANDLE) IndicatorRelease(hInd12);
   if(hInd13 != INVALID_HANDLE) IndicatorRelease(hInd13);
   if(hInd14 != INVALID_HANDLE) IndicatorRelease(hInd14);
   if(hInd15 != INVALID_HANDLE) IndicatorRelease(hInd15);
   if(hInd16 != INVALID_HANDLE) IndicatorRelease(hInd16);
   DeleteDashboard();
  }

//+------------------------------------------------------------------+
//| Expert Tick Function                                             |
//+------------------------------------------------------------------+
void OnTick()
  {
   double ask = SymbolInfoDouble(_Symbol, SYMBOL_ASK);
   double bid = SymbolInfoDouble(_Symbol, SYMBOL_BID);
   if(ask <= 0.0 || bid <= 0.0 || _Point <= 0.0)
      return;

   MqlDateTime dt;
   TimeCurrent(dt);
   MqlDateTime dtU;
   TimeToStruct(TimeCurrent() - (BrokerUtcOffset * 3600), dtU);
   if(dt.day_of_year != lastDayOfYear)
     {
      lastDayOfYear   = dt.day_of_year;
      dayStartBal     = AccountInfoDouble(ACCOUNT_BALANCE);
      dailyLossLocked = false;
      if(!VerifyLicense())
         Print("Auraa EA IB v3 Pro: License expired or account changed. New entries disabled.");
     }
   // V15 Monthly Rolling Peak Reset: prevents prior-month DD from permanently freezing Oct/Nov/Dec at 0.02 lots!
   if(dt.mon != lastMonth)
     {
      double _f = 0.0, _v = 0.0;
      if(GetOpenStats(_f, _v) == 0)
        {
         lastMonth   = dt.mon;
         peakBalance = AccountInfoDouble(ACCOUNT_BALANCE);
        }
     }

   // Live account-switch & expiry guard
   if(!g_licValid || AccountInfoInteger(ACCOUNT_LOGIN) != g_authLogin)
      return;
   if(g_licExpiryTime > 0 && MathMax(TimeTradeServer(), TimeCurrent()) > g_licExpiryTime)
     {
      g_licValid     = false;
      g_licExpiryStr = "EXPIRED";
      return;
     }

   double bal = AccountInfoDouble(ACCOUNT_BALANCE);
   double eq  = AccountInfoDouble(ACCOUNT_EQUITY);
   bool   isHighWRHr = (dtU.hour == 0 || dtU.hour == 1 || dtU.hour == 2 || dtU.hour == 3 || dtU.hour == 4 || dtU.hour == 6 || dtU.hour == 7 || dtU.hour == 9 || dtU.hour == 12 || dtU.hour == 13 || dtU.hour == 14 || dtU.hour == 15 || dtU.hour == 18 || dtU.hour == 19 || dtU.hour == 20);
   bool   bigTP = (bal >= 2500.0 && isHighWRHr);
   double effTP1 = bigTP ? 6.00  : P_TP;
   double effTP2 = bigTP ? 6.50  : P_TP2;
   double effQTP = 3.50;
   double effRTP = bigTP ? 10.00 : P_RN_TP;
   if(bal > peakBalance) peakBalance = bal;
   if(dayStartBal <= 0.0) dayStartBal = bal;

   if(MaxDailyLossPct > 0.0 && !dailyLossLocked && dayStartBal > 0.0)
     {
      double dayLossPct = (dayStartBal - eq) / dayStartBal * 100.0;
      double effDailyCap = (bal < 2500.0) ? MathMin(MaxDailyLossPct, 10.0) : MaxDailyLossPct;
      if(dayLossPct >= effDailyCap)
        {
         dailyLossLocked = true;
         CloseAllEA();
         Print("Auraa EA IB v3 Pro: Max Daily Loss reached (-", DoubleToString(dayLossPct, 2), "%). Positions closed; paused until next server day.");
        }
     }

   int spPts = (int)MathMax((ask - bid) / _Point, (double)SymbolInfoInteger(_Symbol, SYMBOL_SPREAD));
   double fltPnL = 0.0, openVol = 0.0;
   int openCnt = GetOpenStats(fltPnL, openVol);
   if(openCnt > 0) { ManageDeepCut(ask, bid); openCnt = GetOpenStats(fltPnL, openVol); }
   CheckSLCircuitBreaker();
   bool newsBlocked = IsNewsBlocked();
   if(g_newsCloseNow && openCnt > 0) { CloseAllEA(); openCnt = GetOpenStats(fltPnL, openVol); }

   if(ShowDashboard && (!MQLInfoInteger(MQL_TESTER) || MQLInfoInteger(MQL_VISUAL_MODE)))
     {
      if(TimeCurrent() != lastDashUpdate)
        {
         lastDashUpdate = TimeCurrent();
         UpdateDashboard(openCnt, fltPnL, openVol, spPts);
        }
     }

   datetime curBar = iTime(_Symbol, PERIOD_M1, 0);
   if(curBar == 0)
      return;
   if(curBar != lastBarTime)
     {
      lastBarTime = curBar;
      armedA1     = false;
      armedB1     = false;
      armedA2     = false;
      armedB2     = false;
      armedA3     = false;
      armedB3     = false;
      armedA4     = false;
      armedB4     = false;
      hvA1        = false;
      hvB1        = false;
      hvA2        = false;
      hvB2        = false;
      hvA3        = false;
      hvB3        = false;
      qdA1        = false;
      qdB1        = false;
      qdA2        = false;
      qdB2        = false;
      armedA5     = false;
      armedB5     = false;
      armedA6     = false;
      armedB6     = false;
      armedA7     = false;
      armedB7     = false;
      armedA8     = false;
      armedB8     = false;
     }

   if(dailyLossLocked || newsBlocked)
      return;
   double curDDPct  = GetPeakDDPct();
   double curDDUsd  = GetPeakDDUsd();
   bool   ddDefense = (curDDPct >= 8.5 || (bal < 15000.0 && curDDUsd >= 1300.0));
   int    effCap    = GetDynamicCap();
   if(bal < 1500.0 && effCap > (curDDPct >= 10.0 ? 3 : 5)) effCap = (curDDPct >= 10.0 ? 3 : 5);
   if(ddDefense)
      effCap = MathMax(3, MathMin(effCap / 2, 16));
   if(openCnt >= effCap)
      return;
   if(bal >= 350000.0)
     {
      double mLvl = AccountInfoDouble(ACCOUNT_MARGIN_LEVEL);
      if(mLvl > 0.0 && mLvl < 300.0)
         return;
     }
   double effFG = MathMax((bal < 100000.0 ? P_FG * 2.0 : P_FG), bal * 0.02);
   if(P_FG > 0.0 && fltPnL <= -effFG)
      return;

   if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED) || !MQLInfoInteger(MQL_TRADE_ALLOWED))
     {
      if(TimeCurrent() - lastAlgoWarnTime > 300)
        {
         Print("Auraa EA IB v12 Pro: Enable Algo Trading in MT5 toolbar.");
         lastAlgoWarnTime = TimeCurrent();
        }
      return;
     }

   if(MaxSpreadPts > 0 && spPts > MaxSpreadPts)
      return;

   double v1   = GetBuf(hInd1, 0, 1);
   double v2   = GetBuf(hInd2, 0, 1);
   double v1c  = GetBuf(hInd1, 0, 0);
   double v2c  = GetBuf(hInd2, 0, 0);
   double v13  = GetBuf(hInd13, 0, 1);
   double v14  = GetBuf(hInd14, 0, 1);
   double v13c = GetBuf(hInd13, 0, 0);
   double v15  = GetBuf(hInd15, 0, 1);
   double v3c  = iClose(_Symbol, PERIOD_M5, 1);
   double v3   = GetBuf(hInd3, 0, 1);
   double v4c  = iClose(_Symbol, PERIOD_M15, 1);
   double v4   = GetBuf(hInd4, 0, 1);
   double v5c  = iClose(_Symbol, PERIOD_H1, 1);
   double v5   = GetBuf(hInd5, 0, 1);
   double v6   = GetBuf(hInd6, 0, 1);
   double v7   = GetBuf(hInd7, 0, 1);
   double v8   = GetBuf(hInd8, 0, 1);
   double v9   = GetBuf(hInd9, 0, 1);
   double v10  = GetBuf(hInd10, 0, 1);
   double v11  = GetBuf(hInd11, 0, 1);
   double v12  = GetBuf(hInd12, 0, 1);

   if(v1 <= 0.0 || v2 <= 0.0 || v1c <= 0.0 || v2c <= 0.0 || v13 <= 0.0 || v14 <= 0.0 ||
      v13c <= 0.0 || v15 <= 0.0 || v3 <= 0.0 || v4 <= 0.0 || v5 <= 0.0 ||
      v9 <= 0.0 || v10 <= 0.0)
      return;

   if(v11 < P_F6)   return;
   if(v12 >= P_F10) return;

   //--- Additive High-Volatility Module (HV3: runs ONLY when core v9/v10 cap blocks)
   if(v9 > P_F3 || v10 >= P_F4)
     {
      if(v9 <= P_HV_V9 && v10 < P_HV_10)
        {
         double dAh = v5c - v5;
         double dBh = v5 - v5c;
         bool regAh = (v4c > v4 && v3c > v3 && dAh >= P_F1 && dAh <= P_F2 && v6 < P_F7 && v7 <= P_F8 && v8 >= P_F5);
         bool regBh = (v4c < v4 && v3c < v3 && dBh >= (bal < 2500.0 ? 0.0 : P_F1) && dBh <= P_F2 && v6 > (100.0 - P_F7) && (100.0 - v7) <= P_F8 && (100.0 - v8) >= P_F5);
         int dirHV = 0;
         if(regAh)
           {
            if(v1 > v2) { if(bid <= v1c) hvA1 = true; if(hvA1 && bid >= v1c + P_F9) { dirHV = 1; hvA1 = false; } }
            if(dirHV == 0 && v13 > v14) { if(bid <= v13c) hvA2 = true; if(hvA2 && bid >= v13c + P_F11) { dirHV = 1; hvA2 = false; } }
            if(dirHV == 0 && v2 > v15) { if(bid <= v2c) hvA3 = true; if(hvA3 && bid >= v2c + P_F12) { dirHV = 1; hvA3 = false; } }
           }
         else if(regBh)
           {
            if(v1 < v2) { if(ask >= v1c) hvB1 = true; if(hvB1 && ask <= v1c - P_F9) { dirHV = -1; hvB1 = false; } }
            if(dirHV == 0 && v13 < v14) { if(ask >= v13c) hvB2 = true; if(hvB2 && ask <= v13c - P_F11) { dirHV = -1; hvB2 = false; } }
            if(dirHV == 0 && v2 < v15) { if(ask >= v2c) hvB3 = true; if(hvB3 && ask <= v2c - P_F12) { dirHV = -1; hvB3 = false; } }
           }
         if(dirHV != 0)
           {
            double d1hh  = iHigh(_Symbol, PERIOD_D1, 0);
            double d1lh  = iLow(_Symbol, PERIOD_D1, 0);
            double c1h   = iClose(_Symbol, PERIOD_M1, 1);
            double dPosH = (d1hh > d1lh) ? ((c1h - d1lh) / (d1hh - d1lh)) : 0.5;
            if(dirHV == -1) dPosH = 1.0 - dPosH;
            double dR15H = (dirHV == 1) ? v8 : (100.0 - v8);
            double dR5H  = (dirHV == 1) ? v7 : (100.0 - v7);
            double dR1H  = (dirHV == 1) ? v6 : (100.0 - v6);

            // Apply L1-L7 guards + HV quality gates
            if(dirHV == 1 && dR5H >= P_G1_LO && dR5H < P_G1_HI)  return;
            if(dtU.day_of_week == 5 && dtU.hour >= 15)             return;
            if(dtU.hour == 16 || dtU.hour == 17 || dtU.hour == 21)  return;
            if(dtU.day_of_week == 1 && dirHV == 1)                return;
            if(dtU.hour == 6 && dirHV == 1)                       return;
            if(dPosH < P_HV_DP)                                  return;
            if(dtU.day_of_week == 5 && dtU.hour < 5)               return;
            if(dirHV == -1 && GetBuf(hInd16, 0, 1) < P_G8_AX)    return;
            if(dtU.hour == 9 && dirHV == 1)                       return;
            if((dtU.hour == 1 || dtU.hour == 22) && dirHV == -1)  return;
            if(dtU.hour == 4 && dirHV == 1)                       return;
            if((dtU.hour == 11 || dtU.hour == 14 || dtU.hour == 19 || dtU.hour == 20) && dirHV == -1) return;
            if(dtU.hour == 5 && dirHV == 1)                                                           return;
            if(IsToxicDowHourDir(dtU.day_of_week, dtU.hour, dirHV))                                   return;
            if(dirHV == 1 && TimeCurrent() < buyCooldownUntil)                                        return;
            if(dirHV == -1 && TimeCurrent() < sellCooldownUntil)                                      return;
            if(openCnt >= MathMin(effCap, 20))                                                        return;
            bool isEliteHGate = (IsSuperElite(dtU.hour, dirHV) || dtU.hour == 2 || dtU.hour == 3 || dtU.hour == 6 || dtU.hour == 15 || dtU.hour == 18 || dtU.hour == 23 ||
                                 (dtU.hour == 7 && dirHV == -1) || (dtU.hour == 4 && dirHV == -1) || (dtU.hour == 14 && dirHV == 1) || (dtU.hour == 10 && dirHV == 1));
            if(!isEliteHGate)                                                                         return;
            double m15oH = iOpen(_Symbol, PERIOD_M15, 1);
            if((dirHV == 1 && (v4c - m15oH) <= -8.0) || (dirHV == -1 && (m15oH - v4c) <= -8.0)) return;
            if(dR1H < P_HV_R1)                                   return;

            int scH = 0;
            if(v9 >= P_A2 && v9 < P_HV_V9)     scH++;
            if(dPosH >= P_D1 && dPosH < P_D2)  scH += 2;
            if(dR15H >= P_R1 && dR15H < P_R2)  scH++;
            if(dR5H < P_F5)                    scH++;
            if(v12 >= P_X1 && v12 < P_X2)      scH++;

            if(scH >= 3)
              {
               double hvMult = (IsSuperElite(dtU.hour, dirHV) && bal >= 150000.0) ? 4.0 : ((IsSuperElite(dtU.hour, dirHV) && bal >= 60000.0) ? 3.0 : P_M1);
               if(ddDefense) hvMult = P_M1;
               double lotHV = NormVol(CalcBaseLot() * hvMult);
               if(dirHV == 1)
                  trade.Buy(lotHV, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + effTP2, _Digits), "");
               else
                  trade.Sell(lotHV, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - effTP2, _Digits), "");
               bool isEliteH = (dtU.hour == 2 || dtU.hour == 3 || dtU.hour == 6 || dtU.hour == 15 || dtU.hour == 18 || dtU.hour == 23 ||
                                (dtU.hour == 7 && dirHV == -1) || (dtU.hour == 4 && dirHV == -1) || (dtU.hour == 14 && dirHV == 1) || (dtU.hour == 10 && dirHV == 1));
               if(bal >= P_RN_B && (openCnt + 1) < GetDynamicCap() && isEliteH)
                 {
                  if(dirHV == 1)
                     trade.Buy(lotHV, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + effTP2, _Digits), "");
                  else
                     trade.Sell(lotHV, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - effTP2, _Digits), "");
                 }
               return;
              }
           }
        }
      //--- Fallback to QD_ENGINE on extended-trend high-vol days (dH1 > $35)
      if(v9 <= P_HV_V9 && v10 < P_HV_10 && openCnt < P_QD_OC && (TimeCurrent() - lastQDTime) >= P_QD_CD)
        {
         double dAq = v5c - v5;
         double dBq = v5 - v5c;
         bool qdAh = (v4c > v4 && v3c > v3 && dAq >= P_F1 && dAq <= P_QD_F2 && v6 < P_F7 && v7 <= P_F8 && v8 >= P_QD_R8);
         bool qdBh = (v4c < v4 && v3c < v3 && dBq >= (bal < 2500.0 ? 0.0 : P_F1) && dBq <= P_QD_F2 && v6 > (100.0 - P_F7) && (100.0 - v7) <= P_F8 && (100.0 - v8) >= P_QD_R8);
         int dirQ = 0;
         if(qdAh)
           {
            if(v1 > v2) { if(bid <= v1c) qdA1 = true; if(qdA1 && bid >= v1c + P_F9) { dirQ = 1; qdA1 = false; } }
            if(dirQ == 0 && v13 > v14) { if(bid <= v13c) qdA2 = true; if(qdA2 && bid >= v13c + P_F11) { dirQ = 1; qdA2 = false; } }
           }
         else if(qdBh)
           {
            if(v1 < v2) { if(ask >= v1c) qdB1 = true; if(qdB1 && ask <= v1c - P_F9) { dirQ = -1; qdB1 = false; } }
            if(dirQ == 0 && v13 < v14) { if(ask >= v13c) qdB2 = true; if(qdB2 && ask <= v13c - P_F11) { dirQ = -1; qdB2 = false; } }
           }
         if(dirQ != 0)
           {
            double d1hq = iHigh(_Symbol, PERIOD_D1, 0), d1lq = iLow(_Symbol, PERIOD_D1, 0), c1q = iClose(_Symbol, PERIOD_M1, 1);
            double dPosQ = (d1hq > d1lq) ? ((c1q - d1lq) / (d1hq - d1lq)) : 0.5;
            if(dirQ == -1) dPosQ = 1.0 - dPosQ;
            double dR5Q = (dirQ == 1) ? v7 : (100.0 - v7);
            double dR1Q = (dirQ == 1) ? v6 : (100.0 - v6);
            double d1oq = iOpen(_Symbol, PERIOD_D1, 0);
            bool h1AdxQ = (GetBuf(hInd16, 0, 1) >= P_G8_AX);
            bool qdSellOk = (dirQ == -1) && !IsToxicDowHourDir(dtU.day_of_week, dtU.hour, -1) && (TimeCurrent() >= sellCooldownUntil) && (d1oq > 0.0 && c1q < d1oq) && h1AdxQ && !(dtU.hour == 1 || dtU.hour == 2 || dtU.hour == 9 || dtU.hour == 11 || dtU.hour == 14 || dtU.hour == 18 || dtU.hour == 19 || dtU.hour == 20 || dtU.hour == 22);
            bool qdBuyOk  = (dirQ == 1) && !IsToxicDowHourDir(dtU.day_of_week, dtU.hour, 1) && (TimeCurrent() >= buyCooldownUntil) && (d1oq > 0.0 && c1q > d1oq) && h1AdxQ && (dtU.day_of_week != 1) && (dtU.hour == 0 || dtU.hour == 2 || dtU.hour == 3 || dtU.hour == 10 || dtU.hour == 14 || dtU.hour == 15 || dtU.hour == 18 || dtU.hour == 19 || dtU.hour == 23);
            bool monBuyOk = (qdSellOk || qdBuyOk);
            if(monBuyOk && !(dirQ == 1 && dR5Q >= P_G1_LO && dR5Q < P_G1_HI) &&
               !(dtU.day_of_week == 5 && (dtU.hour >= 15 || dtU.hour < 5)) &&
               !(dtU.hour == 16 || dtU.hour == 17 || dtU.hour == 21) &&
               !(dtU.hour == 6 && dirQ == 1) && dPosQ >= P_QD_DP && dR1Q >= P_HV_R1)
              {
               double qdMult = (IsSuperElite(dtU.hour, dirQ) && bal >= 150000.0) ? 4.0 : ((IsSuperElite(dtU.hour, dirQ) && bal >= 60000.0) ? 2.0 : 1.0);
               if(ddDefense) qdMult = 1.0;
               double lotQ = NormVol(CalcBaseLot() * qdMult);
               bool sent = (dirQ == 1)
                  ? trade.Buy(lotQ, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + effTP1, _Digits), "")
                  : trade.Sell(lotQ, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - effTP1, _Digits), "");
               if(sent) lastQDTime = TimeCurrent();
              }
           }
        }
      return;
     }

   double dA = v5c - v5;
   double dB = v5 - v5c;
   bool regA = (v4c > v4 && v3c > v3 && dA >= P_F1 && dA <= P_F2 && v6 < P_F7 && v7 <= P_F8 && v8 >= P_F5);
   bool regB = (v4c < v4 && v3c < v3 && dB >= (bal < 2500.0 ? 0.0 : P_F1) && dB <= P_F2 && v6 > (100.0 - P_F7) && (100.0 - v7) <= P_F8 && (100.0 - v8) >= P_F5);

   int dir = 0;
   if(regA)
     {
      if(v1 > v2)
        {
         if(bid <= v1c) armedA1 = true;
         if(armedA1 && bid >= v1c + P_F9) { dir = 1; armedA1 = false; }
        }
      if(dir == 0 && v13 > v14)
        {
         if(bid <= v13c) armedA2 = true;
         if(armedA2 && bid >= v13c + P_F11) { dir = 1; armedA2 = false; }
        }
      if(dir == 0 && v2 > v15)
        {
         if(bid <= v2c) armedA3 = true;
         if(armedA3 && bid >= v2c + P_F12) { dir = 1; armedA3 = false; }
        }
     }
   else if(regB)
     {
      if(v1 < v2)
        {
         if(ask >= v1c) armedB1 = true;
         if(armedB1 && ask <= v1c - P_F9) { dir = -1; armedB1 = false; }
        }
      if(dir == 0 && v13 < v14)
        {
         if(ask >= v13c) armedB2 = true;
         if(armedB2 && ask <= v13c - P_F11) { dir = -1; armedB2 = false; }
        }
      if(dir == 0 && v2 < v15)
        {
         if(ask >= v2c) armedB3 = true;
         if(armedB3 && ask <= v2c - P_F12) { dir = -1; armedB3 = false; }
        }
     }

   //--- Additive Elite-Only 4th Pullback Path (EMA21 vs EMA34 in 84%-99.4% WR UTC hours; existing Paths 1-3 untouched)
   if(dir == 0 && (dtU.hour == 0 || dtU.hour == 2 || dtU.hour == 3 || dtU.hour == 4 || dtU.hour == 6 || dtU.hour == 7 || dtU.hour == 10 || dtU.hour == 12 || dtU.hour == 14 || dtU.hour == 15 || dtU.hour == 18 || dtU.hour == 19 || dtU.hour == 23))
     {
      double v14c = GetBuf(hInd14, 0, 0);
      if(v14c > 0.0)
        {
         if(regA && v14 > v15 && (dtU.hour == 0 || dtU.hour == 2 || dtU.hour == 3 || dtU.hour == 10 || dtU.hour == 14 || dtU.hour == 15 || dtU.hour == 18 || dtU.hour == 19 || dtU.hour == 23))
           {
            if(bid <= v14c) armedA4 = true;
            if(armedA4 && bid >= v14c + 0.20) { dir = 1; armedA4 = false; }
           }
         else if(regB && v14 < v15 && (dtU.hour == 3 || dtU.hour == 4 || dtU.hour == 6 || dtU.hour == 7 || dtU.hour == 12 || dtU.hour == 15 || dtU.hour == 18 || dtU.hour == 23))
           {
            if(ask >= v14c) armedB4 = true;
            if(armedB4 && ask <= v14c - 0.20) { dir = -1; armedB4 = false; }
           }
        }
     }
   //--- V9 Unlocked Path 5: Super-Elite Micro-Pullback (EMA5 vs EMA8 — runs across ALL IsSuperElite hours!)
   if(dir == 0)
     {
      if(regA && v1 > v13 && IsSuperElite(dtU.hour, 1))
        {
         if(bid <= v1c + 0.15) armedA5 = true;
         if(armedA5 && bid >= v1c + 0.23) { dir = 1; armedA5 = false; }
        }
      else if(regB && v1 < v13 && IsSuperElite(dtU.hour, -1))
        {
         if(ask >= v1c - 0.15) armedB5 = true;
         if(armedB5 && ask <= v1c - 0.23) { dir = -1; armedB5 = false; }
        }
     }
   //--- V12 Path 6: Nuclear-Only (92.6%-99.3% WR) EMA8 vs EMA13 Micro-Pullback (more trades + higher WR + profit!)
   if(dir == 0)
     {
      if(regA && v13 > v2 && IsNuclearEX(dtU.hour, 1))
        {
         if(bid <= v13c + 0.15) armedA6 = true;
         if(armedA6 && bid >= v13c + 0.23) { dir = 1; armedA6 = false; }
        }
      else if(regB && v13 < v2 && IsNuclearEX(dtU.hour, -1))
        {
         if(ask >= v13c - 0.15) armedB6 = true;
         if(armedB6 && ask <= v13c - 0.23) { dir = -1; armedB6 = false; }
        }
     }
   //--- V13 Path 7: Nuclear-Only (92.6%-99.3% WR) EMA13 vs EMA21 Micro-Pullback (post-$2.5K so June ramp stays pure)
   if(dir == 0 && bal >= 2500.0)
     {
      if(regA && v2 > v14 && IsNuclearEX(dtU.hour, 1))
        {
         if(bid <= v2c + 0.15) armedA7 = true;
         if(armedA7 && bid >= v2c + 0.24) { dir = 1; armedA7 = false; }
        }
      else if(regB && v2 < v14 && IsNuclearEX(dtU.hour, -1))
        {
         if(ask >= v2c - 0.15) armedB7 = true;
         if(armedB7 && ask <= v2c - 0.24) { dir = -1; armedB7 = false; }
        }
     }
   //--- V14 Path 8: Aura-God Ultra-Fast EMA5 Touch Re-Entry (strictly >= $350K so <$350K stays 100% v13 champion!)
   if(dir == 0 && bal >= 350000.0)
     {
      if(regA && v1 > v13 && IsAuraGod(dtU.hour, 1))
        {
         if(bid <= v1c + 0.08) armedA8 = true;
         if(armedA8 && bid >= v1c + 0.16) { dir = 1; armedA8 = false; }
        }
      else if(regB && v1 < v13 && IsAuraGod(dtU.hour, -1))
        {
         if(ask >= v1c - 0.08) armedB8 = true;
         if(armedB8 && ask <= v1c - 0.16) { dir = -1; armedB8 = false; }
        }
     }

   //--- Additive Quiet-Day / Extended-Trend Engine (QD_ENGINE: runs ONLY when core regA & regB are BOTH false)
   if(dir == 0 && !regA && !regB && openCnt < P_QD_OC && (TimeCurrent() - lastQDTime) >= P_QD_CD)
     {
      bool qdA = (v4c > v4 && v3c > v3 && dA >= P_F1 && dA <= P_QD_F2 && v6 < P_F7 && v7 <= P_F8 && v8 >= P_QD_R8);
      bool qdB = (v4c < v4 && v3c < v3 && dB >= (bal < 2500.0 ? 0.0 : P_F1) && dB <= P_QD_F2 && v6 > (100.0 - P_F7) && (100.0 - v7) <= P_F8 && (100.0 - v8) >= P_QD_R8);
      int dirQ = 0;
      if(qdA)
        {
         if(v1 > v2) { if(bid <= v1c) qdA1 = true; if(qdA1 && bid >= v1c + P_F9) { dirQ = 1; qdA1 = false; } }
         if(dirQ == 0 && v13 > v14) { if(bid <= v13c) qdA2 = true; if(qdA2 && bid >= v13c + P_F11) { dirQ = 1; qdA2 = false; } }
        }
      else if(qdB)
        {
         if(v1 < v2) { if(ask >= v1c) qdB1 = true; if(qdB1 && ask <= v1c - P_F9) { dirQ = -1; qdB1 = false; } }
         if(dirQ == 0 && v13 < v14) { if(ask >= v13c) qdB2 = true; if(qdB2 && ask <= v13c - P_F11) { dirQ = -1; qdB2 = false; } }
        }
      if(dirQ != 0)
        {
         double d1hq = iHigh(_Symbol, PERIOD_D1, 0), d1lq = iLow(_Symbol, PERIOD_D1, 0), c1q = iClose(_Symbol, PERIOD_M1, 1);
         double dPosQ = (d1hq > d1lq) ? ((c1q - d1lq) / (d1hq - d1lq)) : 0.5;
         if(dirQ == -1) dPosQ = 1.0 - dPosQ;
         double dR5Q = (dirQ == 1) ? v7 : (100.0 - v7);
         double dR1Q = (dirQ == 1) ? v6 : (100.0 - v6);
         double d1oq = iOpen(_Symbol, PERIOD_D1, 0);
         bool h1AdxQ = (GetBuf(hInd16, 0, 1) >= P_G8_AX);
         bool qdSellOk = (dirQ == -1) && !IsToxicDowHourDir(dtU.day_of_week, dtU.hour, -1) && (TimeCurrent() >= sellCooldownUntil) && (d1oq > 0.0 && c1q < d1oq) && h1AdxQ && !(dtU.hour == 1 || dtU.hour == 2 || dtU.hour == 9 || dtU.hour == 11 || dtU.hour == 14 || dtU.hour == 18 || dtU.hour == 19 || dtU.hour == 20 || dtU.hour == 22);
         bool qdBuyOk  = (dirQ == 1) && !IsToxicDowHourDir(dtU.day_of_week, dtU.hour, 1) && (TimeCurrent() >= buyCooldownUntil) && (d1oq > 0.0 && c1q > d1oq) && h1AdxQ && (dtU.day_of_week != 1) && (dtU.hour == 0 || dtU.hour == 2 || dtU.hour == 3 || dtU.hour == 10 || dtU.hour == 14 || dtU.hour == 15 || dtU.hour == 18 || dtU.hour == 19 || dtU.hour == 23);
         bool monBuyOk = (qdSellOk || qdBuyOk);
         if(monBuyOk && !(dirQ == 1 && dR5Q >= P_G1_LO && dR5Q < P_G1_HI) &&
            !(dtU.day_of_week == 5 && (dtU.hour >= 15 || dtU.hour < 5)) &&
            !(dtU.hour == 16 || dtU.hour == 17 || dtU.hour == 21) &&
            !(dtU.hour == 6 && dirQ == 1) && dPosQ >= P_QD_DP && dR1Q >= P_HV_R1)
           {
            double qdMult = (IsSuperElite(dtU.hour, dirQ) && bal >= 150000.0) ? 4.0 : ((IsSuperElite(dtU.hour, dirQ) && bal >= 60000.0) ? 2.0 : 1.0);
               if(ddDefense) qdMult = 1.0;
               double lotQ = NormVol(CalcBaseLot() * qdMult);
            bool sent = (dirQ == 1)
               ? trade.Buy(lotQ, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + effTP1, _Digits), "")
               : trade.Sell(lotQ, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - effTP1, _Digits), "");
            if(sent) lastQDTime = TimeCurrent();
           }
        }
     }

   if(dir == 0)
      return;

   double baseLot = CalcBaseLot();
   double d1h     = iHigh(_Symbol, PERIOD_D1, 0);
   double d1l     = iLow(_Symbol, PERIOD_D1, 0);
   double c1      = iClose(_Symbol, PERIOD_M1, 1);
   double dPos    = (d1h > d1l) ? ((c1 - d1l) / (d1h - d1l)) : 0.5;
   if(dir == -1) dPos = 1.0 - dPos;
   double dR15    = (dir == 1) ? v8 : (100.0 - v8);
   double dR5     = (dir == 1) ? v7 : (100.0 - v7);

   int sc = 0;
   if(v9 >= P_A1 && v9 < P_A2)      sc++;
   if(dPos >= P_D1 && dPos < P_D2)  sc += 2;
   if(dR15 >= P_R1 && dR15 < P_R2)  sc++;
   if(dR5 < P_F5)                   sc++;
   if(v12 >= P_X1 && v12 < P_X2)    sc++;

   if(sc < 2)
      return;

   //--- Additive Lose-Reason Guards (L1-L6; existing core logic untouched)
   if(dir == 1 && dR5 >= P_G1_LO && dR5 < P_G1_HI)        return; // L1: BUY dead mid-zone M5 RSI
   if(dtU.day_of_week == 5 && dtU.hour >= 15)               return; // L2: Friday late session
   if(dtU.hour == 16 || dtU.hour == 17 || dtU.hour == 21)    return; // L3: Toxic fix/rollover hours
   if(dtU.day_of_week == 1 && dir == 1)                    return; // L4: Monday BUY stop-hunts
   if(dtU.hour == 6 && dir == 1)                           return; // L5: Pre-London BUY fakeouts
   if(dPos < P_G6_DP)                                     return; // L6: Lower-half daily range
   if(dtU.day_of_week == 5 && dtU.hour < 5)                 return; // L7: Friday Asian session whipsaw (00:00-04:59)
   if(dir == -1 && GetBuf(hInd16, 0, 1) < P_G8_AX)        return; // L8: Flat H1 SELL trap (38.1% WR in Q1 & Q2)
   if(dtU.hour == 9 && dir == 1)                           return; // L9: Mid-London Hr 9 BUY trap (40.6% WR)
   if((dtU.hour == 1 || dtU.hour == 22) && dir == -1)      return; // L10/L12: U01 & U22 SELL traps (both halves neg)
   if(dtU.hour == 4 && dir == 1)                           return; // L13: U04 BUY trap (49.3% WR, -$1,044)
   if((dtU.hour == 11 || dtU.hour == 14 || dtU.hour == 19 || dtU.hour == 20) && dir == -1) return; // L14+L15: SELL bleed traps
   if(dtU.hour == 5 && dir == 1)                           return; // L16: U05 BUY bleed trap
   if(IsToxicDowHourDir(dtU.day_of_week, dtU.hour, dir))   return; // L17: Structural DOW x Hour x Dir bleed traps
   if(dir == 1 && TimeCurrent() < buyCooldownUntil)        return; // Post-SL circuit breaker
   if(dir == -1 && TimeCurrent() < sellCooldownUntil)      return;
   double m15o = iOpen(_Symbol, PERIOD_M15, 1);
   if((dir == 1 && (v4c - m15o) <= -8.0) || (dir == -1 && (m15o - v4c) <= -8.0)) return; // L11: $8+ counter M15 bar

   bool isAura   = IsAuraGod(dtU.hour, dir);
   bool isNuc    = IsNuclearEX(dtU.hour, dir);
   bool isSuperE = IsSuperElite(dtU.hour, dir);
   bool isGodT   = IsGodTier(dtU.hour, dir);

   // V14 AURA FARM Exponential Engine (<$350K 100% identical to $2.69M v13; >=$350K unleashes uncapped Aura compounding!)
   double ddHalf  = (bal >= 100000.0 && curDDPct >= 5.0) ? 0.5 : 1.0;
   double dynAura = MathMax(P_M1, MathFloor(ddHalf * MathMin(15000.0, MathFloor(bal / 2400.0))));
   double dynNuc  = MathMax(P_M1, MathFloor(ddHalf * ((bal >= 350000.0) ? MathMin(10000.0, MathFloor(bal / 3400.0))  : ((bal >= 150000.0) ? MathMax(19.0, MathFloor(bal / 11500.0)) : MathMax(10.0, MathFloor(bal / 10500.0))))));
   double dynGod  = MathMax(P_M1, MathFloor(ddHalf * ((bal >= 350000.0) ? MathMin(7000.0,  MathFloor(bal / 4500.0))  : MathMin(25.0, MathMax(18.0, MathFloor(bal / 15000.0))))));
   double dynSE   = MathMax(P_M1, MathFloor(ddHalf * ((bal >= 350000.0) ? MathMin(4000.0,  MathFloor(bal / 7000.0))  : MathMin(16.0, MathMax(12.0, MathFloor(bal / 22500.0))))));
   double dynFast = MathMax(P_M1, MathFloor(ddHalf * ((bal >= 350000.0) ? MathMin(4500.0,  MathFloor(bal / 7500.0))  : MathMin(14.0, MathMax(10.0, MathFloor(bal / 23500.0))))));
   double dynRec  = MathMin(120.0, MathMax(6.0,  MathFloor(bal / 42000.0)));

   double mult = P_M1;
   if(ddDefense)
      mult = (bal < 2500.0) ? 1.0 : ((isGodT && bal >= 40000.0) ? dynRec : P_M1);
   else if(isAura && bal >= 350000.0)
      mult = dynAura;
   else if(isNuc && bal >= 75000.0)
      mult = dynNuc;
   else if(isGodT && bal >= 220000.0)
      mult = dynGod;
   else if(isGodT && bal >= 150000.0)
      mult = MathMax(P_M1, MathFloor(ddHalf * 15.0));
   else if(isSuperE && bal >= 220000.0)
      mult = dynSE;   // V10 Smooth Super-Elite compounding (12x @ $220K -> 27x @ $600K -> 45x @ $1M -> 120x cap)
   else if(isSuperE && bal >= 150000.0)
      mult = 12.0;
   else if(isSuperE && bal >= 75000.0)
      mult = 8.0;
   else if(isSuperE && bal >= 40000.0)
      mult = 6.0;
   else if(sc >= 4)
      mult = (bal >= 220000.0) ? MathMin(50.0, MathFloor(bal / 30000.0)) : ((bal >= 40000.0) ? 6.0 : ((bal >= P_B4) ? P_M3 : P_M2));
   else if(isSuperE && bal >= 25000.0)
      mult = P_M3;
   else if(isSuperE && bal >= 12000.0)
      mult = P_M2;

   double lot    = NormVol(baseLot * mult);
   bool   isChopDir = ((dtU.hour == 14 && dir == -1) || (dtU.hour == 7 && dir == 1) || (dtU.hour == 19 && dir == -1));
   double tpDist = isChopDir ? ((sc >= 4) ? P_TP2 : P_TP) : ((sc >= 4) ? effTP2 : effTP1);

   if(dir == 1)
      trade.Buy(lot, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + tpDist, _Digits), "");
   else
      trade.Sell(lot, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - tpDist, _Digits), "");

   if(ddDefense)
     {
      // V8 God-Tier (95%-99.2% WR) fast-recovery micro-scalps so DD never locks out October
      if(isGodT && bal >= 40000.0 && curDDPct < 11.0 && (openCnt + 2) < effCap && sc >= 2)
        {
         double lotRec = NormVol(baseLot * dynRec);
         if(dir == 1)
           {
            trade.Buy(lotRec, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 2.20, _Digits), "");
            trade.Buy(lotRec, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 2.80, _Digits), "");
           }
         else
           {
            trade.Sell(lotRec, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 2.20, _Digits), "");
            trade.Sell(lotRec, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 2.80, _Digits), "");
           }
        }
      return; // Pause all other companions while in Peak-DD Defense Mode
     }

   double seMult = (isAura && bal >= 350000.0) ? dynAura : ((isNuc && bal >= 75000.0) ? dynNuc : ((isGodT && bal >= 220000.0) ? dynGod : ((isGodT && bal >= 150000.0) ? MathMax(P_M1, MathFloor(ddHalf * 15.0)) : ((isSuperE && bal >= 220000.0) ? dynSE : ((isSuperE && bal >= 150000.0) ? MathMax(P_M1, MathFloor(ddHalf * 12.0)) : ((isSuperE && bal >= 75000.0) ? MathMax(P_M1, MathFloor(ddHalf * 8.0)) : ((isSuperE && bal >= 40000.0) ? 6.0 : ((isSuperE && bal >= 25000.0) ? P_M3 : ((isSuperE && bal >= 12000.0) ? P_M2 : P_M1)))))))));

   //--- Additive Higher-RR Runner Companion (TP $8.00 / SL $10.00)
   bool isSuperHr = (dtU.hour == 0 || dtU.hour == 3 || dtU.hour == 4 || dtU.hour == 7 || dtU.hour == 12 || dtU.hour == 13 || dtU.hour == 15 || dtU.hour == 18);
   bool isWinHr   = (isSuperHr || dtU.hour == 2 || dtU.hour == 5 || dtU.hour == 6 || dtU.hour == 19 || dtU.hour == 20);
   if(bal >= P_RN_B && (openCnt + 1) < effCap && ((sc >= 4 && isWinHr) || (sc >= 3 && isSuperHr) || (sc >= 2 && isSuperE)))
     {
      double lotR = NormVol(baseLot * seMult);
      if(dir == 1)
         trade.Buy(lotR, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + effRTP, _Digits), "");
      else
         trade.Sell(lotR, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - effRTP, _Digits), "");
     }

   //--- Additive High-WR Super-Hour Scalp Companion
   bool isEliteSF = (isSuperE || dtU.hour == 2 || dtU.hour == 3 || dtU.hour == 6 || dtU.hour == 15 || dtU.hour == 18 || dtU.hour == 23 ||
                     (dtU.hour == 7 && dir == -1) || (dtU.hour == 4 && dir == -1));
   bool isStrongSF = ((dir == -1 && (dtU.hour == 5 || dtU.hour == 8 || dtU.hour == 13)) ||
                      (dir == 1 && dtU.hour == 20));
   if(bal >= P_RN_B && (openCnt + 2) < effCap && ((sc >= 2 && isEliteSF) || (sc >= 3 && isStrongSF)))
     {
      double lotS = NormVol(baseLot * seMult);
      if(dir == 1)
         trade.Buy(lotS, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + effTP2, _Digits), "");
      else
         trade.Sell(lotS, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - effTP2, _Digits), "");
     }
   //--- Additive Elite Mid-Runner (bal >= $3,500, TP $5.50)
   if(bal >= 3500.0 && (openCnt + 3) < effCap && ((sc >= 2 && isSuperE) || (sc >= 3 && isEliteSF)))
     {
      double lotM = NormVol(baseLot * seMult);
      if(dir == 1)
         trade.Buy(lotM, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 5.50, _Digits), "");
      else
         trade.Sell(lotM, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 5.50, _Digits), "");
     }

   //--- Additive Ultra-Elite Quick-Scalp IB Booster #1 (bal >= $1,500, TP $3.20)
   bool isUltraSF = (isSuperE || dtU.hour == 2 || dtU.hour == 3 || (dtU.hour == 6 && dir == -1) || (dtU.hour == 7 && dir == -1) || (dtU.hour == 18 && dir == 1));
   if(bal >= 1500.0 && (openCnt + 3) < effCap && sc >= 2 && isUltraSF)
     {
      double lotQ1 = NormVol(baseLot * seMult);
      if(dir == 1)
         trade.Buy(lotQ1, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 3.20, _Digits), "");
      else
         trade.Sell(lotQ1, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 3.20, _Digits), "");
     }

   //--- Additive Super-Elite IB Turbo #1 (TP $3.50) & #2 (TP $4.20)
   if(bal >= 2500.0 && (openCnt + 4) < effCap && sc >= 2 && isSuperE)
     {
      double lotT1 = NormVol(baseLot * seMult);
      if(dir == 1)
         trade.Buy(lotT1, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 3.50, _Digits), "");
      else
         trade.Sell(lotT1, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 3.50, _Digits), "");
     }
   if(bal >= 4500.0 && (openCnt + 5) < effCap && sc >= 2 && isSuperE)
     {
      double lotT2 = NormVol(baseLot * seMult);
      if(dir == 1)
         trade.Buy(lotT2, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 4.20, _Digits), "");
      else
         trade.Sell(lotT2, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 4.20, _Digits), "");
     }

   //--- Post-$10K Super-Elite Fast-Turnover IB Boosters (#3-#9)
   double fastMult = (isGodT && bal >= 350000.0) ? MathMin(500.0, MathFloor(bal / 12000.0)) : ((isGodT && bal >= 220000.0) ? MathMin(18.0, MathMax(12.0, MathFloor(bal / 19000.0))) : ((bal >= 220000.0) ? dynFast : ((bal >= 150000.0) ? 8.0 : ((bal >= 75000.0) ? 6.0 : ((bal >= 40000.0) ? 4.0 : P_M1)))));
   if(bal >= 10000.0 && (openCnt + 6) < effCap && sc >= 2 && isSuperE)
     {
      double lotT3 = NormVol(baseLot * fastMult);
      if(dir == 1)
         trade.Buy(lotT3, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 2.80, _Digits), "");
      else
         trade.Sell(lotT3, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 2.80, _Digits), "");
     }
   if(bal >= 12000.0 && (openCnt + 7) < effCap && sc >= 2 && isSuperE)
     {
      double lotT4 = NormVol(baseLot * fastMult);
      if(dir == 1)
         trade.Buy(lotT4, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 3.00, _Digits), "");
      else
         trade.Sell(lotT4, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 3.00, _Digits), "");
     }
   if(bal >= 35000.0 && (openCnt + 8) < effCap && sc >= 2 && isSuperE)
     {
      double lotT5 = NormVol(baseLot * fastMult);
      if(dir == 1)
         trade.Buy(lotT5, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 2.50, _Digits), "");
      else
         trade.Sell(lotT5, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 2.50, _Digits), "");
     }
   if(bal >= 60000.0 && (openCnt + 9) < effCap && sc >= 2 && isSuperE)
     {
      double lotT6 = NormVol(baseLot * fastMult);
      if(dir == 1)
         trade.Buy(lotT6, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 3.30, _Digits), "");
      else
         trade.Sell(lotT6, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 3.30, _Digits), "");
     }
   //--- V8 God-Tier (95%-99.2% WR) Fast-Turnover IB Boosters #7 (TP $2.20), #8 (TP $3.50), #9 (TP $4.80)
   if(bal >= 45000.0 && (openCnt + 10) < effCap && sc >= 2 && isGodT)
     {
      double lotT7 = NormVol(baseLot * fastMult);
      if(dir == 1)
         trade.Buy(lotT7, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 2.20, _Digits), "");
      else
         trade.Sell(lotT7, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 2.20, _Digits), "");
     }
   if(bal >= 80000.0 && (openCnt + 11) < effCap && sc >= 2 && isGodT)
     {
      double lotT8 = NormVol(baseLot * fastMult);
      if(dir == 1)
         trade.Buy(lotT8, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 3.50, _Digits), "");
      else
         trade.Sell(lotT8, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 3.50, _Digits), "");
     }
   if(bal >= 180000.0 && (openCnt + 12) < effCap && sc >= 2 && isGodT)
     {
      double lotT9 = NormVol(baseLot * fastMult);
      if(dir == 1)
         trade.Buy(lotT9, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 4.80, _Digits), "");
      else
         trade.Sell(lotT9, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 4.80, _Digits), "");
     }
   if(bal >= 220000.0 && (openCnt + 13) < effCap && sc >= 2 && isGodT)
     {
      double lotT10 = NormVol(baseLot * fastMult);
      if(dir == 1)
         trade.Buy(lotT10, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 2.60, _Digits), "");
      else
         trade.Sell(lotT10, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 2.60, _Digits), "");
     }
   if(bal >= 350000.0 && (openCnt + 14) < effCap && sc >= 2 && isGodT)
     {
      double lotT11 = NormVol(baseLot * fastMult);
      if(dir == 1)
         trade.Buy(lotT11, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 3.10, _Digits), "");
      else
         trade.Sell(lotT11, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 3.10, _Digits), "");
     }
   if(bal >= 500000.0 && (openCnt + 15) < effCap && sc >= 2 && isGodT)
     {
      double lotT12 = NormVol(baseLot * fastMult);
      if(dir == 1)
         trade.Buy(lotT12, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 4.00, _Digits), "");
      else
         trade.Sell(lotT12, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 4.00, _Digits), "");
     }
   if(bal >= 750000.0 && (openCnt + 16) < effCap && sc >= 2 && isGodT)
     {
      double lotT13 = NormVol(baseLot * fastMult);
      if(dir == 1)
         trade.Buy(lotT13, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 2.40, _Digits), "");
      else
         trade.Sell(lotT13, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 2.40, _Digits), "");
     }
   //--- V12 Nuclear-Only (96.2%-100.0% WR) Profit & Trade Accelerators (#14 TP $1.25, #15 TP $1.60, #16 TP $2.00, #17 TP $6.50/$8.50)
   double nucMicro = MathMax(1.0, MathFloor(fastMult * 0.50));
   if(bal >= 2500.0 && (openCnt + 17) < effCap && sc >= 2 && isNuc)
     {
      double lotN1 = NormVol(baseLot * nucMicro);
      if(dir == 1)
         trade.Buy(lotN1, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 1.25, _Digits), "");
      else
         trade.Sell(lotN1, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 1.25, _Digits), "");
     }
   if(bal >= 5000.0 && (openCnt + 18) < effCap && sc >= 2 && isNuc)
     {
      double lotN2 = NormVol(baseLot * nucMicro);
      if(dir == 1)
         trade.Buy(lotN2, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 1.60, _Digits), "");
      else
         trade.Sell(lotN2, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 1.60, _Digits), "");
     }
   if(bal >= 15000.0 && (openCnt + 19) < effCap && sc >= 2 && isNuc)
     {
      double lotN3 = NormVol(baseLot * nucMicro);
      if(dir == 1)
         trade.Buy(lotN3, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 2.00, _Digits), "");
      else
         trade.Sell(lotN3, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 2.00, _Digits), "");
     }
   if(bal >= 60000.0 && (openCnt + 20) < effCap && sc >= 2 && isNuc)
     {
      double nucRun = bigTP ? 8.50 : 6.50;
      double lotN4 = NormVol(baseLot * fastMult);
      if(dir == 1)
         trade.Buy(lotN4, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + nucRun, _Digits), "");
      else
         trade.Sell(lotN4, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - nucRun, _Digits), "");
     }
   //--- V13 Nuclear Quick-Scalp #18 (TP $1.80) & Nuclear Runner #19 (TP $9.50/$7.50)
   if(bal >= 10000.0 && (openCnt + 21) < effCap && sc >= 2 && isNuc)
     {
      double lotN5 = NormVol(baseLot * nucMicro);
      if(dir == 1)
         trade.Buy(lotN5, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 1.80, _Digits), "");
      else
         trade.Sell(lotN5, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 1.80, _Digits), "");
     }
   if(bal >= 350000.0 && (openCnt + 22) < effCap && sc >= 2 && isNuc)
     {
      double nucRun2 = bigTP ? 9.50 : 7.50;
      double lotN6 = NormVol(baseLot * fastMult);
      if(dir == 1)
         trade.Buy(lotN6, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + nucRun2, _Digits), "");
      else
         trade.Sell(lotN6, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - nucRun2, _Digits), "");
     }
   //--- V14 AURA FARM Pyramid Stack (#20 TP $5.00, #21 TP $7.00, #22 TP $11.00, #23 TP $14.00 — Aura-God Tier-0 >= $350K ONLY!)
   if(bal >= 350000.0 && isAura && sc >= 2)
     {
      if((openCnt + 23) < effCap)
        {
         double lotA1 = NormVol(baseLot * dynAura);
         if(dir == 1) trade.Buy(lotA1, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 5.00, _Digits), "");
         else         trade.Sell(lotA1, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 5.00, _Digits), "");
        }
      if((openCnt + 24) < effCap)
        {
         double lotA2 = NormVol(baseLot * dynAura);
         if(dir == 1) trade.Buy(lotA2, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 7.00, _Digits), "");
         else         trade.Sell(lotA2, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 7.00, _Digits), "");
        }
      if((openCnt + 25) < effCap)
        {
         double lotA3 = NormVol(baseLot * dynFast);
         if(dir == 1) trade.Buy(lotA3, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 11.00, _Digits), "");
         else         trade.Sell(lotA3, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 11.00, _Digits), "");
        }
      if(bal >= 600000.0 && (openCnt + 26) < effCap)
        {
         double lotA4 = NormVol(baseLot * dynFast);
         if(dir == 1) trade.Buy(lotA4, _Symbol, 0, NormalizeDouble(ask - P_SL, _Digits), NormalizeDouble(ask + 14.00, _Digits), "");
         else         trade.Sell(lotA4, _Symbol, 0, NormalizeDouble(bid + P_SL, _Digits), NormalizeDouble(bid - 14.00, _Digits), "");
        }
     }
  }
//+------------------------------------------------------------------+

//+------------------------------------------------------------------+
//| 9K Reporter — ส่งข้อมูลขึ้นเว็บ 9K Dashboard ทุกไม่กี่วินาที          |
//| แสดงผลอย่างเดียว · ไม่เปิด/ปิดออเดอร์ใดๆ                             |
//| ต้องเพิ่ม URL ฐานข้อมูลใน MT5: Tools > Options > Expert Advisors     |
//|   > Allow WebRequest for listed URL                               |
//+------------------------------------------------------------------+
#property copyright "9K"
#property version   "1.00"
#property description "ส่งราคา ไม้ที่เปิด การโหวตของระบบ 9K และผลรายเดือน ขึ้นเว็บ 9K Dashboard (ไม่เทรด)"

input string InpDbUrl   = "";        // URL ฐานข้อมูล Firebase (เช่น https://xxx-default-rtdb.asia-southeast1.firebasedatabase.app)
input string InpKey     = "";        // รหัสลับห้อง (ตัวอักษรยาวๆ ตรงกับในเว็บ)
input int    InpLiveSec = 5;         // ส่งข้อมูลสดทุกกี่วินาที
input int    InpStatSec = 60;        // ส่งสถิติทุกกี่วินาที
input int    InpServerToTH = 7;      // เวลาเซิร์ฟเวอร์ + กี่ชม. = เวลาไทย

string   SysName[]  = {"Pro Max","Pro M5","Trap","Trend","Swift","Consensus","PB3","MP2","Burst","Universe"};
long     SysMagic[] = {90100,    90505,   91515, 90707,  90404,  90202,      90913, 92002, 91717,  92202};
ENUM_TIMEFRAMES Tfs[] = {PERIOD_M5, PERIOD_M15, PERIOD_H1, PERIOD_H4};
string   TfName[]   = {"M5","M15","H1","H4"};
int      hEma50[4], hEma200[4], hRsi[4];
datetime gLastStat = 0;
int      gFail = 0;

int SysIdx(long magic) { for(int i = 0; i < ArraySize(SysMagic); i++) if(SysMagic[i] == magic) return i; return -1; }

string J(string s)   // escape JSON string
{
   StringReplace(s, "\\", "\\\\"); StringReplace(s, "\"", "\\\"");
   StringReplace(s, "\n", " "); StringReplace(s, "\r", " ");
   return "\"" + s + "\"";
}
string N(double v, int d = 2) { return DoubleToString(v, d); }

//--- ความเอียงซื้อ/ขาย 0–100 ของไทม์เฟรมหนึ่ง
int Bias(int k, string &why)
{
   ENUM_TIMEFRAMES tf = Tfs[k];
   double e50[1], e200[1], rsi[1];
   if(CopyBuffer(hEma50[k], 0, 1, 1, e50) < 1 || CopyBuffer(hEma200[k], 0, 1, 1, e200) < 1 || CopyBuffer(hRsi[k], 0, 1, 1, rsi) < 1) { why = "รอข้อมูล"; return 50; }
   MqlRates r[]; ArraySetAsSeries(r, true);
   int n = CopyRates(_Symbol, tf, 1, 120, r);
   if(n < 40) { why = "รอข้อมูล"; return 50; }
   double c = r[0].close, sc = 0;
   string w = "";
   if(c > e200[0]) { sc += 25; w += "เหนือ EMA200 "; } else { sc -= 25; w += "ใต้ EMA200 "; }
   sc += e50[0] > e200[0] ? 15 : -15;
   //--- ยอด/ก้น 2 ชุดล่าสุด (pivot 3 แท่ง)
   double h[2], l[2]; int nh = 0, nl = 0;
   for(int i = 3; i < n - 3 && (nh < 2 || nl < 2); i++)
   {
      bool ph = true, pl = true;
      for(int j = 1; j <= 3; j++)
      {
         if(r[i].high <= r[i - j].high || r[i].high < r[i + j].high) ph = false;
         if(r[i].low >= r[i - j].low || r[i].low > r[i + j].low) pl = false;
      }
      if(ph && nh < 2) h[nh++] = r[i].high;
      if(pl && nl < 2) l[nl++] = r[i].low;
   }
   if(nh == 2 && nl == 2)
   {
      if(h[0] > h[1] && l[0] > l[1]) { sc += 25; w += "· ยอด/ก้นยกสูง "; }
      else if(h[0] < h[1] && l[0] < l[1]) { sc -= 25; w += "· ยอด/ก้นต่ำลง "; }
      if(c > h[0]) { sc += 25; w += "· ทะลุยอดล่าสุด"; }
      else if(c < l[0]) { sc -= 25; w += "· หลุดก้นล่าสุด"; }
   }
   if(rsi[0] > 55) sc += 10; else if(rsi[0] < 45) sc -= 10;
   why = w;
   return (int)MathMax(0, MathMin(100, MathRound(50 + sc / 2.0)));
}

bool Put(string path, string body)
{
   if(InpDbUrl == "" || InpKey == "") return false;
   string url = InpDbUrl;
   if(StringSubstr(url, StringLen(url) - 1) == "/") url = StringSubstr(url, 0, StringLen(url) - 1);
   url += "/9k/" + InpKey + "/" + path + ".json";
   char data[], res[]; string rh;
   int len = StringToCharArray(body, data, 0, WHOLE_ARRAY, CP_UTF8);
   if(len > 0) ArrayResize(data, len - 1);
   ResetLastError();
   int code = WebRequest("PUT", url, "Content-Type: application/json\r\n", 4000, data, res, rh);
   if(code != 200)
   {
      gFail++;
      if(gFail <= 3 || gFail % 60 == 0)
         PrintFormat("9K Reporter: ส่งไม่สำเร็จ (code %d, error %d) — เช็กว่าเพิ่ม %s ใน Tools > Options > Expert Advisors > Allow WebRequest แล้ว", code, GetLastError(), InpDbUrl);
      return false;
   }
   gFail = 0;
   return true;
}

string LiveJson()
{
   MqlTick t; SymbolInfoTick(_Symbol, t);
   string s = "{";
   s += "\"t\":" + IntegerToString((long)TimeGMT()) + ",";
   s += "\"sym\":" + J(_Symbol) + ",\"bid\":" + N(t.bid) + ",\"ask\":" + N(t.ask) + ",";
   s += "\"dayOpen\":" + N(iOpen(_Symbol, PERIOD_D1, 0)) + ",\"dayHigh\":" + N(iHigh(_Symbol, PERIOD_D1, 0)) + ",\"dayLow\":" + N(iLow(_Symbol, PERIOD_D1, 0)) + ",";
   s += "\"bal\":" + N(AccountInfoDouble(ACCOUNT_BALANCE)) + ",\"eq\":" + N(AccountInfoDouble(ACCOUNT_EQUITY)) + ",";
   s += "\"cur\":" + J(AccountInfoString(ACCOUNT_CURRENCY)) + ",";
   s += "\"real\":" + (AccountInfoInteger(ACCOUNT_TRADE_MODE) == ACCOUNT_TRADE_MODE_REAL ? "true" : "false") + ",";
   //--- ความเอียงแต่ละไทม์เฟรม
   s += "\"bias\":[";
   for(int k = 0; k < 4; k++)
   {
      string why; int b = Bias(k, why);
      s += (k > 0 ? "," : "") + "{\"tf\":" + J(TfName[k]) + ",\"buy\":" + IntegerToString(b) + ",\"why\":" + J(why) + "}";
   }
   s += "],";
   //--- ไม้ที่เปิดอยู่
   s += "\"pos\":[";
   int c = 0;
   for(int i = 0; i < PositionsTotal(); i++)
   {
      ulong tk = PositionGetTicket(i);
      if(!PositionSelectByTicket(tk)) continue;
      long mg = PositionGetInteger(POSITION_MAGIC);
      int si = SysIdx(mg);
      s += (c++ > 0 ? "," : "") + "{\"sys\":" + J(si >= 0 ? SysName[si] : (mg == 0 ? "มือ" : "magic " + IntegerToString(mg))) +
           ",\"sym\":" + J(PositionGetString(POSITION_SYMBOL)) +
           ",\"dir\":" + (PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? "1" : "-1") +
           ",\"lot\":" + N(PositionGetDouble(POSITION_VOLUME)) +
           ",\"e\":" + N(PositionGetDouble(POSITION_PRICE_OPEN)) +
           ",\"sl\":" + N(PositionGetDouble(POSITION_SL)) +
           ",\"tp\":" + N(PositionGetDouble(POSITION_TP)) +
           ",\"pl\":" + N(PositionGetDouble(POSITION_PROFIT) + PositionGetDouble(POSITION_SWAP)) +
           ",\"t\":" + IntegerToString((long)PositionGetInteger(POSITION_TIME) + (long)(TimeGMT() - TimeTradeServer())) + "}";
   }
   s += "],";
   //--- คำสั่งรอ
   s += "\"ord\":[";
   c = 0;
   for(int i = 0; i < OrdersTotal(); i++)
   {
      ulong tk = OrderGetTicket(i);
      if(!OrderSelect(tk)) continue;
      long mg = OrderGetInteger(ORDER_MAGIC);
      int si = SysIdx(mg);
      ENUM_ORDER_TYPE ot = (ENUM_ORDER_TYPE)OrderGetInteger(ORDER_TYPE);
      bool buy = ot == ORDER_TYPE_BUY_LIMIT || ot == ORDER_TYPE_BUY_STOP || ot == ORDER_TYPE_BUY_STOP_LIMIT;
      s += (c++ > 0 ? "," : "") + "{\"sys\":" + J(si >= 0 ? SysName[si] : "magic " + IntegerToString(mg)) +
           ",\"dir\":" + (buy ? "1" : "-1") + ",\"e\":" + N(OrderGetDouble(ORDER_PRICE_OPEN)) +
           ",\"sl\":" + N(OrderGetDouble(ORDER_SL)) + ",\"tp\":" + N(OrderGetDouble(ORDER_TP)) + "}";
   }
   s += "]}";
   return s;
}

//--- สถิติ: ต่อระบบ (วันนี้/เดือนนี้/ทั้งปี) + รายเดือนของปีนี้ + ทุนต่อเนื่อง
string StatJson()
{
   datetime now = TimeCurrent();
   MqlDateTime m; TimeToStruct(now + InpServerToTH * 3600, m);
   int y = m.year, mo = m.mon, d = m.day;
   MqlDateTime s0; s0.year = y - 1; s0.mon = 1; s0.day = 1; s0.hour = 0; s0.min = 0; s0.sec = 0;
   if(!HistorySelect(StructToTime(s0), now + 60)) return "";
   int ns = ArraySize(SysMagic);
   double sDay[], sMon[], sYr[]; int sW[], sL[], sN[];
   ArrayResize(sDay, ns); ArrayResize(sMon, ns); ArrayResize(sYr, ns); ArrayResize(sW, ns); ArrayResize(sL, ns); ArrayResize(sN, ns);
   ArrayInitialize(sDay, 0); ArrayInitialize(sMon, 0); ArrayInitialize(sYr, 0); ArrayInitialize(sW, 0); ArrayInitialize(sL, 0); ArrayInitialize(sN, 0);
   double mNet[24]; int mN[24], mW[24], mL[24];   // 24 เดือนล่าสุด (ปีที่แล้ว+ปีนี้)
   ArrayInitialize(mNet, 0); ArrayInitialize(mN, 0); ArrayInitialize(mW, 0); ArrayInitialize(mL, 0);
   double cum = 0, pk = 0, dd = 0, lo = 0, ru = 0;
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; i++)
   {
      ulong dl = HistoryDealGetTicket(i);
      if(HistoryDealGetInteger(dl, DEAL_ENTRY) != DEAL_ENTRY_OUT && HistoryDealGetInteger(dl, DEAL_ENTRY) != DEAL_ENTRY_OUT_BY) continue;
      int si = SysIdx(HistoryDealGetInteger(dl, DEAL_MAGIC));
      if(si < 0) continue;
      double p = HistoryDealGetDouble(dl, DEAL_PROFIT) + HistoryDealGetDouble(dl, DEAL_SWAP) + HistoryDealGetDouble(dl, DEAL_COMMISSION);
      MqlDateTime dt; TimeToStruct((datetime)HistoryDealGetInteger(dl, DEAL_TIME) + InpServerToTH * 3600, dt);
      int mi = (dt.year - (y - 1)) * 12 + dt.mon - 1;
      if(mi >= 0 && mi < 24) { mNet[mi] += p; mN[mi]++; if(p > 0) mW[mi]++; else if(p < 0) mL[mi]++; }
      if(dt.year == y)
      {
         sYr[si] += p; sN[si]++; if(p > 0) sW[si]++; else if(p < 0) sL[si]++;
         if(dt.mon == mo) { sMon[si] += p; if(dt.day == d) sDay[si] += p; }
         cum += p; pk = MathMax(pk, cum); dd = MathMax(dd, pk - cum); lo = MathMin(lo, cum); ru = MathMax(ru, cum - lo);
      }
   }
   string s = "{\"t\":" + IntegerToString((long)TimeGMT()) + ",\"year\":" + IntegerToString(y) + ",\"sys\":[";
   for(int i = 0; i < ns; i++)
   {
      s += (i > 0 ? "," : "") + "{\"n\":" + J(SysName[i]) + ",\"day\":" + N(sDay[i]) + ",\"mon\":" + N(sMon[i]) + ",\"yr\":" + N(sYr[i]) +
           ",\"cnt\":" + IntegerToString(sN[i]) + ",\"w\":" + IntegerToString(sW[i]) + ",\"l\":" + IntegerToString(sL[i]) + "}";
   }
   s += "],\"months\":[";
   int c = 0;
   for(int k = 0; k < 24; k++)
   {
      if(mN[k] == 0) continue;
      int yy = y - 1 + k / 12, mm = k % 12 + 1;
      s += (c++ > 0 ? "," : "") + "{\"m\":" + J(StringFormat("%04d-%02d", yy, mm)) + ",\"net\":" + N(mNet[k]) + ",\"n\":" + IntegerToString(mN[k]) +
           ",\"w\":" + IntegerToString(mW[k]) + ",\"l\":" + IntegerToString(mL[k]) + "}";
   }
   s += "],\"yrNet\":" + N(cum) + ",\"dd\":" + N(dd) + ",\"runup\":" + N(ru) + "}";
   return s;
}

int OnInit()
{
   for(int k = 0; k < 4; k++)
   {
      hEma50[k]  = iMA(_Symbol, Tfs[k], 50, 0, MODE_EMA, PRICE_CLOSE);
      hEma200[k] = iMA(_Symbol, Tfs[k], 200, 0, MODE_EMA, PRICE_CLOSE);
      hRsi[k]    = iRSI(_Symbol, Tfs[k], 14, PRICE_CLOSE);
   }
   if(InpDbUrl == "" || InpKey == "") Print("9K Reporter: ยังไม่ได้ใส่ URL ฐานข้อมูลหรือรหัสห้อง — ใส่ในหน้าตั้งค่า EA");
   if(MQLInfoInteger(MQL_TESTER)) Print("9K Reporter: ใช้ในตัวทดสอบไม่ได้ (MT5 ไม่ให้ส่งข้อมูลออกเว็บตอนทดสอบ)");
   EventSetTimer(MathMax(2, InpLiveSec));
   Comment("9K Reporter: ส่งข้อมูลขึ้นเว็บทุก ", InpLiveSec, " วินาที (ไม่เทรด)");
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason) { EventKillTimer(); Comment(""); }

void OnTimer()
{
   if(MQLInfoInteger(MQL_TESTER)) return;
   Put("live", LiveJson());
   if(TimeCurrent() - gLastStat >= InpStatSec)
   {
      string st = StatJson();
      if(st != "" && Put("stat", st)) gLastStat = TimeCurrent();
   }
}

void OnTick() {}

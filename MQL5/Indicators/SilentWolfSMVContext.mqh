#ifndef SILENT_WOLF_SMV_CONTEXT_MQH
#define SILENT_WOLF_SMV_CONTEXT_MQH

enum ENUM_SW_SMV_ZONE_STATE
{
   SW_SMV_ZONE_ACTIVE = 0,
   SW_SMV_ZONE_TESTED = 1,
   SW_SMV_ZONE_BREAKER_PENDING = 2,
   SW_SMV_ZONE_BREAKER_CONFIRMED = 3,
   SW_SMV_ZONE_INVALID = 4,
   SW_SMV_ZONE_EXPIRED = 5
};

struct SW_SMV_ZONE
{
   bool valid;
   int direction;
   int state;
   datetime startTime;
   datetime confirmationTime;
   double sweptLevel;
   double low;
   double high;
};

int SMVHigherBias = SW_MARKET_BIAS_UNAVAILABLE;
datetime SMVHTFClosedBarTime = 0;
int SMVHTFCachedBias = SW_MARKET_BIAS_UNAVAILABLE;
MqlRates SMVHTFRates[];
int SMVHTFRatesCount = 0;
datetime SMVHTFZoneClosedBarTime = 0;
ENUM_TIMEFRAMES SMVZoneTimeframe = PERIOD_CURRENT;
ulong SMVZoneNextWarningAt = 0;
datetime SMVProcessedBarTime = 0;
datetime SMVAttemptedBarTime = 0;
ulong SMVNextRetryAt = 0;
double SMVIDMPrice = EMPTY_VALUE;
datetime SMVIDMTime = 0;
int SMVIDMState = SW_MARKET_BIAS_UNAVAILABLE;
double SMVRetracementPercent = EMPTY_VALUE;
bool SMVBreakerMarketShiftConfluence = false;
string SMVMarketShiftStatus = "MS?";
SW_SMV_ZONE SMVCurrentZone;

string SwSMVObjectPrefix()
{
   string key = InpZoneHistoryKey;
   uint hash = 2166136261;
   for(int i = 0; i < StringLen(key); ++i)
      hash = (hash ^ StringGetCharacter(key, i)) * 16777619;
   return "SWV_" + StringFormat("%I64d", ChartID()) + "_"
          + MQLInfoString(MQL_PROGRAM_NAME) + "_"
          + StringFormat("%08X", hash) + "_";
}

bool SwSMVInputsValid()
{
   if(InpSMVAutoHigherTimeframeMultiple < 1
      || InpSMVAutoHigherTimeframeMultiple > 12
      || InpSMVPivotBars < 1 || InpSMVPivotBars > 5
      || InpSMVRetracementMaxPercent <= 0.0
      || InpSMVRetracementMaxPercent > 50.0
      || InpSMVDojiMaxBodyPercent <= 0.0 || InpSMVDojiMaxBodyPercent > 50.0
      || InpSMVWickBodyMinRatio < 0.5 || InpSMVWickBodyMinRatio > 10.0
      || InpSMVDisplacementMinBodyPercent < 0.0
      || InpSMVDisplacementMinBodyPercent > 100.0
      || InpSMVDisplacementWindow < 1 || InpSMVDisplacementWindow > 5
      || InpSMVRetestWindow < 1 || InpSMVRetestWindow > 50
      || InpSMVLookbackBars < 30 || InpSMVLookbackBars > 1000)
      return false;

   if(InpSMVHigherTimeframe != PERIOD_CURRENT)
   {
      int chartSeconds = PeriodSeconds((ENUM_TIMEFRAMES)_Period);
      int higherSeconds = PeriodSeconds(InpSMVHigherTimeframe);
      if(chartSeconds <= 0 || higherSeconds <= chartSeconds)
         return false;
   }
   return true;
}

ENUM_TIMEFRAMES SwSMVResolveTimeframe()
{
   if(InpSMVHigherTimeframe != PERIOD_CURRENT)
      return InpSMVHigherTimeframe;

   int chartSeconds = PeriodSeconds((ENUM_TIMEFRAMES)_Period);
   if(chartSeconds <= 0)
      return PERIOD_CURRENT;
   long targetSeconds = (long)chartSeconds * InpSMVAutoHigherTimeframeMultiple;
   ENUM_TIMEFRAMES timeframes[21] =
   {
      PERIOD_M1, PERIOD_M2, PERIOD_M3, PERIOD_M4, PERIOD_M5, PERIOD_M6,
      PERIOD_M10, PERIOD_M12, PERIOD_M15, PERIOD_M20, PERIOD_M30,
      PERIOD_H1, PERIOD_H2, PERIOD_H3, PERIOD_H4, PERIOD_H6, PERIOD_H8,
      PERIOD_H12, PERIOD_D1, PERIOD_W1, PERIOD_MN1
   };
   for(int i = 0; i < ArraySize(timeframes); ++i)
   {
      int seconds = PeriodSeconds(timeframes[i]);
      if(seconds > chartSeconds && seconds >= targetSeconds)
         return timeframes[i];
   }
   return PERIOD_CURRENT;
}

bool SwSMVPivotHigh(const double &high[], const int total, const int shift)
{
   if(shift <= InpSMVPivotBars || shift + InpSMVPivotBars >= total)
      return false;
   for(int offset = 1; offset <= InpSMVPivotBars; ++offset)
   {
      if(high[shift] <= high[shift - offset]
         || high[shift] < high[shift + offset])
         return false;
   }
   return true;
}

bool SwSMVPivotLow(const double &low[], const int total, const int shift)
{
   if(shift <= InpSMVPivotBars || shift + InpSMVPivotBars >= total)
      return false;
   for(int offset = 1; offset <= InpSMVPivotBars; ++offset)
   {
      if(low[shift] >= low[shift - offset]
         || low[shift] > low[shift + offset])
         return false;
   }
   return true;
}

bool SwSMVRatesPivotHigh(const MqlRates &rates[], const int total, const int shift)
{
   if(shift < InpSMVPivotBars || shift + InpSMVPivotBars >= total)
      return false;
   for(int offset = 1; offset <= InpSMVPivotBars; ++offset)
   {
      if(rates[shift].high <= rates[shift - offset].high
         || rates[shift].high < rates[shift + offset].high)
         return false;
   }
   return true;
}

bool SwSMVRatesPivotLow(const MqlRates &rates[], const int total, const int shift)
{
   if(shift < InpSMVPivotBars || shift + InpSMVPivotBars >= total)
      return false;
   for(int offset = 1; offset <= InpSMVPivotBars; ++offset)
   {
      if(rates[shift].low >= rates[shift - offset].low
         || rates[shift].low > rates[shift + offset].low)
         return false;
   }
   return true;
}

int SwSMVCalculateRatesBias(const MqlRates &rates[], const int total)
{
   double highLatest = EMPTY_VALUE, highPrevious = EMPTY_VALUE;
   double lowLatest = EMPTY_VALUE, lowPrevious = EMPTY_VALUE;
   int highCount = 0, lowCount = 0;
   for(int shift = InpSMVPivotBars; shift + InpSMVPivotBars < total
       && (highCount < 2 || lowCount < 2); ++shift)
   {
      if(highCount < 2 && SwSMVRatesPivotHigh(rates, total, shift))
      {
         if(highCount == 0) highLatest = rates[shift].high;
         else highPrevious = rates[shift].high;
         ++highCount;
      }
      if(lowCount < 2 && SwSMVRatesPivotLow(rates, total, shift))
      {
         if(lowCount == 0) lowLatest = rates[shift].low;
         else lowPrevious = rates[shift].low;
         ++lowCount;
      }
   }
   return SwMarketStructureBias(highLatest, highPrevious, lowLatest, lowPrevious);
}

int SwSMVGetHigherBias(ENUM_TIMEFRAMES &timeframe)
{
   timeframe = SwSMVResolveTimeframe();
   int chartSeconds = PeriodSeconds((ENUM_TIMEFRAMES)_Period);
   int higherSeconds = PeriodSeconds(timeframe);
   if(timeframe == PERIOD_CURRENT || chartSeconds <= 0
      || higherSeconds <= chartSeconds)
      return SW_MARKET_BIAS_UNAVAILABLE;

   datetime closedBar = iTime(_Symbol, timeframe, 1);
   if(closedBar <= 0)
      return SW_MARKET_BIAS_UNAVAILABLE;
   if(closedBar == SMVHTFClosedBarTime
      && SMVHTFCachedBias != SW_MARKET_BIAS_UNAVAILABLE)
      return SMVHTFCachedBias;

   ArraySetAsSeries(SMVHTFRates, true);
   int requested = MathMax(InpSMVLookbackBars + InpSMVDisplacementWindow
                           + InpSMVPivotBars + 3, 30);
   int copied = CopyRates(_Symbol, timeframe, 1, requested, SMVHTFRates);
   SMVHTFRatesCount = copied > 0 ? copied : 0;
   if(copied < 8)
      return SW_MARKET_BIAS_UNAVAILABLE;
   int bias = SwSMVCalculateRatesBias(SMVHTFRates, copied);
   if(bias == SW_MARKET_BIAS_UNAVAILABLE)
      return bias;
   SMVHTFClosedBarTime = closedBar;
   SMVHTFCachedBias = bias;
   return bias;
}

string SwSMVBiasShort(const int bias)
{
   if(bias == SW_MARKET_BIAS_UNAVAILABLE) return "n/d";
   if(bias > 0) return "H";
   if(bias < 0) return "B";
   return "N";
}

string SwSMVTimeframeShort(const ENUM_TIMEFRAMES timeframe)
{
   if(timeframe == PERIOD_CURRENT) return "n/d";
   string text = EnumToString(timeframe);
   StringReplace(text, "PERIOD_", "");
   return text;
}

string SwSMVZoneStateText(const int state)
{
   if(state == SW_SMV_ZONE_ACTIVE) return "active";
   if(state == SW_SMV_ZONE_TESTED) return "testée";
   if(state == SW_SMV_ZONE_BREAKER_PENDING) return "breaker en attente";
   if(state == SW_SMV_ZONE_BREAKER_CONFIRMED) return "breaker confirmé";
   if(state == SW_SMV_ZONE_INVALID) return "invalidée";
   if(state == SW_SMV_ZONE_EXPIRED) return "expirée";
   return "n/d";
}

int SwSMVFindIDM(const int ratesTotal, const datetime &time[],
                 const double &high[], const double &low[],
                 const double &close[], const int bias, double &level,
                 datetime &pivotTime)
{
   level = EMPTY_VALUE;
   pivotTime = 0;
   if(bias == SW_MARKET_BIAS_UNAVAILABLE || bias == 0
      || !SwStructurePriceValid(StructuralHighLatest[1])
      || !SwStructurePriceValid(StructuralLowLatest[1])
      || StructuralHighLatest[1] <= StructuralLowLatest[1])
      return SW_MARKET_BIAS_UNAVAILABLE;

   int limit = MathMin(ratesTotal - 3, InpSMVLookbackBars);
   int pivot = -1;
   for(int shift = InpSMVPivotBars + 1; shift <= limit; ++shift)
   {
      if(bias > 0 && SwSMVPivotLow(low, ratesTotal, shift)
         && low[shift] > StructuralLowLatest[1]
         && low[shift] < StructuralHighLatest[1])
      {
         pivot = shift;
         level = low[shift];
         break;
      }
      if(bias < 0 && SwSMVPivotHigh(high, ratesTotal, shift)
         && high[shift] < StructuralHighLatest[1]
         && high[shift] > StructuralLowLatest[1])
      {
         pivot = shift;
         level = high[shift];
         break;
      }
   }
   if(pivot < 0)
      return SW_MARKET_BIAS_UNAVAILABLE;

   pivotTime = time[pivot];
   int state = 0;
   for(int shift = pivot - 2; shift >= 1; --shift)
   {
      if(bias > 0 && low[shift] < level)
      {
         if(close[shift] > level)
            state = 1;
         else
            state = 2;
      }
      else if(bias < 0 && high[shift] > level)
      {
         if(close[shift] < level)
            state = 1;
         else
            state = 2;
      }
   }
   return state;
}

bool SwSMVFindSweptPivot(const int bar, const int direction, const int ratesTotal,
                         const MqlRates &rates[], double &sweptLevel)
{
   sweptLevel = EMPTY_VALUE;
   int lastPivot = MathMin(ratesTotal - InpSMVPivotBars - 1,
                           bar + InpSMVLookbackBars);
   for(int pivot = bar + InpSMVPivotBars + 1; pivot <= lastPivot; ++pivot)
   {
      if(direction > 0 && SwSMVRatesPivotLow(rates, ratesTotal, pivot)
         && rates[bar].low < rates[pivot].low
         && rates[bar].close > rates[pivot].low)
      {
         sweptLevel = rates[pivot].low;
         return true;
      }
      if(direction < 0 && SwSMVRatesPivotHigh(rates, ratesTotal, pivot)
         && rates[bar].high > rates[pivot].high
         && rates[bar].close < rates[pivot].high)
      {
         sweptLevel = rates[pivot].high;
         return true;
      }
   }
   return false;
}

int SwSMVDisplacementConfirmationShift(const int bar, const int direction,
                                       const MqlRates &rates[])
{
   int oldest = MathMin(InpSMVDisplacementWindow, bar);
   for(int distance = 1; distance <= oldest; ++distance)
   {
      int shift = bar - distance;
      double range = rates[shift].high - rates[shift].low;
      if(range <= 0.0)
         continue;
      double bodyPercent = MathAbs(rates[shift].close - rates[shift].open)
                           / range * 100.0;
      bool displaced = direction > 0 ? rates[shift].close > rates[bar].high
                                      : rates[shift].close < rates[bar].low;
      if(displaced && bodyPercent >= InpSMVDisplacementMinBodyPercent)
         return shift;
   }
   return -1;
}

int SwSMVAssessZone(const int direction, const int confirmationShift,
                    const double zoneLow, const double zoneHigh,
                    const MqlRates &rates[])
{
   int state = SW_SMV_ZONE_ACTIVE;
   int breakShift = -1;
   bool tested = false;
   for(int shift = confirmationShift - 1; shift >= 0; --shift)
   {
      if(breakShift < 0)
      {
         if(direction > 0 && rates[shift].close < zoneLow)
         {
            breakShift = shift;
            state = SW_SMV_ZONE_BREAKER_PENDING;
            continue;
         }
         if(direction < 0 && rates[shift].close > zoneHigh)
         {
            breakShift = shift;
            state = SW_SMV_ZONE_BREAKER_PENDING;
            continue;
         }
         if(rates[shift].high >= zoneLow && rates[shift].low <= zoneHigh)
            tested = true;
         continue;
      }

      if(breakShift - shift > InpSMVRetestWindow)
         return SW_SMV_ZONE_EXPIRED;
      if(direction > 0)
      {
         if(rates[shift].close > zoneHigh)
            return SW_SMV_ZONE_INVALID;
         if(rates[shift].high >= zoneLow && rates[shift].close < zoneLow)
            return SW_SMV_ZONE_BREAKER_CONFIRMED;
      }
      else
      {
         if(rates[shift].close < zoneLow)
            return SW_SMV_ZONE_INVALID;
         if(rates[shift].low <= zoneHigh && rates[shift].close > zoneHigh)
            return SW_SMV_ZONE_BREAKER_CONFIRMED;
      }
   }
   if(breakShift >= 0 && breakShift > InpSMVRetestWindow)
      return SW_SMV_ZONE_EXPIRED;
   if(breakShift >= 0)
      return state;
   return tested ? SW_SMV_ZONE_TESTED : SW_SMV_ZONE_ACTIVE;
}

SW_SMV_ZONE SwSMVFindLatestZone(const int ratesTotal, const MqlRates &rates[])
{
   SW_SMV_ZONE result;
   result.valid = false;
   result.direction = 0;
   result.state = SW_SMV_ZONE_INVALID;
   result.startTime = 0;
   result.confirmationTime = 0;
   result.sweptLevel = EMPTY_VALUE;
   result.low = EMPTY_VALUE;
   result.high = EMPTY_VALUE;

   int limit = MathMin(ratesTotal - InpSMVPivotBars - 1,
                       InpSMVLookbackBars);
   for(int bar = 2; bar <= limit; ++bar)
   {
      double range = rates[bar].high - rates[bar].low;
      if(range <= 0.0)
         continue;
      double body = MathAbs(rates[bar].close - rates[bar].open);
      double bodyPercent = body / range * 100.0;
      if(bodyPercent > InpSMVDojiMaxBodyPercent)
         continue;

      for(int direction = 1; direction >= -1; direction -= 2)
      {
         double sweptLevel = EMPTY_VALUE;
         if(!SwSMVFindSweptPivot(bar, direction, ratesTotal, rates,
                                 sweptLevel))
            continue;
         double rejectionWick = direction > 0
                                ? MathMin(rates[bar].open, rates[bar].close)
                                  - rates[bar].low
                                : rates[bar].high
                                  - MathMax(rates[bar].open, rates[bar].close);
         if(rejectionWick <= 0.0
            || (body > 0.0 && rejectionWick < body * InpSMVWickBodyMinRatio))
            continue;
         int confirmationShift = SwSMVDisplacementConfirmationShift(bar, direction,
                                                                    rates);
         if(confirmationShift < 0)
            continue;

         double zoneLow = InpSMVZoneBodyOnly
                          ? MathMin(rates[bar].open, rates[bar].close)
                          : rates[bar].low;
         double zoneHigh = InpSMVZoneBodyOnly
                           ? MathMax(rates[bar].open, rates[bar].close)
                           : rates[bar].high;
         if(zoneHigh <= zoneLow)
            continue;
         int state = SwSMVAssessZone(direction, confirmationShift, zoneLow,
                                     zoneHigh, rates);
         if(state == SW_SMV_ZONE_EXPIRED || state == SW_SMV_ZONE_INVALID)
            continue;
         result.valid = true;
         result.direction = direction;
         result.state = state;
         result.startTime = rates[bar].time;
         result.confirmationTime = rates[confirmationShift].time;
         result.sweptLevel = sweptLevel;
         result.low = zoneLow;
         result.high = zoneHigh;
         return result;
      }
   }
   return result;
}

bool SwSMVUpdateHigherZone(const ENUM_TIMEFRAMES timeframe)
{
   if(timeframe == PERIOD_CURRENT)
   {
      SMVCurrentZone.valid = false;
      SMVHTFZoneClosedBarTime = 0;
      SMVZoneTimeframe = PERIOD_CURRENT;
      return true;
   }

   datetime closedBar = iTime(_Symbol, timeframe, 1);
   if(closedBar <= 0)
   {
      SMVCurrentZone.valid = false;
      return false;
   }
   if(timeframe == SMVZoneTimeframe && closedBar == SMVHTFZoneClosedBarTime)
      return true;
   if(SMVHTFRatesCount < 8)
   {
      SMVCurrentZone.valid = false;
      return false;
   }

   SMVCurrentZone = SwSMVFindLatestZone(SMVHTFRatesCount, SMVHTFRates);
   SMVZoneTimeframe = timeframe;
   SMVHTFZoneClosedBarTime = closedBar;
   return true;
}

int SwSMVMarketShiftDirection()
{
   if(MarketStructureEventType == SW_STRUCTURE_EVENT_BOS_BULLISH
      || MarketStructureEventType == SW_STRUCTURE_EVENT_CHOCH_BULLISH
      || MarketStructureEventType == SW_STRUCTURE_EVENT_RANGE_HIGH)
      return 1;
   if(MarketStructureEventType == SW_STRUCTURE_EVENT_BOS_BEARISH
      || MarketStructureEventType == SW_STRUCTURE_EVENT_CHOCH_BEARISH
      || MarketStructureEventType == SW_STRUCTURE_EVENT_RANGE_LOW)
      return -1;
   return 0;
}

string SwSMVMarketShiftStatus(const int ratesTotal,
                              const double &high[], const double &low[],
                              const double &close[])
{
   int direction = SwSMVMarketShiftDirection();
   if(direction == 0)
      return "MS?";
   int eventShift = iBarShift(_Symbol, _Period, MarketStructureEventTime, true);
   if(eventShift < 1 || eventShift >= ratesTotal
      || !SwStructurePriceValid(MarketStructureEventPrice))
      return "MS?";
   if(eventShift - 1 > InpSMVRetestWindow)
      return "MSx";
   for(int shift = eventShift - 1; shift >= 1; --shift)
   {
      if(direction > 0)
      {
         if(close[shift] < MarketStructureEventPrice)
            return "MS-";
         if(low[shift] <= MarketStructureEventPrice
            && close[shift] > MarketStructureEventPrice)
            return "MS+";
      }
      else
      {
         if(close[shift] > MarketStructureEventPrice)
            return "MS-";
         if(high[shift] >= MarketStructureEventPrice
            && close[shift] < MarketStructureEventPrice)
            return "MS+";
      }
   }
   return "MS~";
}

string SwSMVZoneTooltip()
{
   if(!SMVCurrentZone.valid)
      return "Aucune zone Doji manipulatrice confirmée.";
   bool breaker = SMVCurrentZone.state == SW_SMV_ZONE_BREAKER_PENDING
                  || SMVCurrentZone.state == SW_SMV_ZONE_BREAKER_CONFIRMED;
   int displayDirection = breaker ? -SMVCurrentZone.direction
                                  : SMVCurrentZone.direction;
   string direction = displayDirection > 0 ? "Demande" : "Offre";
   string originalDirection = SMVCurrentZone.direction > 0 ? "Demande" : "Offre";
   string text = direction + " | état: " + SwSMVZoneStateText(SMVCurrentZone.state)
                 + (breaker ? " | polarité inversée depuis " + originalDirection : "")
                 + " | TF: " + SwSMVTimeframeShort(SMVZoneTimeframe)
                 + " | bas: " + DoubleToString(SMVCurrentZone.low, _Digits)
                 + " | haut: " + DoubleToString(SMVCurrentZone.high, _Digits)
                 + " | pivot balayé: "
                 + DoubleToString(SMVCurrentZone.sweptLevel, _Digits)
                 + " | bougie manipulatrice: "
                 + TimeToString(SMVCurrentZone.startTime, TIME_DATE | TIME_MINUTES)
                 + " | confirmation: "
                 + TimeToString(SMVCurrentZone.confirmationTime,
                                TIME_DATE | TIME_MINUTES)
                 + " | règles proxy: corps <= "
                 + DoubleToString(InpSMVDojiMaxBodyPercent, 1)
                 + "%; mèche de rejet >= "
                 + DoubleToString(InpSMVWickBodyMinRatio, 1)
                 + "x le corps; sweep de pivot puis déplacement dans "
                 + IntegerToString(InpSMVDisplacementWindow) + " bougie(s)"
                 + " | structure: " + LatestMarketStructure
                 + " | MS: " + SMVMarketShiftStatus
                 + " | confluence Breaker + Market Shift: "
                 + (SMVBreakerMarketShiftConfluence ? "confirmée" : "non confirmée")
                 + ".";
   return text;
}

bool SwSMVHasBreakerMarketShiftConfluence(const string &shiftStatus)
{
   if(shiftStatus != "MS+" || !SMVCurrentZone.valid
      || SMVCurrentZone.state != SW_SMV_ZONE_BREAKER_CONFIRMED
      || !SwStructurePriceValid(MarketStructureEventPrice)
      || MarketStructureEventTime < SMVCurrentZone.startTime
      || MarketStructureEventPrice < SMVCurrentZone.low
      || MarketStructureEventPrice > SMVCurrentZone.high)
      return false;

   int shiftDirection = SwSMVMarketShiftDirection();
   return shiftDirection != 0
          && shiftDirection == -SMVCurrentZone.direction;
}

bool SwSMVSetZoneObject(const string name, const datetime startTime,
                        const datetime endTime, const double lowPrice,
                        const double highPrice, const color lineColor,
                        const string tooltip)
{
   if(ObjectFind(0, name) < 0
      && !ObjectCreate(0, name, OBJ_RECTANGLE, 0, startTime, highPrice,
                       endTime, lowPrice))
   {
      Print("SilentWolf SMV : création de zone impossible. Erreur: ", GetLastError());
      return false;
   }
   bool ok = ObjectMove(0, name, 0, startTime, highPrice)
             && ObjectMove(0, name, 1, endTime, lowPrice)
             && ObjectSetInteger(0, name, OBJPROP_COLOR, lineColor)
             && ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DOT)
             && ObjectSetInteger(0, name, OBJPROP_WIDTH, 1)
             && ObjectSetInteger(0, name, OBJPROP_BACK, true)
             && ObjectSetInteger(0, name, OBJPROP_FILL, false)
             && ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false)
             && ObjectSetInteger(0, name, OBJPROP_HIDDEN, true)
             && ObjectSetString(0, name, OBJPROP_TOOLTIP, tooltip);
   if(!ok)
   {
      int error = GetLastError();
      ObjectDelete(0, name);
      Print("SilentWolf SMV : mise à jour de zone impossible. Erreur: ", error);
   }
   return ok;
}

bool SwSMVSetLevelObject(const string name, const datetime startTime,
                         const datetime endTime, const double level,
                         const color lineColor, const string tooltip)
{
   if(ObjectFind(0, name) < 0
      && !ObjectCreate(0, name, OBJ_TREND, 0, startTime, level, endTime, level))
   {
      Print("SilentWolf SMV : création de la ligne de contexte impossible. Erreur: ",
            GetLastError());
      return false;
   }
   bool ok = ObjectMove(0, name, 0, startTime, level)
             && ObjectMove(0, name, 1, endTime, level)
             && ObjectSetInteger(0, name, OBJPROP_COLOR, lineColor)
             && ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DOT)
             && ObjectSetInteger(0, name, OBJPROP_WIDTH, 1)
             && ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, true)
             && ObjectSetInteger(0, name, OBJPROP_BACK, true)
             && ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false)
             && ObjectSetInteger(0, name, OBJPROP_HIDDEN, true)
             && ObjectSetString(0, name, OBJPROP_TOOLTIP, tooltip);
   if(!ok)
   {
      int error = GetLastError();
      ObjectDelete(0, name);
      Print("SilentWolf SMV : mise à jour de la ligne de contexte impossible. Erreur: ",
            error);
   }
   return ok;
}

void SwSMVUpdateChartObjects(const datetime &time[])
{
   if(InpInternalBufferOnly)
      return;
   string prefix = SwSMVObjectPrefix();
   string zoneName = prefix + "Zone";
   string idmName = prefix + "IDM";
   string marketShiftName = prefix + "MarketShift";
   if(InpSMVShowZones && SMVCurrentZone.valid)
   {
      color zoneColor = SMVCurrentZone.state == SW_SMV_ZONE_BREAKER_PENDING
                        || SMVCurrentZone.state == SW_SMV_ZONE_BREAKER_CONFIRMED
                        ? clrSteelBlue
                        : (SMVCurrentZone.direction > 0 ? clrPaleGreen : clrLightPink);
      SwSMVSetZoneObject(zoneName, SMVCurrentZone.startTime, time[0],
                         SMVCurrentZone.low, SMVCurrentZone.high, zoneColor,
                         SwSMVZoneTooltip());
   }
   else
      ObjectDelete(0, zoneName);

   if(SwStructurePriceValid(SMVIDMPrice) && SMVIDMTime > 0)
   {
      string state = SMVIDMState == 0 ? "intact"
                     : (SMVIDMState == 1 ? "balayé puis réintégré" : "cassé");
      string tooltip = "IDM candidate (" + state + ") | "
                       + DoubleToString(SMVIDMPrice, _Digits)
                       + " | pivot: "
                       + TimeToString(SMVIDMTime, TIME_DATE | TIME_MINUTES)
                       + ". Proxy OHLC; les ordres et stops réels ne sont pas observés.";
      SwSMVSetLevelObject(idmName, SMVIDMTime, time[0], SMVIDMPrice,
                           clrSlateBlue, tooltip);
   }
   else
      ObjectDelete(0, idmName);

   int marketShiftDirection = SwSMVMarketShiftDirection();
   if(marketShiftDirection != 0 && MarketStructureEventTime > 0
      && SwStructurePriceValid(MarketStructureEventPrice))
   {
      string tooltip = "Market Shift | "
                       + SwMarketStructureEventName(MarketStructureEventType)
                       + " | retest: " + SMVMarketShiftStatus
                       + " | confluence Breaker: "
                       + (SMVBreakerMarketShiftConfluence
                          ? "confirmée" : "non confirmée");
      SwSMVSetLevelObject(marketShiftName, MarketStructureEventTime, time[0],
                          MarketStructureEventPrice, clrOrange, tooltip);
   }
   else
      ObjectDelete(0, marketShiftName);
}

void SwSMVUpdateContext(const int ratesTotal, const datetime &time[],
                        const double &open[], const double &high[],
                        const double &low[], const double &close[])
{
   if(ratesTotal < 5 || ArraySize(StructuralHighLatest) != ratesTotal
      || ArraySize(StructuralLowLatest) != ratesTotal)
      return;
   if(SMVProcessedBarTime == time[1]
      || (SMVAttemptedBarTime == time[1] && SMVNextRetryAt > 0
          && GetTickCount64() < SMVNextRetryAt))
      return;
   SMVAttemptedBarTime = time[1];

   ENUM_TIMEFRAMES higherTimeframe = PERIOD_CURRENT;
   int higherBias = SwSMVGetHigherBias(higherTimeframe);
   SMVHigherBias = higherBias;
   bool higherDataUnavailable = higherTimeframe != PERIOD_CURRENT
                                && higherBias == SW_MARKET_BIAS_UNAVAILABLE;
   bool higherZoneUnavailable = false;
   if(higherTimeframe != PERIOD_CURRENT
      && !SwSMVUpdateHigherZone(higherTimeframe))
   {
      higherZoneUnavailable = true;
      ulong now = GetTickCount64();
      if(now >= SMVZoneNextWarningAt)
      {
         Print("SilentWolf SMV : données HTF indisponibles pour les zones demande/offre ; nouvelle tentative.");
         SMVZoneNextWarningAt = now + 60000;
      }
   }
   else if(higherTimeframe == PERIOD_CURRENT)
      SwSMVUpdateHigherZone(PERIOD_CURRENT);
   else
      SMVZoneNextWarningAt = 0;
   int ltfBias = MarketStructureEffectiveBias;
   bool aligned = higherBias != SW_MARKET_BIAS_UNAVAILABLE && ltfBias != 0
                  && ltfBias != SW_MARKET_BIAS_UNAVAILABLE
                  && higherBias == ltfBias;
   bool divergent = higherBias != SW_MARKET_BIAS_UNAVAILABLE && ltfBias != 0
                    && ltfBias != SW_MARKET_BIAS_UNAVAILABLE
                    && higherBias != ltfBias;
   string relation = aligned ? "OF+" : (divergent ? "OF-" : "OF?");
   LatestMarketStructure = "LTF " + SwSMVBiasShort(ltfBias)
                           + " / " + SwSMVTimeframeShort(higherTimeframe)
                           + " " + SwSMVBiasShort(higherBias) + " " + relation;

   SMVRetracementPercent = EMPTY_VALUE;
   double swingHigh = StructuralHighLatest[1];
   double swingLow = StructuralLowLatest[1];
   if(SwStructurePriceValid(swingHigh) && SwStructurePriceValid(swingLow)
      && swingHigh > swingLow)
   {
      double range = swingHigh - swingLow;
      if(ltfBias > 0)
         SMVRetracementPercent = MathMax(0.0, swingHigh - close[1]) / range * 100.0;
      else if(ltfBias < 0)
         SMVRetracementPercent = MathMax(0.0, close[1] - swingLow) / range * 100.0;
   }

   if(SwStructurePriceValid(swingHigh) && SwStructurePriceValid(swingLow)
      && swingHigh > swingLow)
   {
      double equilibrium = swingLow + (swingHigh - swingLow) / 2.0;
      string retracement = MathIsValidNumber(SMVRetracementPercent)
                           && SMVRetracementPercent != EMPTY_VALUE
                           ? " / R " + DoubleToString(SMVRetracementPercent, 1)
                             + "% ("
                             + (SMVRetracementPercent <= InpSMVRetracementMaxPercent
                                ? (InpSMVRetracementMaxPercent == 20 ? "80/20"
                                   : "<= " + IntegerToString(InpSMVRetracementMaxPercent) + "%")
                                : "> " + IntegerToString(InpSMVRetracementMaxPercent) + "%")
                             + ")"
                           : "";
      LatestMarketStructureRange = "H " + DoubleToString(swingHigh, _Digits)
                                   + " / L " + DoubleToString(swingLow, _Digits)
                                   + " / EQ50 " + DoubleToString(equilibrium, _Digits)
                                   + retracement;
   }
   else
      LatestMarketStructureRange = "n/d";

   int idmState = SwSMVFindIDM(ratesTotal, time, high, low, close, ltfBias,
                               SMVIDMPrice, SMVIDMTime);
   SMVIDMState = idmState;
   string shiftStatus = SwSMVMarketShiftStatus(ratesTotal, high, low, close);
   SMVMarketShiftStatus = shiftStatus;
   SMVBreakerMarketShiftConfluence =
      SwSMVHasBreakerMarketShiftConfluence(shiftStatus);
   if(SwSMVMarketShiftDirection() != 0)
   {
      string mode = InpStructureBreakMode == SW_STRUCTURE_BREAK_CLOSE
                    ? "clôture (type 1)" : "mèche (type 2)";
      string price = SwStructurePriceValid(MarketStructureEventPrice)
                     ? " @ " + DoubleToString(MarketStructureEventPrice, _Digits) : "";
      LatestMarketStructureEvent = SwMarketStructureEventName(MarketStructureEventType)
                                   + " " + mode + price + " | "
                                   + TimeToString(MarketStructureEventTime,
                                                  TIME_DATE | TIME_MINUTES)
                                   + " | MS " + shiftStatus
                                   + " | BB+MS "
                                   + (SMVBreakerMarketShiftConfluence
                                      ? "confirmée" : "non confirmée");
   }

   if(higherDataUnavailable || higherZoneUnavailable)
      SMVNextRetryAt = GetTickCount64() + 5000;
   else
   {
      SMVProcessedBarTime = time[1];
      SMVNextRetryAt = 0;
   }
   SwSMVUpdateChartObjects(time);
}

void SwSMVDeleteChartObjects()
{
   ObjectsDeleteAll(0, SwSMVObjectPrefix());
}

#endif

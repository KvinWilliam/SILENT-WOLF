#ifndef SILENT_WOLF_SMV_CONTEXT_MQH
#define SILENT_WOLF_SMV_CONTEXT_MQH

datetime SMVHTFClosedBarTime = 0;
int SMVHTFCachedBias = SW_MARKET_BIAS_UNAVAILABLE;
MqlRates SMVHTFRates[];
datetime SMVProcessedBarTime = 0;
datetime SMVAttemptedBarTime = 0;
ulong SMVNextRetryAt = 0;
double SMVRetracementPercent = EMPTY_VALUE;

bool SwSMVRetryDue()
{
   return SMVNextRetryAt > 0 && GetTickCount64() >= SMVNextRetryAt;
}

bool SwSMVInputsValid()
{
   if(InpSMVAutoHigherTimeframeMultiple < 1
      || InpSMVAutoHigherTimeframeMultiple > 12
      || InpSMVPivotBars < 1 || InpSMVPivotBars > 5
      || InpSMVRetracementMaxPercent <= 0.0
      || InpSMVRetracementMaxPercent > 50.0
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
   int requested = MathMax(InpSMVLookbackBars + InpSMVPivotBars + 3, 30);
   int copied = CopyRates(_Symbol, timeframe, 1, requested, SMVHTFRates);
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

void SwSMVUpdateContext(const int ratesTotal, const datetime &time[],
                        const double &close[])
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
   bool higherDataUnavailable = higherTimeframe != PERIOD_CURRENT
                                && higherBias == SW_MARKET_BIAS_UNAVAILABLE;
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

   if(higherDataUnavailable)
      SMVNextRetryAt = GetTickCount64() + 5000;
   else
   {
      SMVProcessedBarTime = time[1];
      SMVNextRetryAt = 0;
   }
}

#endif

#ifndef SILENT_WOLF_MARKET_STRUCTURE_MQH
#define SILENT_WOLF_MARKET_STRUCTURE_MQH

enum ENUM_SW_MARKET_STRUCTURE_EVENT
{
   SW_STRUCTURE_EVENT_UNAVAILABLE = -1,
   SW_STRUCTURE_EVENT_NONE = 0,
   SW_STRUCTURE_EVENT_BOS_BULLISH = 1,
   SW_STRUCTURE_EVENT_BOS_BEARISH = 2,
   SW_STRUCTURE_EVENT_CHOCH_BULLISH = 3,
   SW_STRUCTURE_EVENT_CHOCH_BEARISH = 4,
   SW_STRUCTURE_EVENT_RANGE_HIGH = 5,
   SW_STRUCTURE_EVENT_RANGE_LOW = 6,
   SW_STRUCTURE_EVENT_AMBIGUOUS = 7
};

const int SW_MARKET_BIAS_UNAVAILABLE = 2;

string LatestMarketStructure = "n/d";
string LatestMarketStructureEvent = "Aucun événement";
string LatestMarketStructureRange = "n/d";
datetime MarketStructureProcessedBarTime = 0;
datetime MarketStructureEventTime = 0;
double MarketStructureEventPrice = EMPTY_VALUE;
int MarketStructureEventType = SW_STRUCTURE_EVENT_NONE;
int MarketStructureEffectiveBias = SW_MARKET_BIAS_UNAVAILABLE;
int MarketStructureObservedBias = SW_MARKET_BIAS_UNAVAILABLE;

bool SwStructurePriceValid(const double price)
{
   return MathIsValidNumber(price) && price != EMPTY_VALUE;
}

int SwMarketStructureBias(const double highLatest, const double highPrevious,
                          const double lowLatest, const double lowPrevious)
{
   if(!SwStructurePriceValid(highLatest) || !SwStructurePriceValid(highPrevious)
      || !SwStructurePriceValid(lowLatest) || !SwStructurePriceValid(lowPrevious))
      return SW_MARKET_BIAS_UNAVAILABLE;
   if(highLatest > highPrevious && lowLatest > lowPrevious)
      return 1;
   if(highLatest < highPrevious && lowLatest < lowPrevious)
      return -1;
   return 0;
}

int SwClassifyStructureBreak(const int bias, const double swingHigh, const double swingLow,
                             const double previousHigh, const double previousLow,
                             const double previousClose, const double currentHigh,
                             const double currentLow, const double currentClose,
                             const int breakMode)
{
   if(bias < -1 || bias > 1
      || (breakMode != SW_STRUCTURE_BREAK_CLOSE && breakMode != SW_STRUCTURE_BREAK_WICK)
      || !SwStructurePriceValid(swingHigh) || !SwStructurePriceValid(swingLow)
      || swingHigh <= swingLow || !SwStructurePriceValid(previousHigh)
      || !SwStructurePriceValid(previousLow) || !SwStructurePriceValid(previousClose)
      || !SwStructurePriceValid(currentHigh) || !SwStructurePriceValid(currentLow)
      || !SwStructurePriceValid(currentClose) || previousHigh < previousLow
      || currentHigh < currentLow || previousClose > previousHigh
      || previousClose < previousLow || currentClose > currentHigh
      || currentClose < currentLow)
      return SW_STRUCTURE_EVENT_UNAVAILABLE;

   bool highBrokenBefore = breakMode == SW_STRUCTURE_BREAK_CLOSE
                           ? previousClose > swingHigh : previousHigh > swingHigh;
   bool lowBrokenBefore = breakMode == SW_STRUCTURE_BREAK_CLOSE
                          ? previousClose < swingLow : previousLow < swingLow;
   bool highBrokenNow = breakMode == SW_STRUCTURE_BREAK_CLOSE
                        ? currentClose > swingHigh : currentHigh > swingHigh;
   bool lowBrokenNow = breakMode == SW_STRUCTURE_BREAK_CLOSE
                       ? currentClose < swingLow : currentLow < swingLow;
   bool newHighBreak = highBrokenNow && !highBrokenBefore;
   bool newLowBreak = lowBrokenNow && !lowBrokenBefore;

   if(newHighBreak && newLowBreak)
      return SW_STRUCTURE_EVENT_AMBIGUOUS;
   if(newHighBreak)
   {
      if(bias > 0) return SW_STRUCTURE_EVENT_BOS_BULLISH;
      if(bias < 0) return SW_STRUCTURE_EVENT_CHOCH_BULLISH;
      return SW_STRUCTURE_EVENT_RANGE_HIGH;
   }
   if(newLowBreak)
   {
      if(bias < 0) return SW_STRUCTURE_EVENT_BOS_BEARISH;
      if(bias > 0) return SW_STRUCTURE_EVENT_CHOCH_BEARISH;
      return SW_STRUCTURE_EVENT_RANGE_LOW;
   }
   return SW_STRUCTURE_EVENT_NONE;
}

string SwMarketStructureBiasText(const int bias)
{
   if(bias == SW_MARKET_BIAS_UNAVAILABLE) return "n/d";
   if(bias > 0) return "Haussière (HH/HL)";
   if(bias < 0) return "Baissière (LH/LL)";
   if(bias == 0) return "Neutre";
   return "n/d";
}

string SwMarketStructureEventName(const int eventType)
{
   if(eventType == SW_STRUCTURE_EVENT_BOS_BULLISH) return "BOS haussier";
   if(eventType == SW_STRUCTURE_EVENT_BOS_BEARISH) return "BOS baissier";
   if(eventType == SW_STRUCTURE_EVENT_CHOCH_BULLISH) return "ChoCh haussier";
   if(eventType == SW_STRUCTURE_EVENT_CHOCH_BEARISH) return "ChoCh baissier";
   if(eventType == SW_STRUCTURE_EVENT_RANGE_HIGH) return "Cassure haute sans biais";
   if(eventType == SW_STRUCTURE_EVENT_RANGE_LOW) return "Cassure basse sans biais";
   if(eventType == SW_STRUCTURE_EVENT_AMBIGUOUS) return "Cassure double ambiguë";
   return "Aucun événement";
}

void SwSetMarketStructureEvent(const int eventType, const datetime eventTime,
                               const double level)
{
   if(eventType == SW_STRUCTURE_EVENT_NONE || eventType == SW_STRUCTURE_EVENT_UNAVAILABLE)
      return;
   MarketStructureEventType = eventType;
   MarketStructureEventTime = eventTime;
   MarketStructureEventPrice = eventType == SW_STRUCTURE_EVENT_AMBIGUOUS
                               ? EMPTY_VALUE : level;
   string mode = InpStructureBreakMode == SW_STRUCTURE_BREAK_CLOSE
                 ? "clôture (type 1)" : "mèche (type 2)";
   string price = SwStructurePriceValid(MarketStructureEventPrice)
                  ? " @ " + DoubleToString(MarketStructureEventPrice, _Digits) : "";
   LatestMarketStructureEvent = SwMarketStructureEventName(eventType) + " " + mode + price
                                + " | " + TimeToString(eventTime, TIME_DATE | TIME_MINUTES);
}

void SwUpdateMarketStructureContext(const int ratesTotal, const datetime &time[],
                                    const double &high[], const double &low[],
                                    const double &close[], const bool replay)
{
   if(ratesTotal < 4 || ArraySize(StructuralHighLatest) != ratesTotal
      || ArraySize(StructuralHighPrevious) != ratesTotal
      || ArraySize(StructuralLowLatest) != ratesTotal
      || ArraySize(StructuralLowPrevious) != ratesTotal)
   {
      LatestMarketStructure = "n/d";
      LatestMarketStructureEvent = "n/d";
      LatestMarketStructureRange = "n/d";
      MarketStructureProcessedBarTime = 0;
      return;
   }

   if(replay || MarketStructureProcessedBarTime == 0)
   {
      MarketStructureEventType = SW_STRUCTURE_EVENT_NONE;
      MarketStructureEventTime = 0;
      MarketStructureEventPrice = EMPTY_VALUE;
      LatestMarketStructureEvent = "Aucun événement";
      MarketStructureEffectiveBias = SW_MARKET_BIAS_UNAVAILABLE;
      MarketStructureObservedBias = SW_MARKET_BIAS_UNAVAILABLE;

      for(int bar = ratesTotal - 2; bar >= 1; --bar)
      {
         int context = bar + 1;
         int confirmedBias = SwMarketStructureBias(StructuralHighLatest[context],
                                                    StructuralHighPrevious[context],
                                                    StructuralLowLatest[context],
                                                    StructuralLowPrevious[context]);
         if(confirmedBias != SW_MARKET_BIAS_UNAVAILABLE)
         {
            if(confirmedBias == 0)
               MarketStructureEffectiveBias = 0;
            else if(MarketStructureObservedBias == SW_MARKET_BIAS_UNAVAILABLE
                    || confirmedBias != MarketStructureObservedBias)
               MarketStructureEffectiveBias = confirmedBias;
            MarketStructureObservedBias = confirmedBias;
         }

         int eventType = SwClassifyStructureBreak(MarketStructureEffectiveBias,
                            StructuralHighLatest[context], StructuralLowLatest[context],
                            high[context], low[context], close[context],
                            high[bar], low[bar], close[bar], InpStructureBreakMode);
         if(eventType == SW_STRUCTURE_EVENT_UNAVAILABLE
            || eventType == SW_STRUCTURE_EVENT_NONE)
            continue;
         double level = eventType == SW_STRUCTURE_EVENT_BOS_BULLISH
                        || eventType == SW_STRUCTURE_EVENT_CHOCH_BULLISH
                        || eventType == SW_STRUCTURE_EVENT_RANGE_HIGH
                        ? StructuralHighLatest[context] : StructuralLowLatest[context];
         SwSetMarketStructureEvent(eventType, time[bar], level);
         if(eventType == SW_STRUCTURE_EVENT_CHOCH_BULLISH)
            MarketStructureEffectiveBias = 1;
         else if(eventType == SW_STRUCTURE_EVENT_CHOCH_BEARISH)
            MarketStructureEffectiveBias = -1;
      }
   }
   else if(MarketStructureProcessedBarTime != time[1])
   {
      int context = 2;
      int confirmedBias = SwMarketStructureBias(StructuralHighLatest[context],
                                                 StructuralHighPrevious[context],
                                                 StructuralLowLatest[context],
                                                 StructuralLowPrevious[context]);
      if(confirmedBias != SW_MARKET_BIAS_UNAVAILABLE)
      {
         if(confirmedBias == 0)
            MarketStructureEffectiveBias = 0;
         else if(MarketStructureObservedBias == SW_MARKET_BIAS_UNAVAILABLE
                 || confirmedBias != MarketStructureObservedBias)
            MarketStructureEffectiveBias = confirmedBias;
         MarketStructureObservedBias = confirmedBias;
      }

      int eventType = SwClassifyStructureBreak(MarketStructureEffectiveBias,
                         StructuralHighLatest[context], StructuralLowLatest[context],
                         high[context], low[context], close[context],
                         high[1], low[1], close[1], InpStructureBreakMode);
      if(eventType != SW_STRUCTURE_EVENT_UNAVAILABLE
         && eventType != SW_STRUCTURE_EVENT_NONE)
      {
         double level = eventType == SW_STRUCTURE_EVENT_BOS_BULLISH
                        || eventType == SW_STRUCTURE_EVENT_CHOCH_BULLISH
                        || eventType == SW_STRUCTURE_EVENT_RANGE_HIGH
                        ? StructuralHighLatest[context] : StructuralLowLatest[context];
         SwSetMarketStructureEvent(eventType, time[1], level);
         if(eventType == SW_STRUCTURE_EVENT_CHOCH_BULLISH)
            MarketStructureEffectiveBias = 1;
         else if(eventType == SW_STRUCTURE_EVENT_CHOCH_BEARISH)
            MarketStructureEffectiveBias = -1;
      }
   }

   int currentBias = SwMarketStructureBias(StructuralHighLatest[1],
                                           StructuralHighPrevious[1],
                                           StructuralLowLatest[1],
                                           StructuralLowPrevious[1]);
   if(currentBias != SW_MARKET_BIAS_UNAVAILABLE)
   {
      if(currentBias == 0)
         MarketStructureEffectiveBias = 0;
      else if(MarketStructureObservedBias == SW_MARKET_BIAS_UNAVAILABLE
              || currentBias != MarketStructureObservedBias)
         MarketStructureEffectiveBias = currentBias;
      MarketStructureObservedBias = currentBias;
   }
   LatestMarketStructure = SwMarketStructureBiasText(MarketStructureEffectiveBias);

   double swingHigh = StructuralHighLatest[1];
   double swingLow = StructuralLowLatest[1];
   if(SwStructurePriceValid(swingHigh) && SwStructurePriceValid(swingLow)
      && swingHigh > swingLow)
   {
      double equilibrium = swingLow + (swingHigh - swingLow) / 2.0;
      LatestMarketStructureRange = "H " + DoubleToString(swingHigh, _Digits)
                                   + " / L " + DoubleToString(swingLow, _Digits)
                                   + " / EQ50 " + DoubleToString(equilibrium, _Digits);
   }
   else
      LatestMarketStructureRange = "n/d";

   MarketStructureProcessedBarTime = time[1];
}

#endif

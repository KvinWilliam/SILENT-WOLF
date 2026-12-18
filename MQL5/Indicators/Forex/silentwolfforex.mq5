#property strict
#property indicator_chart_window
#property version   "1.00"
#property indicator_buffers 5
#property indicator_plots   5

#property indicator_label1  "Bullish pin bar fusion"
#property indicator_type1   DRAW_NONE
#property indicator_color1  clrLimeGreen
#property indicator_width1  2

#property indicator_label2  "Bearish pin bar fusion"
#property indicator_type2   DRAW_NONE
#property indicator_color2  clrTomato
#property indicator_width2  2

#property indicator_type3   DRAW_NONE
#property indicator_type4   DRAW_NONE
#property indicator_type5   DRAW_NONE

// Buffers 2-4 are hidden multi-timeframe alert outputs.

enum ENUM_STOP_BUFFER_MODE
{
   STOP_BUFFER_FIXED_POINTS = 0,
   STOP_BUFFER_ATR = 1
};

enum ENUM_SW_STRUCTURE_BREAK_MODE
{
   SW_STRUCTURE_BREAK_CLOSE = 0,
   SW_STRUCTURE_BREAK_WICK = 1
};

enum ENUM_ZONE_MATCH_MODE
{
   ZONE_BODY_OR_WICK_OVERLAP = 0,
   ZONE_BODY_OVERLAP = 1,
   ZONE_WICK_OVERLAP = 2,
   ZONE_BODY_AND_WICK_OVERLAP = 3,
   ZONE_DIRECTIONAL_WICK_OVERLAP = 4
};

enum ENUM_REJECTION_REASON
{
   REJECT_NONE = 0,
   REJECT_SWING,
   REJECT_ZONE,
   REJECT_CONFIRMATION,
   REJECT_STOP,
   REJECT_GEOMETRY,
   REJECT_DATA,
   REJECT_RANGE,
   REJECT_FORCE
};

struct ChartZone
{
   ulong id;
   datetime start;
   datetime end;
   double low;
   double high;
   int direction;
};

enum ENUM_ZONE_HISTORY_KIND
{
   ZONE_HISTORY_UPSERT = 1,
   ZONE_HISTORY_DELETE = 2,
   ZONE_HISTORY_RESET = 3
};

struct ZoneHistoryRecord
{
   int version;
   int kind;
   long eventTime;
   ulong id;
   long start;
   long end;
   double low;
   double high;
   int direction;
};

// P4 : etat d'une lecture de buffer d'indicateur.
//  OK          : valeur exploitable.
//  PENDING     : l'indicateur n'a pas fini de calculer -> relance utile.
//  UNAVAILABLE : serie calculee mais barre sans valeur (debut d'historique)
//                -> rejet du signal, sans relance ni trace repetee.
enum ENUM_INDICATOR_READ
{
   INDICATOR_READ_OK = 0,
   INDICATOR_READ_PENDING = 1,
   INDICATOR_READ_UNAVAILABLE = 2
};

input bool   InpInternalBufferOnly  = false;     // Instance interne de surveillance multi-TF
input long   InpInternalSourceChartId = 0;       // Graphique source des zones pour les lecteurs internes
input double InpWickBodyRatio       = 2.0;       // Dominant wick / body: strictly greater than this ratio
input double InpArrowOffsetRangeRatio = 0.10;      // Automatic arrow distance as a fraction of candle range
input string InpBullishZonePrefix    = "Zone_Haussière_"; // Préfixe des zones d'achat
input string InpBearishZonePrefix    = "Zone_Baissière_"; // Préfixe des zones de vente
input bool   InpExtendZonesRight     = true;      // Zone active après son bord droit
input ENUM_ZONE_MATCH_MODE InpZoneMatchMode = ZONE_DIRECTIONAL_WICK_OVERLAP;
input ENUM_STOP_BUFFER_MODE InpStopBufferMode = STOP_BUFFER_FIXED_POINTS;
input double InpStopBufferPoints    = 1.0;       // Fixed stop buffer in points
input int    InpAtrPeriod            = 14;        // ATR period for stop buffer
input double InpAtrMultiplier        = 0.10;      // ATR fraction beyond pin-bar extreme
input double InpRsiOversold          = 30.0;
input double InpRsiOverbought        = 70.0;
input double InpMinWickRangeRatio    = 0.0;       // 0 = off ; hypothèse à tester : 0.60
input double InpMaxOppositeWickRatio = 1.0;       // 1 = off ; hypothèse à tester : 0.25
input bool   InpEnableSound          = true;
input string InpSoundFile            = "alert.wav";
input bool   InpEnablePush           = true;     // Requires MT5 notifications configured
input bool   InpEnableAlertPopup     = true;     // C9 : fenêtre Alert() du terminal
input bool   InpEnableEmail          = false;    // C9 : SendMail (onglet Email du terminal)
input double InpHaramiCrossMaxBodyRatio = 0.10; // Corps du doji / amplitude maximale
input bool   InpRejectIfStopTouched  = true;     // C3 : invalider si la confirmation touche le stop
input bool   InpRequireCloseBeyondPattern = true; // C4 : clôture au-delà du pattern, tous types
input double InpMinRangeAtr          = 0.0;      // C6 : range mini de la pin bar en ATR (0 = off)
input int    InpMaxSignalAgeBars     = 10;       // Repli autres unités; 0 = expiration désactivée
input int    InpMaxSignalAgeBarsM5   = 12;       // M5; 0 = expiration désactivée
input int    InpMaxSignalAgeBarsM15  = 8;        // M15; 0 = expiration désactivée
input int    InpMaxSignalAgeBarsM30  = 6;        // M30; 0 = expiration désactivée
input int    InpMaxSignalAgeBarsH1   = 6;        // H1; 0 = expiration désactivée
input bool   InpIncludeSpreadInRisk  = false;    // C12 : inclure le spread courant dans le risque
input bool   InpShowTable            = true;     // P6 : afficher le panneau de confirmations
// A1 : inside bar activée par défaut avec validation de la pin fusionnée.
// Définition retenue (convention courante, PAS une norme) : range de la
// bougie inside entièrement contenu dans celui de la mère. La couleur des
// bougies est sans importance. Ce n'est PAS un Harami (corps + couleurs).
input double InpInsideBarMaxRatio       = 1.0;   // A1 : range inside / range mère maximum
input bool   InpAutoCompactTable        = true;  // Adapter le nombre de lignes à la hauteur du graphique
// C-R1 : false (défaut) = alerte d'ENTRÉE uniquement à l'ouverture de barre
// (avec rattrapage si des données d'indicateur manquaient alors). true =
// une modification de zone en cours de barre peut aussi émettre l'alerte
// (comportement P3 antérieur).
input bool   InpAlertOnZoneChange       = false; // C-R1 : alerter aussi en cours de barre
input string InpZoneHistoryKey          = "main"; // Identifiant stable du jeu de zones archivé
input string InpAlertTimeframes         = "ALL"; // Compatibilite anciens reglages ; tous les TF sont surveilles
input bool   InpInternalVisualAlerts    = false; // Réservé aux instances internes d'alerte
input int    InpElderEmaPeriod          = 13;
input ENUM_SW_STRUCTURE_BREAK_MODE InpStructureBreakMode = SW_STRUCTURE_BREAK_CLOSE;
input group "Force Index (Elder)"
input int InpForceIndexShortPeriod = 2;  // EMA court terme, Force Index sur volume tick
input int InpForceIndexTrendPeriod = 13; // EMA intermédiaire, Force Index sur volume tick
input datetime InpInternalReplayFrom = 0; // Réservé aux lecteurs internes
input group "Contexte Smart Money Vision"
input ENUM_TIMEFRAMES InpSMVHigherTimeframe = PERIOD_CURRENT; // PERIOD_CURRENT = auto
input int InpSMVAutoHigherTimeframeMultiple = 4;
input int InpSMVPivotBars = 2;
input int InpSMVRetracementMaxPercent = 20;
input int InpSMVLookbackBars = 300;

input group "Sessions de marché"
input int   BrokerGMTOffset = 2;    // Décalage GMT du serveur broker (heures, ex: 2 hiver / 3 été)
input int   DaysToShow      = 5;    // Nombre de jours affichés
input bool  FillRectangles  = true; // Remplir les rectangles
input bool  ShowLabels      = true; // Afficher le nom de la session
input bool  ShowAsia        = true;
input int   AsiaStart       = 0;    // Heure GMT début
input int   AsiaEnd         = 9;    // Heure GMT fin
input color AsiaColor       = clrDodgerBlue;
input bool  ShowFrankfurt   = true;
input int   FrankfurtStart  = 7;
input int   FrankfurtEnd    = 16;
input color FrankfurtColor  = clrGold;
input bool  ShowLondon      = true;
input int   LondonStart     = 8;
input int   LondonEnd       = 17;
input color LondonColor     = clrLimeGreen;
input bool  ShowNewYork     = true;
input int   NewYorkStart    = 13;
input int   NewYorkEnd      = 22;
input color NewYorkColor    = clrTomato;
const string SessionObjectPrefix = "TS_";

double BullishBuffer[];
double BearishBuffer[];
double SignalReadyBuffer[];
double ForceExitBuffer[];
double ForceExitReadyBuffer[];
int StructuralDirection[];
int StructuralExtremeIndex[];
double StructuralHighLatest[], StructuralHighPrevious[];
double StructuralLowLatest[], StructuralLowPrevious[];
// BEGIN INLINE SilentWolfMarketStructure.mqh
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
// END INLINE SilentWolfMarketStructure.mqh
// BEGIN INLINE SilentWolfSMVContext.mqh
#ifndef SILENT_WOLF_SMV_CONTEXT_MQH
#define SILENT_WOLF_SMV_CONTEXT_MQH

datetime SMVHTFClosedBarTime = 0;
int SMVHTFCachedBias = SW_MARKET_BIAS_UNAVAILABLE;
MqlRates SMVHTFRates[];
datetime SMVProcessedBarTime = 0;
datetime SMVAttemptedBarTime = 0;
ulong SMVNextRetryAt = 0;
double SMVRetracementPercent = EMPTY_VALUE;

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
// END INLINE SilentWolfSMVContext.mqh
// BEGIN INLINE SilentWolfLegacyCleanup.mqh
#ifndef SILENT_WOLF_LEGACY_CLEANUP_MQH
#define SILENT_WOLF_LEGACY_CLEANUP_MQH

bool SwIsLegacySMVName(const string name, const string prefix)
{
   if(StringFind(name, prefix) != 0)
      return false;
   string suffix = StringSubstr(name, StringLen(prefix));
   if(StringLen(suffix) < 10 || StringSubstr(suffix, 8, 1) != "_")
      return false;
   for(int i = 0; i < 8; ++i)
   {
      ushort ch = StringGetCharacter(suffix, i);
      if((ch < '0' || ch > '9') && (ch < 'A' || ch > 'F'))
         return false;
   }
   string kind = StringSubstr(suffix, 9);
   return kind == "Zone" || kind == "IDM" || kind == "MarketShift";
}

bool SwDeleteLegacyOverlays(const string autoPrefix, const string equalPrefix,
                            const string swingPrefix, const string periodPrefix)
{
   string smvPrefix = "SWV_" + StringFormat("%I64d", ChartID()) + "_"
                      + MQLInfoString(MQL_PROGRAM_NAME) + "_";
   int total = ObjectsTotal(0, 0, -1);
   if(total < 0)
   {
      Print("SilentWolf : impossible de lire les anciens objets. Erreur: ", GetLastError());
      return false;
   }
   bool ok = true;
   for(int i = total - 1; i >= 0; --i)
   {
      string name = ObjectName(0, i, 0, -1);
      if(name == "")
      {
         Print("SilentWolf : impossible de lire le nom d'un objet. Erreur: ", GetLastError());
         ok = false;
         continue;
      }
      if(StringFind(name, InpBullishZonePrefix) == 0
         || StringFind(name, InpBearishZonePrefix) == 0)
         continue;
      bool autoLine = StringFind(name, autoPrefix) == 0;
      bool equalLine = StringFind(name, equalPrefix) == 0;
      bool swingMarker = StringFind(name, swingPrefix) == 0;
      bool periodLine = StringFind(name, periodPrefix) == 0;
      bool smvObject = SwIsLegacySMVName(name, smvPrefix);
      bool oldRange = name == "SilentWolfCurrentStructureRangeForex"
                      || name == "SilentWolfCurrentStructureRangeIndices";
      if(!autoLine && !equalLine && !swingMarker && !periodLine && !smvObject && !oldRange)
         continue;
      long type, hidden, selectable;
      if(!ObjectGetInteger(0, name, OBJPROP_TYPE, 0, type)
         || !ObjectGetInteger(0, name, OBJPROP_HIDDEN, 0, hidden)
         || !ObjectGetInteger(0, name, OBJPROP_SELECTABLE, 0, selectable))
      {
         Print("SilentWolf : impossible de vérifier l'ancien objet ", name, ". Erreur: ", GetLastError());
         ok = false;
         continue;
      }
      if(hidden != 1 || selectable != 0)
         continue;
      bool expectedType = ((autoLine || equalLine) && type == OBJ_TREND)
                          || (swingMarker && type == OBJ_ARROW)
                          || (periodLine && type == OBJ_HLINE)
                          || (oldRange && type == OBJ_RECTANGLE)
                          || (smvObject && (type == OBJ_TREND || type == OBJ_RECTANGLE));
      if(expectedType && !ObjectDelete(0, name))
      {
         Print("SilentWolf : impossible de supprimer l'ancien objet ", name, ". Erreur: ", GetLastError());
         ok = false;
      }
   }
   return ok;
}

#endif
// END INLINE SilentWolfLegacyCleanup.mqh
// BEGIN INLINE SilentWolfPreviousDailyLevels.mqh
#ifndef SILENT_WOLF_PREVIOUS_DAILY_LEVELS_MQH
#define SILENT_WOLF_PREVIOUS_DAILY_LEVELS_MQH

bool SwSetPreviousDailyLevel(const string name, const double price,
                             const bool liquidated)
{
   if(ObjectFind(0, name) < 0)
   {
      ResetLastError();
      if(!ObjectCreate(0, name, OBJ_HLINE, 0, 0, price))
      {
         Print("SilentWolf : impossible de créer le niveau journalier ", name,
               ". Erreur: ", GetLastError());
         return false;
      }
   }
   else
   {
      long type;
      if(!ObjectGetInteger(0, name, OBJPROP_TYPE, 0, type) || type != OBJ_HLINE)
      {
         Print("SilentWolf : le niveau journalier ", name,
               " existe avec un type inattendu. Erreur: ", GetLastError());
         return false;
      }
   }

   bool ok = true;
   ok = ObjectSetDouble(0, name, OBJPROP_PRICE, price) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_COLOR,
                         liquidated ? clrRed : clrBlue) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DOT) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_WIDTH, 1) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_HIDDEN, true) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_SELECTED, false) && ok;
   if(!ok)
      Print("SilentWolf : impossible de mettre à jour le niveau journalier ",
            name, ". Erreur: ", GetLastError());
   return ok;
}

bool SwSetPreviousDailyVerticalMarker(const string name,
                                      const datetime previousDailyTime)
{
   if(ObjectFind(0, name) < 0)
   {
      ResetLastError();
      if(!ObjectCreate(0, name, OBJ_VLINE, 0, previousDailyTime, 0))
      {
         Print("SilentWolf : impossible de créer le marqueur Previous Daily ",
               name, ". Erreur: ", GetLastError());
         return false;
      }
   }
   else
   {
      long type;
      if(!ObjectGetInteger(0, name, OBJPROP_TYPE, 0, type) || type != OBJ_VLINE)
      {
         Print("SilentWolf : le marqueur Previous Daily ", name,
               " existe avec un type inattendu. Erreur: ", GetLastError());
         return false;
      }
   }

   bool ok = ObjectSetInteger(0, name, OBJPROP_TIME, previousDailyTime);
   ok = ObjectSetInteger(0, name, OBJPROP_COLOR, clrSilver) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DOT) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_WIDTH, 1) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_HIDDEN, true) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_SELECTED, false) && ok;
   if(!ok)
      Print("SilentWolf : impossible de mettre à jour le marqueur Previous Daily ",
            name, ". Erreur: ", GetLastError());
   return ok;
}

bool SwPreviousDailyCacheValid = false;
bool SwPreviousWeeklyCacheValid = false;
bool SwPreviousMonthlyCacheValid = false;
bool SwPreviousDailyCacheInvalid = false;
bool SwPreviousWeeklyCacheInvalid = false;
bool SwPreviousMonthlyCacheInvalid = false;
datetime SwPreviousDailyCurrentTime = 0;
datetime SwPreviousWeeklyCurrentTime = 0;
datetime SwPreviousMonthlyCurrentTime = 0;
datetime SwPreviousDailyPreviousTime = 0;
datetime SwPreviousWeeklyPreviousTime = 0;
datetime SwPreviousMonthlyPreviousTime = 0;
double SwPreviousDailyPreviousHigh = 0.0;
double SwPreviousWeeklyPreviousHigh = 0.0;
double SwPreviousMonthlyPreviousHigh = 0.0;
double SwPreviousDailyPreviousLow = 0.0;
double SwPreviousWeeklyPreviousLow = 0.0;
double SwPreviousMonthlyPreviousLow = 0.0;
double SwPreviousDailyCurrentHigh = 0.0;
double SwPreviousWeeklyCurrentHigh = 0.0;
double SwPreviousMonthlyCurrentHigh = 0.0;
double SwPreviousDailyCurrentLow = 0.0;
double SwPreviousWeeklyCurrentLow = 0.0;
double SwPreviousMonthlyCurrentLow = 0.0;

void SwUpdatePreviousDailyLevels(const string prefix, const ENUM_TIMEFRAMES period)
{
   if(period != PERIOD_D1 && period != PERIOD_W1 && period != PERIOD_MN1)
      return;

   bool midpointCleanupOk = true;
   if(period != PERIOD_D1 && ObjectFind(0, prefix + "Midpoint") >= 0
      && !ObjectDelete(0, prefix + "Midpoint"))
   {
      Print("SilentWolf : suppression du niveau 50 % impossible : ", prefix, GetLastError());
      midpointCleanupOk = false;
   }

   MqlRates daily[];
   ArraySetAsSeries(daily, true);
   ResetLastError();
   int copied = CopyRates(_Symbol, period, 0, 2, daily);
   if(copied != 2)
   {
      Print("SilentWolf : données ", EnumToString(period), " insuffisantes pour les niveaux précédents. Barres copiées: ",
            copied, ". Erreur: ", GetLastError());
      return;
   }

   double previousHigh = daily[1].high;
   double previousLow = daily[1].low;
   double todayHigh = daily[0].high;
   double todayLow = daily[0].low;
   if(!MathIsValidNumber(previousHigh) || !MathIsValidNumber(previousLow)
      || !MathIsValidNumber(todayHigh) || !MathIsValidNumber(todayLow)
      || previousHigh == EMPTY_VALUE || previousLow == EMPTY_VALUE
      || todayHigh == EMPTY_VALUE || todayLow == EMPTY_VALUE
      || previousHigh <= previousLow || todayHigh < todayLow)
   {
      Print("SilentWolf : valeurs OHLC ", EnumToString(period), " invalides pour les niveaux précédents.");
      return;
   }

   bool cacheMatches = false;
   bool cacheInvalid = false;
   if(period == PERIOD_D1)
   {
      cacheMatches = SwPreviousDailyCacheValid
                     && SwPreviousDailyCurrentTime == daily[0].time
                     && SwPreviousDailyPreviousTime == daily[1].time
                     && SwPreviousDailyPreviousHigh == previousHigh
                     && SwPreviousDailyPreviousLow == previousLow
                     && SwPreviousDailyCurrentHigh == todayHigh
                     && SwPreviousDailyCurrentLow == todayLow;
      cacheInvalid = SwPreviousDailyCacheInvalid;
   }
   else if(period == PERIOD_W1)
   {
      cacheMatches = SwPreviousWeeklyCacheValid
                     && SwPreviousWeeklyCurrentTime == daily[0].time
                     && SwPreviousWeeklyPreviousTime == daily[1].time
                     && SwPreviousWeeklyPreviousHigh == previousHigh
                     && SwPreviousWeeklyPreviousLow == previousLow
                     && SwPreviousWeeklyCurrentHigh == todayHigh
                     && SwPreviousWeeklyCurrentLow == todayLow;
      cacheInvalid = SwPreviousWeeklyCacheInvalid;
   }
   else
   {
      cacheMatches = SwPreviousMonthlyCacheValid
                     && SwPreviousMonthlyCurrentTime == daily[0].time
                     && SwPreviousMonthlyPreviousTime == daily[1].time
                     && SwPreviousMonthlyPreviousHigh == previousHigh
                     && SwPreviousMonthlyPreviousLow == previousLow
                     && SwPreviousMonthlyCurrentHigh == todayHigh
                     && SwPreviousMonthlyCurrentLow == todayLow;
      cacheInvalid = SwPreviousMonthlyCacheInvalid;
   }
   if(cacheMatches && !cacheInvalid && midpointCleanupOk)
      return;

   bool ok = midpointCleanupOk;

   bool highLiquidated = todayHigh >= previousHigh;
   bool lowLiquidated = todayLow <= previousLow;

   ok = SwSetPreviousDailyVerticalMarker(prefix + "PreviousDaily",
                                          daily[1].time) && ok;
   ok = SwSetPreviousDailyLevel(prefix + "High", previousHigh, highLiquidated) && ok;
   ok = SwSetPreviousDailyLevel(prefix + "Low", previousLow, lowLiquidated) && ok;
   if(period == PERIOD_D1)
   {
      double midpoint = previousLow + (previousHigh - previousLow) / 2.0;
      bool midpointTouched = todayLow <= midpoint && todayHigh >= midpoint;
      ok = SwSetPreviousDailyLevel(prefix + "Midpoint", midpoint, midpointTouched) && ok;
   }
   if(!ok)
      Print("SilentWolf : au moins un niveau journalier n'a pas été mis à jour.");
   else if(period == PERIOD_D1)
   {
      SwPreviousDailyCacheValid = true;
      SwPreviousDailyCurrentTime = daily[0].time;
      SwPreviousDailyPreviousTime = daily[1].time;
      SwPreviousDailyPreviousHigh = previousHigh;
      SwPreviousDailyPreviousLow = previousLow;
      SwPreviousDailyCurrentHigh = todayHigh;
      SwPreviousDailyCurrentLow = todayLow;
      SwPreviousDailyCacheInvalid = false;
   }
   else if(period == PERIOD_W1)
   {
      SwPreviousWeeklyCacheValid = true;
      SwPreviousWeeklyCurrentTime = daily[0].time;
      SwPreviousWeeklyPreviousTime = daily[1].time;
      SwPreviousWeeklyPreviousHigh = previousHigh;
      SwPreviousWeeklyPreviousLow = previousLow;
      SwPreviousWeeklyCurrentHigh = todayHigh;
      SwPreviousWeeklyCurrentLow = todayLow;
      SwPreviousWeeklyCacheInvalid = false;
   }
   else
   {
      SwPreviousMonthlyCacheValid = true;
      SwPreviousMonthlyCurrentTime = daily[0].time;
      SwPreviousMonthlyPreviousTime = daily[1].time;
      SwPreviousMonthlyPreviousHigh = previousHigh;
      SwPreviousMonthlyPreviousLow = previousLow;
      SwPreviousMonthlyCurrentHigh = todayHigh;
      SwPreviousMonthlyCurrentLow = todayLow;
      SwPreviousMonthlyCacheInvalid = false;
   }
}

void SwDeletePreviousDailyLevels(const string prefix)
{
   string names[4] = {prefix + "High", prefix + "Low", prefix + "Midpoint",
                      prefix + "PreviousDaily"};
   for(int i = 0; i < ArraySize(names); ++i)
   {
      if(ObjectFind(0, names[i]) >= 0)
      {
         ResetLastError();
         if(!ObjectDelete(0, names[i]))
            Print("SilentWolf : impossible de supprimer le niveau journalier ",
                  names[i], ". Erreur: ", GetLastError());
      }
   }
}

#endif
// END INLINE SilentWolfPreviousDailyLevels.mqh
int StructuralReleaseOverride = -1;
datetime StructuralHistoryStart = 0;
datetime StructuralNextOldestTime = 0;
struct StructuralCheckpoint
{
   int side;
   int count;
   double meanRange;
   double extreme;
   double distance;
   datetime candidateTime;
   double highLatest, highPrevious, lowLatest, lowPrevious;
   int highCount, lowCount;
};
StructuralCheckpoint StructuralBase;
StructuralCheckpoint StructuralAfterOldest;
StructuralCheckpoint StructuralCachedEnd;
int StructuralCachedCandidate = -1;
int StructuralCachedRates = 0;
datetime StructuralCachedStart = 0;
double StructuralCachedPoint = 0.0;
datetime StructuralCachedTime[];
double StructuralCachedHigh[], StructuralCachedLow[], StructuralCachedClose[];
int AtrHandle = INVALID_HANDLE;
datetime LastBarTime = 0;
bool SignalsDirty = true;
bool PositionStateInitialized = false;
int ActiveSignalDirection = 0;
datetime ActiveSignalTime = 0;
datetime LatestSignalTime = 0;
string LatestSignalStatus = "--";
double LatestEntry1Price = 0.0;
double LatestEntry1Risk = EMPTY_VALUE;
int LatestSignalDirection = 0;
string LatestSignalName = "";
int LatestPatternLength = 0;
double LatestStopPrice = EMPTY_VALUE;      // C12
bool PendingNewBarAlert = false;           // C8
bool IndicatorDataPending = false;         // C10
bool ContextDataPending = false;
int HistoricalSignalGapIndex = 0;
ulong SignalReadFailureSerial = 0;
ulong NextDataRetryMs = 0;
datetime LastDataWarningTime = 0;          // C10
datetime LastContextWarningTime = 0;
datetime LastSoundWarningTime = 0;         // C9
datetime LastEntryAlertBarTime = 0;        // P3 : dernière barre alertée en ENTRÉE
datetime LastExitProcessedBarTime = 0;     // Dernière barre de sortie traitée
datetime ReplayPreviousSignalTime = 0;
int ReplayPreviousSignalDirection = 0;
bool ReplayPreviousSignalKnown = true;
// C-R1 : barre de confirmation pour laquelle l'alerte d'ENTRÉE est armée.
// Armée uniquement à l'ouverture d'une barre ; consommée dès qu'une passe
// complète s'achève avec des données exploitables (alerte émise, ou
// désarmement définitif si aucun signal). Persiste tant que des données
// manquent : la relance au tick suivant peut encore émettre l'alerte
// (rattrapage). Une modification de zone en cours de barre déclenche un
// recalcul mais ne réarme PAS ; InpAlertOnZoneChange = true court-circuite
// cette limitation.
datetime EntryAlertArmedBarTime = 0;       // C-R1
bool ChartEventCreateForced = false;       // P5
bool ChartEventDeleteForced = false;       // P5

// C12: field indexes determine panel rows and colorization.
const int FieldCount     = 12;
double LatestTakeProfit1 = EMPTY_VALUE;
double LatestTakeProfit2 = EMPTY_VALUE;
ENUM_REJECTION_REASON CandidateRejection = REJECT_NONE;
bool CandidatePatternFound = false;
int RejectedByReason[9];
int FoundPatternCount = 0;
int AcceptedSignalCount = 0;
int UnclassifiedRejectionCount = 0;

string TableCellPrefix = "PatternFusionPinBarCellV2";
string TablePanelName = "PatternFusionPinBarFloatingPanel";
string TableHandleName = "PatternFusionPinBarFloatingHandle";
string TableTitleName = "PatternFusionPinBarFloatingTitle";
string TableRenderCacheKey = "";
bool TableRenderCacheValid = false;
int TableX = 0;
int TableY = 12;
bool TablePositionCustomized = false;
ChartZone ChartZones[];
ChartZone LiveChartZones[];
ChartZone ZoneHistoryCurrentZones[];
ZoneHistoryRecord ZoneHistoryEvents[];
// BEGIN INLINE SilentWolfZoneCoordination.mqh
uint SwZoneCoordinationHash(const string value)
{
   uint hash = 2166136261;
   for(int i = 0; i < StringLen(value); ++i)
      hash = (hash ^ (uint)StringGetCharacter(value, i)) * 16777619;
   return hash;
}

string SwZoneCoordinationPath(const string symbol, const string key)
{
   string identity = IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) + "_"
                     + IntegerToString((int)SwZoneCoordinationHash(AccountInfoString(ACCOUNT_SERVER))) + "_"
                     + IntegerToString((int)SwZoneCoordinationHash(symbol));
   return "SilentWolf\\ZoneHistory\\" + identity + "_"
          + IntegerToString((int)SwZoneCoordinationHash(key)) + ".v1.bin";
}

int SwAcquireZoneWriter(const string path)
{
   ResetLastError();
   int handle = FileOpen(path + ".writer", FILE_READ | FILE_WRITE | FILE_BIN | FILE_COMMON);
   if(handle == INVALID_HANDLE)
      Print("SilentWolf : source de zones déjà active ou verrou inaccessible : ", GetLastError());
   return handle;
}

bool SwZoneHistoryUnblocked(const string path)
{
   string name;
   ResetLastError();
   long search = FileFindFirst(path + ".pending.*", name, FILE_COMMON);
   if(search != INVALID_HANDLE)
   {
      FileFindClose(search);
      return false;
   }
   int error = GetLastError();
   if(error != 0 && error != 5019 && error != 5004)
   {
      Print("SilentWolf : vérification des événements de zone impossible : ", error);
      return false;
   }
   return true;
}
// END INLINE SilentWolfZoneCoordination.mqh
int PendingZoneHistoryKinds[];
ChartZone PendingZoneHistoryEvents[];
datetime PendingZoneHistoryTimes[];
string PendingZoneHistoryMarker = "";
bool ZoneHistoryLoaded = false;
bool ZoneHistorySeenFile = false;
bool ZoneHistoryObservationFailed = false;
int ZoneHistoryWriter = INVALID_HANDLE;
string ZoneHistoryWriterPath = "";
ulong ZoneHistoryFileBytes = 0;
long ZoneHistoryModifyDate = 0;
ulong ZoneHistoryLastFullValidationMs = 0;
int ZoneHistoryAppliedIndex = 0;
bool ZoneHistorySessionStarted = false;
datetime ZoneHistoryFirstUpsertTime = 0;
const int MAX_PENDING_ZONE_HISTORY_EVENTS = 1024;
const ulong ZONE_HISTORY_FULL_VALIDATION_MS = 60000;

string TablePositionKey(const string axis)
{
   return "PBF.table." + IntegerToString(ChartID()) + "." + axis;
}

uint ZoneHistoryHash(const string value)
{
   uint hash = 2166136261;
   for(int i = 0; i < StringLen(value); ++i)
      hash = (hash ^ (uint)StringGetCharacter(value, i)) * 16777619;
   return hash;
}

ulong ZoneObjectId(const string name)
{
   uint hash = ZoneHistoryHash(name);
   return hash == 0 ? 1 : (ulong)hash;
}

string ZoneHistoryPath()
{
   return SwZoneCoordinationPath(_Symbol, InpZoneHistoryKey);
}

bool EnsureZoneWriterIdentity()
{
   if(InpInternalBufferOnly)
      return true;
   if(ZoneHistoryWriter != INVALID_HANDLE && ZoneHistoryWriterPath == ZoneHistoryPath()
      && AccountInfoInteger(ACCOUNT_LOGIN) > 0 && AccountInfoString(ACCOUNT_SERVER) != "")
      return true;
   ZoneHistoryObservationFailed = true;
   Print("SilentWolf : identité du verrou de source modifiée ; redémarrage nécessaire.");
   return false;
}

bool ZoneHistoryRecordValid(const ZoneHistoryRecord &record)
{
   if(record.version != 1 || record.eventTime <= 0
      || (record.kind != ZONE_HISTORY_UPSERT && record.kind != ZONE_HISTORY_DELETE
          && record.kind != ZONE_HISTORY_RESET))
      return false;
   if(record.kind == ZONE_HISTORY_RESET)
      return true;
   if(record.id == 0)
      return false;
   if(record.kind == ZONE_HISTORY_DELETE)
      return true;
   return record.start > 0 && record.end >= record.start
          && MathIsValidNumber(record.low) && MathIsValidNumber(record.high)
          && record.low > 0.0 && record.high >= record.low
          && (record.direction == 1 || record.direction == -1);
}

int FindZoneById(const ChartZone &zones[], const ulong id)
{
   for(int i = 0; i < ArraySize(zones); ++i)
      if(zones[i].id == id)
         return i;
   return -1;
}

bool ApplyZoneHistoryRecord(const ZoneHistoryRecord &record, ChartZone &zones[])
{
   if(record.kind == ZONE_HISTORY_RESET)
   {
      ArrayResize(zones, 0);
      return true;
   }
   int index = FindZoneById(zones, record.id);
   if(record.kind == ZONE_HISTORY_DELETE)
   {
      if(index >= 0)
      {
         for(int i = index; i + 1 < ArraySize(zones); ++i)
            zones[i] = zones[i + 1];
         ArrayResize(zones, ArraySize(zones) - 1);
      }
      return true;
   }
   ChartZone zone;
   zone.id = record.id;
   zone.start = (datetime)record.start;
   zone.end = (datetime)record.end;
   zone.low = record.low;
   zone.high = record.high;
   zone.direction = record.direction;
   if(index < 0)
   {
      int size = ArraySize(zones);
      if(ArrayResize(zones, size + 1) != size + 1)
      {
         Print("SilentWolf : mémoire insuffisante pour appliquer une zone : ", GetLastError());
         return false;
      }
      zones[size] = zone;
   }
   else
      zones[index] = zone;
   return true;
}

// The journal handle is the inter-process lock. All cooperating readers and
// writers use it without FILE_SHARE_* and keep it through the transaction.
int OpenZoneHistory()
{
   string path = ZoneHistoryPath();
   if(ZoneHistorySeenFile && !FileIsExist(path, FILE_COMMON))
   {
      Print("SilentWolf : journal des zones disparu ; signaux bloqués jusqu'à sa restauration.");
      ZoneHistoryLoaded = false;
      return INVALID_HANDLE;
   }
   FolderCreate("SilentWolf", FILE_COMMON);
   FolderCreate("SilentWolf\\ZoneHistory", FILE_COMMON);
   int file = FileOpen(path, FILE_READ | FILE_WRITE | FILE_BIN | FILE_COMMON);
   if(file == INVALID_HANDLE)
   {
      Print("SilentWolf : journal des zones inaccessible ou occupé : ", GetLastError());
      ZoneHistoryLoaded = false;
      return INVALID_HANDLE;
   }
   ZoneHistorySeenFile = true;
   return file;
}

bool CloseZoneHistory(const int file, const bool ok)
{
   ResetLastError();
   FileClose(file);
   if(GetLastError() != 0)
   {
      ZoneHistoryLoaded = false;
      ZoneHistoryObservationFailed = true;
      Print("SilentWolf : fermeture du journal incertaine ; signaux bloqués.");
      return false;
   }
   return ok;
}

bool SameZoneHistoryRecord(const ZoneHistoryRecord &a, const ZoneHistoryRecord &b)
{
   return a.version == b.version && a.kind == b.kind && a.eventTime == b.eventTime
          && a.id == b.id && a.start == b.start && a.end == b.end
          && a.low == b.low && a.high == b.high && a.direction == b.direction;
}

bool LoadZoneHistory(const int file)
{
   ResetLastError();
   ulong size = FileSize(file);
   int sizeError = GetLastError();
   int recordSize = sizeof(ZoneHistoryRecord);
   if(sizeError != 0 || recordSize <= 0 || size < ZoneHistoryFileBytes
      || size / (ulong)recordSize > 2147483647 || size % (ulong)recordSize != 0)
   {
      ZoneHistoryLoaded = false;
      Print("SilentWolf : journal des zones incomplet, réduit ou inaccessible.");
      return false;
   }
   int cachedCount = ArraySize(ZoneHistoryEvents);
   if((ulong)cachedCount != ZoneHistoryFileBytes / (ulong)recordSize)
   {
      ZoneHistoryLoaded = false;
      Print("SilentWolf : cache du journal incohérent ; signaux bloqués.");
      return false;
   }
   ResetLastError();
   long modifyDate = FileGetInteger(file, FILE_MODIFY_DATE);
   int dateError = GetLastError();
   ulong nowMs = GetTickCount64();
   if(dateError != 0)
   {
      ZoneHistoryLoaded = false;
      Print("SilentWolf : date de modification du journal inaccessible : ", dateError);
      return false;
   }
   if(ZoneHistoryLoaded && size == ZoneHistoryFileBytes
      && modifyDate == ZoneHistoryModifyDate && ZoneHistoryLastFullValidationMs > 0
      && nowMs >= ZoneHistoryLastFullValidationMs
      && nowMs - ZoneHistoryLastFullValidationMs < ZONE_HISTORY_FULL_VALIDATION_MS)
      return true;
   ZoneHistoryLoaded = false;
   if(!FileSeek(file, 0, SEEK_SET))
   {
      Print("SilentWolf : déplacement dans le journal impossible : ", GetLastError());
      return false;
   }
   ZoneHistoryRecord events[];
   ChartZone zones[];
   datetime firstUpsert = ZoneHistoryFirstUpsertTime;
   long lastEventTime = 0;
   ulong records = size / (ulong)recordSize;
   if(records > (ulong)cachedCount)
   {
      int currentZones = ArraySize(ZoneHistoryCurrentZones);
      if(ArrayResize(zones, currentZones) != currentZones
         || (currentZones > 0 && ArrayCopy(zones, ZoneHistoryCurrentZones) != currentZones))
      {
         Print("SilentWolf : copie des zones du journal impossible : ", GetLastError());
         return false;
      }
   }
   for(ulong i = 0; i < records; ++i)
   {
      ZoneHistoryRecord record;
      if(FileReadStruct(file, record) != recordSize || !ZoneHistoryRecordValid(record)
         || record.eventTime < lastEventTime
         || (i < (ulong)cachedCount
             && !SameZoneHistoryRecord(record, ZoneHistoryEvents[(int)i])))
      {
         Print("SilentWolf : événement de zone invalide ou journal modifié ; signaux bloqués.");
         return false;
      }
      lastEventTime = record.eventTime;
      if(i < (ulong)cachedCount)
         continue;
      if(record.kind == ZONE_HISTORY_UPSERT && firstUpsert == 0)
         firstUpsert = (datetime)record.eventTime;
      int count = ArraySize(events);
      if(ArrayResize(events, count + 1, 1024) != count + 1)
      {
         Print("SilentWolf : mémoire insuffisante pour charger le journal : ", GetLastError());
         return false;
      }
      events[count] = record;
      if(!ApplyZoneHistoryRecord(record, zones))
         return false;
   }
   int added = ArraySize(events);
   if(added == 0)
   {
      ZoneHistoryModifyDate = modifyDate;
      ZoneHistoryLastFullValidationMs = nowMs;
      ZoneHistoryLoaded = true;
      return true;
   }
   int count = cachedCount + added, zoneCount = ArraySize(zones);
   if(ArrayResize(ZoneHistoryEvents, count) != count
      || ArrayResize(ZoneHistoryCurrentZones, zoneCount) != zoneCount
      || (zoneCount > 0 && ArrayCopy(ZoneHistoryCurrentZones, zones) != zoneCount))
   {
      // A partially replaced cache cannot be used as a trusted prefix on retry.
      ZoneHistoryObservationFailed = true;
      Print("SilentWolf : mémoire insuffisante pour remplacer le cache du journal.");
      return false;
   }
   for(int i = 0; i < added; ++i)
      ZoneHistoryEvents[cachedCount + i] = events[i];
   ZoneHistoryFirstUpsertTime = firstUpsert;
   ZoneHistoryAppliedIndex = 0;
   ZoneHistoryFileBytes = size;
   ZoneHistoryModifyDate = modifyDate;
   ZoneHistoryLastFullValidationMs = nowMs;
   ZoneHistoryLoaded = true;
   return true;
}

bool EnsurePendingZoneHistoryMarker()
{
   if(PendingZoneHistoryMarker != "")
      return FileIsExist(PendingZoneHistoryMarker, FILE_COMMON);
   FolderCreate("SilentWolf", FILE_COMMON);
   FolderCreate("SilentWolf\\ZoneHistory", FILE_COMMON);
   string path = ZoneHistoryPath() + ".pending."
                 + IntegerToString((int)ZoneHistoryHash(TerminalInfoString(TERMINAL_DATA_PATH))) + "."
                 + IntegerToString(ChartID()) + "."
                 + IntegerToString((long)GetTickCount64()) + "."
                 + IntegerToString((long)GetMicrosecondCount());
   if(FileIsExist(path, FILE_COMMON))
   {
      Print("SilentWolf : collision de témoin de zone ; signaux bloqués.");
      return false;
   }
   ResetLastError();
   int file = FileOpen(path, FILE_WRITE | FILE_BIN | FILE_COMMON);
   if(file == INVALID_HANDLE)
   {
      Print("SilentWolf : création du témoin de zone impossible : ", GetLastError());
      return false;
   }
   PendingZoneHistoryMarker = path;
   ResetLastError();
   FileFlush(file);
   int error = GetLastError();
   FileClose(file);
   if(error != 0 || GetLastError() != 0)
   {
      Print("SilentWolf : témoin de zone incertain ; signaux bloqués.");
      return false;
   }
   return true;
}

bool AppendZoneHistoryRecordLocked(const int file, const int kind, const ChartZone &zone,
                                   const datetime observedTime = 0)
{
   ZoneHistoryRecord record;
   ZeroMemory(record);
   record.version = 1;
   record.kind = kind;
   record.eventTime = (long)(observedTime > 0 ? observedTime : TimeTradeServer());
   if(record.eventTime <= 0)
   {
      ZoneHistoryObservationFailed = true;
      return false;
   }
   if(observedTime > 0 && ArraySize(ZoneHistoryEvents) > 0
      && record.eventTime < ZoneHistoryEvents[ArraySize(ZoneHistoryEvents) - 1].eventTime)
   {
      ZoneHistoryObservationFailed = true;
      Print("SilentWolf : événement différé antérieur au journal ; signaux bloqués.");
      return false;
   }
   if(ArraySize(ZoneHistoryEvents) > 0)
      record.eventTime = MathMax(record.eventTime,
                                 ZoneHistoryEvents[ArraySize(ZoneHistoryEvents) - 1].eventTime);
   record.id = zone.id;
   record.start = (long)zone.start;
   record.end = (long)zone.end;
   record.low = zone.low;
   record.high = zone.high;
   record.direction = zone.direction;
   if(kind == ZONE_HISTORY_DELETE)
   {
      record.start = 0;
      record.end = 0;
      record.low = 0.0;
      record.high = 0.0;
      record.direction = 0;
   }
   if(!ZoneHistoryRecordValid(record))
   {
      ZoneHistoryObservationFailed = true;
      return false;
   }
   if(!FileSeek(file, 0, SEEK_END))
   {
      ZoneHistoryLoaded = false;
      ZoneHistoryObservationFailed = true;
      return false;
   }
   ResetLastError();
   uint written = FileWriteStruct(file, record);
   if(written != sizeof(ZoneHistoryRecord))
   {
      ZoneHistoryLoaded = false;
      ZoneHistoryObservationFailed = true;
      Print("SilentWolf : événement de zone non enregistré : ", GetLastError());
      return false;
   }
   ResetLastError();
   FileFlush(file);
   int flushError = GetLastError();
   if(flushError != 0 || FileSize(file) != ZoneHistoryFileBytes + (ulong)sizeof(ZoneHistoryRecord))
   {
      ZoneHistoryLoaded = false;
      ZoneHistoryObservationFailed = true;
      Print("SilentWolf : écriture du journal incertaine : ", flushError);
      return false;
   }
   int count = ArraySize(ZoneHistoryEvents);
   if(ArrayResize(ZoneHistoryEvents, count + 1, 1024) != count + 1)
   {
      ZoneHistoryLoaded = false;
      ZoneHistoryObservationFailed = true;
      return false;
   }
   ZoneHistoryEvents[count] = record;
   if(record.kind == ZONE_HISTORY_UPSERT && ZoneHistoryFirstUpsertTime == 0)
      ZoneHistoryFirstUpsertTime = (datetime)record.eventTime;
   if(!ApplyZoneHistoryRecord(record, ZoneHistoryCurrentZones))
   {
      ZoneHistoryLoaded = false;
      ZoneHistoryObservationFailed = true;
      return false;
   }
   ZoneHistoryFileBytes += (ulong)sizeof(ZoneHistoryRecord);
   return true;
}

bool AppendZoneHistoryRecord(const int kind, const ChartZone &zone)
{
   if(ZoneHistoryObservationFailed || !EnsureZoneWriterIdentity())
      return false;
   int pendingCount = ArraySize(PendingZoneHistoryEvents);
   if(pendingCount >= MAX_PENDING_ZONE_HISTORY_EVENTS)
   {
      ZoneHistoryObservationFailed = true;
      Print("SilentWolf : file d’événements de zone saturée ; signaux bloqués.");
      return false;
   }
   if(!EnsurePendingZoneHistoryMarker())
   {
      ZoneHistoryObservationFailed = true;
      return false;
   }
   datetime observedTime = TimeTradeServer();
   if(observedTime <= 0)
   {
      ZoneHistoryObservationFailed = true;
      Print("SilentWolf : date d'observation de zone indisponible ; signaux bloqués.");
      return false;
   }
   int count = ArraySize(PendingZoneHistoryEvents);
   if(ArrayResize(PendingZoneHistoryEvents, count + 1) != count + 1
      || ArrayResize(PendingZoneHistoryKinds, count + 1) != count + 1
      || ArrayResize(PendingZoneHistoryTimes, count + 1) != count + 1)
   {
      ZoneHistoryObservationFailed = true;
      Print("SilentWolf : mise en attente de l’événement de zone impossible.");
      return false;
   }
   PendingZoneHistoryEvents[count] = zone;
   PendingZoneHistoryKinds[count] = kind;
   PendingZoneHistoryTimes[count] = observedTime;
   return FlushPendingZoneHistoryEvents();
}

bool FlushPendingZoneHistoryEvents()
{
   if(ZoneHistoryObservationFailed || !EnsureZoneWriterIdentity())
      return false;
   int count = ArraySize(PendingZoneHistoryEvents);
   if(count == 0)
      return true;
   int file = OpenZoneHistory();
   if(file == INVALID_HANDLE)
      return false;
   bool ok = LoadZoneHistory(file);
   while(ok && ArraySize(PendingZoneHistoryEvents) > 0)
   {
      if(!AppendZoneHistoryRecordLocked(file, PendingZoneHistoryKinds[0],
                                        PendingZoneHistoryEvents[0], PendingZoneHistoryTimes[0]))
      {
         ok = false;
         break;
      }
      int remaining = ArraySize(PendingZoneHistoryEvents) - 1;
      for(int i = 0; i < remaining; ++i)
      {
         PendingZoneHistoryEvents[i] = PendingZoneHistoryEvents[i + 1];
         PendingZoneHistoryKinds[i] = PendingZoneHistoryKinds[i + 1];
         PendingZoneHistoryTimes[i] = PendingZoneHistoryTimes[i + 1];
      }
      ArrayResize(PendingZoneHistoryEvents, remaining);
      ArrayResize(PendingZoneHistoryKinds, remaining);
      ArrayResize(PendingZoneHistoryTimes, remaining);
   }
   if(!CloseZoneHistory(file, ok))
      return false;
   if(PendingZoneHistoryMarker == "" || !FileIsExist(PendingZoneHistoryMarker, FILE_COMMON)
      || !FileDelete(PendingZoneHistoryMarker, FILE_COMMON))
   {
      ZoneHistoryObservationFailed = true;
      Print("SilentWolf : suppression du témoin de zone impossible ; signaux bloqués : ", GetLastError());
      return false;
   }
   PendingZoneHistoryMarker = "";
   return true;
}

bool SynchronizeZoneHistoryLocked(const int file)
{
   if(!LoadZoneHistory(file))
      return false;
   if(!ZoneHistorySessionStarted)
   {
      if(ArraySize(ZoneHistoryEvents) > 0)
      {
         ChartZone resetZone;
         ZeroMemory(resetZone);
         resetZone.id = 1;
         if(!AppendZoneHistoryRecordLocked(file, ZONE_HISTORY_RESET, resetZone))
            return false;
      }
      ZoneHistorySessionStarted = true;
   }
   for(int i = 0; i < ArraySize(LiveChartZones); ++i)
   {
      int old = FindZoneById(ZoneHistoryCurrentZones, LiveChartZones[i].id);
      bool changed = old < 0;
      if(!changed)
      {
         ChartZone previous = ZoneHistoryCurrentZones[old];
         ChartZone current = LiveChartZones[i];
         changed = previous.start != current.start || previous.end != current.end
                  || previous.low != current.low || previous.high != current.high
                  || previous.direction != current.direction;
      }
      if(changed && ArraySize(ZoneHistoryEvents) == 0)
         Print("SilentWolf : l'archive des zones commence maintenant ; l'historique antérieur n'est pas reconstitué.");
      if(changed && !AppendZoneHistoryRecordLocked(file, ZONE_HISTORY_UPSERT, LiveChartZones[i]))
         return false;
   }
   for(int i = 0; i < ArraySize(ZoneHistoryCurrentZones);)
   {
      if(FindZoneById(LiveChartZones, ZoneHistoryCurrentZones[i].id) < 0)
      {
         ChartZone removed = ZoneHistoryCurrentZones[i];
         if(!AppendZoneHistoryRecordLocked(file, ZONE_HISTORY_DELETE, removed))
            return false;
      }
      else
         ++i;
   }
   return true;
}

void ResetZoneHistoryReplay()
{
   ArrayResize(ChartZones, 0);
   ZoneHistoryAppliedIndex = 0;
}

bool ApplyZoneHistoryUntil(const datetime exclusiveTime)
{
   while(ZoneHistoryAppliedIndex < ArraySize(ZoneHistoryEvents)
         && ZoneHistoryEvents[ZoneHistoryAppliedIndex].eventTime < exclusiveTime)
   {
      if(!ApplyZoneHistoryRecord(ZoneHistoryEvents[ZoneHistoryAppliedIndex], ChartZones))
         return false;
      ++ZoneHistoryAppliedIndex;
   }
   return true;
}

int EffectiveMaxSignalAgeBars()
{
   if(_Period == PERIOD_M5)  return InpMaxSignalAgeBarsM5;
   if(_Period == PERIOD_M15) return InpMaxSignalAgeBarsM15;
   if(_Period == PERIOD_M30) return InpMaxSignalAgeBarsM30;
   if(_Period == PERIOD_H1)  return InpMaxSignalAgeBarsH1;
   return InpMaxSignalAgeBars;
}

// B2/B3 : métriques du panneau. Largeurs mesurées dans OnInit via TextGetSize
// sur les textes les plus longs ; valeurs ci-dessous = replis prudents si la
// mesure échoue (largeurs de repli, hauteur texte Arial Black 8 ~11 px).
string TableFontName = "Arial Black";
const int TableFontSizePoints = 8;
const int TableTextPaddingX = 6;      // B3 : padding horizontal
const int TableBottomMargin = 8;      // B3 : marge basse sous la dernière ligne
const int TableSectionGap = 8;        // B3 : espace vertical entre sections
const int TableTitleBarHeight = 28;   // B3 : bandeau de titre du panneau
int TableTextHeight = 12;             // B2 : hauteur de texte mesurée (repli 12)
int TableHeaderRowHeight = 20;        // B3 : dérivée de TableTextHeight
int TableRowHeight = 18;              // B3 : dérivée de TableTextHeight
int TableLabelColumnWidth = 96;       // B2 : largeur mesurée (repli 96)
int TableValueColumnWidth = 140;      // B2 : largeur mesurée (repli 140)

// C10 : signale une donnée d'indicateur indisponible. Trace limitée à une fois
// par minute pour ne pas inonder le journal à chaque tick.
void ReportDataIssue(const string context)
{
   ++SignalReadFailureSerial;
   IndicatorDataPending = true;
   datetime now = TimeCurrent();
   if(LastDataWarningTime == 0 || now - LastDataWarningTime >= 60)
   {
      LastDataWarningTime = now;
      Print("Données indicateur indisponibles (", context, "). Erreur: ",
            GetLastError(), ". Nouvelle tentative différée au prochain tick.");
   }
}

void ReportContextIssue(const string context)
{
   ContextDataPending = true;
   datetime now = TimeCurrent();
   if(LastContextWarningTime == 0 || now - LastContextWarningTime >= 60)
   {
      LastContextWarningTime = now;
      Print("Données de contexte indisponibles (", context, "). Erreur: ",
            GetLastError(), ". Nouvelle tentative différée au prochain tick.");
   }
}

void ReportSignalReadFailure(const string context, const int confirmationIndex)
{
   if(confirmationIndex > 1)
   {
      ++SignalReadFailureSerial;
      if(HistoricalSignalGapIndex == 0 || confirmationIndex < HistoricalSignalGapIndex)
         HistoricalSignalGapIndex = confirmationIndex;
      return;
   }
   ReportDataIssue(context);
}

bool IndicatorRetryDue()
{
   return (IndicatorDataPending || ContextDataPending)
          && GetTickCount64() >= NextDataRetryMs;
}

// SilentWolf: contexte informatif sur le TF du graphique.
int SwRsi7[1] = {INVALID_HANDLE};
int SwRsi14[1] = {INVALID_HANDLE};
int SwEma[3] = {INVALID_HANDLE, INVALID_HANDLE, INVALID_HANDLE};
int SwElderEma = INVALID_HANDLE;
int SwForceIndex[2] = {INVALID_HANDLE, INVALID_HANDLE};
// BEGIN INLINE SilentWolfElderRay.mqh
// Pure Elder Ray calculations use series indices: smaller indices are newer.
int SwElderDirection(const double ema, const double previousEma,
                     const double high, const double previousHigh,
                     const double low, const double previousLow)
{
   if(!MathIsValidNumber(ema) || !MathIsValidNumber(previousEma)
      || !MathIsValidNumber(high) || !MathIsValidNumber(previousHigh)
      || !MathIsValidNumber(low) || !MathIsValidNumber(previousLow)
      || ema == EMPTY_VALUE || previousEma == EMPTY_VALUE
      || high == EMPTY_VALUE || previousHigh == EMPTY_VALUE
      || low == EMPTY_VALUE || previousLow == EMPTY_VALUE
      || ema <= 0.0 || previousEma <= 0.0
      || low <= 0.0 || previousLow <= 0.0
      || high < low || previousHigh < previousLow)
      return 0;
   double bears = low - ema;
   double previousBears = previousLow - previousEma;
   double bulls = high - ema;
   double previousBulls = previousHigh - previousEma;
   if(ema > previousEma && previousBears < 0.0 && bears > previousBears)
      return 1;
   if(ema < previousEma && previousBulls > 0.0 && bulls < previousBulls)
      return -1;
   return 0;
}
// END INLINE SilentWolfElderRay.mqh
datetime SwNextHandleRetry = 0;
datetime SwForceIndexSignalTime = 0;
int SwForceIndexPatternLength = 0;
int SwForceIndexSignalDirection = 0;
string SwForceIndexSignalName = "", SwForceIndexCached = "";
string SwLatestRsi;
string SwLatestDivergence = "AUCUN";
string SwLatestDiv7 = "AUCUN";
string SwLatestDiv14 = "AUCUN";
string SwCurrentTrend = "n/d";

string SwTimeframeName()
{
   string name = EnumToString((ENUM_TIMEFRAMES)_Period);
   StringReplace(name, "PERIOD_", "");
   return name;
}

void SwReleaseHandles()
{
   for(int i = 0; i < 2; ++i)
   {
      if(SwForceIndex[i] != INVALID_HANDLE) IndicatorRelease(SwForceIndex[i]);
      SwForceIndex[i] = INVALID_HANDLE;
   }
   if(SwElderEma != INVALID_HANDLE) IndicatorRelease(SwElderEma);
   SwElderEma = INVALID_HANDLE;
   if(SwRsi7[0] != INVALID_HANDLE) IndicatorRelease(SwRsi7[0]);
   if(SwRsi14[0] != INVALID_HANDLE) IndicatorRelease(SwRsi14[0]);
   SwRsi7[0] = INVALID_HANDLE;
   SwRsi14[0] = INVALID_HANDLE;
   for(int i = 0; i < 3; ++i)
   {
      if(SwEma[i] != INVALID_HANDLE) IndicatorRelease(SwEma[i]);
      SwEma[i] = INVALID_HANDLE;
   }
}

bool SwInitHandles()
{
   int forcePeriods[2] = {InpForceIndexShortPeriod, InpForceIndexTrendPeriod};
   for(int i = 0; i < 2; ++i)
      if(SwForceIndex[i] == INVALID_HANDLE && forcePeriods[i] >= 1 && forcePeriods[i] <= 1000)
         SwForceIndex[i] = iForce(_Symbol, _Period, forcePeriods[i], MODE_EMA, VOLUME_TICK);
   if(SwForceIndex[0] == INVALID_HANDLE || SwForceIndex[1] == INVALID_HANDLE)
      Print("SilentWolf : Force Index indisponible : ", GetLastError());
   if(SwElderEma == INVALID_HANDLE && InpElderEmaPeriod >= 1 && InpElderEmaPeriod <= 10000)
      SwElderEma = iMA(_Symbol, _Period, InpElderEmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   if(SwElderEma == INVALID_HANDLE)
      Print("SilentWolf : EMA Elder Ray indisponible : ", GetLastError());
   if(SwRsi7[0] == INVALID_HANDLE)
      SwRsi7[0] = iRSI(_Symbol, _Period, 7, PRICE_CLOSE);
   if(SwRsi14[0] == INVALID_HANDLE)
      SwRsi14[0] = iRSI(_Symbol, _Period, 14, PRICE_CLOSE);
   if(SwRsi7[0] == INVALID_HANDLE || SwRsi14[0] == INVALID_HANDLE)
      Print("SilentWolf : RSI informatif indisponible sur ", SwTimeframeName(),
            ", erreur ", GetLastError());
   for(int i = 0; i < 3; ++i)
   {
      int period = i == 0 ? 50 : i == 1 ? 100 : 200;
      if(SwEma[i] == INVALID_HANDLE)
         SwEma[i] = iMA(_Symbol, _Period, period, 0, MODE_EMA, PRICE_CLOSE);
      if(SwEma[i] == INVALID_HANDLE)
         Print("SilentWolf : EMA ", period, " indisponible, erreur ", GetLastError());
   }
   SwNextHandleRetry = TimeLocal() + 60;
   return true;
}

bool SwRead(const int handle, const int shift, double &value)
{
   value = EMPTY_VALUE;
   if(handle == INVALID_HANDLE || shift < 0 || BarsCalculated(handle) <= shift)
      return false;
   double data[1];
   if(CopyBuffer(handle, 0, shift, 1, data) != 1
      || data[0] == EMPTY_VALUE || !MathIsValidNumber(data[0]))
      return false;
   value = data[0];
   return true;
}

datetime SwForceTrendRetry = 0;

bool SwEntryForceTrend(const int direction, const int confirmationIndex)
{
   if(SwForceIndex[1] == INVALID_HANDLE && TimeLocal() >= SwForceTrendRetry)
   {
      SwForceIndex[1] = iForce(_Symbol, _Period, InpForceIndexTrendPeriod, MODE_EMA, VOLUME_TICK);
      SwForceTrendRetry = TimeLocal() + 5;
   }
   if(SwForceIndex[1] == INVALID_HANDLE)
   {
      ReportDataIssue("handle Force Index tendance");
      CandidateRejection = REJECT_DATA;
      return false;
   }
   if(BarsCalculated(SwForceIndex[1]) <= 1)
   {
      ReportDataIssue("calcul Force Index tendance");
      CandidateRejection = REJECT_DATA;
      return false;
   }
   double trend;
   if(!SwRead(SwForceIndex[1], confirmationIndex, trend))
   {
      ReportSignalReadFailure("Force Index tendance", confirmationIndex);
      CandidateRejection = REJECT_DATA;
      return false;
   }
   if((direction != 1 && direction != -1) || direction * trend <= 0.0)
   {
      CandidateRejection = REJECT_FORCE;
      return false;
   }
   return true;
}

bool SwForceExitSignal(const int oldDirection, const double oldShort,
                       const double oldTrend, const int newDirection,
                       const double newShort)
{
   return oldDirection != 0 && newDirection == -oldDirection
          && oldShort * oldDirection > 0.0 && oldTrend * oldDirection > 0.0
          && newShort * newDirection > 0.0;
}

bool SwPrepareForceExitHandles()
{
   int periods[2] = {InpForceIndexShortPeriod, InpForceIndexTrendPeriod};
   for(int i = 0; i < 2; ++i)
      if(SwForceIndex[i] == INVALID_HANDLE && periods[i] >= 1 && periods[i] <= 1000)
         SwForceIndex[i] = iForce(_Symbol, _Period, periods[i], MODE_EMA, VOLUME_TICK);
   return SwForceIndex[0] != INVALID_HANDLE && SwForceIndex[1] != INVALID_HANDLE;
}

void SwPublishReplayBar(const int index, const datetime barTime, const int direction,
                        const bool signalReady, datetime &previousTime,
                        int &previousDirection, bool &previousKnown)
{
   bool exitReady = signalReady;
   double exitValue = EMPTY_VALUE;
   if(!signalReady)
      previousKnown = false;
   else if(direction != 0)
   {
      if(!previousKnown)
         exitReady = false;
      else if(previousTime > 0 && previousDirection == -direction)
      {
         int previousShift = iBarShift(_Symbol, _Period, previousTime, true);
         double oldShort, oldTrend, newShort;
         exitReady = previousShift > index && SwPrepareForceExitHandles()
                     && SwRead(SwForceIndex[0], previousShift, oldShort)
                     && SwRead(SwForceIndex[1], previousShift, oldTrend)
                     && SwRead(SwForceIndex[0], index, newShort);
         if(exitReady && SwForceExitSignal(previousDirection, oldShort, oldTrend,
                                          direction, newShort))
            exitValue = (double)previousDirection;
      }
      previousTime = barTime;
      previousDirection = direction;
      previousKnown = true;
   }
   if(barTime < InpInternalReplayFrom)
      return;
   BullishBuffer[index] = signalReady && direction > 0 ? 1.0 : EMPTY_VALUE;
   BearishBuffer[index] = signalReady && direction < 0 ? 1.0 : EMPTY_VALUE;
   SignalReadyBuffer[index] = signalReady ? 1.0 : 0.0;
   ForceExitBuffer[index] = exitValue;
   ForceExitReadyBuffer[index] = exitReady ? 1.0 : 0.0;
   if(!signalReady || !exitReady)
      ReportContextIssue("rejeu des alertes");
}

datetime SwElderPowerSignalTime = 0;
int SwElderPowerSignalDirection = 0, SwElderPowerPatternLength = 0;
string SwElderPowerSignalName = "", SwElderPowerCached = "";

string SwElderPowerText()
{
   if(LatestSignalTime <= 0)
   {
      SwElderPowerSignalTime = 0;
      return "AUCUN";
   }
   if(SwElderPowerSignalTime == LatestSignalTime
      && SwElderPowerSignalDirection == LatestSignalDirection
      && SwElderPowerPatternLength == LatestPatternLength
      && SwElderPowerSignalName == LatestSignalName)
      return SwElderPowerCached;
   int shift = iBarShift(_Symbol, _Period, LatestSignalTime, true);
   if(shift < 1)
      return "n/d";
   double ema, previousEma, high[2], low[2];
   if(!SwRead(SwElderEma, shift, ema) || !SwRead(SwElderEma, shift + 1, previousEma)
      || CopyHigh(_Symbol, _Period, shift, 2, high) != 2
      || CopyLow(_Symbol, _Period, shift, 2, low) != 2
      || !MathIsValidNumber(high[0]) || !MathIsValidNumber(high[1])
      || !MathIsValidNumber(low[0]) || !MathIsValidNumber(low[1])
      || high[0] == EMPTY_VALUE || high[1] == EMPTY_VALUE
      || low[0] <= 0.0 || low[1] <= 0.0
      || high[0] < low[0] || high[1] < low[1]
      || ema <= 0.0 || previousEma <= 0.0
      || iTime(_Symbol, _Period, shift) != LatestSignalTime)
      return "n/d";
   int direction = SwElderDirection(ema, previousEma, high[1], high[0], low[1], low[0]);
   SwElderPowerSignalTime = LatestSignalTime;
   SwElderPowerSignalDirection = LatestSignalDirection;
   SwElderPowerPatternLength = LatestPatternLength;
   SwElderPowerSignalName = LatestSignalName;
   SwElderPowerCached = direction > 0 ? "HAUSSIER"
                         : direction < 0 ? "BAISSIER" : "INDECIS";
   return SwElderPowerCached;
}

string SwForceIndexText()
{
   if(LatestSignalTime <= 0)
   {
      SwForceIndexSignalTime = 0;
      SwForceIndexSignalDirection = 0;
      return "AUCUN";
   }
   if(SwForceIndexSignalTime == LatestSignalTime
      && SwForceIndexPatternLength == LatestPatternLength
      && SwForceIndexSignalDirection == LatestSignalDirection
      && SwForceIndexSignalName == LatestSignalName)
      return SwForceIndexCached;
   int shift = iBarShift(_Symbol, _Period, LatestSignalTime, true);
   if(shift < 1)
      return "n/d";
   double shortForce, trendForce;
   if(!SwRead(SwForceIndex[0], shift, shortForce)
      || !SwRead(SwForceIndex[1], shift, trendForce)
      || iTime(_Symbol, _Period, shift) != LatestSignalTime)
      return "n/d";
   string shortDirection = shortForce > 0.0 ? "HAUSSIER"
                           : shortForce < 0.0 ? "BAISSIER" : "INDECIS";
   string trendDirection = trendForce > 0.0 ? "HAUSSIER"
                           : trendForce < 0.0 ? "BAISSIER" : "INDECIS";
   SwForceIndexSignalTime = LatestSignalTime;
   SwForceIndexPatternLength = LatestPatternLength;
   SwForceIndexSignalDirection = LatestSignalDirection;
   SwForceIndexSignalName = LatestSignalName;
   SwForceIndexCached = StringFormat("%d: %s | %d: %s",
                                     InpForceIndexShortPeriod, shortDirection,
                                     InpForceIndexTrendPeriod, trendDirection);
   return SwForceIndexCached;
}

string SwForceIndexTradePlanTooltip()
{
   if(LatestSignalTime <= 0)
      return "Aucun signal confirmé : aucun plan d'entrée/sortie.";

   string forceText = SwForceIndexText();
   return "PLAN THÉORIQUE — aucune exécution d'ordre. SENS: "
          + (LatestSignalDirection > 0 ? "ACHAT" : "VENTE")
          + " | LECTURE FI MT5 (instant du signal): " + forceText
          + " | RuleBook: Type 1 Limit au retour en DZ/SZ; Type 2 sur bougie directionnelle "
            "RTF en zone; Type 3 après confirmation à la sortie de zone."
          + " | Entrée de référence (milieu de la bougie si corps >= 80% de son amplitude, sinon clôture; pas un prix Limit): "
          + PriceText(LatestEntry1Price)
          + " | SL initial: " + PriceText(LatestStopPrice)
          + " | TP final: " + FinalTakeProfitText()
          + " | Cible RuleBook: zone opposée fraîche LTF (Wick-to-Wick), ITF aux meilleurs emplacements; "
            "le TP affiché reste celui du calcul existant de l'indicateur."
          + " | Risque RuleBook: taille = budget de risque par trade / perte monétaire d'un lot "
            "à la distance entrée-SL; budget journalier "
            "et nombre moyen de trades sont à définir. RISQUE MIN n'est pas un sizing personnalisé."
          + " | Gestion RuleBook: à 1:1, SL au prix d'entrée; trailing technique par zones. "
            "L'indicateur ne déplace pas le SL et ne gère aucune position."
          + " | SL: le RuleBook conseille de placer le stop au-delà du high/low journalier s'il est proche; "
            "aucun seuil automatique de proximité n'est défini ici."
          + " | Contexte structure LTF/HTF et range 80/20 : "
          + LatestMarketStructure + " / " + LatestMarketStructureRange
          + ". Ce plan d'entrée/SL correspond uniquement à SENS; un FI opposé ne crée pas de plan inverse. "
            "Le FI est calculé sur volume tick.";
}

int SwLastClosedShift(const ENUM_TIMEFRAMES tf, const datetime at)
{
   int shift = iBarShift(_Symbol, tf, at, false);
   if(shift < 0) return -1;
   datetime barStart = iTime(_Symbol, tf, shift);
   int seconds = PeriodSeconds(tf);
   if(barStart <= 0 || seconds <= 0) return -1;
   datetime barEnd = barStart + seconds;
   if(tf == PERIOD_MN1)
   {
      MqlDateTime month;
      if(!TimeToStruct(barStart, month)) return -1;
      month.day = 1;
      month.mon++;
      if(month.mon > 12)
      {
         month.mon = 1;
         month.year++;
      }
      barEnd = StructToTime(month);
   }
   // Sans bougie suivante, la cloture D1/W1 peut varier avec l'heure du broker.
   if((tf == PERIOD_D1 || tf == PERIOD_W1) && barEnd <= at)
      return -1;
   if(barEnd > at) ++shift;
   return shift;
}

string SwRsiAt(const datetime at, double &rsi7, double &rsi14)
{
   rsi7 = EMPTY_VALUE;
   rsi14 = EMPTY_VALUE;
   int shift = SwLastClosedShift((ENUM_TIMEFRAMES)_Period, at);
   if(shift < 0 || Bars(_Symbol, _Period) <= shift + 14)
      return "n/d";
   bool fastReady = SwRead(SwRsi7[0], shift, rsi7);
   bool slowReady = SwRead(SwRsi14[0], shift, rsi14);
   if(!fastReady || !slowReady)
   {
      if(shift <= 1) ReportContextIssue("RSI de confirmation");
      return "n/d";
   }
   string state = "RANGE";
   if(rsi7 <= InpRsiOversold && rsi14 <= InpRsiOversold) state = "SURVENTE";
   else if(rsi7 >= InpRsiOverbought && rsi14 >= InpRsiOverbought) state = "SURACHAT";
   return StringFormat("%s (%.1f / %.1f)", state, rsi7, rsi14);
}

bool SwDivergencePivot(const MqlRates &bars[], const int index, const bool high)
{
   for(int offset = 1; offset <= 2; ++offset)
   {
      if(high && (bars[index].high <= bars[index - offset].high
                  || bars[index].high <= bars[index + offset].high))
         return false;
      if(!high && (bars[index].low >= bars[index - offset].low
                   || bars[index].low >= bars[index + offset].low))
         return false;
   }
   return true;
}

string SwDivergenceClassify(const double highRecent, const double highOlder,
                            const double lowRecent, const double lowOlder,
                            const double rsiHighRecent, const double rsiHighOlder,
                            const double rsiLowRecent, const double rsiLowOlder)
{
   bool bullish = lowRecent < lowOlder && rsiLowRecent > rsiLowOlder;
   bool bearish = highRecent > highOlder && rsiHighRecent < rsiHighOlder;
   if(bullish && bearish) return "INDECIS";
   if(bullish) return "HAUSSIER";
   if(bearish) return "BAISSIER";
   return "AUCUN";
}

string SwDivergenceFor(const int handle, const MqlRates &bars[], const int firstShift)
{
   int highRecent = -1, highOlder = -1, lowRecent = -1, lowOlder = -1;
   for(int i = 2; i < ArraySize(bars) - 2; ++i)
   {
      if(highOlder < 0 && SwDivergencePivot(bars, i, true))
      {
         if(highRecent < 0) highRecent = i;
         else highOlder = i;
      }
      if(lowOlder < 0 && SwDivergencePivot(bars, i, false))
      {
         if(lowRecent < 0) lowRecent = i;
         else lowOlder = i;
      }
      if(highOlder >= 0 && lowOlder >= 0) break;
   }
   double rh1 = EMPTY_VALUE, rh2 = EMPTY_VALUE, rl1 = EMPTY_VALUE, rl2 = EMPTY_VALUE;
   bool highReady = highOlder >= 0
                    && SwRead(handle, firstShift + highRecent, rh1)
                    && SwRead(handle, firstShift + highOlder, rh2);
   bool lowReady = lowOlder >= 0
                   && SwRead(handle, firstShift + lowRecent, rl1)
                   && SwRead(handle, firstShift + lowOlder, rl2);
   if(!highReady || !lowReady)
   {
      if(lowReady && bars[lowRecent].low < bars[lowOlder].low && rl1 > rl2)
         return "HAUSSIER (PARTIEL)";
      if(highReady && bars[highRecent].high > bars[highOlder].high && rh1 < rh2)
         return "BAISSIER (PARTIEL)";
      return "n/d";
   }
   return SwDivergenceClassify(bars[highRecent].high, bars[highOlder].high,
                               bars[lowRecent].low, bars[lowOlder].low,
                               rh1, rh2, rl1, rl2);
}

string SwDivergenceAt(const datetime at, string &rsi7, string &rsi14)
{
   rsi7 = "AUCUN";
   rsi14 = "AUCUN";
   int shift = SwLastClosedShift((ENUM_TIMEFRAMES)_Period, at);
   const int count = 104;
   if(shift < 0 || Bars(_Symbol, _Period) <= shift + count + 14)
      return "7:n/d 14:n/d";
   MqlRates bars[];
   ArraySetAsSeries(bars, true);
   if(CopyRates(_Symbol, _Period, shift, count, bars) != count)
   {
      if(shift <= 1) ReportContextIssue("historique divergence RSI");
      return "7:n/d 14:n/d";
   }
   rsi7 = SwDivergenceFor(SwRsi7[0], bars, shift);
   rsi14 = SwDivergenceFor(SwRsi14[0], bars, shift);
   return "7: " + rsi7 + " 14: " + rsi14;
}


string SwEmaDirection(const int handle, const int shift)
{
   double current, previous;
   if(shift < 1 || !SwRead(handle, shift, current) || !SwRead(handle, shift + 1, previous))
      return "n/d";
   if(current > previous) return "HAUSSIER";
   if(current < previous) return "BAISSIER";
   return "INDECIS";
}

string SwTrendAt(const int shift)
{
   return "50: " + SwEmaDirection(SwEma[0], shift)
          + " - 100: " + SwEmaDirection(SwEma[1], shift)
          + " - 200: " + SwEmaDirection(SwEma[2], shift);
}

bool SwSupportsSignals()
{
   return _Period == PERIOD_M1 || _Period == PERIOD_M2 || _Period == PERIOD_M3
          || _Period == PERIOD_M4 || _Period == PERIOD_M5 || _Period == PERIOD_M6
          || _Period == PERIOD_M10 || _Period == PERIOD_M12 || _Period == PERIOD_M15
          || _Period == PERIOD_M20 || _Period == PERIOD_M30 || _Period == PERIOD_H1
          || _Period == PERIOD_H2 || _Period == PERIOD_H3 || _Period == PERIOD_H4
          || _Period == PERIOD_H6 || _Period == PERIOD_H8 || _Period == PERIOD_H12
          || _Period == PERIOD_D1 || _Period == PERIOD_W1 || _Period == PERIOD_MN1;
}

datetime SignalBarEndTime(const datetime barOpen, const int shift, const int barCount)
{
   int seconds = PeriodSeconds(_Period);
   if(barOpen <= 0 || shift < 0 || barCount < 1 || seconds <= 0)
      return 0;

   if(_Period == PERIOD_MN1)
   {
      MqlDateTime parts;
      if(!TimeToStruct(barOpen, parts))
         return 0;
      int months = parts.year * 12 + parts.mon - 1 + barCount;
      parts.year = months / 12;
      parts.mon = months % 12 + 1;
      parts.day = 1;
      parts.hour = 0;
      parts.min = 0;
      parts.sec = 0;
      datetime calendarEnd = StructToTime(parts);
      if(barCount == 1 && shift > 0)
      {
         datetime nextOpen = iTime(_Symbol, _Period, shift - 1);
         MqlDateTime nextParts;
         if(nextOpen > barOpen && TimeToStruct(nextOpen, nextParts)
            && nextParts.year == parts.year && nextParts.mon == parts.mon)
            return nextOpen;
      }
      return calendarEnd;
   }

   datetime end = barOpen + (datetime)(seconds * barCount);
   if(barCount == 1 && shift > 0
      && (_Period == PERIOD_D1 || _Period == PERIOD_W1))
   {
      datetime nextOpen = iTime(_Symbol, _Period, shift - 1);
      if(nextOpen > barOpen && MathAbs((double)(nextOpen - end)) <= 3600.0)
         return nextOpen;
   }
   return end;
}

bool SwInfoForceContext = false;
datetime SwInfoContextSignalTime = 0;
int SwInfoContextSignalDirection = 0;
int SwInfoContextPatternLength = 0;
string SwInfoContextSignalName = "";
bool SwInfoContextReady = false;
string SwInfoLastElderText = "";
string SwInfoLastForceText = "";

bool SwRefreshInfo()
{
   string oldRsi = SwLatestRsi;
   string oldDivergence = SwLatestDivergence;
   string oldDiv7 = SwLatestDiv7;
   string oldDiv14 = SwLatestDiv14;
   string oldTrend = SwCurrentTrend;
   if(TimeLocal() >= SwNextHandleRetry
      && (SwRsi7[0] == INVALID_HANDLE || SwRsi14[0] == INVALID_HANDLE
          || SwEma[0] == INVALID_HANDLE || SwEma[1] == INVALID_HANDLE
          || SwEma[2] == INVALID_HANDLE || SwElderEma == INVALID_HANDLE
          || SwForceIndex[0] == INVALID_HANDLE || SwForceIndex[1] == INVALID_HANDLE))
   {
      SwInitHandles();
      SwInfoContextReady = false;
      SwCurrentTrend = "n/d";
   }

   if(StringFind(SwCurrentTrend, "n/d") >= 0 || SwInfoForceContext)
      SwCurrentTrend = SwTrendAt(1);

   if(LatestSignalTime <= 0)
   {
      SwLatestRsi = "n/d";
      SwLatestDivergence = "AUCUN";
      SwLatestDiv7 = "AUCUN";
      SwLatestDiv14 = "AUCUN";
      SwInfoContextSignalTime = 0;
      SwInfoContextSignalDirection = 0;
      SwInfoContextPatternLength = 0;
      SwInfoContextSignalName = "";
      SwInfoContextReady = false;
      bool changed = oldRsi != SwLatestRsi || oldDivergence != SwLatestDivergence
                     || oldDiv7 != SwLatestDiv7 || oldDiv14 != SwLatestDiv14
                     || oldTrend != SwCurrentTrend;
      return changed;
   }

   bool sameSignal = SwInfoContextSignalTime == LatestSignalTime
                     && SwInfoContextSignalDirection == LatestSignalDirection
                     && SwInfoContextPatternLength == LatestPatternLength
                     && SwInfoContextSignalName == LatestSignalName;
   if(SwInfoForceContext || !sameSignal || !SwInfoContextReady)
   {
      SwLatestRsi = "n/d";
      SwLatestDivergence = "AUCUN";
      SwLatestDiv7 = "AUCUN";
      SwLatestDiv14 = "AUCUN";
      SwInfoContextReady = false;
      int shift = iBarShift(_Symbol, _Period, LatestSignalTime, true);
      if(shift >= 1)
      {
         datetime at = iTime(_Symbol, _Period, shift - 1);
         if(at > 0)
         {
            double rsi7, rsi14;
            SwLatestRsi = SwRsiAt(at, rsi7, rsi14);
            SwLatestDivergence = SwDivergenceAt(at, SwLatestDiv7, SwLatestDiv14);
            if(SwLatestRsi != "n/d" && StringFind(SwLatestDivergence, "n/d") < 0)
            {
               SwInfoContextSignalTime = LatestSignalTime;
               SwInfoContextSignalDirection = LatestSignalDirection;
               SwInfoContextPatternLength = LatestPatternLength;
               SwInfoContextSignalName = LatestSignalName;
               SwInfoContextReady = true;
            }
         }
      }
   }

   bool changed = oldRsi != SwLatestRsi || oldDivergence != SwLatestDivergence
                  || oldDiv7 != SwLatestDiv7 || oldDiv14 != SwLatestDiv14
                  || oldTrend != SwCurrentTrend;
   if(InpShowTable)
   {
      string elderText = SwElderPowerText();
      string forceText = SwForceIndexText();
      changed = changed || SwInfoLastElderText != elderText || SwInfoLastForceText != forceText;
      SwInfoLastElderText = elderText;
      SwInfoLastForceText = forceText;
   }
   return changed;
}

bool RefreshChartZonesLocked(const int file)
{
   if(ZoneHistoryObservationFailed)
      return false;
   long sourceChart = InpInternalBufferOnly ? InpInternalSourceChartId : 0;
   if(InpInternalBufferOnly
      && (sourceChart <= 0 || ChartSymbol(sourceChart) != _Symbol))
   {
      Print("SilentWolf : graphique source des zones indisponible ou symbole incorrect.");
      return false;
   }
   int objectCount = ObjectsTotal(sourceChart, 0, OBJ_RECTANGLE);
   if(objectCount < 0)
   {
      Print("SilentWolf : lecture des zones impossible : ", GetLastError());
      return false;
   }
   if(ArrayResize(LiveChartZones, objectCount) != objectCount)
   {
      Print("Impossible de mettre en cache les rectangles de zones. Erreur: ",
            GetLastError());
      return false;
   }
   int zoneCount = 0;

   for(int index = 0; index < objectCount; ++index)
   {
      string objectName = ObjectName(sourceChart, index, 0, OBJ_RECTANGLE);
      if(objectName == "")
      {
         Print("SilentWolf : lecture du nom d'une zone impossible : ", GetLastError());
         return false;
      }
      if(objectName == "SilentWolfCurrentStructureRangeForex"
         || objectName == "SilentWolfCurrentStructureRangeIndices")
         continue;
      int direction = 0;
      if(StringFind(objectName, InpBullishZonePrefix) == 0)
         direction = 1;
      else if(StringFind(objectName, InpBearishZonePrefix) == 0)
         direction = -1;
      if(direction == 0)
         continue;

      long time1, time2;
      double price1, price2;
      if(!ObjectGetInteger(sourceChart, objectName, OBJPROP_TIME, 0, time1)
         || !ObjectGetInteger(sourceChart, objectName, OBJPROP_TIME, 1, time2)
         || !ObjectGetDouble(sourceChart, objectName, OBJPROP_PRICE, 0, price1)
         || !ObjectGetDouble(sourceChart, objectName, OBJPROP_PRICE, 1, price2)
         || time1 <= 0 || time2 <= 0 || !MathIsValidNumber(price1)
         || !MathIsValidNumber(price2) || price1 <= 0.0 || price2 <= 0.0)
      {
         Print("SilentWolf : lecture de la zone ", objectName, " impossible ou invalide : ",
               GetLastError());
         return false;
      }
      LiveChartZones[zoneCount].id = ZoneObjectId(objectName);
      for(int previousZone = 0; previousZone < zoneCount; ++previousZone)
         if(LiveChartZones[previousZone].id == LiveChartZones[zoneCount].id)
         {
            Print("SilentWolf : identifiants de zones en collision ; signaux bloqués.");
            return false;
         }
      LiveChartZones[zoneCount].start = (datetime)(time1 < time2 ? time1 : time2);
      LiveChartZones[zoneCount].end = (datetime)(time1 > time2 ? time1 : time2);
      LiveChartZones[zoneCount].low = MathMin(price1, price2);
      LiveChartZones[zoneCount].high = MathMax(price1, price2);
      LiveChartZones[zoneCount].direction = direction;
      ++zoneCount;
   }

   if(ArrayResize(LiveChartZones, zoneCount) != zoneCount)
   {
      Print("Impossible d'ajuster le cache des rectangles de zones. Erreur: ",
            GetLastError());
      return false;
   }
   if(InpInternalBufferOnly)
      return LoadZoneHistory(file);
   return SynchronizeZoneHistoryLocked(file);
}

bool RefreshChartZones()
{
   if(ZoneHistoryObservationFailed || !EnsureZoneWriterIdentity() || !FlushPendingZoneHistoryEvents())
      return false;
   int file = OpenZoneHistory();
   if(file == INVALID_HANDLE)
      return false;
   bool ok = SwZoneHistoryUnblocked(ZoneHistoryPath()) && RefreshChartZonesLocked(file)
             && SwZoneHistoryUnblocked(ZoneHistoryPath());
   return CloseZoneHistory(file, ok);
}

bool RefreshZonesIfChanged(bool &changed)
{
   ulong previousHistoryBytes = ZoneHistoryFileBytes;
   ChartZone previous[];
   int count = ArraySize(LiveChartZones);
   if(ArrayResize(previous, count) != count
      || (count > 0 && ArrayCopy(previous, LiveChartZones) != count))
   {
      Print("Impossible de sauvegarder les zones avant leur actualisation. Erreur: ", GetLastError());
      return false;
   }
   if(!RefreshChartZones())
      return false;
   changed = count != ArraySize(LiveChartZones);
   for(int i = 0; !changed && i < count; ++i)
      changed = previous[i].id != LiveChartZones[i].id
                || previous[i].start != LiveChartZones[i].start
                || previous[i].end != LiveChartZones[i].end
                || previous[i].low != LiveChartZones[i].low
                || previous[i].high != LiveChartZones[i].high
                || previous[i].direction != LiveChartZones[i].direction;
   changed = changed || ZoneHistoryFileBytes != previousHistoryBytes;
   return true;
}

int OldestZoneSignalIndex(const int limit, const datetime &time[])
{
   datetime firstStart = ZoneHistoryFirstUpsertTime;
   if(firstStart == 0)
      return 0;

   int first = 1, last = limit, result = 0;
   while(first <= last)
   {
      int middle = first + (last - first) / 2;
      datetime patternEnd = SignalBarEndTime(time[middle + 1], middle + 1, 1);
      if(patternEnd >= firstStart)
      {
         result = middle;
         first = middle + 1;
      }
      else
         last = middle - 1;
   }
   return result;
}

// C13 : extrêmes fusionnés d'une plage de barres (indexation série, donc
// newestIndex <= oldestIndex).
void PatternExtremes(const int newestIndex, const int oldestIndex,
                     const double &high[], const double &low[],
                     double &rangeHigh, double &rangeLow)
{
   rangeHigh = high[newestIndex];
   rangeLow = low[newestIndex];
   for(int bar = newestIndex + 1; bar <= oldestIndex; ++bar)
   {
      rangeHigh = MathMax(rangeHigh, high[bar]);
      rangeLow = MathMin(rangeLow, low[bar]);
   }
}

// C13 : règle « RSI renforcé ». direction <= 0 utilise le seuil de surachat.
bool IsRsiStrengthened(const int direction, const double rsi7, const double rsi14)
{
   if(rsi7 == EMPTY_VALUE || rsi14 == EMPTY_VALUE)
      return false;
   if(direction > 0)
      return rsi7 <= InpRsiOversold && rsi14 <= InpRsiOversold;
   return rsi7 >= InpRsiOverbought && rsi14 >= InpRsiOverbought;
}

// Conventions de géométrie, pas des normes : les seuils proposés sont à tester.
bool PassesWickGeometry(const double dominant, const double opposite,
                        const double range)
{
   return range > 0.0 && dominant / range >= InpMinWickRangeRatio
          && opposite / range <= InpMaxOppositeWickRatio;
}

double EffectiveBody(const double body)
{
   if(body > 0.0)
      return body;
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   return tickSize > 0.0 ? tickSize : _Point;
}

double CandleBody(const int index, const double &open[], const double &close[])
{
   return MathAbs(close[index] - open[index]);
}

double CandleRange(const int index, const double &high[], const double &low[])
{
   return high[index] - low[index];
}



double UpperWick(const int index, const double &open[], const double &close[],
                 const double &high[])
{
   return high[index] - MathMax(open[index], close[index]);
}

double LowerWick(const int index, const double &open[], const double &close[],
                 const double &low[])
{
   return MathMin(open[index], close[index]) - low[index];
}

bool IsBullishEngulfing(const int i, const double &open[], const double &close[])
{
   return close[i + 1] < open[i + 1] && close[i] > open[i]
       && open[i] < close[i + 1]
       && close[i] > open[i + 1];
}

bool IsBearishEngulfing(const int i, const double &open[], const double &close[])
{
   return close[i + 1] > open[i + 1] && close[i] < open[i]
       && open[i] > close[i + 1]
       && close[i] < open[i + 1];
}

bool IsBullishHarami(const int i, const double &open[], const double &close[])
{
   double previousLow  = MathMin(open[i + 1], close[i + 1]);
   double previousHigh = MathMax(open[i + 1], close[i + 1]);
   double currentLow   = MathMin(open[i], close[i]);
   double currentHigh  = MathMax(open[i], close[i]);
   return close[i + 1] < open[i + 1] && close[i] > open[i]
       && currentLow > previousLow && currentHigh < previousHigh;
}

bool IsBearishHarami(const int i, const double &open[], const double &close[])
{
   double previousLow  = MathMin(open[i + 1], close[i + 1]);
   double previousHigh = MathMax(open[i + 1], close[i + 1]);
   double currentLow   = MathMin(open[i], close[i]);
   double currentHigh  = MathMax(open[i], close[i]);
   return close[i + 1] > open[i + 1] && close[i] < open[i]
       && currentLow > previousLow && currentHigh < previousHigh;
}

bool IsHaramiCross(const int i, const double &open[], const double &high[],
                   const double &low[], const double &close[], int &direction)
{
   direction = 0;
   double range = high[i] - low[i];
   if(range <= 0.0 || MathAbs(close[i] - open[i]) >= InpHaramiCrossMaxBodyRatio * range)
      return false;

   double previousLow = MathMin(open[i + 1], close[i + 1]);
   double previousHigh = MathMax(open[i + 1], close[i + 1]);
   double currentLow = MathMin(open[i], close[i]);
   double currentHigh = MathMax(open[i], close[i]);
   if(previousLow == previousHigh || currentLow <= previousLow || currentHigh >= previousHigh
      || low[i] <= low[i + 1] || high[i] >= high[i + 1])
      return false;

   direction = close[i + 1] < open[i + 1] ? 1 : -1;
   return true;
}

bool IsPiercingLine(const int i, const double &open[], const double &close[])
{
   double midpoint = (open[i + 1] + close[i + 1]) / 2.0;
   return close[i + 1] < open[i + 1] && close[i] > open[i]
       && open[i] < close[i + 1]
       && close[i] > midpoint && close[i] < open[i + 1];
}

bool IsDarkCloudCover(const int i, const double &open[], const double &close[])
{
   double midpoint = (open[i + 1] + close[i + 1]) / 2.0;
   return close[i + 1] > open[i + 1] && close[i] < open[i]
       && open[i] > close[i + 1]
       && close[i] < midpoint && close[i] > open[i + 1];
}

// La bougie inside et son range doivent respecter strictement les limites.
bool IsInsideBar(const int i, const double &high[], const double &low[])
{
   double motherRange = high[i + 1] - low[i + 1];
   if(motherRange <= 0.0)
      return false;

   if(high[i] >= high[i + 1] || low[i] <= low[i + 1])
      return false;

   return (high[i] - low[i]) < InpInsideBarMaxRatio * motherRange;
}

bool FindTweezers(const int i, const double &open[], const double &high[],
                  const double &low[], const double &close[], int &direction)
{
   direction = 0;
   double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0.0)
      tick = _Point;
   if(tick <= 0.0 || high[i] <= low[i] || high[i + 1] <= low[i + 1])
      return false;
   if(close[i + 1] < open[i + 1] && close[i] > open[i]
      && MathAbs(low[i] - low[i + 1]) <= tick)
      direction = 1;
   else if(close[i + 1] > open[i + 1] && close[i] < open[i]
           && MathAbs(high[i] - high[i + 1]) <= tick)
      direction = -1;
   return direction != 0;
}

// Prices are reflected for bearish patterns so the same comparisons apply.
bool FindOtherContinuation(const int i, const int rates_total,
                           const double &open[], const double &high[],
                           const double &low[], const double &close[],
                           int &direction, int &length, string &name)
{
   direction = 0;
   length = 0;
   name = "";
   double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0.0) tick = _Point;
   if(tick <= 0.0 || i + 1 >= rates_total)
      return false;
   for(int side = 1; side >= -1; side -= 2)
   {
      double o0 = side * open[i], c0 = side * close[i];
      double o1 = side * open[i + 1], c1 = side * close[i + 1];
      double h0 = side > 0 ? high[i] : -low[i];
      double l0 = side > 0 ? low[i] : -high[i];
      double h1 = side > 0 ? high[i + 1] : -low[i + 1];
      double l1 = side > 0 ? low[i + 1] : -high[i + 1];
      if(h0 <= l0 || h1 <= l1)
         continue;
      if(i + 4 < rates_total)
      {
         int first = i + 4;
         double of = side * open[first], cf = side * close[first];
         double hf = side > 0 ? high[first] : -low[first];
         double lf = side > 0 ? low[first] : -high[first];
         bool impulse = hf > lf && cf > of && 2.0 * (cf - of) > hf - lf;
         bool contained = true, aboveMid = true, flag = true;
         double consolidationHigh = -DBL_MAX;
         for(int bar = i + 3; bar > i; --bar)
         {
            double h = side > 0 ? high[bar] : -low[bar];
            double l = side > 0 ? low[bar] : -high[bar];
            if(h <= l) { contained = false; aboveMid = false; flag = false; break; }
            if(h >= hf || l <= lf || side * close[bar] >= side * open[bar]
               || 2.0 * MathAbs(close[bar] - open[bar]) >= cf - of)
               contained = false;
            if(l <= (of + cf) / 2.0
               || 2.0 * MathAbs(close[bar] - open[bar]) >= cf - of)
               aboveMid = false;
            if(side * close[bar] >= side * open[bar]
               || MathAbs(close[bar] - open[bar]) >= cf - of
               || (bar == i + 3 && l <= hf)
               || (bar < i + 3
                   && (h >= (side > 0 ? high[bar + 1] : -low[bar + 1])
                       || l >= (side > 0 ? low[bar + 1] : -high[bar + 1]))))
               flag = false;
            consolidationHigh = MathMax(consolidationHigh, h);
         }
         if(impulse && c0 > o0 && c0 > cf && contained)
         {
            direction = side; length = 5; name = "Continuation : trois methodes";
            return true;
         }
         if(impulse && flag && c0 > o0 && l0 > h1)
         {
            direction = side; length = 5; name = "Continuation : porte-drapeau";
            return true;
         }
         if(impulse && aboveMid && c0 > o0 && l0 > consolidationHigh)
         {
            direction = side; length = 5; name = "Continuation : gapping play";
            return true;
         }
      }
      if(i + 3 < rates_total)
      {
         double o2 = side * open[i + 2], c2 = side * close[i + 2];
         double o3 = side * open[i + 3], c3 = side * close[i + 3];
         double l3 = side > 0 ? low[i + 3] : -high[i + 3];
         if(c3 > o3 && c2 > o2 && c1 > o1 && c2 > c3 && c1 > c2
            && o0 > c1 && c0 < l3 && 2.0 * (o0 - c0) > h0 - l0)
         {
            direction = side; length = 4; name = "Continuation : trois lignes brisees";
            return true;
         }
      }
      if(i + 2 < rates_total)
      {
         double o2 = side * open[i + 2], c2 = side * close[i + 2];
         double h2 = side > 0 ? high[i + 2] : -low[i + 2];
         double l2 = side > 0 ? low[i + 2] : -high[i + 2];
         if(h2 > l2 && c2 > o2 && c1 > o1 && l1 > h2
            && c0 < o0 && o0 > o1 && o0 < c1 && c0 > h2 && c0 < l1)
         {
            direction = side; length = 3; name = "Continuation : tasuki gap";
            return true;
         }
         if(h2 > l2 && c2 > o2 && l1 > h2 && l0 > h2 && c1 > o1 && c0 > o0
            && MathAbs(o0 - o1) <= tick && MathAbs((c0 - o0) - (c1 - o1)) <= tick)
         {
            direction = side; length = 3; name = "Continuation : jumeaux";
            return true;
         }
         if(side < 0 && h2 > l2 && c2 > o2 && l1 > h2 && l0 > h2
            && c1 < o1 && c0 < o0 && MathAbs(o0 - o1) <= tick
            && MathAbs((c0 - o0) - (c1 - o1)) <= tick)
         {
            direction = side; length = 3; name = "Continuation : lignes blanches cote a cote";
            return true;
         }
      }
      if(c1 > o1 && c0 < o0 && o0 >= c1 - tick && c0 > (o1 + c1) / 2.0)
      {
         if(MathAbs(c0 - h1) <= tick)
            name = "Continuation : irikubi";
         else if(MathAbs(c0 - c1) <= tick)
            name = "Continuation : atekubi";
         else if(c0 < c1 - tick)
            name = "Continuation : ligne de poussee";
         if(name != "")
         {
            direction = side; length = 2;
            return true;
         }
      }
      if(c1 < o1 && c0 > o0 && MathAbs(o0 - o1) <= tick && c0 > o1)
      {
         direction = side; length = 2; name = "Continuation : ligne de separation";
         return true;
      }
      if(c1 > o1 && c0 > o0 && l0 > h1)
      {
         direction = side; length = 2; name = "Continuation : gap";
         return true;
      }
   }
   return false;
}

bool FindThreeContinuation(const int i, const int rates_total,
                           const double &open[], const double &close[],
                           int &direction, string &name)
{
   direction = 0;
   name = "";
   if(i + 2 >= rates_total)
      return false;
   bool bullish = true, bearish = true;
   for(int bar = i + 2; bar >= i; --bar)
   {
      bullish = bullish && close[bar] > open[bar];
      bearish = bearish && close[bar] < open[bar];
      if(bar < i + 2)
      {
         double bodyLow = MathMin(open[bar + 1], close[bar + 1]);
         double bodyHigh = MathMax(open[bar + 1], close[bar + 1]);
         if(open[bar] <= bodyLow || open[bar] >= bodyHigh)
            return false;
         bullish = bullish && close[bar] > close[bar + 1];
         bearish = bearish && close[bar] < close[bar + 1];
      }
   }
   if(!bullish && !bearish)
      return false;
   direction = bullish ? 1 : -1;
   name = bullish ? "Trois soldats blancs" : "Trois corbeaux noirs";
   return true;
}

bool IsContinuationName(const string name)
{
   return StringFind(name, "Continuation : ") == 0
          || name == "Trois soldats blancs" || name == "Trois corbeaux noirs";
}

// A2 : reconnaît un nom de pattern inside bar.
bool IsInsideBarName(const string patternName)
{
   return StringFind(patternName, "Inside bar") == 0;
}

// F1 : le commentaire affirmant que la direction de l'inside bar est
// « résolue en aval » était FAUX — aucune ligne ne l'affectait et la
// comparaison au swing (toujours +1/-1) la rejetait systématiquement, donc
// l'inside bar ne produisait jamais de signal. La direction est désormais
// affectée dans FindConfirmedSignal, immédiatement après la résolution du
// swing et AVANT tout usage de direction (zone, cassure, follow-through,
// stop). FindPattern continue de retourner direction = 0 pour l'inside bar :
// ce contrat est documenté ici et consommé par l'appelant.
bool FindPattern(const int i, const int rates_total,
                 const double &open[], const double &high[],
                 const double &low[], const double &close[],
                 const bool allowInsideBar,
                 int &direction, int &patternLength, string &patternName)
{
   direction = 0;
   patternLength = 0;
   patternName = "";

   if(i + 1 < rates_total)
   {
      if(IsHaramiCross(i, open, high, low, close, direction))
      {
         patternLength = 2;
         patternName = direction > 0 ? "Harami Cross haussier" : "Harami Cross baissier";
         return true;
      }
      if(allowInsideBar && IsInsideBar(i, high, low))
      {
         patternLength = 2;
         patternName = "Inside bar";
         return true;
      }
      if(FindTweezers(i, open, high, low, close, direction))
      {
         patternLength = 2;
         patternName = direction > 0 ? "Creux en pinces" : "Sommet en pinces";
         return true;
      }
      if(IsBullishEngulfing(i, open, close))
      {
         direction = 1; patternLength = 2;
         patternName = "Englobante haussiere";
         return true;
      }
      if(IsBearishEngulfing(i, open, close))
      {
         direction = -1; patternLength = 2;
         patternName = "Englobante baissiere";
         return true;
      }
      if(IsBullishHarami(i, open, close))
      {
         direction = 1; patternLength = 2; patternName = "Harami haussier";
         return true;
      }
      if(IsBearishHarami(i, open, close))
      {
         direction = -1; patternLength = 2; patternName = "Harami baissier";
         return true;
      }
      if(IsPiercingLine(i, open, close))
      {
         direction = 1; patternLength = 2; patternName = "Penetrante haussiere";
         return true;
      }
      if(IsDarkCloudCover(i, open, close))
      {
         direction = -1; patternLength = 2; patternName = "Nuage noir";
         return true;
      }
   }

   return false;
}

// One chronological pass; a candidate's reversal distance is frozen when
// that candidate is set. Only closed candles participate.
bool BuildStructuralSwings(const int rates_total, const datetime &time[], const double &high[],
                           const double &low[], const double &close[])
{
   // Historical corrections have no reliable notification here: compare every
   // closed candle exactly before reusing a checkpoint.
   bool reusable = StructuralCachedRates >= 2
                      && (rates_total == StructuralCachedRates || rates_total == StructuralCachedRates + 1)
                      && StructuralHistoryStart == StructuralCachedStart
                      && StructuralCachedPoint == _Point
                      && ArraySize(StructuralDirection) == StructuralCachedRates
                      && ArraySize(StructuralExtremeIndex) == StructuralCachedRates
                      && ArraySize(StructuralHighLatest) == StructuralCachedRates
                      && ArraySize(StructuralHighPrevious) == StructuralCachedRates
                      && ArraySize(StructuralLowLatest) == StructuralCachedRates
                      && ArraySize(StructuralLowPrevious) == StructuralCachedRates;
   int offset = rates_total - StructuralCachedRates;
   if(reusable)
      for(int bar = 1; bar < StructuralCachedRates; ++bar)
         if(time[bar + offset] != StructuralCachedTime[StructuralCachedRates - bar]
            || high[bar + offset] != StructuralCachedHigh[StructuralCachedRates - bar]
            || low[bar + offset] != StructuralCachedLow[StructuralCachedRates - bar]
            || close[bar + offset] != StructuralCachedClose[StructuralCachedRates - bar]
            // Equality does not distinguish positive and negative zero.
            || high[bar + offset] == 0.0 || low[bar + offset] == 0.0 || close[bar + offset] == 0.0)
         {
            reusable = false;
            break;
         }
   if(reusable && offset == 0)
      return true;
   bool incremental = reusable && offset == 1;
   StructuralCachedRates = 0;
   if(ArrayResize(StructuralDirection, rates_total) != rates_total
      || ArrayResize(StructuralExtremeIndex, rates_total) != rates_total
      || ArrayResize(StructuralHighLatest, rates_total) != rates_total
      || ArrayResize(StructuralHighPrevious, rates_total) != rates_total
      || ArrayResize(StructuralLowLatest, rates_total) != rates_total
      || ArrayResize(StructuralLowPrevious, rates_total) != rates_total)
      return false;
   if(incremental)
   {
      for(int bar = rates_total - 2; bar >= 1; --bar)
      {
         StructuralDirection[bar + 1] = StructuralDirection[bar];
         StructuralExtremeIndex[bar + 1] = StructuralExtremeIndex[bar] < 0
                                           ? -1 : StructuralExtremeIndex[bar] + 1;
         StructuralHighLatest[bar + 1] = StructuralHighLatest[bar];
         StructuralHighPrevious[bar + 1] = StructuralHighPrevious[bar];
         StructuralLowLatest[bar + 1] = StructuralLowLatest[bar];
         StructuralLowPrevious[bar + 1] = StructuralLowPrevious[bar];
      }
      for(int bar = 0; bar <= 1; ++bar)
      {
         StructuralDirection[bar] = 0;
         StructuralExtremeIndex[bar] = -1;
         StructuralHighLatest[bar] = EMPTY_VALUE;
         StructuralHighPrevious[bar] = EMPTY_VALUE;
         StructuralLowLatest[bar] = EMPTY_VALUE;
         StructuralLowPrevious[bar] = EMPTY_VALUE;
      }
   }
   else
   {
      ArrayInitialize(StructuralDirection, 0);
      ArrayInitialize(StructuralExtremeIndex, -1);
      ArrayInitialize(StructuralHighLatest, EMPTY_VALUE);
      ArrayInitialize(StructuralHighPrevious, EMPTY_VALUE);
      ArrayInitialize(StructuralLowLatest, EMPTY_VALUE);
      ArrayInitialize(StructuralLowPrevious, EMPTY_VALUE);
   }
   if(rates_total < 2)
      return true;

   int oldest = rates_total - 1;
   StructuralCheckpoint base = StructuralBase;
   bool rebased = false;
   if(StructuralHistoryStart != 0)
   {
      while(oldest >= 1 && time[oldest] < StructuralHistoryStart)
         --oldest;
      if(oldest < 1 || time[oldest] != StructuralHistoryStart)
      {
         oldest = rates_total - 1;
         if(time[oldest] == StructuralNextOldestTime && StructuralNextOldestTime != 0)
            base = StructuralAfterOldest;
         else
         {
            ZeroMemory(base);
            rebased = true;
         }
      }
   }
   if(time[oldest] <= 0)
      return false;
   StructuralCheckpoint resume = base;
   if(incremental)
      resume = StructuralCachedEnd;
   int side = resume.count > 0 ? resume.side : -1;
   int candidate = incremental && StructuralCachedCandidate >= 0 ? StructuralCachedCandidate + 1 : -1;
   datetime candidateTime = resume.candidateTime;
   double extreme = resume.extreme, distance = resume.distance, meanRange = resume.meanRange;
   int count = resume.count;
   int highCount = resume.highCount, lowCount = resume.lowCount;
   double highLatest = resume.highLatest, highPrevious = resume.highPrevious;
   double lowLatest = resume.lowLatest, lowPrevious = resume.lowPrevious;
   StructuralCheckpoint afterOldest = base;
   if(incremental)
      afterOldest = StructuralAfterOldest;
   for(int bar = incremental ? 1 : oldest; bar >= 1; --bar)
   {
      if(!MathIsValidNumber(high[bar]) || !MathIsValidNumber(low[bar])
         || !MathIsValidNumber(close[bar]) || high[bar] == EMPTY_VALUE
         || low[bar] == EMPTY_VALUE || close[bar] == EMPTY_VALUE
         || high[bar] < low[bar] || close[bar] < low[bar] || close[bar] > high[bar])
      {
         ReportDataIssue("données de structure invalides");
         return false;
      }
      ++count;
      meanRange += ((high[bar] - low[bar]) - meanRange) / count;
      double price = side < 0 ? high[bar] : low[bar];
      if(candidateTime == 0 || (side < 0 ? price >= extreme : price <= extreme))
      {
         candidate = bar;
         candidateTime = time[bar];
         extreme = price;
         distance = MathMax(_Point, meanRange);
      }
      else if(side < 0 ? close[bar] <= extreme - distance
                       : close[bar] >= extreme + distance)
      {
         StructuralDirection[bar] = side;
         StructuralExtremeIndex[bar] = candidate;
         if(side < 0)
         {
            highPrevious = highLatest;
            highLatest = extreme;
            if(highCount < 2) ++highCount;
         }
         else
         {
            lowPrevious = lowLatest;
            lowLatest = extreme;
            if(lowCount < 2) ++lowCount;
         }
         side = -side;
         candidate = bar;
         candidateTime = time[bar];
         extreme = side < 0 ? high[bar] : low[bar];
         distance = MathMax(_Point, meanRange);
      }
      if(highCount >= 1) StructuralHighLatest[bar] = highLatest;
      if(highCount >= 2) StructuralHighPrevious[bar] = highPrevious;
      if(lowCount >= 1) StructuralLowLatest[bar] = lowLatest;
      if(lowCount >= 2) StructuralLowPrevious[bar] = lowPrevious;
      if(bar == oldest)
      {
         afterOldest.side = side;
         afterOldest.count = count;
         afterOldest.meanRange = meanRange;
         afterOldest.extreme = extreme;
         afterOldest.distance = distance;
         afterOldest.candidateTime = candidateTime;
         afterOldest.highCount = highCount;
         afterOldest.lowCount = lowCount;
         afterOldest.highLatest = highLatest;
         afterOldest.highPrevious = highPrevious;
         afterOldest.lowLatest = lowLatest;
         afterOldest.lowPrevious = lowPrevious;
      }
   }
   StructuralBase = base;
   StructuralAfterOldest = afterOldest;
   StructuralHistoryStart = time[oldest];
   StructuralNextOldestTime = oldest > 1 ? time[oldest - 1] : 0;
   // Cache only an unambiguous full window. Sliding or extended history falls
   // back to the original replay and its existing rollover/rebase semantics.
   if(oldest == rates_total - 1
      && ArrayResize(StructuralCachedTime, rates_total) == rates_total
      && ArrayResize(StructuralCachedHigh, rates_total) == rates_total
      && ArrayResize(StructuralCachedLow, rates_total) == rates_total
      && ArrayResize(StructuralCachedClose, rates_total) == rates_total)
   {
      for(int bar = 1; bar <= (incremental ? 1 : rates_total - 1); ++bar)
      {
         int slot = rates_total - bar;
         StructuralCachedTime[slot] = time[bar];
         StructuralCachedHigh[slot] = high[bar];
         StructuralCachedLow[slot] = low[bar];
         StructuralCachedClose[slot] = close[bar];
      }
      StructuralCachedEnd.side = side;
      StructuralCachedEnd.count = count;
      StructuralCachedEnd.meanRange = meanRange;
      StructuralCachedEnd.extreme = extreme;
      StructuralCachedEnd.distance = distance;
      StructuralCachedEnd.candidateTime = candidateTime;
      StructuralCachedEnd.highCount = highCount;
      StructuralCachedEnd.lowCount = lowCount;
      StructuralCachedEnd.highLatest = highLatest;
      StructuralCachedEnd.highPrevious = highPrevious;
      StructuralCachedEnd.lowLatest = lowLatest;
      StructuralCachedEnd.lowPrevious = lowPrevious;
      StructuralCachedCandidate = candidate;
      StructuralCachedStart = StructuralHistoryStart;
      StructuralCachedPoint = _Point;
      StructuralCachedRates = rates_total;
   }
   if(rebased)
      Print("SilentWolf : historique de structure tronqué ; reprise depuis la première bougie disponible.");
   return true;
}

bool FindPatternSwingDirection(const int patternIndex, const int patternLength,
                               const int rates_total,
                               const double &high[], const double &low[],
                               int &direction)
{
   direction = 0;
   int first = patternIndex + patternLength - 1;
   int confirmation = patternIndex - 1;
   if(patternLength < 1 || confirmation < 1 || first >= rates_total
      || confirmation >= ArraySize(StructuralDirection))
      return false;
   for(int event = confirmation; event < first; ++event)
   {
      int extreme = StructuralExtremeIndex[event];
      if(extreme >= patternIndex && extreme <= first)
      {
         direction = StructuralDirection[event];
         if(direction != 0)
            return true;
      }
   }
   return false;
}

bool HasContinuationTrend(const int direction, const int confirmationIndex)
{
   int event = StructuralReleaseOverride >= 1 ? StructuralReleaseOverride : confirmationIndex;
   if(event >= ArraySize(StructuralHighLatest) || event < 1
      || StructuralHighPrevious[event] == EMPTY_VALUE
      || StructuralLowPrevious[event] == EMPTY_VALUE
      || StructuralHighLatest[event] == EMPTY_VALUE
      || StructuralLowLatest[event] == EMPTY_VALUE)
      return false;
   if(direction > 0)
      return StructuralHighLatest[event] > StructuralHighPrevious[event]
             && StructuralLowLatest[event] > StructuralLowPrevious[event];
   return direction < 0 && StructuralHighLatest[event] < StructuralHighPrevious[event]
          && StructuralLowLatest[event] < StructuralLowPrevious[event];
}

bool FindSinglePinBar(const int i, const int rates_total,
                      const double &open[], const double &high[],
                      const double &low[], const double &close[],
                      int &direction, string &patternName)
{
   direction = 0;
   patternName = "";
   double body = CandleBody(i, open, close);
   double range = CandleRange(i, high, low);
   if(range <= 0.0)
      return false;
   double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0.0)
      tick = _Point;
   double ratioBody = EffectiveBody(body);

   double upper = UpperWick(i, open, close, high);
   double lower = LowerWick(i, open, close, low);
   double bodyLow = MathMin(open[i], close[i]);
   double bodyHigh = MathMax(open[i], close[i]);
   double midpoint = (high[i] + low[i]) / 2.0;

   bool lowerWickPin = lower > InpWickBodyRatio * ratioBody
      && bodyLow > midpoint;
   bool upperWickPin = upper > InpWickBodyRatio * ratioBody
      && bodyHigh < midpoint;
   bool dragonflyDoji = body <= tick && upper <= tick && lower > range * 0.5;
   bool gravestoneDoji = body <= tick && lower <= tick && upper > range * 0.5;

   if(!lowerWickPin && !upperWickPin)
      return false;
   CandidatePatternFound = true;
   if(!(lowerWickPin && PassesWickGeometry(lower, upper, range))
      && !(upperWickPin && PassesWickGeometry(upper, lower, range)))
   {
      CandidateRejection = REJECT_GEOMETRY;
      return false;
   }
   lowerWickPin = lowerWickPin && PassesWickGeometry(lower, upper, range);
   upperWickPin = upperWickPin && PassesWickGeometry(upper, lower, range);

   int patternSwingDirection;
   if(!FindPatternSwingDirection(i, 1, rates_total, high, low,
                                 patternSwingDirection))
   {
      CandidateRejection = REJECT_SWING;
      return false;
   }

   direction = patternSwingDirection;
   if(direction > 0)
      patternName = lowerWickPin ? (dragonflyDoji ? "Doji dragon" : "Marteau")
                                 : "Marteau inversé";
   else
      patternName = upperWickPin ? (gravestoneDoji ? "Doji pierre tombale" : "Etoile filante")
                                 : "Pendu";
   return true;
}

bool IsConfirmedPinBar(const int i, const int patternLength,
                       const int direction, string &pinShape,
                       const double &open[], const double &high[],
                       const double &low[], const double &close[])
{
   pinShape = "";
   int first = i + patternLength - 1;
   double fusedOpen = open[first];
   double fusedClose = close[i];
   double fusedHigh, fusedLow;
   PatternExtremes(i, first, high, low, fusedHigh, fusedLow);

   double body = MathAbs(fusedClose - fusedOpen);
   double range = fusedHigh - fusedLow;
   if(range <= 0.0)
      return false;
   double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0.0)
      tick = _Point;
   double ratioBody = EffectiveBody(body);

   double midpoint = (fusedHigh + fusedLow) / 2.0;
   double upper = fusedHigh - MathMax(fusedOpen, fusedClose);
   double lower = MathMin(fusedOpen, fusedClose) - fusedLow;
   bool dragonflyDoji = patternLength == 1 && body <= tick && upper <= tick
                        && lower > range * 0.5;
   bool gravestoneDoji = patternLength == 1 && body <= tick && lower <= tick
                         && upper > range * 0.5;

   bool lowerWickPin = fusedOpen > midpoint && fusedClose > midpoint
      && lower > InpWickBodyRatio * ratioBody;
   bool upperWickPin = fusedOpen < midpoint && fusedClose < midpoint
      && upper > InpWickBodyRatio * ratioBody;
   if((lowerWickPin || upperWickPin)
      && !(lowerWickPin && PassesWickGeometry(lower, upper, range))
      && !(upperWickPin && PassesWickGeometry(upper, lower, range)))
   {
      CandidateRejection = REJECT_GEOMETRY;
      return false;
   }
   lowerWickPin = lowerWickPin && PassesWickGeometry(lower, upper, range);
   upperWickPin = upperWickPin && PassesWickGeometry(upper, lower, range);

   if(direction > 0 && lowerWickPin && lower > range * 0.5)
      pinShape = dragonflyDoji ? "Doji dragon" : "Marteau";
   else if(direction > 0 && upperWickPin && upper > range * 0.5)
      pinShape = "Marteau inversé";
   else if(direction < 0 && upperWickPin && upper > range * 0.5)
      pinShape = gravestoneDoji ? "Doji pierre tombale" : "Etoile filante";
   else if(direction < 0 && lowerWickPin && lower > range * 0.5)
      pinShape = "Pendu";

   return pinShape != "";
}

bool PriceRangesOverlap(const double firstLow, const double firstHigh,
                        const double secondLow, const double secondHigh)
{
   return firstHigh >= secondLow && secondHigh >= firstLow;
}

datetime DelayedZoneConfirmationTime = 0;
datetime DelayedZoneReleaseTime = 0;
datetime DelayedObservationStart = 0;
ChartZone PatternZoneCache1[], PatternZoneCache2[], PatternZoneCache3[];
int PatternZoneCursor1 = 0, PatternZoneCursor2 = 0, PatternZoneCursor3 = 0;
datetime PatternZoneTime1 = 0, PatternZoneTime2 = 0, PatternZoneTime3 = 0;
ChartZone DelayedPatternZoneCache1[], DelayedPatternZoneCache2[], DelayedPatternZoneCache3[];
int DelayedPatternZoneCursor1 = 0, DelayedPatternZoneCursor2 = 0, DelayedPatternZoneCursor3 = 0;
datetime DelayedPatternZoneTime1 = 0, DelayedPatternZoneTime2 = 0, DelayedPatternZoneTime3 = 0;
ChartZone PatternZoneCache4[], PatternZoneCache5[], DelayedPatternZoneCache4[], DelayedPatternZoneCache5[];
int PatternZoneCursor4 = 0, PatternZoneCursor5 = 0, DelayedPatternZoneCursor4 = 0, DelayedPatternZoneCursor5 = 0;
datetime PatternZoneTime4 = 0, PatternZoneTime5 = 0, DelayedPatternZoneTime4 = 0, DelayedPatternZoneTime5 = 0;

void ResetPatternZoneCaches()
{
   ArrayResize(PatternZoneCache1, 0);
   ArrayResize(PatternZoneCache2, 0);
   ArrayResize(PatternZoneCache3, 0);
   ArrayResize(DelayedPatternZoneCache1, 0);
   ArrayResize(DelayedPatternZoneCache2, 0);
   ArrayResize(DelayedPatternZoneCache3, 0);
   ArrayResize(PatternZoneCache4, 0); ArrayResize(PatternZoneCache5, 0);
   ArrayResize(DelayedPatternZoneCache4, 0); ArrayResize(DelayedPatternZoneCache5, 0);
   PatternZoneCursor4 = 0; PatternZoneCursor5 = 0; PatternZoneTime4 = 0; PatternZoneTime5 = 0;
   DelayedPatternZoneCursor4 = 0; DelayedPatternZoneCursor5 = 0;
   DelayedPatternZoneTime4 = 0; DelayedPatternZoneTime5 = 0;
   PatternZoneCursor1 = 0; PatternZoneCursor2 = 0; PatternZoneCursor3 = 0;
   PatternZoneTime1 = 0; PatternZoneTime2 = 0; PatternZoneTime3 = 0;
   DelayedPatternZoneCursor1 = 0; DelayedPatternZoneCursor2 = 0; DelayedPatternZoneCursor3 = 0;
   DelayedPatternZoneTime1 = 0; DelayedPatternZoneTime2 = 0; DelayedPatternZoneTime3 = 0;
}

bool AdvancePatternZoneCache(const datetime snapshotTime, ChartZone &zones[],
                             int &cursor, datetime &lastTime)
{
   if(snapshotTime < lastTime)
   {
      ArrayResize(zones, 0);
      cursor = 0;
   }
   lastTime = snapshotTime;
   while(cursor < ArraySize(ZoneHistoryEvents)
         && ZoneHistoryEvents[cursor].eventTime < snapshotTime)
   {
      if(!ApplyZoneHistoryRecord(ZoneHistoryEvents[cursor], zones))
         return false;
      ++cursor;
   }
   return true;
}

bool PatternZonesAt(const int length, const datetime snapshotTime, ChartZone &result[])
{
   if(ArrayResize(result, 0) != 0)
      return false;
   if(length < 1 || length > 5)
   {
      int cursor = 0;
      datetime lastTime = 0;
      return AdvancePatternZoneCache(snapshotTime, result, cursor, lastTime);
   }
   int count = 0, copied = 0;
   if(DelayedZoneConfirmationTime > 0 && length == 1)
   {
      if(!AdvancePatternZoneCache(snapshotTime, DelayedPatternZoneCache1, DelayedPatternZoneCursor1, DelayedPatternZoneTime1))
         return false;
      count = ArraySize(DelayedPatternZoneCache1);
      if(count > 0) copied = ArrayCopy(result, DelayedPatternZoneCache1);
   }
   else if(DelayedZoneConfirmationTime > 0 && length == 2)
   {
      if(!AdvancePatternZoneCache(snapshotTime, DelayedPatternZoneCache2, DelayedPatternZoneCursor2, DelayedPatternZoneTime2))
         return false;
      count = ArraySize(DelayedPatternZoneCache2);
      if(count > 0) copied = ArrayCopy(result, DelayedPatternZoneCache2);
   }
   else if(DelayedZoneConfirmationTime > 0 && length == 3)
   {
      if(!AdvancePatternZoneCache(snapshotTime, DelayedPatternZoneCache3, DelayedPatternZoneCursor3, DelayedPatternZoneTime3))
         return false;
      count = ArraySize(DelayedPatternZoneCache3);
      if(count > 0) copied = ArrayCopy(result, DelayedPatternZoneCache3);
   }
   else if(DelayedZoneConfirmationTime > 0 && length == 4)
   {
      if(!AdvancePatternZoneCache(snapshotTime, DelayedPatternZoneCache4, DelayedPatternZoneCursor4, DelayedPatternZoneTime4))
         return false;
      count = ArraySize(DelayedPatternZoneCache4);
      if(count > 0) copied = ArrayCopy(result, DelayedPatternZoneCache4);
   }
   else if(DelayedZoneConfirmationTime > 0 && length == 5)
   {
      if(!AdvancePatternZoneCache(snapshotTime, DelayedPatternZoneCache5, DelayedPatternZoneCursor5, DelayedPatternZoneTime5))
         return false;
      count = ArraySize(DelayedPatternZoneCache5);
      if(count > 0) copied = ArrayCopy(result, DelayedPatternZoneCache5);
   }
   else if(length == 1)
   {
      if(!AdvancePatternZoneCache(snapshotTime, PatternZoneCache1, PatternZoneCursor1, PatternZoneTime1))
         return false;
      count = ArraySize(PatternZoneCache1);
      if(count > 0) copied = ArrayCopy(result, PatternZoneCache1);
   }
   else if(length == 2)
   {
      if(!AdvancePatternZoneCache(snapshotTime, PatternZoneCache2, PatternZoneCursor2, PatternZoneTime2))
         return false;
      count = ArraySize(PatternZoneCache2);
      if(count > 0) copied = ArrayCopy(result, PatternZoneCache2);
   }
   else if(length == 3)
   {
      if(!AdvancePatternZoneCache(snapshotTime, PatternZoneCache3, PatternZoneCursor3, PatternZoneTime3))
         return false;
      count = ArraySize(PatternZoneCache3);
      if(count > 0) copied = ArrayCopy(result, PatternZoneCache3);
   }
   else if(length == 4)
   {
      if(!AdvancePatternZoneCache(snapshotTime, PatternZoneCache4, PatternZoneCursor4, PatternZoneTime4))
         return false;
      count = ArraySize(PatternZoneCache4);
      if(count > 0) copied = ArrayCopy(result, PatternZoneCache4);
   }
   else
   {
      if(!AdvancePatternZoneCache(snapshotTime, PatternZoneCache5, PatternZoneCursor5, PatternZoneTime5))
         return false;
      count = ArraySize(PatternZoneCache5);
      if(count > 0) copied = ArrayCopy(result, PatternZoneCache5);
   }
   return copied == count;
}

bool ZoneUnchangedThroughRelease(const ulong zoneId, const datetime patternStart,
                                 const datetime releaseTime)
{
   int first = 0, last = ArraySize(ZoneHistoryEvents);
   while(first < last)
   {
      int middle = first + (last - first) / 2;
      if(ZoneHistoryEvents[middle].eventTime < patternStart)
         first = middle + 1;
      else
         last = middle;
   }
   for(int event = first; event < ArraySize(ZoneHistoryEvents); ++event)
   {
      if(ZoneHistoryEvents[event].eventTime > releaseTime)
         break;
      if(ZoneHistoryEvents[event].kind == ZONE_HISTORY_RESET
         || ZoneHistoryEvents[event].id == zoneId)
         return false;
   }
   return true;
}

bool ZoneMatchesAtConfirmation(const ChartZone &zone, const datetime patternStart,
                               const datetime confirmationTime)
{
   if(ZoneUnchangedThroughRelease(zone.id, patternStart, confirmationTime))
      return true;
   int first = 0, last = ArraySize(ZoneHistoryEvents);
   while(first < last)
   {
      int middle = first + (last - first) / 2;
      if(ZoneHistoryEvents[middle].eventTime <= confirmationTime)
         first = middle + 1;
      else
         last = middle;
   }
   for(int event = first - 1; event >= 0; --event)
   {
      if(ZoneHistoryEvents[event].eventTime < patternStart)
         break;
      if(ZoneHistoryEvents[event].kind == ZONE_HISTORY_RESET)
         return false;
      if(ZoneHistoryEvents[event].id == zone.id)
         return ZoneHistoryEvents[event].kind == ZONE_HISTORY_UPSERT
                && ZoneHistoryEvents[event].direction == zone.direction
                && ZoneHistoryEvents[event].start == zone.start
                && ZoneHistoryEvents[event].end == zone.end
                && ZoneHistoryEvents[event].low == zone.low
                && ZoneHistoryEvents[event].high == zone.high;
   }
   return false;
}

// A5 : le mode de zone directionnel (ZONE_DIRECTIONAL_WICK_OVERLAP) pour une
// inside bar se réfère aux mèches de la bougie FUSIONNÉE (mère + inside) :
// signal haussier -> mèche basse fusionnée, signal baissier -> mèche haute
// fusionnée. Les extrêmes de la bougie fusionnée sont exactement ceux de la
// MÈRE (l'inside est contenue), donc l'exigence se ramène pratiquement au
// recouvrement de la mèche de la mère. Comportement volontairement NON
// modifié (réutilisation sans changement, comme imposé par A5) ;
// inadaptation potentielle listée dans les risques résiduels.
bool IsPatternInAnyZone(const int pinBarIndex, const int patternLength,
                        const int direction,
                        const datetime &time[], const double &open[],
                        const double &high[], const double &low[],
                        const double &close[])
{
   int first = pinBarIndex + patternLength - 1;
   double fusedOpen = open[first];
   double fusedClose = close[pinBarIndex];
   double fusedHigh, fusedLow;
   PatternExtremes(pinBarIndex, first, high, low, fusedHigh, fusedLow);

   double bodyLow = MathMin(fusedOpen, fusedClose);
   double bodyHigh = MathMax(fusedOpen, fusedClose);
   double lowerWickLow = fusedLow;
   double lowerWickHigh = bodyLow;
   double upperWickLow = bodyHigh;
   double upperWickHigh = fusedHigh;
   datetime patternStart = time[first];
   datetime patternEnd = SignalBarEndTime(time[pinBarIndex], pinBarIndex, 1);
   if(DelayedZoneConfirmationTime > 0
      && (DelayedObservationStart <= 0 || patternStart <= DelayedObservationStart))
      return false;
   datetime snapshotTime = DelayedZoneConfirmationTime > 0
                           ? DelayedZoneConfirmationTime : patternStart;

   ChartZone historicalZones[];
   if(!PatternZonesAt(patternLength, snapshotTime, historicalZones))
   {
      ReportDataIssue("historique des zones du pattern");
      return false;
   }
   int zoneCount = ArraySize(historicalZones);
   for(int index = 0; index < zoneCount; ++index)
   {
      if(historicalZones[index].direction != direction)
         continue;
      if(!InpInternalBufferOnly || InpInternalVisualAlerts)
      {
         int live = FindZoneById(LiveChartZones, historicalZones[index].id);
         bool liveMatches = live >= 0
                            && LiveChartZones[live].direction == historicalZones[index].direction
                            && LiveChartZones[live].start == historicalZones[index].start
                            && LiveChartZones[live].end == historicalZones[index].end
                            && LiveChartZones[live].low == historicalZones[index].low
                            && LiveChartZones[live].high == historicalZones[index].high;
         bool confirmationMatches = InpInternalBufferOnly && pinBarIndex >= 2
                                    && ZoneMatchesAtConfirmation(historicalZones[index],
                                                                 patternStart, time[pinBarIndex - 2]);
         if(!InpInternalBufferOnly && !liveMatches)
            continue;
         if(InpInternalBufferOnly && !confirmationMatches
            && !(InpAlertOnZoneChange && pinBarIndex == 2 && liveMatches))
            continue;
      }
      if(DelayedZoneConfirmationTime > 0
         && !ZoneUnchangedThroughRelease(historicalZones[index].id, patternStart,
                                         DelayedZoneReleaseTime))
         continue;
      if(patternEnd < historicalZones[index].start
         || (!InpExtendZonesRight && patternStart > historicalZones[index].end))
         continue;

      double zoneLow = historicalZones[index].low;
      double zoneHigh = historicalZones[index].high;
      bool bodyOverlaps = PriceRangesOverlap(bodyLow, bodyHigh,
                                             zoneLow, zoneHigh);
      bool lowerWickOverlaps = PriceRangesOverlap(lowerWickLow, lowerWickHigh,
                                                  zoneLow, zoneHigh);
      bool upperWickOverlaps = PriceRangesOverlap(upperWickLow, upperWickHigh,
                                                  zoneLow, zoneHigh);
      bool wickOverlaps = lowerWickOverlaps || upperWickOverlaps;
      bool matched = (InpZoneMatchMode == ZONE_DIRECTIONAL_WICK_OVERLAP
                      && (direction > 0 ? lowerWickOverlaps : upperWickOverlaps))
                  || (InpZoneMatchMode == ZONE_BODY_OR_WICK_OVERLAP && (bodyOverlaps || wickOverlaps))
                  || (InpZoneMatchMode == ZONE_BODY_OVERLAP && bodyOverlaps)
                  || (InpZoneMatchMode == ZONE_WICK_OVERLAP && wickOverlaps)
                  || (InpZoneMatchMode == ZONE_BODY_AND_WICK_OVERLAP && bodyOverlaps && wickOverlaps);
      if(matched)
         return true;
   }

   return false;
}

bool IsFollowThroughCandle(const int i, const int direction,
                           const double &open[], const double &high[],
                           const double &low[], const double &close[])
{
   double body = CandleBody(i, open, close);
   double range = CandleRange(i, high, low);
   if(body <= 0.0 || range <= 0.0 || body <= range - body)
      return false;

   if(direction > 0)
      return close[i] > open[i];

   return close[i] < open[i];
}

// A3 : la contrainte de cassure s'applique aux Harami (comportement inchangé)
// ET aux inside bars : close de la confirmation au-delà de l'extrême du
// pattern. Pour une inside bar, les extrêmes du pattern sont ceux de la
// MÈRE. Les autres patterns ne sont concernés que si
// InpRequireCloseBeyondPattern = true (C4, inchangé).
bool IsHaramiConfirmationBreakout(const int confirmationIndex,
                                  const int patternIndex,
                                  const int patternLength,
                                  const int direction,
                                  const string patternName,
                                  const double &high[], const double &low[],
                                  const double &close[])
{
   bool requireBreakout = InpRequireCloseBeyondPattern; // C4
   // A3 : Harami et inside bar exigent TOUJOURS la cassure.
   if(StringFind(patternName, "Harami") == 0 || IsInsideBarName(patternName)
      || IsContinuationName(patternName))
      requireBreakout = true;

   if(!requireBreakout)
      return true;

   int patternEnd = patternIndex + patternLength - 1;
   double patternHigh, patternLow;
   PatternExtremes(patternIndex, patternEnd, high, low, patternHigh, patternLow);

   if(direction > 0)
      return close[confirmationIndex] > patternHigh;
   return close[confirmationIndex] < patternLow;
}

// C10 : lecture d'un buffer d'indicateur avec remontée d'erreur explicite.
// Source : « CopyBuffer - Timeseries and Indicators Access - MQL5 Reference »
// (https://www.mql5.com/en/docs/series/copybuffer, consultée le 2026-11-12) :
// « Returns the copied data count or -1 in case of an error » et, pour un
// indicateur, « if requested timeseries are not yet built [...] the function
// will immediately return -1 ». Toute lecture courte est donc un échec.
//
// P4 : trois états. BarsCalculated(handle) < 0 ou < ratesTotal -> PENDING.
// Source : « BarsCalculated - Timeseries and Indicators Access - MQL5
// Reference » (https://www.mql5.com/en/docs/series/barscalculated, consultée
// le 2026-11-12) : « Returns the amount of calculated data in the indicator
// buffer or -1 in the case of error (data not calculated yet) ». Série
// intégralement calculée mais valeur vide (ou non strictement positive quand
// requirePositive) -> UNAVAILABLE : rejet sans relance ni trace.
//
// Limite assumée : la page « iATR - Technical Indicators - MQL5 Reference »
// (https://www.mql5.com/en/docs/indicators/iatr, consultée le 2026-11-12) ne
// documente NI le nombre de valeurs valides NI l'absence de valeur sur les
// ma_period premières barres ; point NON VÉRIFIÉ dans la doc officielle.
ENUM_INDICATOR_READ ReadIndicatorBuffer(const int handle, const int barIndex,
                                        const int ratesTotal, double &value,
                                        const string context,
                                        const bool requirePositive, const int confirmationIndex = 0)
{
   value = EMPTY_VALUE;
   if(handle == INVALID_HANDLE)
   {
      ReportDataIssue(context + " : handle invalide");
      return INDICATOR_READ_PENDING;
   }

   int calculated = BarsCalculated(handle);
   if(calculated <= 0)
   {
      ReportDataIssue(context + " : indicateur pas encore calculé");
      return INDICATOR_READ_PENDING;
   }

   double buffer[1];
   if(CopyBuffer(handle, 0, barIndex, 1, buffer) != 1)
   {
      ReportSignalReadFailure(context, confirmationIndex);
      return INDICATOR_READ_PENDING;
   }

   if(buffer[0] == EMPTY_VALUE || !MathIsValidNumber(buffer[0])
      || (requirePositive && buffer[0] <= 0.0))
   {
      if(confirmationIndex > 1)
         ReportSignalReadFailure(context, confirmationIndex);
      return INDICATOR_READ_UNAVAILABLE;
   }

   value = buffer[0];
   return INDICATOR_READ_OK;
}

// C13 : stop calculé AVANT le tracé de la flèche (exigence C3).
bool CalculateStopPrice(const int confirmationIndex, const int pinBarIndex, const int patternLength,
                        const int direction, const int ratesTotal,
                        const double &high[],
                        const double &low[], double &stopPrice, double &spreadPrice)
{
   spreadPrice = 0.0;
   if(direction < 0)
   {
      int spread[1];
      ResetLastError();
      if(CopySpread(_Symbol, _Period, confirmationIndex, 1, spread) != 1 || spread[0] < 0)
      {
         ReportSignalReadFailure("spread historique de confirmation", confirmationIndex);
         return false;
      }
      spreadPrice = spread[0] * _Point;
   }
   int first = pinBarIndex + patternLength - 1;
   double patternHigh, patternLow;
   PatternExtremes(pinBarIndex, first, high, low, patternHigh, patternLow);

   double buffer = InpStopBufferPoints * _Point;
   if(InpStopBufferMode == STOP_BUFFER_ATR)
   {
      double atrValue;
      // P4 : un ATR structurellement absent rend le stop incalculable mais
      // ne déclenche plus de relance.
      if(ReadIndicatorBuffer(AtrHandle, pinBarIndex, ratesTotal, atrValue,
                             "ATR stop", true, confirmationIndex) != INDICATOR_READ_OK)
         return false;
      buffer = atrValue * InpAtrMultiplier;
   }

   stopPrice = direction > 0 ? patternLow - buffer : patternHigh + buffer + spreadPrice;
   return true;
}

// C6 : filtre de taille. InpMinRangeAtr = 0 désactive le filtre.
// A7 : pour une inside bar, le range du pattern étant celui de la mère (les
// extrêmes fusionnés sont ceux de la mère), le filtre s'applique de fait au
// range de la mère, sans code dédié.
bool PassesMinRangeFilter(const int patternIndex, const int patternLength,
                          const int ratesTotal, const int confirmationIndex,
                          const double &high[], const double &low[],
                          ENUM_REJECTION_REASON &rejection)
{
   rejection = REJECT_NONE;
   if(InpMinRangeAtr <= 0.0)
      return true;

   double atrValue;
   if(ReadIndicatorBuffer(AtrHandle, patternIndex, ratesTotal, atrValue,
                          "ATR filtre range", true, confirmationIndex) != INDICATOR_READ_OK)
   {
      rejection = REJECT_DATA;
      return false;
   }

   double patternHigh, patternLow;
   PatternExtremes(patternIndex, patternIndex + patternLength - 1, high, low,
                   patternHigh, patternLow);
   if((patternHigh - patternLow) < InpMinRangeAtr * atrValue)
   {
      rejection = REJECT_RANGE;
      return false;
   }
   return true;
}

double ContextTargetPrice(const double entry, const double stop, const int direction,
                          const double &levels[], const int number)
{
   if(!MathIsValidNumber(entry) || !MathIsValidNumber(stop)
      || entry == EMPTY_VALUE || stop == EMPTY_VALUE
      || (direction != 1 && direction != -1) || direction * (entry - stop) <= 0.0
      || number < 1 || number > 2)
      return EMPTY_VALUE;

   double minimumDistance = 2.0 * MathAbs(entry - stop);
   double firstTarget = EMPTY_VALUE;
   double selectedTarget = EMPTY_VALUE;
   for(int targetNumber = 1; targetNumber <= number; ++targetNumber)
   {
      double nearestDistance = 1.0e100;
      selectedTarget = EMPTY_VALUE;
      for(int i = 0; i < ArraySize(levels); ++i)
      {
         double level = levels[i];
         if(level == EMPTY_VALUE || !MathIsValidNumber(level))
            continue;
         double distance = direction * (level - entry);
         if(distance + _Point * 1.0e-6 < minimumDistance)
            continue;
         if(targetNumber == 2 && MathAbs(level - firstTarget) <= _Point * 0.5)
            continue;
         if(distance < nearestDistance)
         {
            nearestDistance = distance;
            selectedTarget = level;
         }
      }
      if(selectedTarget == EMPTY_VALUE)
      {
         if(targetNumber != 1 || number != 1)
            return EMPTY_VALUE;
         double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
         if(!MathIsValidNumber(tickSize) || tickSize <= 0.0)
         {
            ReportContextIssue("taille du tick pour TP");
            return EMPTY_VALUE;
         }
         double rawTarget = entry + direction * minimumDistance;
         double ticks = direction > 0 ? MathCeil(rawTarget / tickSize)
                                      : MathFloor(rawTarget / tickSize);
         return NormalizeDouble(ticks * tickSize, _Digits);
      }
      if(targetNumber == 1)
         firstTarget = selectedTarget;
   }
   return selectedTarget;
}

bool ContextTargetsAtSignal(const double entry, const double stop, const int direction,
                            const datetime confirmationCloseTime, const int confirmationIndex,
                            double &tp1, double &tp2)
{
   tp1 = EMPTY_VALUE;
   tp2 = EMPTY_VALUE;
   if(!MathIsValidNumber(entry) || direction == 0)
      return false;

   double levels[6];
   ArrayInitialize(levels, EMPTY_VALUE);
   int levelCount = 0;
   bool levelsComplete = true;
   ENUM_TIMEFRAMES periods[3] = {PERIOD_D1, PERIOD_W1, PERIOD_MN1};
   string periodNames[3] = {"D1", "W1", "MN"};
   for(int i = 0; i < ArraySize(periods); ++i)
   {
      ResetLastError();
      int shift = iBarShift(_Symbol, periods[i], confirmationCloseTime, false);
      if(shift < 0)
      {
         if(confirmationIndex <= 1) ReportContextIssue("Open/clôture précédente " + periodNames[i]);
         levelsComplete = false;
         continue;
      }

      MqlRates currentPeriod[1];
      MqlRates previousPeriod[1];
      ResetLastError();
      if(CopyRates(_Symbol, periods[i], shift, 1, currentPeriod) == 1)
         levels[levelCount++] = currentPeriod[0].open;
      else
      {
         if(confirmationIndex <= 1) ReportContextIssue("Open " + periodNames[i]);
         levelsComplete = false;
      }

      ResetLastError();
      if(CopyRates(_Symbol, periods[i], shift + 1, 1, previousPeriod) == 1)
         levels[levelCount++] = previousPeriod[0].close;
      else
      {
         if(confirmationIndex <= 1) ReportContextIssue("clôture précédente " + periodNames[i]);
         levelsComplete = false;
      }
   }

   if(!levelsComplete)
      return false;
   tp1 = ContextTargetPrice(entry, stop, direction, levels, 1);
   tp2 = ContextTargetPrice(entry, stop, direction, levels, 2);
   return true;
}



// P1 : applyStopCheck pilote le seul contrôle C3. Entrées : true. Sortie :
// false, comme dans l'original. Le stop reste calculé dans les deux cas.
// Les continuations nommées ont leur propre géométrie, sans pin fusionnée.
bool IsConfirmedSignalCandidate(const int confirmationIndex,
                             const int ratesTotal,
                             const datetime &time[], const double &open[],
                             const double &high[], const double &low[],
                             const double &close[], const bool requireZone,
                             const bool applyStopCheck,
                             const int patternIndex, const int patternLength,
                             const int direction, const string &patternName,
                             string &pinShape, double &stopPrice)
{
   stopPrice = EMPTY_VALUE;
   pinShape = "";

   bool continuation = IsContinuationName(patternName);
   if(continuation && (!applyStopCheck || !HasContinuationTrend(direction, confirmationIndex)))
   {
      CandidateRejection = REJECT_SWING;
      return false;
   }
   if(!continuation && !IsConfirmedPinBar(patternIndex, patternLength, direction,
                         pinShape, open, high, low, close))
   {
      CandidateRejection = REJECT_GEOMETRY;
      return false;
   }

   // C6 : filtre de taille (désactivé par défaut).
   ENUM_REJECTION_REASON rangeRejection;
   if(!PassesMinRangeFilter(patternIndex, patternLength, ratesTotal, confirmationIndex, high, low,
                            rangeRejection))
   {
      CandidateRejection = rangeRejection;
      return false;
   }

   if(!IsFollowThroughCandle(confirmationIndex, direction, open, high, low, close)
      || !IsHaramiConfirmationBreakout(confirmationIndex, patternIndex,
                                       patternLength, direction, patternName,
                                       high, low, close))
   {
      CandidateRejection = REJECT_CONFIRMATION;
      return false;
   }
   if(requireZone
      && !IsPatternInAnyZone(patternIndex, patternLength, direction, time,
                             open, high, low, close))
   {
      CandidateRejection = REJECT_ZONE;
      return false;
   }

   // C3 : le stop est calculé ici, avant le tracé de la flèche. P1 : le
   // calcul a lieu même quand applyStopCheck est faux (panneau, RISQUE).
   double spreadPrice;
   if(!CalculateStopPrice(confirmationIndex, patternIndex, patternLength, direction, ratesTotal,
                          high, low, stopPrice, spreadPrice))
   {
      stopPrice = EMPTY_VALUE;
      if(!applyStopCheck)
         return true;
      CandidateRejection = REJECT_DATA;
      return false;
   }

   // C3 : contact strict compte comme invalidation. P1 : ENTRÉES uniquement.
   if(applyStopCheck && InpRejectIfStopTouched)
   {
      if(direction > 0 && low[confirmationIndex] <= stopPrice)
      {
         CandidateRejection = REJECT_STOP;
         return false;
      }
      if(direction < 0 && high[confirmationIndex] + spreadPrice >= stopPrice)
      {
         CandidateRejection = REJECT_STOP;
         return false;
      }
   }

   if(applyStopCheck && !SwEntryForceTrend(direction, confirmationIndex))
      return false;

   return true;
}

// P1 : true -> ENTRÉE (C3 appliqué) ; false -> SORTIE (C3 non appliqué).
// Les inside bars sont recherchées uniquement en entrée.
// F1 (CORRECTIF MAJEUR) : pour un pattern inside bar, la direction retournée
// par FindPattern vaut 0 (contrat documenté). Elle est affectée ICI, à partir
// du swing résolu, AVANT la comparaison et AVANT tout usage de direction
// (zone, cassure, follow-through, stop). Sans cela, la comparaison
// patternSwingDirection != direction était vraie systématiquement (le swing
// vaut toujours +1 ou -1 quand il est résolu) et l'inside bar ne produisait
// JAMAIS de signal.
bool FindConfirmedSignal(const int confirmationIndex, const int rates_total,
                         const datetime &time[], const double &open[],
                         const double &high[], const double &low[],
                         const double &close[], const bool requireZone,
                         const bool applyStopCheck,
                         const bool allowInsideBar,
                         int &direction, int &signalPatternIndex,
                         int &patternLength, string &patternName,
                         double &stopPrice)
{
   stopPrice = EMPTY_VALUE;
   if(confirmationIndex < 1)
      return false;

   int patternIndex = confirmationIndex + 1;
   if(patternIndex >= rates_total)
      return false;

   if(FindSinglePinBar(patternIndex, rates_total, open, high, low, close,
                       direction, patternName))
   {
      patternLength = 1;
      string pinShape;
      if(IsConfirmedSignalCandidate(confirmationIndex, rates_total, time,
                                    open, high, low, close, requireZone,
                                    applyStopCheck, patternIndex, patternLength,
                                    direction, patternName, pinShape, stopPrice))
      {
         if(StringFind(patternName, "Doji ") != 0)
            patternName = pinShape;
         signalPatternIndex = patternIndex;
         return true;
      }
   }

   // Exclure aussi les chevauchements avec d'autres patterns en sortie,
   // indépendamment du filtre de taille des inside bars en entrée.
   if(!allowInsideBar && patternIndex + 1 < rates_total
      && high[patternIndex] < high[patternIndex + 1]
      && low[patternIndex] > low[patternIndex + 1])
      return false;

   bool mergedPattern = FindPattern(patternIndex, rates_total, open, high, low,
                                    close, allowInsideBar,
                                    direction, patternLength, patternName);
   bool mergedInsideBar = mergedPattern && IsInsideBarName(patternName);
   if(mergedPattern)
   {
      CandidatePatternFound = true;
      bool mergedAccepted = true;
      int patternSwingDirection;
      if(!FindPatternSwingDirection(patternIndex, patternLength, rates_total,
                                    high, low, patternSwingDirection))
      {
         mergedAccepted = false;
         CandidateRejection = REJECT_SWING;
      }
      else
      {
         // F1 : l'inside bar porte direction = 0 en sortie de FindPattern
         // (contrat documenté). Dès que le swing est résolu, la direction
         // du signal devient celle du swing — avant la comparaison et avant
         // tout usage de direction. Les autres patterns conservent
         // exactement leur comportement (direction != 0 inchangée).
         if(direction == 0 && IsInsideBarName(patternName))
            direction = patternSwingDirection;

         if(patternSwingDirection != direction)
         {
            mergedAccepted = false;
            CandidateRejection = REJECT_SWING;
         }
      }

      string fusedShape = "";
      if(mergedAccepted
         && !IsConfirmedSignalCandidate(confirmationIndex, rates_total, time,
                                        open, high, low, close, requireZone,
                                        applyStopCheck, patternIndex,
                                        patternLength, direction, patternName,
                                        fusedShape, stopPrice))
      {
         mergedAccepted = false;
      }

      if(mergedAccepted)
      {
         if(fusedShape != "")
            patternName += " - " + fusedShape;
         signalPatternIndex = patternIndex;
         return true;
      }

      direction = 0;
      patternLength = 0;
      patternName = "";
      stopPrice = EMPTY_VALUE;
   }

   // Step 3: when neither a single-candle nor a named two-candle reversal
   // passed validation, test the two-candle fusion, including inside bars.
   if(applyStopCheck && !mergedInsideBar && patternIndex + 1 < rates_total)
   {
      int fusionDirection;
      if(FindPatternSwingDirection(patternIndex, 2, rates_total, high, low,
                                   fusionDirection))
      {
         direction = fusionDirection;
         patternLength = 2;
         patternName = "Fusion sans pattern";
         string unclassifiedShape;
         if(IsConfirmedSignalCandidate(confirmationIndex, rates_total, time,
                                       open, high, low, close, requireZone,
                                       applyStopCheck, patternIndex, patternLength,
                                       direction, patternName, unclassifiedShape, stopPrice))
         {
            CandidatePatternFound = true;
            patternName += " - " + unclassifiedShape;
            signalPatternIndex = patternIndex;
            return true;
         }
         direction = 0;
         patternLength = 0;
         patternName = "";
         stopPrice = EMPTY_VALUE;
      }
   }

   bool threePattern = applyStopCheck
                       && FindThreeContinuation(patternIndex, rates_total, open, close,
                                                direction, patternName);
   if(threePattern)
   {
      CandidatePatternFound = true;
      patternLength = 3;
      int threeSwingDirection;
      string unusedShape;
      bool threeSwing = FindPatternSwingDirection(patternIndex, patternLength,
                                                 rates_total, high, low, threeSwingDirection)
                        && threeSwingDirection == direction;
      if(!threeSwing)
         CandidateRejection = REJECT_SWING;
      if(threeSwing && IsConfirmedSignalCandidate(confirmationIndex, rates_total, time,
                                       open, high, low, close, requireZone,
                                       applyStopCheck, patternIndex, patternLength,
                                       direction, patternName, unusedShape, stopPrice))
      {
         signalPatternIndex = patternIndex;
         return true;
      }
      direction = 0;
      patternLength = 0;
      patternName = "";
      stopPrice = EMPTY_VALUE;
   }

   bool otherPattern = applyStopCheck
                       && FindOtherContinuation(patternIndex, rates_total, open, high, low, close,
                                                direction, patternLength, patternName);
   if(otherPattern)
   {
      CandidatePatternFound = true;
      int continuationSwing;
      string unusedShape;
      bool continuationSwingMatches = FindPatternSwingDirection(patternIndex, patternLength, rates_total,
                                                                 high, low, continuationSwing)
                                      && continuationSwing == direction;
      if(!continuationSwingMatches)
         CandidateRejection = REJECT_SWING;
      if(continuationSwingMatches
         && IsConfirmedSignalCandidate(confirmationIndex, rates_total, time, open, high, low, close,
                                       requireZone, applyStopCheck, patternIndex, patternLength,
                                       direction, patternName, unusedShape, stopPrice))
      {
         signalPatternIndex = patternIndex;
         return true;
      }
      direction = 0;
      patternLength = 0;
      patternName = "";
      stopPrice = EMPTY_VALUE;
   }

   return false;
}

// Informational only: validate the original pattern and its immediate
// follow-through, while resolving its swing at the actual later event.
bool FindDelayedStructuralSignal(const int releaseIndex, const int rates_total,
                                const datetime &time[], const double &open[],
                                const double &high[], const double &low[],
                                const double &close[], int &direction,
                                int &patternIndex, int &patternLength,
                                string &patternName)
{
   int extreme = StructuralExtremeIndex[releaseIndex];
   int side = StructuralDirection[releaseIndex];
   if(side == 0 || extreme < 2)
      return false;
   for(int candidate = extreme; candidate >= extreme - 4; --candidate)
   {
      int confirmation = candidate - 1;
      if(confirmation <= releaseIndex || confirmation < 1)
         continue;
      int savedDirection = StructuralDirection[confirmation];
      int savedExtreme = StructuralExtremeIndex[confirmation];
      StructuralDirection[confirmation] = side;
      StructuralExtremeIndex[confirmation] = extreme;
      datetime savedZoneConfirmation = DelayedZoneConfirmationTime;
      datetime savedZoneRelease = DelayedZoneReleaseTime;
      int savedReleaseOverride = StructuralReleaseOverride;
      StructuralReleaseOverride = releaseIndex;
      DelayedZoneConfirmationTime = time[confirmation - 1];
      DelayedZoneReleaseTime = time[releaseIndex - 1];
      double unusedStop;
      bool found = FindConfirmedSignal(confirmation, rates_total, time, open,
                                       high, low, close, true, true, true,
                                       direction, patternIndex, patternLength,
                                       patternName, unusedStop);
      DelayedZoneConfirmationTime = savedZoneConfirmation;
      DelayedZoneReleaseTime = savedZoneRelease;
      StructuralReleaseOverride = savedReleaseOverride;
      StructuralDirection[confirmation] = savedDirection;
      StructuralExtremeIndex[confirmation] = savedExtreme;
      if(found)
         return true;
   }
   return false;
}

datetime LatestDelayedRelease = 0;
datetime LatestDelayedPattern = 0;
datetime LatestDelayedExtremeTime = 0;
double LatestDelayedPrice = 0.0;
int LatestDelayedDirection = 0;
string LatestDelayedName = "";

void UpdateDelayedStructuralMarker()
{
   string name = "SilentWolfDelayedStructureForex";
   if(LatestDelayedRelease <= 0 || LatestDelayedExtremeTime <= 0 || LatestDelayedDirection == 0)
   {
      if(ObjectFind(0, name) >= 0 && !ObjectDelete(0, name))
      {
         Print("SilentWolf : suppression du marqueur tardif impossible : ", GetLastError());
         SignalsDirty = true;
      }
      return;
   }
   if(ObjectFind(0, name) < 0
      && !ObjectCreate(0, name, OBJ_ARROW, 0, LatestDelayedExtremeTime, LatestDelayedPrice))
   {
      Print("SilentWolf : création du marqueur tardif impossible : ", GetLastError());
      SignalsDirty = true;
      return;
   }
   bool ok = true;
   if(!ObjectMove(0, name, 0, LatestDelayedExtremeTime, LatestDelayedPrice))
   {
      Print("SilentWolf : déplacement du marqueur tardif impossible : ", GetLastError());
      ok = false;
   }
   if(!ObjectSetInteger(0, name, OBJPROP_ARROWCODE, LatestDelayedDirection > 0 ? 233 : 234))
   {
      Print("SilentWolf : code du marqueur tardif impossible à définir : ", GetLastError());
      ok = false;
   }
   if(!ObjectSetInteger(0, name, OBJPROP_COLOR, clrDodgerBlue))
   {
      Print("SilentWolf : couleur du marqueur tardif impossible à définir : ", GetLastError());
      ok = false;
   }
   if(!ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false))
   {
      Print("SilentWolf : sélection du marqueur tardif impossible à définir : ", GetLastError());
      ok = false;
   }
   if(!ObjectSetInteger(0, name, OBJPROP_HIDDEN, true))
   {
      Print("SilentWolf : visibilité du marqueur tardif impossible à définir : ", GetLastError());
      ok = false;
   }
   if(!ObjectSetString(0, name, OBJPROP_TOOLTIP,
                   "Structure tardive : " + LatestDelayedName
                   + " ; pattern " + TimeToString(LatestDelayedPattern)
                   + " ; confirmation " + TimeToString(LatestDelayedRelease)
                   + " ; information seulement, aucune entrée automatique"))
   {
      Print("SilentWolf : infobulle du marqueur tardif impossible à définir : ", GetLastError());
      ok = false;
   }
   if(!ok)
   {
      if(!ObjectDelete(0, name))
         Print("SilentWolf : suppression du marqueur tardif invalide impossible : ", GetLastError());
      SignalsDirty = true;
   }
}



double SignalEntryPrice(const int confirmationIndex, const double &open[],
                        const double &high[], const double &low[],
                        const double &close[])
{
   double range = high[confirmationIndex] - low[confirmationIndex];
   double body = MathAbs(close[confirmationIndex] - open[confirmationIndex]);
   if(range > 0.0 && body >= range * 0.80)
      return low[confirmationIndex] + range * 0.50;
   return close[confirmationIndex];
}

double EstimateLoss(const double entryPrice, const double stopPrice,
                    const int direction)
{
   double minimumVolume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double tickSize = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tickValue <= 0.0)
      tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);

   if(minimumVolume <= 0.0 || tickSize <= 0.0 || tickValue <= 0.0)
      return EMPTY_VALUE;
   if((direction > 0 && stopPrice >= entryPrice)
      || (direction < 0 && stopPrice <= entryPrice))
      return EMPTY_VALUE;

   double distance = MathAbs(entryPrice - stopPrice);
   // C12 : SYMBOL_SPREAD est un int exprimé en points, converti en prix par
   // _Point. Source : « Symbol Properties - Environment State - MQL5
   // Reference » (https://www.mql5.com/en/docs/constants/environment_state/
   // marketinfoconstants, consultée le 2026-11-12), ligne SYMBOL_SPREAD :
   // « Spread value in points », type int. Désactivé par défaut.
   if(InpIncludeSpreadInRisk)
   {
      long spreadPoints = SymbolInfoInteger(_Symbol, SYMBOL_SPREAD);
      if(spreadPoints > 0)
         distance += (double)spreadPoints * _Point;
   }

   return distance / tickSize * tickValue * minimumVolume;
}

const int TableMaxSections = 2;            // P6 : bornes de nettoyage
const int TableMaxColumns  = 2;            // P6 : bornes de nettoyage

int TableSectionCount()
{
   return 1;
}

int TableColumnCount(const int section)
{
   return section >= 0 && section < TableSectionCount() ? TableMaxColumns : 0;
}

// Nombre de lignes affichées par section, en-tête inclus.
int TableSectionRowCount()
{
   int visibleFields = FieldCount;
   if(InpAutoCompactTable)
   {
      long height = ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
      if(height > 0)
      {
         int available = (int)height - TableTitleBarHeight - TableBottomMargin
                         - 24 - TableHeaderRowHeight;
         int dataRows = (int)MathMax(0, MathMin(visibleFields, available / TableRowHeight));
         return 1 + dataRows;
      }
   }
   return visibleFields + 1;
}

int TableFieldForRow(const int row)
{
   if(row == 4) return 10;
   if(row == 5) return 13;
   if(row == 12) return 14;
   if(row >= 10 && row <= 11) return row - 2;
   return row >= 6 && row <= 9 ? row - 3 : row - 1;
}

int TableColumnWidth(const int section, const int column)
{
   if(section < 0 || section >= 2 || column < 0 || column >= 2)
      return 0;
   return column == 0 ? TableLabelColumnWidth : TableValueColumnWidth;
}

int TableGroupWidth(const int section)
{
   int width = 0;
   for(int column = 0; column < TableColumnCount(section); ++column)
      width += TableColumnWidth(section, column);
   return width;
}

int TableTotalWidth()
{
   int width = 0;
   for(int section = 0; section < TableSectionCount(); ++section)
      width = (int)MathMax(width, TableGroupWidth(section));
   return width + 16;
}

// F3 : hauteur du CONTENU d'une section (sans la marge basse, comptée une
// seule fois, au niveau du panneau, dans TableTotalHeight).
// TableSectionRowCount() inclut déjà la ligne d'en-tête : elle n'est
// ajoutée qu'une fois via TableHeaderRowHeight, puis (lignes - 1) x
// TableRowHeight pour les lignes de données.
int TableSectionHeight()
{
   return TableHeaderRowHeight + (TableSectionRowCount() - 1) * TableRowHeight;
}

// F3 : hauteur totale = bandeau de titre + sections (contenu) + intercalaires
// + UNE marge basse sous la dernière ligne. Formule explicite :
//   TableTitleBarHeight + N x TableSectionHeight() + (N-1) x TableSectionGap
//   + TableBottomMargin
// La hauteur des sections suit le nombre réel de lignes du panneau.
int TableTotalHeight()
{
   return TableTitleBarHeight + TableSectionCount() * TableSectionHeight()
          + (TableSectionCount() - 1) * TableSectionGap + TableBottomMargin;
}

int TableColumnLeftEdge(const int section, const int column)
{
   int edge = TableX + 8;
   for(int index = 0; index < column; ++index)
      edge += TableColumnWidth(section, index);
   return edge;
}

// F3 : cohérent avec la formule de section : l'en-tête occupe
// TableHeaderRowHeight puis chaque ligne de données TableRowHeight.
int TableRowTop(const int section, const int row)
{
   int top = TableY + TableTitleBarHeight
             + section * (TableSectionHeight() + TableSectionGap);
   if(row == 0)
      return top;
   return top + TableHeaderRowHeight + (row - 1) * TableRowHeight;
}

// B6 : libellé d'une ligne. « HEURE » devient « CONFIRMATION » (O5).
// Les lignes RISQUE portent la mention « (spread incl.) » quand
// InpIncludeSpreadInRisk est actif (O6/B6).
string TableLabelCellText(const int field)
{
   if(field == 0) return "CONFIRMATION";
   if(field == 1) return "SETUP";
   if(field == 2) return "SENS";
   if(field == 3) return "ENTREE";
   if(field == 4) return "STOP";
   if(field == 5) return InpIncludeSpreadInRisk ? "RISQUE MIN (spread)" : "RISQUE MIN";
   if(field == 6) return "TP";
   if(field == 8) return "RSI " + SwTimeframeName();
   if(field == 9) return "DIVERGENCE RSI";
   if(field == 10) return "TENDANCE EMA";
   if(field == 13) return "LECTURE ELDER RAY";
   if(field == 14) return "LECTURE FI (MT5)";
   return "";
}

const string AutoLiquidityPrefix = "SilentWolfAutoLiquidityForex_";

double AdaptiveArrowOffset(const double candleRange)
{
   double tick = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   if(tick <= 0.0)
      tick = _Point;
   return MathMax(tick, MathMax(0.0, candleRange) * InpArrowOffsetRangeRatio);
}

void UpdatePatternArrow(const int signal, const int length, const int direction, const int rates_total,
                        const datetime &time[], const double &high[], const double &low[])
{
   string name = "SilentWolfPatternArrowForex";
   if(signal < 1 || length < 1 || signal + length >= rates_total || direction == 0)
   {
      ObjectDelete(0, name);
      return;
   }
   int extremum = signal + 1;
   int last = signal + length;
   for(int i = extremum + 1; i <= last; ++i)
      if(direction > 0 ? low[i] < low[extremum] : high[i] > high[extremum])
         extremum = i;
   double offset = AdaptiveArrowOffset(high[extremum] - low[extremum]);
   double price = direction > 0 ? low[extremum] - offset
                                : high[extremum] + offset;
   if(ObjectFind(0, name) < 0 && !ObjectCreate(0, name, OBJ_ARROW, 0, time[extremum], price))
   {
      Print("SilentWolf : impossible de créer la flèche du pattern : ", GetLastError());
      return;
   }
   bool ok = ObjectMove(0, name, 0, time[extremum], price);
   ok = ObjectSetInteger(0, name, OBJPROP_ARROWCODE, direction > 0 ? 233 : 234) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_COLOR, direction > 0 ? clrLimeGreen : clrTomato) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_HIDDEN, true) && ok;
   if(!ok)
      Print("SilentWolf : impossible d'actualiser la flèche du pattern : ", GetLastError());
}

// A2 : nom court pour le panneau.
string ShortPatternName(const string signalName)
{
   string shortName = signalName;
   if(StringFind(signalName, "Harami Cross") == 0)
      shortName = "Harami Cross";
   else if(StringFind(signalName, "Englobante") == 0)
      shortName = "Englobante";
   else if(StringFind(signalName, "Harami") == 0)
      shortName = "Harami";
   else if(StringFind(signalName, "Penetrante") == 0)
      shortName = "Pénétrante";
   else if(StringFind(signalName, "Nuage noir") == 0)
      shortName = "Nuage noir";
   else if(StringFind(signalName, "Inside bar") == 0)
      shortName = "Inside bar";
   else if(StringFind(signalName, "Fusion sans pattern") == 0)
      shortName = "Fusion libre";
   else if(StringFind(signalName, "Marteau inverse") == 0)
      shortName = "M. inverse";

   int separator = StringFind(signalName, " - ");
   if(separator >= 0)
      shortName += " / " + StringSubstr(signalName, separator + 3);
   StringReplace(shortName, "Etoile", "Étoile");
   return shortName;
}

// A2/A7 : libellé complet du signal dans les alertes et le panneau.
// « Inside bar » porte une direction, exprimée ici ; les autres patterns
// portent déjà leur sens.
string SignalDisplayName(const string patternName, const int direction)
{
   string label = patternName;
   if(IsInsideBarName(patternName))
      label = (direction > 0 ? "Inside bar haussier" : "Inside bar baissier")
              + StringSubstr(patternName, StringLen("Inside bar"));
   StringReplace(label, "haussiere", "haussière");
   StringReplace(label, "baissiere", "baissière");
   StringReplace(label, "Penetrante", "Pénétrante");
   StringReplace(label, "Etoile", "Étoile");
   return label;
}

// C12 : affichage d'un prix de stop ("n/d" si non calculable).
string PriceText(const double price)
{
   if(price == EMPTY_VALUE)
      return "n/d";
   return DoubleToString(price, _Digits);
}

string RiskText(const double risk)
{
   if(risk == EMPTY_VALUE)
      return "n/d";

   string currency = AccountInfoString(ACCOUNT_CURRENCY);
   string text = DoubleToString(risk, 2);
   return currency == "" ? text : text + " " + currency;
}

string TakeProfitText(const int number)
{
   double target = number == 1 ? LatestTakeProfit1 : LatestTakeProfit2;
   if((number != 1 && number != 2) || target == EMPTY_VALUE
      || !MathIsValidNumber(target) || LatestStopPrice == EMPTY_VALUE
      || !MathIsValidNumber(LatestStopPrice)
      || LatestSignalDirection * (LatestEntry1Price - LatestStopPrice) <= 0
      || LatestSignalDirection * (target - LatestEntry1Price) <= 0)
      return "n/d";
   return DoubleToString(target, _Digits);
}

string FinalTakeProfitText()
{
   string target = TakeProfitText(2);
   return target == "n/d" ? TakeProfitText(1) : target;
}

// Suivi théorique : les OHLC ne permettent pas de déterminer l'ordre intrabar.
string SignalStatus(const int signalIndex, const int direction, const double entry,
                    const double stop, const double tp1, const double tp2,
                    const double &high[], const double &low[])
{
   if(signalIndex < 1) return "--";
   if(stop == EMPTY_VALUE || !MathIsValidNumber(stop)
      || !MathIsValidNumber(entry) || direction * (entry - stop) <= 0.0)
      return "n/d (STOP)";
   // Bid OHLC and candle spread cannot reconstruct the intrabar Ask path.
   if(direction < 0) return "n/d (ASK)";
   bool hasTp1 = tp1 != EMPTY_VALUE && MathIsValidNumber(tp1)
                 && direction * (tp1 - entry) > 0.0;
   bool hasTp2 = tp2 != EMPTY_VALUE && MathIsValidNumber(tp2)
                 && direction * (tp2 - entry) > 0.0;
   int maxSignalAgeBars = EffectiveMaxSignalAgeBars();
   bool tp1Reached = false;
   for(int bar = signalIndex - 1; bar >= 0; --bar)
   {
      int age = signalIndex - bar - (bar == 0 ? 1 : 0);
      if(maxSignalAgeBars > 0 && age > maxSignalAgeBars)
         return tp1Reached ? "TP1 ATTEINT / PÉRIMÉ" : "PÉRIMÉ";
      bool stopTouched = direction > 0 ? low[bar] <= stop : high[bar] >= stop;
      bool tp1Touched = hasTp1 && (direction > 0 ? high[bar] >= tp1 : low[bar] <= tp1);
      bool tp2Touched = hasTp2 && (direction > 0 ? high[bar] >= tp2 : low[bar] <= tp2);
      if(stopTouched && ((!tp1Reached && tp1Touched) || tp2Touched))
         return "ORDRE INTRABAR INCONNU";
      if(stopTouched)
         return tp1Reached ? "TP1 ATTEINT / STOP TOUCHÉ" : "STOP TOUCHÉ";
      if(tp2Touched) return "TP2 ATTEINT";
      if(tp1Touched && !hasTp2) return "TP1 ATTEINT (FINAL)";
      if(tp1Touched) tp1Reached = true;
   }
   if(tp1Reached) return "TP1 ATTEINT";
   if(!hasTp1) return "ACTIF (TP n/d)";
   return "ACTIF";
}

bool SignalIsActive(const string status)
{
   return status == "ACTIF" || status == "ACTIF (TP n/d)" || status == "TP1 ATTEINT";
}

bool SignalCanBeTracked(const string status)
{
   return SignalIsActive(status) || status == "n/d (ASK)";
}

bool HasOppositeExit(const int signalIndex, const int direction, const int ratesTotal,
                     const datetime &time[], const double &open[], const double &high[],
                     const double &low[], const double &close[])
{
   for(int bar = signalIndex - 1; bar >= 1; --bar)
   {
      int exitDirection, patternIndex, patternLength;
      string patternName;
      double stop;
      if(FindConfirmedSignal(bar, ratesTotal, time, open, high, low, close,
                             false, false, false,
                             exitDirection, patternIndex, patternLength, patternName, stop)
         && exitDirection != direction)
         return true;
   }
   return false;
}

string TableUppercaseText(string text)
{
   StringToUpper(text);
   return text;
}

int DisplayedSignalIndex(const int latestIndex, const int previousShift, const int scanLimit)
{
   if(latestIndex < 0 && previousShift > scanLimit)
      return previousShift;
   return latestIndex;
}

string TableCellText(const int row, const int column)
{
   if(row == 0)
      return column == 0 ? "SIGNAL" : "DERNIER";
   int field = TableFieldForRow(row);
   if(column == 0) return TableLabelCellText(field);
   if(field == 10) return SwCurrentTrend;
   if(field == 13) return SwElderPowerText();
   if(field == 14) return SwForceIndexText();
   if(field == 9) return SwLatestDivergence;
   if(LatestSignalTime == 0) return "--";
   if(field == 0) return TimeToString(LatestSignalTime, TIME_DATE | TIME_MINUTES);
   if(field == 1) return ShortPatternName(LatestSignalName);
   if(field == 2) return LatestSignalDirection > 0 ? "Achat" : "Vente";
   if(field == 3) return PriceText(LatestEntry1Price);
   if(field == 4) return PriceText(LatestStopPrice);
   if(field == 5) return RiskText(LatestEntry1Risk);
   if(field == 6) return FinalTakeProfitText();
   if(field == 8) return SwLatestRsi;
   return "";
}

// P6 : suppression des objets d'une section. Bornes maximales volontaires
// (et non TableColumnCount, qui vaut 0 pour une section masquée).
void DeleteTableSectionObjects(const int section)
{
   for(int row = 0; row <= 21; ++row)
      for(int column = 0; column < TableMaxColumns; ++column)
      {
         string cellName = TableCellPrefix + IntegerToString(section) + "_"
            + IntegerToString(row) + "_" + IntegerToString(column);
         ObjectDelete(0, cellName + "_bg");
         ObjectDelete(0, cellName + "_text");
      }
}

// P6 : suppression de tout le panneau (cadre, poignée, titre, cellules).
void DeleteTableObjects()
{
   TableRenderCacheValid = false;
   for(int section = 0; section < TableMaxSections; ++section)
      DeleteTableSectionObjects(section);
   ObjectDelete(0, TablePanelName);
   ObjectDelete(0, TableHandleName);
   ObjectDelete(0, TableTitleName);
}

// B2 : mesure réelle du texte via TextGetSize. Sources : « TextGetSize -
// Object Functions - MQL5 Reference » (https://www.mql5.com/en/docs/objects/
// textgetsize, consultée le 2026-11-13) : « bool TextGetSize(const string
// text, uint &width, uint &height) » — « The function returns the line width
// and height at the current font settings » ; « TextSetFont - Object
// Functions - MQL5 Reference » (https://www.mql5.com/en/docs/objects/
// textsetfont, consultée le 2026-11-13) : « bool TextSetFont(const string
// name, int size, uint flags, int orientation=0) » — « Arial font with the
// size -120 (12 pt) is used by default », la taille négative étant exprimée
// en dixièmes de point. FW_BOLD et Arial Black assurent le rendu gras.
// La doc ne précise PAS si TextGetSize mesure dans les mêmes conditions
// qu'un OBJ_LABEL (rendu DPI, aliasing) : point NON VÉRIFIÉ. Estimation
// prudente gardée en repli si la mesure échoue.
void MeasureTableMetrics()
{
   if(!TextSetFont(TableFontName, -TableFontSizePoints * 10, FW_BOLD)) return;
   uint width = 0, height = 0;
   if(TextGetSize(TableUppercaseText("CONFIRMATION"), width, height) && height > 0)
      TableTextHeight = (int)height;
   int labelWidth = 0;
   for(int row = 1; row <= FieldCount; ++row)
      if(TextGetSize(TableUppercaseText(TableLabelCellText(TableFieldForRow(row))),
                     width, height)
         && (int)width > labelWidth)
         labelWidth = (int)width;
   int valueWidth = 0;
   for(int row = 0; row < TableSectionRowCount(); ++row)
      if(TextGetSize(TableUppercaseText(TableCellText(row, 1)), width, height)
         && (int)width > valueWidth)
         valueWidth = (int)width;
   if(labelWidth > 0) TableLabelColumnWidth = labelWidth + 2 * TableTextPaddingX;
   if(valueWidth > 0) TableValueColumnWidth = valueWidth + 2 * TableTextPaddingX;
   TableHeaderRowHeight = TableTextHeight + 8;
   TableRowHeight = TableTextHeight + 6;
}

// F2 : décalage vertical COHÉRENT avec l'ancrage. Les cellules utilisent
// ANCHOR_LEFT (« Anchor point to the left in the center », source :
// « Methods of Object Binding - Objects Constants - MQL5 Reference »,
// https://www.mql5.com/en/docs/constants/objectconstants/enum_anchorpoint,
// consultée le 2026-11-13) : le point d'ancrage est au MILIEU GAUCHE du
// texte, donc le décalage vertical doit placer ce milieu au milieu de la
// cellule, soit LA MOITIÉ DE LA HAUTEUR DE CELLULE — et non
// (hauteur - texte)/2, qui n'est valable que pour un ancrage en haut à 
// gauche (ANCHOR_LEFT_UPPER). Avant F2, le milieu du texte tombait ~4 px
// sous le haut de la cellule : les traits de grille traversaient le haut
// des lettres et « SIGNAL »/« RÉCENT » débordaient au-dessus du bandeau.
int TableCellTextYOffset(const int row)
{
   if(row == 0)
      return TableHeaderRowHeight / 2;
   return TableRowHeight / 2;
}

void SetTableCell(const int section, const int row, const int column,
                  const string text,
                  const color backgroundColor, const color foregroundColor)
{
   string cellName = TableCellPrefix + IntegerToString(section) + "_"
      + IntegerToString(row) + "_" + IntegerToString(column);
   string textName = cellName + "_text";
   int leftEdge = TableColumnLeftEdge(section, column);
   int yPosition = TableRowTop(section, row);

   if(ObjectFind(0, textName) < 0)
      ObjectCreate(0, textName, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, textName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   // F2 : ANCHOR_LEFT = milieu gauche du texte (doc ENUM_ANCHOR_POINT). Le
   // décalage TableCellTextYOffset place ce milieu au centre vertical de la
   // cellule. Cohérent pour les lignes de données ET le bandeau.
   ObjectSetInteger(0, textName, OBJPROP_ANCHOR, ANCHOR_LEFT);
   ObjectSetInteger(0, textName, OBJPROP_XDISTANCE, leftEdge + TableTextPaddingX);
   ObjectSetInteger(0, textName, OBJPROP_YDISTANCE,
                    yPosition + TableCellTextYOffset(row));
   // G1 : parametres couleurs — backgroundColor = couleur de FOND de la
   // cellule (ou du bandeau pour la ligne 0) ; foregroundColor = couleur du
   // TEXTE (contraste), passee par l'appelant : ligne 0 ->
   // (couleur du bandeau, couleur de contraste), lignes de donnees ->
   // (fond de cellule, texte). L'ancienne surcharge
   // « if(row == 0) cellTextColor = backgroundColor; » peignait le titre
   // dans la couleur de son PROPRE bandeau : noir sur noir en theme clair.
   // Supprimee : la valeur par defaut (foregroundColor) est la couleur de
   // contraste correcte pour la ligne 0 comme pour les autres. Les regles
   // SENS et QUALITÉ ne changent pas.
   color cellTextColor = foregroundColor;
   if(column == 1 && row > 0 && TableFieldForRow(row) == 2)
   {
      if(LatestSignalTime != 0)
         cellTextColor = LatestSignalDirection > 0 ? clrLimeGreen : clrTomato;
   }
   ObjectSetInteger(0, textName, OBJPROP_COLOR, cellTextColor);
   ObjectSetInteger(0, textName, OBJPROP_FONTSIZE, TableFontSizePoints);
   ObjectSetInteger(0, textName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, textName, OBJPROP_HIDDEN, true);
   // G4 : ZORDER ne gere QUE la priorite des evenements souris (quel objet
   // reçoit clic et glisser-deposer), PAS l'ordre de dessin : le dessin suit
   // l'ordre de creation des objets. Source : « Priority of objects
   // (Z-Order) », MQL5 Book (https://www.mql5.com/en/book/applications/
   // objects/objects_z_order, consultee le 2026-11-13). La valeur 2 est
   // conservee pour la priorite d'interaction ; le texte apparait au-dessus
   // de son fond parce qu'il est cree APRES lui dans UpdateSignalTable,
   // pas grace au ZORDER.
   ObjectSetInteger(0, textName, OBJPROP_ZORDER, 2);
   ObjectSetString(0, textName, OBJPROP_FONT, TableFontName);
   ObjectSetString(0, textName, OBJPROP_TEXT, TableUppercaseText(text));
   if(column == 1 && TableFieldForRow(row) == 14)
      ObjectSetString(0, textName, OBJPROP_TOOLTIP, SwForceIndexTradePlanTooltip());
   else
      ObjectSetString(0, textName, OBJPROP_TOOLTIP, "");
}

string SwTableRenderSignature(const int chartWidth, const int chartHeight,
                              const color backgroundColor,
                              const color foregroundColor)
{
   string signature = IntegerToString(TableX) + ";" + IntegerToString(TableY) + ";"
                      + IntegerToString(chartWidth) + ";" + IntegerToString(chartHeight) + ";"
                      + IntegerToString((int)backgroundColor) + ";"
                      + IntegerToString((int)foregroundColor) + ";"
                      + IntegerToString(LatestSignalDirection) + ";"
                      + IntegerToString(LatestSignalTime) + ";"
                      + EnumToString((ENUM_TIMEFRAMES)_Period) + ";";
   int rows = TableSectionRowCount();
   for(int section = 0; section < TableSectionCount(); ++section)
      for(int row = 0; row < rows; ++row)
         for(int column = 0; column < TableColumnCount(section); ++column)
         {
            string value = TableCellText(row, column);
            signature += IntegerToString(StringLen(value)) + ":" + value + ";";
            if(column == 1 && TableFieldForRow(row) == 14)
            {
               string tooltip = SwForceIndexTradePlanTooltip();
               signature += IntegerToString(StringLen(tooltip)) + ":" + tooltip + ";";
            }
         }
   return signature;
}

void UpdateSignalTable()
{
   // P6 : panneau masqué -> aucun objet résiduel sur le graphique.
   if(!InpShowTable)
   {
      if(TableRenderCacheValid)
      {
         DeleteTableObjects();
         ChartRedraw(0);
      }
      return;
   }
   long chartWidth = ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   long chartHeight = ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
   color backgroundColor = (color)ChartGetInteger(0, CHART_COLOR_BACKGROUND);
   color foregroundColor = (color)ChartGetInteger(0, CHART_COLOR_FOREGROUND);
   string renderSignature = SwTableRenderSignature((int)chartWidth, (int)chartHeight,
                                                    backgroundColor, foregroundColor);
   if(TableRenderCacheValid && renderSignature == TableRenderCacheKey)
      return;
   MeasureTableMetrics();
   if(chartWidth > 0)
      TableX = (int)MathMax(0, MathMin(TableX, chartWidth - TableTotalWidth()));
   if(chartHeight > 0)
      TableY = (int)MathMax(0, MathMin(TableY, chartHeight - TableTotalHeight()));
   renderSignature = SwTableRenderSignature((int)chartWidth, (int)chartHeight,
                                            backgroundColor, foregroundColor);

   // P6/B4 : les sections masquées (input ou auto-compaction) sont nettoyées
   // avant le tracé.
   for(int hidden = TableSectionCount(); hidden < TableMaxSections; ++hidden)
      DeleteTableSectionObjects(hidden);
   for(int section = 0; section < TableSectionCount(); ++section)
      for(int row = TableSectionRowCount(); row <= 21; ++row)
         for(int column = 0; column < TableMaxColumns; ++column)
         {
            string obsolete = TableCellPrefix + IntegerToString(section) + "_"
                              + IntegerToString(row) + "_" + IntegerToString(column);
            if(ObjectFind(0, obsolete + "_bg") >= 0)
               ObjectDelete(0, obsolete + "_bg");
            if(ObjectFind(0, obsolete + "_text") >= 0)
               ObjectDelete(0, obsolete + "_text");
         }

   if(ObjectFind(0, TablePanelName) < 0)
      ObjectCreate(0, TablePanelName, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, TablePanelName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, TablePanelName, OBJPROP_XDISTANCE, TableX);
   ObjectSetInteger(0, TablePanelName, OBJPROP_YDISTANCE, TableY);
   ObjectSetInteger(0, TablePanelName, OBJPROP_XSIZE, TableTotalWidth());
   ObjectSetInteger(0, TablePanelName, OBJPROP_YSIZE, TableTotalHeight());
   ObjectSetInteger(0, TablePanelName, OBJPROP_BGCOLOR, backgroundColor);
   ObjectSetInteger(0, TablePanelName, OBJPROP_COLOR, foregroundColor);
   ObjectSetInteger(0, TablePanelName, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, TablePanelName, OBJPROP_BACK, false);
   ObjectSetInteger(0, TablePanelName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, TablePanelName, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, TablePanelName, OBJPROP_ZORDER, 0);

   if(ObjectFind(0, TableHandleName) < 0)
      ObjectCreate(0, TableHandleName, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, TableHandleName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, TableHandleName, OBJPROP_XDISTANCE, TableX);
   ObjectSetInteger(0, TableHandleName, OBJPROP_YDISTANCE, TableY);
   ObjectSetInteger(0, TableHandleName, OBJPROP_XSIZE, TableTotalWidth());
   ObjectSetInteger(0, TableHandleName, OBJPROP_YSIZE, TableTitleBarHeight);
   ObjectSetInteger(0, TableHandleName, OBJPROP_BGCOLOR, backgroundColor);
   ObjectSetInteger(0, TableHandleName, OBJPROP_COLOR, foregroundColor);
   ObjectSetInteger(0, TableHandleName, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, TableHandleName, OBJPROP_SELECTABLE, true);
   ObjectSetInteger(0, TableHandleName, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, TableHandleName, OBJPROP_ZORDER, 10);

   if(ObjectFind(0, TableTitleName) < 0)
      ObjectCreate(0, TableTitleName, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, TableTitleName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, TableTitleName, OBJPROP_ANCHOR, ANCHOR_CENTER);
   ObjectSetInteger(0, TableTitleName, OBJPROP_XDISTANCE, TableX + TableTotalWidth() / 2);
   ObjectSetInteger(0, TableTitleName, OBJPROP_YDISTANCE,
                    TableY + TableTitleBarHeight / 2);
   ObjectSetInteger(0, TableTitleName, OBJPROP_COLOR, foregroundColor);
   ObjectSetInteger(0, TableTitleName, OBJPROP_FONTSIZE, TableFontSizePoints);
   ObjectSetInteger(0, TableTitleName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, TableTitleName, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, TableTitleName, OBJPROP_ZORDER, 11);
   ObjectSetString(0, TableTitleName, OBJPROP_FONT, TableFontName);
   string timeframe = EnumToString((ENUM_TIMEFRAMES)_Period);
   StringReplace(timeframe, "PERIOD_", "");
   ObjectSetString(0, TableTitleName, OBJPROP_TEXT,
                   StringFormat("SILENTWOLF | %s", timeframe));

   for(int section = 0; section < TableSectionCount(); ++section)
      for(int row = 0; row < TableSectionRowCount(); ++row)
         for(int column = 0; column < TableColumnCount(section); ++column)
         {
            string cellName = TableCellPrefix + IntegerToString(section) + "_"
               + IntegerToString(row) + "_" + IntegerToString(column) + "_bg";
            int leftEdge = TableColumnLeftEdge(section, column);
            int yPosition = TableRowTop(section, row);
            if(ObjectFind(0, cellName) < 0)
               ObjectCreate(0, cellName, OBJ_RECTANGLE_LABEL, 0, 0, 0);
            ObjectSetInteger(0, cellName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
            ObjectSetInteger(0, cellName, OBJPROP_XDISTANCE, leftEdge);
            ObjectSetInteger(0, cellName, OBJPROP_YDISTANCE, yPosition);
            ObjectSetInteger(0, cellName, OBJPROP_XSIZE,
                             TableColumnWidth(section, column));
            ObjectSetInteger(0, cellName, OBJPROP_YSIZE,
                             row == 0 ? TableHeaderRowHeight : TableRowHeight);
            ObjectSetInteger(0, cellName, OBJPROP_BGCOLOR,
                             row == 0 ? foregroundColor : backgroundColor);
            ObjectSetInteger(0, cellName, OBJPROP_COLOR, foregroundColor);
            ObjectSetInteger(0, cellName, OBJPROP_BORDER_TYPE, BORDER_FLAT);
            ObjectSetInteger(0, cellName, OBJPROP_BACK, false);
            ObjectSetInteger(0, cellName, OBJPROP_SELECTABLE, false);
            ObjectSetInteger(0, cellName, OBJPROP_HIDDEN, true);
            ObjectSetInteger(0, cellName, OBJPROP_ZORDER, 1);
            SetTableCell(section, row, column,
                         TableCellText(row, column),
                         row == 0 ? foregroundColor : backgroundColor,
                         row == 0 ? backgroundColor : foregroundColor);
         }

   ChartRedraw(0);
   TableRenderCacheKey = renderSignature;
   TableRenderCacheValid = true;
}

// C9 : émission centralisée. Les canaux sont indépendants. Sources :
// « PlaySound - Common Functions - MQL5 Reference »
// (https://www.mql5.com/en/docs/common/playsound, consultée le 2026-11-12) :
// « The file must be located in terminal_directory\\Sounds or its
// sub-directory », « Only WAV files are played », retour « true - if the
// file is found, otherwise - false » ; la même page précise que PlaySound
// ne fonctionne pas dans le testeur de stratégies. « SendMail - Network
// Functions - MQL5 Reference »
// (https://www.mql5.com/en/docs/common/sendmail, consultée le 2026-11-12) :
// retour « true - if an email is put into the send queue », et « Sending
// can be prohibited in settings ». L'échec est donc rapporté.
void RaiseAlertWithoutPush(const string message)
{
   if(InpEnableAlertPopup)
      Alert(message);
   if(InpEnableSound && !PlaySound(InpSoundFile))
   {
      datetime now = TimeCurrent();
      if(LastSoundWarningTime == 0 || now - LastSoundWarningTime >= 60)
      {
         LastSoundWarningTime = now;
         Print("PlaySound a échoué pour \"", InpSoundFile,
               "\". Le fichier .wav doit se trouver dans <terminal>\\Sounds. Erreur: ",
               GetLastError());
      }
   }
   if(InpEnableEmail)
   {
      if(!TerminalInfoInteger(TERMINAL_EMAIL_ENABLED))
         Print("SendMail ignoré : l'email n'est pas activé dans le terminal.");
      else if(!SendMail("Pattern Fusion Pin Bar", message))
         Print("SendMail a échoué. Erreur: ", GetLastError());
   }
}

bool EnqueueMultiAlert(const string message);
void DrainMultiAlerts();

void RaiseAlert(const string message)
{
   EnqueueMultiAlert(message);
   DrainMultiAlerts();
}

#define SW_ALERT_PUSH_SPLIT
// BEGIN INLINE SilentWolfMultiAlerts.mqh
// The visual indicator owns these readers; internal readers never start monitors.
struct MultiAlertState
{
   ENUM_TIMEFRAMES timeframe;
   int handle;
   datetime observedBar;
   datetime pendingBar;
   datetime pendingExitBar;
   datetime lastEntryAlertBar;
   datetime lastExitAlertBar;
   datetime readerWarningTime;
   datetime exitWarningTime;
};

MultiAlertState MultiAlertStates[];
MqlParam MultiAlertParameters[];
datetime MultiAlertWarningTime = 0;
bool MultiAlertProgressDirty = false;
datetime MultiAlertChartEntryTime = 0;
int MultiAlertChartEntryDirection = 0;
string MultiAlertChartEntryMessage = "";
// Interface optionnelle : définir SW_ALERT_PUSH_SPLIT avant l'inclusion et fournir
// void RaiseAlertWithoutPush(const string message) (popup/son/email, sans SendNotification).
// Ce fichier envoie alors lui-même le push et le retente en cas d'échec, sans rediffuser
// les autres canaux. Sans cette macro, RaiseAlert est appelé une fois (pas de reprise).
// Les autres canaux ne sont jamais rejoués par la file persistante.
#ifdef SW_ALERT_PUSH_SPLIT
struct MultiAlertPush
{
   string message;
   int attempts;
   datetime created;
   datetime next;
};

MultiAlertPush MultiAlertQueue[];
MultiAlertPush MultiAlertStaging[];
datetime MultiAlertSentTimes[];
long MultiAlertGeneration = 0;
long MultiAlertObservedGeneration = 0;
bool MultiAlertStorageObserved = false;
const int MULTI_ALERT_QUEUE_MAX = 64;
const int MULTI_ALERT_MAX_PER_MINUTE = 8;
const int MULTI_ALERT_MAX_ATTEMPTS = 8;
const int MULTI_ALERT_MAX_AGE_SECONDS = 900;
const string MULTI_ALERT_LOCK = "SilentWolfMultiAlerts.lock";
const string MULTI_ALERT_FILE0 = "SilentWolfMultiAlerts.0";
const string MULTI_ALERT_FILE1 = "SilentWolfMultiAlerts.1";
#else
struct MultiAlertItem
{
   string message;
   bool channelsDone;
   int attempts;
   ulong nextTick;
   ulong createdTick;
};

MultiAlertItem MultiAlertQueue[];
ulong MultiAlertSentTicks[];
const int MULTI_ALERT_QUEUE_MAX = 64;
const int MULTI_ALERT_MAX_PER_MINUTE = 8;
const ulong MULTI_ALERT_MIN_GAP_MS = 1000;
const int MULTI_ALERT_MAX_ATTEMPTS = 8;
const ulong MULTI_ALERT_MAX_AGE_MS = 900000;
#endif
void MultiAlertWarning(const string message)
{
   datetime now = TimeLocal();
   if(MultiAlertWarningTime == 0 || now - MultiAlertWarningTime >= 60)
   {
      Print("SilentWolf alertes multi-TF : ", message, " Erreur: ", GetLastError());
      MultiAlertWarningTime = now;
   }
}

void MultiAlertReaderWarning(const int index, const bool exitRead, const string stage, const int error)
{
   datetime now = TimeLocal();
   datetime last = exitRead ? MultiAlertStates[index].exitWarningTime
                            : MultiAlertStates[index].readerWarningTime;
   if(last == 0 || now - last >= 60)
   {
      Print("SilentWolf alertes multi-TF : ", EnumToString(MultiAlertStates[index].timeframe),
            " : ", stage, ", barres calculées=", BarsCalculated(MultiAlertStates[index].handle),
            ", erreur=", error, ".");
      if(exitRead)
         MultiAlertStates[index].exitWarningTime = now;
      else
         MultiAlertStates[index].readerWarningTime = now;
   }
}

#ifdef SW_ALERT_PUSH_SPLIT
// Le verrou du fichier est limité au répertoire de données de ce terminal.
int MultiAlertLock()
{
   ResetLastError();
   return FileOpen(MULTI_ALERT_LOCK, FILE_BIN | FILE_READ | FILE_WRITE);
}

uint MultiAlertChecksum(const string text)
{
   ulong hash = 1;
   for(int i = 0; i < StringLen(text); ++i)
      hash = (hash * 131 + StringGetCharacter(text, i)) % 2147483647;
   return (uint)hash;
}

string MultiAlertEncode(const string text)
{
   string result = "";
   for(int i = 0; i < StringLen(text); ++i)
      result += StringFormat("%04X", StringGetCharacter(text, i));
   return result;
}

bool MultiAlertNumber(const string value, long &number)
{
   if(value == "" || StringLen(value) > 18)
      return false;
   for(int i = 0; i < StringLen(value); ++i)
      if(StringGetCharacter(value, i) < '0' || StringGetCharacter(value, i) > '9')
         return false;
   number = StringToInteger(value);
   return number >= 0 && IntegerToString(number) == value;
}

bool MultiAlertDecode(const string text, string &result)
{
   result = "";
   if(StringLen(text) == 0 || StringLen(text) > 1020 || StringLen(text) % 4 != 0)
      return false;
   for(int i = 0; i < StringLen(text); i += 4)
   {
      int value = 0;
      for(int j = 0; j < 4; ++j)
      {
         int c = StringGetCharacter(text, i + j);
         if(c >= '0' && c <= '9') value = value * 16 + c - '0';
         else if(c >= 'A' && c <= 'F') value = value * 16 + c - 'A' + 10;
         else return false;
      }
      if(value == 0)
         return false;
      result += ShortToString((ushort)value);
   }
   return true;
}

string MultiAlertSnapshot(const long generation)
{
   string text = "SW1|" + IntegerToString(generation) + "|" + IntegerToString(ArraySize(MultiAlertSentTimes));
   for(int i = 0; i < ArraySize(MultiAlertSentTimes); ++i)
      text += "|" + IntegerToString((long)MultiAlertSentTimes[i]);
   text += "|" + IntegerToString(ArraySize(MultiAlertQueue));
   for(int i = 0; i < ArraySize(MultiAlertQueue); ++i)
      text += "|" + IntegerToString(MultiAlertQueue[i].attempts)
              + "|" + IntegerToString((long)MultiAlertQueue[i].created)
              + "|" + IntegerToString((long)MultiAlertQueue[i].next)
              + "|" + MultiAlertEncode(MultiAlertQueue[i].message);
   return text + "|" + IntegerToString((long)MultiAlertChecksum(text));
}

bool MultiAlertParse(const string text, long &generation)
{
   int last = -1;
   for(int i = StringLen(text) - 1; i >= 0; --i)
      if(StringGetCharacter(text, i) == '|') { last = i; break; }
   if(last < 0)
      return false;
   string payload = StringSubstr(text, 0, last);
   long checksum;
   if(!MultiAlertNumber(StringSubstr(text, last + 1), checksum)
      || checksum != (long)MultiAlertChecksum(payload))
      return false;
   string fields[];
   int count = StringSplit(payload, '|', fields);
   int pos = 0;
   long n;
   if(count < 4 || fields[pos++] != "SW1" || !MultiAlertNumber(fields[pos++], generation)
      || generation <= 0 || !MultiAlertNumber(fields[pos++], n)
      || n > MULTI_ALERT_MAX_PER_MINUTE || pos + (int)n >= count)
      return false;
   if(ArrayResize(MultiAlertSentTimes, (int)n) != (int)n)
      return false;
   for(int i = 0; i < (int)n; ++i)
   {
      long value;
      if(!MultiAlertNumber(fields[pos++], value) || value <= 0)
         return false;
      MultiAlertSentTimes[i] = (datetime)value;
   }
   if(!MultiAlertNumber(fields[pos++], n) || n > MULTI_ALERT_QUEUE_MAX
      || count - pos != (int)n * 4 || ArrayResize(MultiAlertQueue, (int)n) != (int)n)
      return false;
   for(int i = 0; i < (int)n; ++i)
   {
      long attempts, created, next;
      if(!MultiAlertNumber(fields[pos++], attempts) || attempts >= MULTI_ALERT_MAX_ATTEMPTS
         || !MultiAlertNumber(fields[pos++], created) || created <= 0
         || !MultiAlertNumber(fields[pos++], next) || next <= 0
         || !MultiAlertDecode(fields[pos++], MultiAlertQueue[i].message))
         return false;
      MultiAlertQueue[i].attempts = (int)attempts;
      MultiAlertQueue[i].created = (datetime)created;
      MultiAlertQueue[i].next = (datetime)next;
   }
   return true;
}

bool MultiAlertRead(const string path, string &text)
{
   int file = FileOpen(path, FILE_READ | FILE_BIN | FILE_ANSI);
   if(file == INVALID_HANDLE)
      return false;
   long size = (long)FileSize(file);
   if(size <= 0 || size > 100000)
   {
      FileClose(file);
      return false;
   }
   text = FileReadString(file, (int)size);
   FileClose(file);
   return StringLen(text) == size;
}

bool MultiAlertFileState(const string path, bool &exists)
{
   ResetLastError();
   exists = FileIsExist(path);
   if(exists)
      return true;
   return GetLastError() == 5019;
}

bool MultiAlertSave();

// Une copie absente ou illisible bloque la file : revenir à une ancienne
// copie pourrait répéter un envoi déjà réservé avant une interruption.
bool MultiAlertLoad()
{
   bool exists0 = false, exists1 = false;
   if(!MultiAlertFileState(MULTI_ALERT_FILE0, exists0)
      || !MultiAlertFileState(MULTI_ALERT_FILE1, exists1))
   {
      MultiAlertWarning("accès au stockage push impossible ; reprise bloquée.");
      return false;
   }
   if(!exists0 && !exists1)
   {
      if(MultiAlertStorageObserved)
      {
         MultiAlertWarning("stockage push disparu ; reprise bloquée.");
         return false;
      }
      ArrayResize(MultiAlertQueue, 0);
      ArrayResize(MultiAlertSentTimes, 0);
      MultiAlertGeneration = 0;
      if(!MultiAlertSave() || !MultiAlertSave())
      {
         MultiAlertWarning("initialisation du stockage push impossible ; reprise bloquée.");
         return false;
      }
      return true;
   }
   if(!exists0 || !exists1)
   {
      MultiAlertWarning("une copie du stockage push manque ; reprise bloquée.");
      return false;
   }
   string a = "", b = "";
   long ga = 0, gb = 0, ignored = 0;
   if(!MultiAlertRead(MULTI_ALERT_FILE0, a) || !MultiAlertParse(a, ga)
      || !MultiAlertRead(MULTI_ALERT_FILE1, b) || !MultiAlertParse(b, gb)
      || ga % 2 != 0 || gb % 2 != 1
      || (ga != gb + 1 && gb != ga + 1)
      || (MultiAlertStorageObserved && (ga > gb ? ga : gb) < MultiAlertObservedGeneration))
   {
      MultiAlertWarning("stockage push illisible ; reprise bloquée pour éviter un renvoi.");
      return false;
   }
   MultiAlertGeneration = ga > gb ? ga : gb;
   if(!MultiAlertParse(ga > gb ? a : b, ignored))
      return false;
   MultiAlertStorageObserved = true;
   MultiAlertObservedGeneration = MultiAlertGeneration;
   return true;
}

bool MultiAlertSave()
{
   if(MultiAlertGeneration >= 999999999999999999)
      return false;
   long generation = MultiAlertGeneration + 1;
   string path = generation % 2 == 0 ? MULTI_ALERT_FILE0 : MULTI_ALERT_FILE1;
   string text = MultiAlertSnapshot(generation);
   ResetLastError();
   int file = FileOpen(path, FILE_WRITE | FILE_BIN | FILE_ANSI);
   if(file == INVALID_HANDLE)
      return false;
   uint written = FileWriteString(file, text, StringLen(text));
   FileFlush(file);
   int error = GetLastError();
   FileClose(file);
   string verified = "";
   if(written != (uint)StringLen(text) || error != 0
      || !MultiAlertRead(path, verified) || verified != text)
      return false;
   MultiAlertGeneration = generation;
   MultiAlertStorageObserved = true;
   MultiAlertObservedGeneration = generation;
   return true;
}

bool PersistStagedMultiAlert(const int stagingIndex)
{
   int lock = MultiAlertLock();
   if(lock == INVALID_HANDLE)
   {
      MultiAlertWarning("verrou push indisponible ; alerte conservée en attente.");
      return false;
   }
   if(!MultiAlertLoad())
   {
      FileClose(lock);
      return false;
   }
   for(int i = 0; i < ArraySize(MultiAlertQueue); ++i)
      if(MultiAlertQueue[i].message == MultiAlertStaging[stagingIndex].message)
      {
         FileClose(lock);
         return true;
      }
   int n = ArraySize(MultiAlertQueue);
   if(n >= MULTI_ALERT_QUEUE_MAX || ArrayResize(MultiAlertQueue, n + 1) != n + 1)
   {
      MultiAlertWarning("file push pleine ou mémoire insuffisante ; alerte en attente.");
      FileClose(lock);
      return false;
   }
   MultiAlertQueue[n] = MultiAlertStaging[stagingIndex];
   if(!MultiAlertSave())
   {
      MultiAlertWarning("écriture push incertaine ; alerte conservée en mémoire pour reprise.");
      FileClose(lock);
      return false;
   }
   FileClose(lock);
   return true;
}

bool EnqueueMultiAlert(const string message)
{
   if(!InpEnablePush)
   {
      RaiseAlertWithoutPush(message);
      return true;
   }
   if(MQLInfoInteger(MQL_TESTER))
   {
      Print("Notification impossible : SendNotification ne fonctionne pas dans le testeur MT5.");
      RaiseAlertWithoutPush(message);
      return true;
   }
   datetime now = TimeLocal();
   if(now <= 0 || message == "")
   {
      Print("SilentWolf alertes multi-TF : push invalide, en attente : ", message);
      return false;
   }
   int stagingIndex = -1;
   for(int i = 0; i < ArraySize(MultiAlertStaging); ++i)
      if(MultiAlertStaging[i].message == StringSubstr(message, 0, 255))
      {
         stagingIndex = i;
         break;
      }
   if(stagingIndex < 0)
   {
      stagingIndex = ArraySize(MultiAlertStaging);
      if(stagingIndex >= MULTI_ALERT_QUEUE_MAX
         || ArrayResize(MultiAlertStaging, stagingIndex + 1) != stagingIndex + 1)
      {
         Print("SilentWolf alertes multi-TF : file locale saturée, alerte en attente : ", message);
         return false;
      }
      MultiAlertStaging[stagingIndex].message = StringSubstr(message, 0, 255);
      MultiAlertStaging[stagingIndex].attempts = 0;
      MultiAlertStaging[stagingIndex].created = now;
      MultiAlertStaging[stagingIndex].next = now;
   }
   if(!PersistStagedMultiAlert(stagingIndex))
      return false;
   int n = ArraySize(MultiAlertStaging);
   for(int i = stagingIndex + 1; i < n; ++i)
      MultiAlertStaging[i - 1] = MultiAlertStaging[i];
   ArrayResize(MultiAlertStaging, n - 1);
   RaiseAlertWithoutPush(message);
   return true;
}

bool MultiAlertOldQueuedMessage(const string message, const datetime serverNow)
{
   if(serverNow <= 0 || (StringFind(message, "ENTRÉE ") != 0 && StringFind(message, "SORTIE ") != 0))
      return false;
   string marker = ", clôture ";
   int position = StringFind(message, marker);
   if(position < 0)
      return false;
   string stamp = StringSubstr(message, position + StringLen(marker));
   if(StringLen(stamp) != 16)
      return false;
   datetime closed = StringToTime(stamp);
   return closed > 0 && TimeToString(closed, TIME_DATE | TIME_MINUTES) == stamp
          && closed <= serverNow - 900;
}

void DrainMultiAlerts()
{
   if(MQLInfoInteger(MQL_TESTER))
      return;
   int lock = MultiAlertLock();
   if(lock == INVALID_HANDLE)
   {
      if(ArraySize(MultiAlertStaging) > 0)
         MultiAlertWarning("verrou push indisponible ; alertes en attente en mémoire.");
      return;
   }
   if(!MultiAlertLoad())
   {
      FileClose(lock);
      return;
   }
   datetime now = TimeLocal();
   int kept = 0;
   for(int i = 0; i < ArraySize(MultiAlertSentTimes); ++i)
      if(now < MultiAlertSentTimes[i] || now - MultiAlertSentTimes[i] < 60)
         MultiAlertSentTimes[kept++] = MultiAlertSentTimes[i];
   ArrayResize(MultiAlertSentTimes, kept);
   if(now <= 0 || kept >= MULTI_ALERT_MAX_PER_MINUTE
      || (kept > 0 && now <= MultiAlertSentTimes[kept - 1]))
   {
      FileClose(lock);
      return;
   }
   int index = -1;
   for(int i = 0; i < ArraySize(MultiAlertQueue); ++i)
      if(MultiAlertQueue[i].next <= now) { index = i; break; }
   if(index < 0)
   {
      FileClose(lock);
      return;
   }
   MultiAlertPush item = MultiAlertQueue[index];
   int n = ArraySize(MultiAlertQueue);
   for(int i = index + 1; i < n; ++i)
      MultiAlertQueue[i - 1] = MultiAlertQueue[i];
   ArrayResize(MultiAlertQueue, n - 1);
   bool available = TerminalInfoInteger(TERMINAL_NOTIFICATIONS_ENABLED) != 0;
   bool expired = (now >= item.created && now - item.created >= MULTI_ALERT_MAX_AGE_SECONDS)
                  || MultiAlertOldQueuedMessage(item.message, TimeTradeServer());
   if(!expired && !available)
   {
      FileClose(lock);
      MultiAlertWarning("notifications désactivées ; push conservé en attente.");
      return;
   }
   if(available && !expired)
   {
      if(ArrayResize(MultiAlertSentTimes, kept + 1) != kept + 1)
      {
         FileClose(lock);
         return;
      }
      MultiAlertSentTimes[kept] = now;
   }
   // La réservation durable précède l'appel externe : après crash, l'issue
   // inconnue est abandonnée plutôt que réémise automatiquement.
   if(!MultiAlertSave())
   {
      MultiAlertWarning("réservation push impossible ; aucun envoi.");
      FileClose(lock);
      return;
   }
   if(!available || expired)
   {
      Print("SilentWolf alertes multi-TF : push expiré après ",
            MULTI_ALERT_MAX_AGE_SECONDS, " s : ", item.message);
      FileClose(lock);
      return;
   }
   ResetLastError();
   bool sent = SendNotification(item.message);
   int error = sent ? 0 : GetLastError();
   if(!sent)
   {
      ++item.attempts;
      if(error != 4516 && error != 4517 && item.attempts < MULTI_ALERT_MAX_ATTEMPTS)
      {
         int delay = error == 4518 ? 15 : 5 * (1 << MathMin(item.attempts - 1, 4));
         item.next = now + delay;
         n = ArraySize(MultiAlertQueue);
         if(ArrayResize(MultiAlertQueue, n + 1) == n + 1)
         {
            MultiAlertQueue[n] = item;
            if(MultiAlertSave())
               Print("SilentWolf alertes multi-TF : push échoué, reprise dans ", delay, " s : ", item.message);
            else
               MultiAlertWarning("reprogrammation push impossible ; issue abandonnée.");
         }
         else
            Print("SilentWolf alertes multi-TF : mémoire insuffisante, push abandonné : ", item.message);
      }
      else
         Print("SilentWolf alertes multi-TF : push abandonné, erreur ", error, " : ", item.message);
   }
   FileClose(lock);
}
#else
bool EnqueueMultiAlert(const string message)
{
   int n = ArraySize(MultiAlertQueue);
   if(n >= MULTI_ALERT_QUEUE_MAX)
   {
      Print("SilentWolf alertes multi-TF : file saturée, alerte en attente : ", message);
      return false;
   }
   else if(ArrayResize(MultiAlertQueue, n + 1) != n + 1)
   {
      Print("SilentWolf alertes multi-TF : mémoire insuffisante, alerte perdue : ", message);
      return false;
   }
   ulong now = GetTickCount64();
   MultiAlertQueue[n].message = message;
   MultiAlertQueue[n].channelsDone = false;
   MultiAlertQueue[n].attempts = 0;
   MultiAlertQueue[n].nextTick = now;
   MultiAlertQueue[n].createdTick = now;
   return true;
}

void RemoveMultiAlert(const int index)
{
   int n = ArraySize(MultiAlertQueue);
   for(int i = index + 1; i < n; ++i)
      MultiAlertQueue[i - 1] = MultiAlertQueue[i];
   ArrayResize(MultiAlertQueue, n - 1);
}

// Une alerte à la fois, espacée ; le push échoué est reprogrammé avec un délai croissant.
void DrainMultiAlerts()
{
   if(ArraySize(MultiAlertQueue) == 0)
      return;
   ulong now = GetTickCount64();
   int kept = 0;
   for(int i = 0; i < ArraySize(MultiAlertSentTicks); ++i)
      if(now - MultiAlertSentTicks[i] < 60000)
         MultiAlertSentTicks[kept++] = MultiAlertSentTicks[i];
   ArrayResize(MultiAlertSentTicks, kept);
   if(kept >= MULTI_ALERT_MAX_PER_MINUTE
      || (kept > 0 && now - MultiAlertSentTicks[kept - 1] < MULTI_ALERT_MIN_GAP_MS))
      return;
   int index = -1;
   for(int i = 0; i < ArraySize(MultiAlertQueue); ++i)
      if(MultiAlertQueue[i].nextTick <= now)
      {
         index = i;
         break;
      }
   if(index < 0)
      return;
   string message = MultiAlertQueue[index].message;
#ifdef SW_ALERT_PUSH_SPLIT
   if(!MultiAlertQueue[index].channelsDone)
   {
      MultiAlertQueue[index].channelsDone = true;
      RaiseAlertWithoutPush(message);
   }
   if(!InpEnablePush)
   {
      RemoveMultiAlert(index);
      return;
   }
   if(MQLInfoInteger(MQL_TESTER) || !TerminalInfoInteger(TERMINAL_NOTIFICATIONS_ENABLED))
   {
      Print("SilentWolf alertes multi-TF : push ignoré (notifications indisponibles) : ", message);
      RemoveMultiAlert(index);
      return;
   }
   ResetLastError();
   bool sent = SendNotification(StringSubstr(message, 0, 255));
   int error = sent ? 0 : GetLastError();
   if(ArrayResize(MultiAlertSentTicks, kept + 1) == kept + 1)
      MultiAlertSentTicks[kept] = now;
   if(sent)
   {
      RemoveMultiAlert(index);
      return;
   }
   int attempts = ++MultiAlertQueue[index].attempts;
   bool permanent = error == 4516 || error == 4517;
   if(permanent || attempts >= MULTI_ALERT_MAX_ATTEMPTS
      || now - MultiAlertQueue[index].createdTick >= MULTI_ALERT_MAX_AGE_MS)
   {
      Print("SilentWolf alertes multi-TF : push abandonné après ", attempts,
            " tentative(s), erreur ", error, " : ", message);
      RemoveMultiAlert(index);
      return;
   }
   ulong delay = error == 4518 ? 15000 : 5000 * ((ulong)1 << MathMin(attempts - 1, 4));
   MultiAlertQueue[index].nextTick = now + delay;
   Print("SilentWolf alertes multi-TF : push échoué (erreur ", error, "), nouvelle tentative ",
         attempts, "/", MULTI_ALERT_MAX_ATTEMPTS, " dans ", delay / 1000, " s.");
#else
   if(ArrayResize(MultiAlertSentTicks, kept + 1) == kept + 1)
      MultiAlertSentTicks[kept] = now;
   RemoveMultiAlert(index);
   RaiseAlert(message);
#endif
}
#endif
string MultiAlertResumeKey(const ENUM_TIMEFRAMES period, const string field)
{
   string identity = AccountInfoString(ACCOUNT_SERVER)
                     + ":" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))
                     + ":" + _Symbol + ":" + InpZoneHistoryKey
                     + ":" + MQLInfoString(MQL_PROGRAM_NAME);
   return StringFormat("SWMA.%u.%d.%s", ZoneHistoryHash(identity), (int)period, field);
}

string MultiAlertResumePeriodKey(const ENUM_TIMEFRAMES period, const string field)
{
   string identity = AccountInfoString(ACCOUNT_SERVER)
                     + ":" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))
                     + ":" + _Symbol + ":" + InpZoneHistoryKey
                     + ":" + MQLInfoString(MQL_PROGRAM_NAME)
                     + ":" + IntegerToString(_Period);
   return StringFormat("SWMA.%u.%d.%s", ZoneHistoryHash(identity), (int)period, field);
}

string MultiAlertResumeLegacyKey(const ENUM_TIMEFRAMES period, const string field)
{
   string identity = AccountInfoString(ACCOUNT_SERVER)
                     + ":" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))
                     + ":" + _Symbol + ":" + InpZoneHistoryKey
                     + ":" + MQLInfoString(MQL_PROGRAM_NAME);
   return StringFormat("SWMA.%I64d.%u.%d.%s", ChartID(), ZoneHistoryHash(identity),
                       (int)period, field);
}

bool SaveMultiAlertsCheckpoint()
{
   if(ArraySize(MultiAlertStates) == 0)
      return true;
   string marker = MultiAlertResumeKey(PERIOD_CURRENT, "checkpoint");
   int slot = 0;
   if(GlobalVariableCheck(marker))
   {
      double activeSlot;
      if(!GlobalVariableGet(marker, activeSlot) || !MathIsValidNumber(activeSlot)
         || (activeSlot != 0.0 && activeSlot != 1.0))
      {
         Print("SilentWolf : marqueur de checkpoint invalide : ", GetLastError());
         return false;
      }
      slot = activeSlot == 0.0 ? 1 : 0;
   }
   string fields[] = {"observed", "entry", "exit", "sententry", "sentexit"};
   string suffix = IntegerToString(slot);
   for(int i = 0; i < ArraySize(MultiAlertStates); ++i)
   {
      double values[5];
      values[0] = (double)MultiAlertStates[i].observedBar;
      values[1] = (double)MultiAlertStates[i].pendingBar;
      values[2] = (double)MultiAlertStates[i].pendingExitBar;
      values[3] = (double)MultiAlertStates[i].lastEntryAlertBar;
      values[4] = (double)MultiAlertStates[i].lastExitAlertBar;
      for(int j = 0; j < 5; ++j)
         if(GlobalVariableSet(MultiAlertResumeKey(MultiAlertStates[i].timeframe, fields[j] + suffix),
                              values[j]) == 0)
         {
            Print("SilentWolf : sauvegarde des alertes impossible : ", GetLastError());
            return false;
         }
   }
   if(GlobalVariableSet(marker, (double)slot) == 0)
   {
      Print("SilentWolf : validation de la sauvegarde des alertes impossible : ", GetLastError());
      return false;
   }
   GlobalVariablesFlush();
   string legacyMarker = MultiAlertResumeKey(PERIOD_CURRENT, "saved");
   if(GlobalVariableCheck(legacyMarker))
      GlobalVariableDel(legacyMarker);
   legacyMarker = MultiAlertResumePeriodKey(PERIOD_CURRENT, "saved");
   if(GlobalVariableCheck(legacyMarker))
      GlobalVariableDel(legacyMarker);
   legacyMarker = MultiAlertResumePeriodKey(PERIOD_CURRENT, "checkpoint");
   if(GlobalVariableCheck(legacyMarker))
      GlobalVariableDel(legacyMarker);
   legacyMarker = MultiAlertResumeLegacyKey(PERIOD_CURRENT, "saved");
   if(GlobalVariableCheck(legacyMarker))
      GlobalVariableDel(legacyMarker);
   legacyMarker = MultiAlertResumeLegacyKey(PERIOD_CURRENT, "checkpoint");
   if(GlobalVariableCheck(legacyMarker))
      GlobalVariableDel(legacyMarker);
   return true;
}

bool RestoreMultiAlertsCheckpoint()
{
   string marker = MultiAlertResumeKey(PERIOD_CURRENT, "checkpoint");
   string suffix = "";
   bool useLegacyKey = false;
   bool usePeriodKey = false;
   bool hasCheckpoint = GlobalVariableCheck(marker);
   if(!hasCheckpoint)
   {
      marker = MultiAlertResumePeriodKey(PERIOD_CURRENT, "checkpoint");
      hasCheckpoint = GlobalVariableCheck(marker);
      usePeriodKey = hasCheckpoint;
   }
   if(!hasCheckpoint)
   {
      marker = MultiAlertResumeLegacyKey(PERIOD_CURRENT, "checkpoint");
      hasCheckpoint = GlobalVariableCheck(marker);
      useLegacyKey = hasCheckpoint;
   }
   if(hasCheckpoint)
   {
      double activeSlot;
      if(!GlobalVariableGet(marker, activeSlot) || !MathIsValidNumber(activeSlot)
         || (activeSlot != 0.0 && activeSlot != 1.0))
      {
         Print("SilentWolf : lecture du checkpoint des alertes impossible : ", GetLastError());
         return false;
      }
      suffix = IntegerToString((int)activeSlot);
   }
   else
   {
      marker = MultiAlertResumeKey(PERIOD_CURRENT, "saved");
      if(!GlobalVariableCheck(marker))
      {
         marker = MultiAlertResumePeriodKey(PERIOD_CURRENT, "saved");
         usePeriodKey = GlobalVariableCheck(marker);
      }
      if(!GlobalVariableCheck(marker))
      {
         marker = MultiAlertResumeLegacyKey(PERIOD_CURRENT, "saved");
         if(!GlobalVariableCheck(marker))
            return true;
         useLegacyKey = true;
      }
      double saved;
      if(!GlobalVariableGet(marker, saved) || !MathIsValidNumber(saved) || saved <= 0)
      {
         Print("SilentWolf : lecture de la sauvegarde des alertes impossible : ", GetLastError());
         return false;
      }
   }
   string fields[] = {"observed", "entry", "exit", "sententry", "sentexit"};
   for(int i = 0; i < ArraySize(MultiAlertStates); ++i)
   {
      double values[5];
      for(int j = 0; j < 5; ++j)
      {
         string stateKey = useLegacyKey
                           ? MultiAlertResumeLegacyKey(MultiAlertStates[i].timeframe,
                                                       fields[j] + suffix)
                           : usePeriodKey
                           ? MultiAlertResumePeriodKey(MultiAlertStates[i].timeframe,
                                                       fields[j] + suffix)
                           : MultiAlertResumeKey(MultiAlertStates[i].timeframe,
                                                 fields[j] + suffix);
         if(!GlobalVariableGet(stateKey, values[j])
            || !MathIsValidNumber(values[j]) || values[j] < 0
            || values[j] > 32503680000.0 || MathFloor(values[j]) != values[j])
         {
            Print("SilentWolf : checkpoint incomplet ou invalide : ", GetLastError());
            return false;
         }
      }
      MultiAlertStates[i].observedBar = (datetime)values[0];
      MultiAlertStates[i].pendingBar = (datetime)values[1];
      MultiAlertStates[i].pendingExitBar = (datetime)values[2];
      MultiAlertStates[i].lastEntryAlertBar = (datetime)values[3];
      MultiAlertStates[i].lastExitAlertBar = (datetime)values[4];
   }
   return true;
}

bool InitMultiAlerts()
{
   ENUM_TIMEFRAMES supported[] = {
      PERIOD_M1, PERIOD_M2, PERIOD_M3, PERIOD_M4, PERIOD_M5, PERIOD_M6,
      PERIOD_M10, PERIOD_M12, PERIOD_M15, PERIOD_M20, PERIOD_M30, PERIOD_H1,
      PERIOD_H2, PERIOD_H3, PERIOD_H4, PERIOD_H6, PERIOD_H8, PERIOD_H12,
      PERIOD_D1, PERIOD_W1, PERIOD_MN1
   };
   for(int i = 0; i < ArraySize(supported); ++i)
   {
      ENUM_TIMEFRAMES period = supported[i];
      int n = ArraySize(MultiAlertStates);
      if(ArrayResize(MultiAlertStates, n + 1) != n + 1)
      {
         Print("SilentWolf : mémoire insuffisante pour les alertes multi-TF.");
         return false;
      }
      MultiAlertStates[n].timeframe = period;
      MultiAlertStates[n].handle = INVALID_HANDLE;
      MultiAlertStates[n].observedBar = 0;
      MultiAlertStates[n].pendingBar = 0;
      MultiAlertStates[n].pendingExitBar = 0;
      MultiAlertStates[n].lastEntryAlertBar = 0;
      MultiAlertStates[n].lastExitAlertBar = 0;
      MultiAlertStates[n].readerWarningTime = 0;
      MultiAlertStates[n].exitWarningTime = 0;
   }
   return RestoreMultiAlertsCheckpoint();
}

void ReleaseMultiAlerts()
{
   for(int i = 0; i < ArraySize(MultiAlertStates); ++i)
   {
      if(MultiAlertStates[i].handle != INVALID_HANDLE)
         IndicatorRelease(MultiAlertStates[i].handle);
      MultiAlertStates[i].handle = INVALID_HANDLE;
   }
}

bool PrepareMultiAlertParameters()
{
   if(ArraySize(MultiAlertParameters) > 0)
      return true;
   string path = MQLInfoString(MQL_PROGRAM_PATH);
   StringReplace(path, "/", "\\");
   string lower = path;
   StringToLower(lower);
   string root = "\\mql5\\indicators\\";
   int position = StringFind(lower, root);
   if(position < 0)
   {
      MultiAlertWarning("chemin de l'indicateur hors de MQL5\\Indicators ; lecteurs indisponibles.");
      return false;
   }
   path = StringSubstr(path, position + StringLen(root));
   if(path == "" || ArrayResize(MultiAlertParameters, 45) != 45)
   {
      ArrayResize(MultiAlertParameters, 0);
      MultiAlertWarning("copie des paramètres impossible.");
      return false;
   }
   int index = 0;
#define SW_READER_INT(value, datatype) MultiAlertParameters[index].type = datatype; MultiAlertParameters[index++].integer_value = (long)(value);
#define SW_READER_DOUBLE(value) MultiAlertParameters[index].type = TYPE_DOUBLE; MultiAlertParameters[index++].double_value = value;
#define SW_READER_STRING(value) MultiAlertParameters[index].type = TYPE_STRING; MultiAlertParameters[index++].string_value = value;
   SW_READER_STRING(path)
   SW_READER_INT(true, TYPE_BOOL)
   SW_READER_INT(ChartID(), TYPE_LONG)
   SW_READER_DOUBLE(InpWickBodyRatio)
   SW_READER_DOUBLE(InpArrowOffsetRangeRatio)
   SW_READER_STRING(InpBullishZonePrefix)
   SW_READER_STRING(InpBearishZonePrefix)
   SW_READER_INT(InpExtendZonesRight, TYPE_BOOL)
   SW_READER_INT(InpZoneMatchMode, TYPE_INT)
   SW_READER_INT(InpStopBufferMode, TYPE_INT)
   SW_READER_DOUBLE(InpStopBufferPoints)
   SW_READER_INT(InpAtrPeriod, TYPE_INT)
   SW_READER_DOUBLE(InpAtrMultiplier)
   SW_READER_DOUBLE(InpRsiOversold)
   SW_READER_DOUBLE(InpRsiOverbought)
   SW_READER_DOUBLE(InpMinWickRangeRatio)
   SW_READER_DOUBLE(InpMaxOppositeWickRatio)
   SW_READER_INT(InpEnableSound, TYPE_BOOL)
   SW_READER_STRING(InpSoundFile)
   SW_READER_INT(InpEnablePush, TYPE_BOOL)
   SW_READER_INT(InpEnableAlertPopup, TYPE_BOOL)
   SW_READER_INT(InpEnableEmail, TYPE_BOOL)
   SW_READER_DOUBLE(InpHaramiCrossMaxBodyRatio)
   SW_READER_INT(InpRejectIfStopTouched, TYPE_BOOL)
   SW_READER_INT(InpRequireCloseBeyondPattern, TYPE_BOOL)
   SW_READER_DOUBLE(InpMinRangeAtr)
   SW_READER_INT(InpMaxSignalAgeBars, TYPE_INT)
   SW_READER_INT(InpMaxSignalAgeBarsM5, TYPE_INT)
   SW_READER_INT(InpMaxSignalAgeBarsM15, TYPE_INT)
   SW_READER_INT(InpMaxSignalAgeBarsM30, TYPE_INT)
   SW_READER_INT(InpMaxSignalAgeBarsH1, TYPE_INT)
   SW_READER_INT(InpIncludeSpreadInRisk, TYPE_BOOL)
   SW_READER_INT(InpShowTable, TYPE_BOOL)
   SW_READER_DOUBLE(InpInsideBarMaxRatio)
   SW_READER_INT(InpAutoCompactTable, TYPE_BOOL)
   SW_READER_INT(InpAlertOnZoneChange, TYPE_BOOL)
   SW_READER_STRING(InpZoneHistoryKey)
   SW_READER_STRING(InpAlertTimeframes)
   SW_READER_INT(true, TYPE_BOOL)
   SW_READER_INT(InpElderEmaPeriod, TYPE_INT)
   SW_READER_INT(InpStructureBreakMode, TYPE_INT)
   SW_READER_STRING("")
   SW_READER_INT(InpForceIndexShortPeriod, TYPE_INT)
   SW_READER_INT(InpForceIndexTrendPeriod, TYPE_INT)
   SW_READER_INT(InpInternalReplayFrom, TYPE_DATETIME)
#undef SW_READER_INT
#undef SW_READER_DOUBLE
#undef SW_READER_STRING
   return true;
}

bool ProcessMultiAlertCursor(const int index, const bool exitRead, const datetime current)
{
   ENUM_TIMEFRAMES period = MultiAlertStates[index].timeframe;
   int handle = MultiAlertStates[index].handle;
   datetime pending = exitRead ? MultiAlertStates[index].pendingExitBar
                               : MultiAlertStates[index].pendingBar;
   if(pending == 0)
      return false;
   int shift = iBarShift(_Symbol, period, pending, true);
   if(shift < 0)
   {
      if(SeriesInfoInteger(_Symbol, period, SERIES_SYNCHRONIZED) == 0)
      {
         MultiAlertWarning("historique non synchronisé sur " + EnumToString(period)
                           + " ; bougie conservée en attente.");
         return false;
      }
      int bars = Bars(_Symbol, period);
      datetime replacement = 0;
      int nearest = iBarShift(_Symbol, period, pending, false);
      if(nearest >= 0)
      {
         datetime nearestTime = iTime(_Symbol, period, nearest);
         if(nearestTime > pending)
            replacement = nearestTime;
         else if(nearest > 0)
            replacement = iTime(_Symbol, period, nearest - 1);
      }
      if(replacement <= pending && bars > 0)
         replacement = iTime(_Symbol, period, bars - 1);
      if(replacement > pending)
      {
         if(exitRead)
            MultiAlertStates[index].pendingExitBar = replacement;
         else
            MultiAlertStates[index].pendingBar = replacement;
         MultiAlertProgressDirty = true;
         MultiAlertWarning("bougie " + TimeToString(pending, TIME_DATE | TIME_MINUTES)
                           + " absente sur " + EnumToString(period)
                           + " ; reprise à " + TimeToString(replacement, TIME_DATE | TIME_MINUTES)
                           + " (signaux du trou non reconstructibles).");
         return true;
      }
      MultiAlertWarning("bougie en attente introuvable sur " + EnumToString(period)
                        + " ; historique insuffisant pour reprendre.");
      return false;
   }
   if(shift == 0)
      return false;
   datetime next = iTime(_Symbol, period, shift - 1);
   if(next <= pending || next > current)
   {
      MultiAlertWarning("chronologie des bougies indisponible sur " + EnumToString(period) + ".");
      return false;
   }
   datetime serverNow = TimeTradeServer();
   if(serverNow <= 0)
   {
      MultiAlertWarning("heure serveur indisponible ; alertes conservées en attente.");
      return false;
   }
   if(next <= serverNow - 900)
   {
      if(SeriesInfoInteger(_Symbol, period, SERIES_SYNCHRONIZED) == 0)
      {
         MultiAlertWarning("historique non synchronisé sur " + EnumToString(period)
                           + " ; reprise des alertes en attente.");
         return false;
      }
      int recentShift = iBarShift(_Symbol, period, serverNow - 900, false);
      if(recentShift < 0 || recentShift >= shift)
      {
         MultiAlertWarning("recherche des alertes récentes impossible sur " + EnumToString(period) + ".");
         return false;
      }
      datetime recent = recentShift == 0 ? 0 : iTime(_Symbol, period, recentShift);
      if(recentShift > 0 && (recent <= pending || recent >= current))
      {
         MultiAlertWarning("chronologie des alertes récentes invalide sur " + EnumToString(period) + ".");
         return false;
      }
      if(exitRead)
         MultiAlertStates[index].pendingExitBar = recent;
      else
         MultiAlertStates[index].pendingBar = recent;
      MultiAlertProgressDirty = true;
      MultiAlertWarning("alertes de plus de 15 minutes ignorées sur " + EnumToString(period) + ".");
      return true;
   }
   double ready[1], first[1], second[1];
   string stage = "";
   int error = 0;
   ResetLastError();
   if(CopyBuffer(handle, exitRead ? 4 : 2, shift, 1, ready) != 1)
   {
      stage = exitRead ? "lecture buffer de disponibilité sortie FI" : "lecture buffer de disponibilité";
      error = GetLastError();
   }
   else if(ready[0] != 1.0)
      stage = exitRead ? "calcul de sortie FI en attente" : "calcul du signal en attente";
   else
   {
      ResetLastError();
      if(CopyBuffer(handle, exitRead ? 3 : 0, shift, 1, first) != 1)
      {
         stage = exitRead ? "lecture buffer de sortie FI" : "lecture buffer achat";
         error = GetLastError();
      }
      else if(!exitRead)
      {
         ResetLastError();
         if(CopyBuffer(handle, 1, shift, 1, second) != 1)
         {
            stage = "lecture buffer vente";
            error = GetLastError();
         }
      }
   }
   if(stage != "")
   {
      MultiAlertReaderWarning(index, exitRead, stage, error);
      return false;
   }
   if(iTime(_Symbol, period, 0) != current || iTime(_Symbol, period, shift) != pending)
      return false;
   if(exitRead)
   {
      if(first[0] != EMPTY_VALUE && first[0] != 1.0 && first[0] != -1.0)
      {
         MultiAlertWarning("buffer de sortie FI invalide sur " + EnumToString(period) + ".");
         return false;
      }
      if(first[0] != EMPTY_VALUE && MultiAlertStates[index].lastExitAlertBar != pending)
      {
         if(!EnqueueMultiAlert(StringFormat("SORTIE %s : signal contraire avec FI confirmé sur %s (%s), clôture %s",
                                            first[0] > 0 ? "achat" : "vente", _Symbol,
                                            EnumToString(period), TimeToString(next, TIME_DATE | TIME_MINUTES))))
            return false;
         MultiAlertStates[index].lastExitAlertBar = pending;
      }
      MultiAlertStates[index].pendingExitBar = shift == 1 ? 0 : next;
   }
   else
   {
      if((first[0] != EMPTY_VALUE && !MathIsValidNumber(first[0]))
         || (second[0] != EMPTY_VALUE && !MathIsValidNumber(second[0]))
         || (first[0] != EMPTY_VALUE && second[0] != EMPTY_VALUE))
      {
         MultiAlertWarning("buffers d'entrée invalides ou contradictoires sur " + EnumToString(period) + ".");
         return false;
      }
      if((first[0] != EMPTY_VALUE || second[0] != EMPTY_VALUE)
         && MultiAlertStates[index].lastEntryAlertBar != pending)
      {
         string message = StringFormat("ENTRÉE %s : signal confirmé sur %s (%s), clôture %s",
                                       first[0] != EMPTY_VALUE ? "achat" : "vente", _Symbol,
                                       EnumToString(period), TimeToString(next, TIME_DATE | TIME_MINUTES));
         if(period == _Period && pending == MultiAlertChartEntryTime
            && MultiAlertChartEntryDirection == (first[0] != EMPTY_VALUE ? 1 : -1)
            && MultiAlertChartEntryMessage != "")
            message = MultiAlertChartEntryMessage;
         if(!EnqueueMultiAlert(message))
            return false;
         MultiAlertStates[index].lastEntryAlertBar = pending;
      }
      MultiAlertStates[index].pendingBar = shift == 1 ? 0 : next;
   }
   MultiAlertProgressDirty = true;
   return true;
}

void UpdateMultiAlerts()
{
   if(MQLInfoInteger(MQL_TESTER))
      return;
   if(ArraySize(MultiAlertStates) == 0)
      return;
   for(int i = 0; i < ArraySize(MultiAlertStates); ++i)
   {
      ENUM_TIMEFRAMES period = MultiAlertStates[i].timeframe;
      datetime current = iTime(_Symbol, period, 0);
      if(current <= 0)
      {
         MultiAlertWarning("historique indisponible sur " + EnumToString(period) + ".");
         continue;
      }
      if(MultiAlertStates[i].observedBar == 0)
      {
         MultiAlertStates[i].observedBar = current;
         MultiAlertProgressDirty = true;
      }
      else if(current != MultiAlertStates[i].observedBar)
      {
         if(current < MultiAlertStates[i].observedBar)
         {
            MultiAlertWarning("chronologie inversée sur " + EnumToString(period) + ".");
            continue;
         }
         if(MultiAlertStates[i].pendingBar == 0)
            MultiAlertStates[i].pendingBar = MultiAlertStates[i].observedBar;
         if(MultiAlertStates[i].pendingExitBar == 0)
            MultiAlertStates[i].pendingExitBar = MultiAlertStates[i].observedBar;
         MultiAlertStates[i].observedBar = current;
         MultiAlertProgressDirty = true;
      }
      if(MultiAlertStates[i].handle == INVALID_HANDLE)
      {
         if(!PrepareMultiAlertParameters())
            continue;
         datetime replayFrom = MultiAlertStates[i].observedBar;
         if(MultiAlertStates[i].pendingBar > 0 && MultiAlertStates[i].pendingBar < replayFrom)
            replayFrom = MultiAlertStates[i].pendingBar;
         if(MultiAlertStates[i].pendingExitBar > 0 && MultiAlertStates[i].pendingExitBar < replayFrom)
            replayFrom = MultiAlertStates[i].pendingExitBar;
         MultiAlertParameters[ArraySize(MultiAlertParameters) - 1].integer_value = replayFrom;
         ResetLastError();
         MultiAlertStates[i].handle = IndicatorCreate(_Symbol, period, IND_CUSTOM,
                                                       ArraySize(MultiAlertParameters), MultiAlertParameters);
         if(MultiAlertStates[i].handle == INVALID_HANDLE)
         {
            MultiAlertWarning("création impossible sur " + EnumToString(period) + ".");
            continue;
         }
         double warmup[1];
         CopyBuffer(MultiAlertStates[i].handle, 2, 1, 1, warmup);
      }
      int processedBars = 0;
      datetime lastProcessedBar = 0;
      for(int processed = 0; processed < 64; ++processed)
      {
         datetime entry = MultiAlertStates[i].pendingBar;
         datetime exit = MultiAlertStates[i].pendingExitBar;
         if(entry == 0 && exit == 0)
            break;
         bool exitFirst = exit > 0 && (entry == 0 || exit <= entry);
         datetime nextBar = exitFirst ? exit : entry;
         if(nextBar != lastProcessedBar)
         {
            if(processedBars >= 32)
               break;
            ++processedBars;
            lastProcessedBar = nextBar;
         }
         if(!ProcessMultiAlertCursor(i, exitFirst, current))
            break;
      }
   }
   bool checkpointed = !MultiAlertProgressDirty;
   if(MultiAlertProgressDirty && SaveMultiAlertsCheckpoint())
   {
      MultiAlertProgressDirty = false;
      checkpointed = true;
   }
   if(checkpointed)
      DrainMultiAlerts();
}

void QueueChartZoneChangeAlerts()
{
   bool queued = false;
   for(int i = 0; i < ArraySize(MultiAlertStates); ++i)
   {
      ENUM_TIMEFRAMES period = MultiAlertStates[i].timeframe;
      datetime barTime = iTime(_Symbol, period, 1);
      if(barTime <= 0)
      {
         MultiAlertWarning("bougie clôturée indisponible après changement de zone sur "
                           + EnumToString(period) + ".");
         continue;
      }
      MultiAlertProgressDirty = true;
      if(MultiAlertStates[i].pendingBar == 0)
         MultiAlertStates[i].pendingBar = barTime;
      else if(barTime < MultiAlertStates[i].pendingBar)
         MultiAlertStates[i].pendingBar = barTime;
      if(MultiAlertStates[i].pendingExitBar == 0)
         MultiAlertStates[i].pendingExitBar = barTime;
      else if(barTime < MultiAlertStates[i].pendingExitBar)
         MultiAlertStates[i].pendingExitBar = barTime;
      if(MultiAlertStates[i].handle != INVALID_HANDLE)
         IndicatorRelease(MultiAlertStates[i].handle);
      MultiAlertStates[i].handle = INVALID_HANDLE;
      queued = true;
   }
   if(!queued)
      Print("SilentWolf : aucune unité de temps ne peut être réévaluée après modification de zone.");
}
// END INLINE SilentWolfMultiAlerts.mqh

int OnInit()
{
   if(InpBullishZonePrefix == "" || InpBearishZonePrefix == ""
      || StringFind(InpBullishZonePrefix, InpBearishZonePrefix) == 0
      || StringFind(InpBearishZonePrefix, InpBullishZonePrefix) == 0)
   {
      Print("Préfixes de zones invalides : ils doivent être non vides et distincts, sans chevauchement.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpWickBodyRatio <= 0.0 || InpArrowOffsetRangeRatio < 0.0
      || (InpStructureBreakMode != SW_STRUCTURE_BREAK_CLOSE
          && InpStructureBreakMode != SW_STRUCTURE_BREAK_WICK)
      || InpStopBufferPoints < 0.0
      || InpAtrPeriod < 1 || InpAtrMultiplier < 0.0
      || InpMinRangeAtr < 0.0 || InpMaxSignalAgeBars < 0
      || InpMaxSignalAgeBarsM5 < 0 || InpMaxSignalAgeBarsM15 < 0
      || InpMaxSignalAgeBarsM30 < 0 || InpMaxSignalAgeBarsH1 < 0
      || InpRsiOversold < 0.0 || InpRsiOverbought > 100.0
      || InpRsiOversold >= InpRsiOverbought
      || InpMinWickRangeRatio < 0.0 || InpMinWickRangeRatio > 1.0
      || InpMaxOppositeWickRatio < 0.0 || InpMaxOppositeWickRatio > 1.0
      || InpHaramiCrossMaxBodyRatio < 0.0 || InpHaramiCrossMaxBodyRatio > 1.0
      || !SwSMVInputsValid()
      // A1 : validation des nouveaux inputs, même mécanisme que les autres.
       || InpInsideBarMaxRatio <= 0.0
       || InpZoneHistoryKey == "" || StringLen(InpZoneHistoryKey) > 48
       || StringFind(InpZoneHistoryKey, "\\") >= 0
       || StringFind(InpZoneHistoryKey, "/") >= 0)
      return INIT_PARAMETERS_INCORRECT;

   if(InpForceIndexShortPeriod < 1 || InpForceIndexShortPeriod > 1000
      || InpForceIndexTrendPeriod < 1 || InpForceIndexTrendPeriod > 1000)
   {
      Print("Périodes Force Index invalides : court=", InpForceIndexShortPeriod,
            ", tendance=", InpForceIndexTrendPeriod, ", lecteur interne=", InpInternalBufferOnly,
            " : valeurs attendues entre 1 et 1000.");
      return INIT_PARAMETERS_INCORRECT;
   }

   if(!InpInternalBufferOnly)
   {
      if(AccountInfoInteger(ACCOUNT_LOGIN) <= 0 || AccountInfoString(ACCOUNT_SERVER) == "")
      {
         Print("SilentWolf : identité de compte indisponible pour le verrou de source.");
         return INIT_FAILED;
      }
      ZoneHistoryWriterPath = ZoneHistoryPath();
      ZoneHistoryWriter = SwAcquireZoneWriter(ZoneHistoryWriterPath);
      if(ZoneHistoryWriter == INVALID_HANDLE)
         return INIT_FAILED;
   }

   if(!InpInternalBufferOnly)
   {
      MeasureTableMetrics();
      long chartWidth = ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
      long chartHeight = ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
      TableX = (int)chartWidth - TableTotalWidth() - 12;
      if(TableX < 8)
         TableX = 8;
      TableY = (int)chartHeight - TableTotalHeight() - 12;
      if(TableY < 8)
         TableY = 8;
      double savedX, savedY;
      if(GlobalVariableCheck(TablePositionKey("x"))
         && GlobalVariableCheck(TablePositionKey("y")))
      {
         if(GlobalVariableGet(TablePositionKey("x"), savedX)
            && GlobalVariableGet(TablePositionKey("y"), savedY))
         {
            TableX = (int)MathMax(0, MathMin(savedX, MathMax(0, chartWidth - TableTotalWidth())));
            TableY = (int)MathMax(0, MathMin(savedY, MathMax(0, chartHeight - TableTotalHeight())));
            TablePositionCustomized = true;
         }
         else
            Print("Impossible de restaurer la position du panneau. Erreur: ", GetLastError());
      }
   }

   // C6 : l'ATR est aussi nécessaire au filtre de taille, pas seulement au stop.
   bool atrRequired = InpStopBufferMode == STOP_BUFFER_ATR
                      || InpMinRangeAtr > 0.0;
   if(atrRequired)
      AtrHandle = iATR(_Symbol, _Period, InpAtrPeriod);
   if(atrRequired && AtrHandle == INVALID_HANDLE)
   {
      Print("Impossible de créer les handles RSI/ATR. Erreur: ", GetLastError());
      if(AtrHandle != INVALID_HANDLE)
         IndicatorRelease(AtrHandle);
      return INIT_FAILED;
   }

   if(!InpInternalBufferOnly)
      SwInitHandles();
   else if(!SwPrepareForceExitHandles())
      Print("SilentWolf : initialisation des Force Index en attente : ", GetLastError());
   if(InpEnablePush && MQLInfoInteger(MQL_TESTER))
      Print("Notifications push indisponibles dans le testeur MT5.");
   else if(InpEnablePush && !TerminalInfoInteger(TERMINAL_NOTIFICATIONS_ENABLED))
      Print("Notifications push désactivées dans MT5 : configurez l'onglet Notifications et le MetaQuotes ID.");

   if(!SetIndexBuffer(0, BullishBuffer, INDICATOR_DATA)
      || !SetIndexBuffer(1, BearishBuffer, INDICATOR_DATA)
      || !SetIndexBuffer(2, SignalReadyBuffer, INDICATOR_DATA)
      || !SetIndexBuffer(3, ForceExitBuffer, INDICATOR_DATA)
      || !SetIndexBuffer(4, ForceExitReadyBuffer, INDICATOR_DATA))
   {
      Print("SilentWolf : initialisation des buffers impossible : ", GetLastError());
      return INIT_FAILED;
   }
   ArraySetAsSeries(BullishBuffer, true);
   ArraySetAsSeries(BearishBuffer, true);
   ArraySetAsSeries(SignalReadyBuffer, true);
   ArraySetAsSeries(ForceExitBuffer, true);
   ArraySetAsSeries(ForceExitReadyBuffer, true);
   for(int plot = 2; plot < 5; ++plot)
   {
      ResetLastError();
      if(!PlotIndexSetInteger(plot, PLOT_SHOW_DATA, false))
      {
         PrintFormat("SilentWolf : masquage du plot d'alerte %d impossible : %d ; calcul maintenu.",
                     plot, GetLastError());
      }
   }
   PlotIndexSetDouble(0, PLOT_EMPTY_VALUE, EMPTY_VALUE);
   PlotIndexSetDouble(1, PLOT_EMPTY_VALUE, EMPTY_VALUE);
   IndicatorSetInteger(INDICATOR_DIGITS, _Digits);
   IndicatorSetString(INDICATOR_SHORTNAME, "silentwolfforex");
   if(InpInternalBufferOnly)
      return INIT_SUCCEEDED;
   if(InpInternalVisualAlerts)
   {
      Print("SilentWolf : InpInternalVisualAlerts est réservé aux instances internes.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(!InitMultiAlerts())
      return INIT_PARAMETERS_INCORRECT;
   if(!SwDeleteLegacyOverlays(AutoLiquidityPrefix, "SilentWolfLiquidityForex_",
                              "SilentWolfSwingSweepForex_", "PatternFusionPinBarSweepForex_"))
      return INIT_FAILED;
   Print("PinBarFusion : seuls les signaux couverts par l'archive chronologique des zones "
         "sont calculés ; l'historique antérieur n'est pas reconstitué.");

   // C11 : CHARTEVENT_OBJECT_CREATE et CHARTEVENT_OBJECT_DELETE ne sont
   // délivrés que si CHART_EVENT_OBJECT_CREATE / _DELETE sont vrais pour le
   // graphique. Source : « Types of Chart Events - Chart Constants - MQL5
   // Reference » (https://www.mql5.com/en/docs/constants/chartconstants/
   // enum_chartevents, consultée le 2026-11-12) : « Graphical object created
   // (if CHART_EVENT_OBJECT_CREATE=true is set for the chart) », idem pour
   // DELETE. Les deux propriétés sont de type bool et figurent dans la liste
   // ChartSetInteger / ChartGetInteger : « Chart Properties - Chart Constants
   // - MQL5 Reference » (https://www.mql5.com/en/docs/constants/chartconstants/
   // enum_chart_property, consultée le 2026-11-12) ; cette page ne les marque
   // pas « r/o » et ne documente PAS leur valeur par défaut. Le défaut false
   // n'est affirmé que par le MQL5 Book, source secondaire : « Event-related
   // chart properties » (https://www.mql5.com/en/book/applications/events/
   // events_properties) : « By default, all properties have the false value ».
   //
   // P5 : la propriété appartient au GRAPHIQUE, pas au programme. Le MQL5 Book
   // (même page, source secondaire) précise qu'une modification « affects all
   // other programs running on the same chart and remains in effect even after
   // the original program terminates ». On ne force donc que ce qui était
   // faux, on mémorise ce qu'on a changé, et OnDeinit ne restaurera que cela.
   // Risque assumé, non supprimable en MQL5 (aucun comptage de références) :
   //  - si un autre programme du graphique avait DÉJÀ activé ces événements,
   //    notre lecture renvoie true, on ne touche à rien, rien ne sera
   //    restauré (cas sain) ;
   //  - mais si un autre programme les active APRÈS nous sans les avoir lus,
   //    notre restauration au retrait de l'indicateur les lui coupera.
   ChartEventCreateForced = false;
   ChartEventDeleteForced = false;
   if(ChartGetInteger(0, CHART_EVENT_OBJECT_CREATE) == 0)
      ChartEventCreateForced = ChartSetInteger(0, CHART_EVENT_OBJECT_CREATE,
                                               true);
   if(ChartGetInteger(0, CHART_EVENT_OBJECT_DELETE) == 0)
      ChartEventDeleteForced = ChartSetInteger(0, CHART_EVENT_OBJECT_DELETE,
                                               true);
   if(ChartGetInteger(0, CHART_EVENT_OBJECT_CREATE) != 0
      && ChartGetInteger(0, CHART_EVENT_OBJECT_DELETE) != 0)
      DelayedObservationStart = TimeTradeServer();
   if(DelayedObservationStart <= 0)
      Print("SilentWolf : événements de zones indisponibles ; marqueurs tardifs désactivés.");
   int drawingResult = DrawingInit();
   if(drawingResult != INIT_SUCCEEDED)
      return drawingResult;
   if(!EventSetTimer(5))
   {
      Print("Impossible de démarrer le timer des sessions. Erreur: ", GetLastError());
      DrawingDeinit();
      return INIT_FAILED;
   }
   DrawTradingSessions();
   MultiAlertProgressDirty = true;
   if(SaveMultiAlertsCheckpoint())
      MultiAlertProgressDirty = false;
   return INIT_SUCCEEDED;
}

int OnCalculate(const int rates_total, const int prev_calculated,
                const datetime &time[], const double &open[],
                const double &high[], const double &low[],
                const double &close[], const long &tick_volume[],
                const long &volume[], const int &spread[])
{
   if(rates_total < 5)
      return 0;
   ForceExitBuffer[0] = EMPTY_VALUE;
   ForceExitReadyBuffer[0] = 0.0;

   if(!EnsureZoneWriterIdentity())
   {
      SignalReadyBuffer[1] = 0.0;
      return 0;
   }
   ArraySetAsSeries(time, true);
   ArraySetAsSeries(open, true);
   ArraySetAsSeries(high, true);
   ArraySetAsSeries(low, true);
   ArraySetAsSeries(close, true);
   if(!InpInternalBufferOnly)
   {
      SwUpdatePreviousDailyLevels("SilentWolfPreviousDailyForex_", PERIOD_D1);
      SwUpdatePreviousDailyLevels("SilentWolfPreviousWeeklyForex_", PERIOD_W1);
      SwUpdatePreviousDailyLevels("SilentWolfPreviousMonthlyForex_", PERIOD_MN1);
   }

   if(!SwSupportsSignals())
   {
      if(prev_calculated == 0)
      {
         ArrayInitialize(BullishBuffer, EMPTY_VALUE);
         ArrayInitialize(BearishBuffer, EMPTY_VALUE);
         ArrayInitialize(SignalReadyBuffer, EMPTY_VALUE);
         ArrayInitialize(ForceExitBuffer, EMPTY_VALUE);
         ArrayInitialize(ForceExitReadyBuffer, EMPTY_VALUE);
      }
      int unsupportedBars = InpInternalBufferOnly && prev_calculated == 0 ? rates_total : 2;
      for(int bar = 0; bar < unsupportedBars; ++bar)
      {
         BullishBuffer[bar] = EMPTY_VALUE;
         BearishBuffer[bar] = EMPTY_VALUE;
         SignalReadyBuffer[bar] = 1.0;
         ForceExitBuffer[bar] = EMPTY_VALUE;
         ForceExitReadyBuffer[bar] = 1.0;
      }
      if(prev_calculated == 0 || LastBarTime != time[0])
      {
         LastBarTime = time[0];
         if(!InpInternalBufferOnly)
         {
            SwInfoForceContext = true;
            SwRefreshInfo();
            SwInfoForceContext = false;
         }
         if(InpShowTable && !InpInternalBufferOnly) UpdateSignalTable();
      }
      return rates_total;
   }

   bool firstCalculation = LastBarTime == 0;
   if(!FlushPendingZoneHistoryEvents() || !SwZoneHistoryUnblocked(ZoneHistoryPath()))
   {
      SignalsDirty = true;
      SignalReadyBuffer[1] = 0.0;
      return 0;
   }
   bool newBar = !firstCalculation && time[0] != LastBarTime;
   bool missedBars = false;
   // C8 : l'alerte de la barre est mémorisée dès sa détection. Elle n'est
   // consommée qu'une fois le recalcul mené à bien, donc un échec de
   // RefreshChartZones() ne la perd plus.
   if(newBar)
   {
      int previousBarShift = iBarShift(_Symbol, _Period, LastBarTime, true);
      if(previousBarShift > 1)
      {
         missedBars = true;
         PrintFormat("SilentWolf : %d barres intermédiaires à rejouer par les lecteurs d'alertes.",
                     previousBarShift - 1);
      }
      PendingNewBarAlert = true;
      NextDataRetryMs = 0;
   }
   if(newBar)
   {
      bool zonesChanged = false;
      if(!RefreshZonesIfChanged(zonesChanged))
      {
         SignalsDirty = true;
         SignalReadyBuffer[1] = 0.0;
         return 0;
      }
      if(zonesChanged)
         SignalsDirty = true;
   }
   if(IndicatorRetryDue())
      SignalsDirty = true;
   bool fullRecalculation = prev_calculated == 0 || SignalsDirty || missedBars
                            || (newBar && !PositionStateInitialized);
   bool recalculateSignals = fullRecalculation || newBar || PendingNewBarAlert;
   if(!recalculateSignals && LatestSignalTime > 0)
   {
      int shift = iBarShift(_Symbol, _Period, LatestSignalTime, true);
      if(shift < 1)
         recalculateSignals = true;
      else if(!IndicatorDataPending && LatestSignalStatus != "SORTIE CONTRAIRE"
              && LatestSignalStatus != "n/d (HISTORIQUE)")
      {
         string status = SignalStatus(shift, LatestSignalDirection, LatestEntry1Price,
                                      LatestStopPrice, LatestTakeProfit1,
                                      LatestTakeProfit2, high, low);
         if(status != LatestSignalStatus)
         {
            LatestSignalStatus = status;
            if(!SignalCanBeTracked(status) && ActiveSignalTime == LatestSignalTime)
            {
               ActiveSignalDirection = 0;
               ActiveSignalTime = 0;
            }
            if(InpShowTable && !InpInternalBufferOnly) UpdateSignalTable();
         }
      }
   }
   if(!recalculateSignals)
      return rates_total;

   if(!BuildStructuralSwings(rates_total, time, high, low, close))
   {
      SignalsDirty = true;
      SignalReadyBuffer[1] = 0.0;
      return 0;
   }
   if(!InpInternalBufferOnly)
   {
      SwUpdateMarketStructureContext(rates_total, time, high, low, close, fullRecalculation);
      SwSMVUpdateContext(rates_total, time, close);
   }

   // C-R1 : l'alerte d'ENTRÉE est armée UNIQUEMENT à l'ouverture d'une
   // nouvelle barre (newBar, ou premier calcul pour un chargement à chaud).
   // Les recalculs en cours de barre (SignalsDirty, par exemple après une
   // modification de zone) ne réarment PAS ; ils peuvent seulement rattraper
   // une alerte armée non encore consommée (données manquantes à l'ouverture).
   if(newBar || firstCalculation)
      EntryAlertArmedBarTime = time[1];
   // InpAlertOnZoneChange = true rétablit le comportement P3 antérieur :
   // tout recalcul complet peut armer l'alerte pour la barre de confirmation
   // courante.
   if(InpAlertOnZoneChange && fullRecalculation)
      EntryAlertArmedBarTime = time[1];

   int oldestSignalIndex = rates_total - 2;
   int previousShift = LatestSignalTime > 0
                       ? iBarShift(_Symbol, _Period, LatestSignalTime, true) : -1;
   datetime previousTime = LatestSignalTime;
   int previousDirection = LatestSignalDirection;
   string previousName = LatestSignalName;
   int previousPatternLength = LatestPatternLength;
   double previousEntry = LatestEntry1Price;
   double previousRisk = LatestEntry1Risk;
   double previousStop = LatestStopPrice;
   double previousTakeProfit1 = LatestTakeProfit1;
   double previousTakeProfit2 = LatestTakeProfit2;

   if(fullRecalculation)
   {
      // C8 : en cas d'échec, LastBarTime n'est pas avancé, donc newBar reste
      // vrai au tick suivant et le recalcul est bien retenté.
      if(!RefreshChartZones())
      {
         SignalsDirty = true;
         SignalReadyBuffer[1] = 0.0;
         return 0;
      }
      ResetZoneHistoryReplay();
      ResetPatternZoneCaches();
      ArrayInitialize(BullishBuffer, EMPTY_VALUE);
      ArrayInitialize(BearishBuffer, EMPTY_VALUE);
      ArrayInitialize(SignalReadyBuffer, EMPTY_VALUE);
      ArrayInitialize(ForceExitBuffer, EMPTY_VALUE);
      ArrayInitialize(ForceExitReadyBuffer, EMPTY_VALUE);
      ForceExitBuffer[0] = EMPTY_VALUE;
      ForceExitReadyBuffer[0] = 0.0;
   }
   else
   {
      // Effacer aussi la flèche précédente si elle est hors de la plage rescannée.
      if(!InpInternalBufferOnly && previousShift >= 0 && previousShift < rates_total)
      {
         BullishBuffer[previousShift] = EMPTY_VALUE;
         BearishBuffer[previousShift] = EMPTY_VALUE;
      }
      // Seul le dernier signal est publié ; le nouvel emplacement et sa
      // barre précédente suffisent en plus de previousShift ci-dessus.
      int clearUpperBound = MathMin(rates_total - 1, 1);
      for(int index = 0; index <= clearUpperBound; ++index)
      {
         BullishBuffer[index] = EMPTY_VALUE;
         BearishBuffer[index] = EMPTY_VALUE;
      }
   }
   // C8 : la barre est acquise, l'horodatage peut avancer.
   LastBarTime = time[0];
   // P3 (a) : au tout premier calcul, la barre de confirmation déjà fermée est
   // marquée comme déjà traitée, en ENTRÉE comme en SORTIE. Sans ce marquage,
   // les déclencheurs d'alerte émettraient une alerte pour un signal purement
   // historique au chargement de l'indicateur.
   if(firstCalculation)
   {
      LastEntryAlertBarTime = time[1];
      LastExitProcessedBarTime = time[1];
   }
   SignalsDirty = false;
   IndicatorDataPending = false;
   ContextDataPending = false;
   HistoricalSignalGapIndex = 0;
   LatestSignalTime = 0;
   LatestSignalStatus = "--";
   LatestEntry1Price = 0.0;
   LatestEntry1Risk = EMPTY_VALUE;
   LatestSignalDirection = 0;
   LatestSignalName = "";
   LatestPatternLength = 0;
   LatestStopPrice = EMPTY_VALUE;
   LatestTakeProfit1 = EMPTY_VALUE;
   LatestTakeProfit2 = EMPTY_VALUE;
   int latestSignalIndex = -1;
   if(fullRecalculation)
   {
      ArrayInitialize(RejectedByReason, 0);
      FoundPatternCount = 0;
      AcceptedSignalCount = 0;
      UnclassifiedRejectionCount = 0;
      if(!InpInternalBufferOnly)
      {
         LatestDelayedRelease = 0;
         LatestDelayedDirection = 0;
      }
   }
   bool currentBarEntrySignal = false;
   int currentBarEntryDirection = 0;
   string currentBarEntryName = "";
   int currentBarEntryPatternIndex = -1;
   datetime replayPreviousTime = fullRecalculation ? 0 : ReplayPreviousSignalTime;
   int replayPreviousDirection = fullRecalculation ? 0 : ReplayPreviousSignalDirection;
   bool replayPreviousKnown = fullRecalculation ? true : ReplayPreviousSignalKnown;
   bool trackedSignalFound = false;
   bool trackedSignalActive = false;
   bool unknownInitialStatus = false;
   datetime latestActiveTime = 0;
   int latestActiveDirection = 0;

   int searchOldestIndex = OldestZoneSignalIndex(oldestSignalIndex, time);
   // La structure est reconstruite sur tout l'historique ; les zones ne sont
   // rejouées en entier qu'au calcul complet.
   int scanOldestIndex = fullRecalculation ? searchOldestIndex : 1;
   if(InpInternalBufferOnly && fullRecalculation)
      for(int i = oldestSignalIndex; i > scanOldestIndex; --i)
         SwPublishReplayBar(i, time[i], 0, true,
                            replayPreviousTime, replayPreviousDirection, replayPreviousKnown);
   for(int i = scanOldestIndex; i >= 1; --i)
   {
      datetime confirmationCloseTime = time[i - 1];
      if(!ApplyZoneHistoryUntil(confirmationCloseTime))
      {
         SignalsDirty = true;
         if(InpInternalBufferOnly)
         {
            ArrayInitialize(SignalReadyBuffer, 0.0);
            ArrayInitialize(ForceExitReadyBuffer, 0.0);
         }
         SignalReadyBuffer[1] = 0.0;
         return 0;
      }
      if(!InpInternalBufferOnly && StructuralDirection[i] != 0)
      {
         int delayedDirection, delayedPatternIndex, delayedLength;
         string delayedName;
         if(FindDelayedStructuralSignal(i, rates_total, time, open, high, low,
                                        close, delayedDirection, delayedPatternIndex,
                                        delayedLength, delayedName))
         {
            LatestDelayedRelease = confirmationCloseTime;
            LatestDelayedPattern = time[delayedPatternIndex];
            int delayedExtreme = StructuralExtremeIndex[i];
            LatestDelayedExtremeTime = time[delayedExtreme];
            LatestDelayedPrice = delayedDirection > 0
                                 ? low[delayedExtreme] - AdaptiveArrowOffset(high[delayedExtreme] - low[delayedExtreme])
                                 : high[delayedExtreme] + AdaptiveArrowOffset(high[delayedExtreme] - low[delayedExtreme]);
            LatestDelayedDirection = delayedDirection;
            LatestDelayedName = delayedName;
         }
      }
      int direction, patternIndex, patternLength;
      string patternName;
      double signalStopPrice = EMPTY_VALUE;
      // P1 : recherche d'ENTRÉE -> requireZone = true, applyStopCheck = true.
      // Les inside bars sont toujours admises en entrée.
      CandidateRejection = REJECT_NONE;
      CandidatePatternFound = false;
      ulong readFailuresBefore = SignalReadFailureSerial;
      bool accepted = FindConfirmedSignal(i, rates_total, time, open, high, low, close,
                                        true, true, true, direction, patternIndex,
                                        patternLength, patternName, signalStopPrice);
      if(InpInternalBufferOnly)
         SwPublishReplayBar(i, time[i], accepted ? direction : 0,
                            !IndicatorDataPending && SignalReadFailureSerial == readFailuresBefore,
                            replayPreviousTime, replayPreviousDirection, replayPreviousKnown);
      if(fullRecalculation && CandidatePatternFound)
      {
         ++FoundPatternCount;
         if(!accepted && CandidateRejection > REJECT_NONE && CandidateRejection <= REJECT_FORCE)
            ++RejectedByReason[(int)CandidateRejection];
         else if(!accepted)
            ++UnclassifiedRejectionCount;
      }
      if(!accepted)
         continue;

      if(fullRecalculation)
         ++AcceptedSignalCount;

      if(i == 1)
      {
         currentBarEntrySignal = true;
         currentBarEntryDirection = direction;
         currentBarEntryName = patternName;
         currentBarEntryPatternIndex = patternIndex;
      }

      // C3/C13 : le stop vient de FindConfirmedSignal, déjà calculé avant le
      // tracé de la flèche. Plus de second appel à CalculateStopPrice.
      double stopPrice = signalStopPrice;
      double entry1 = SignalEntryPrice(i, open, high, low, close);
      double entry1Risk = stopPrice == EMPTY_VALUE
                          ? EMPTY_VALUE : EstimateLoss(entry1, stopPrice, direction);

      int maxAge = EffectiveMaxSignalAgeBars();
      bool trackCandidate = time[i] == ActiveSignalTime && direction == ActiveSignalDirection;
      bool initializeCandidate = !PositionStateInitialized
                                 && (maxAge <= 0 || i - 1 <= maxAge);
      if(trackCandidate || initializeCandidate)
      {
         double candidateTp1 = EMPTY_VALUE;
         double candidateTp2 = EMPTY_VALUE;
         bool targetsReady = ContextTargetsAtSignal(entry1, stopPrice, direction, time[i - 1], i,
                                                    candidateTp1, candidateTp2);
         string candidateStatus = targetsReady
                                  ? SignalStatus(i, direction, entry1, stopPrice,
                                                 candidateTp1, candidateTp2, high, low)
                                  : "n/d (HISTORIQUE)";
         if(trackCandidate)
         {
            trackedSignalFound = true;
            trackedSignalActive = SignalCanBeTracked(candidateStatus);
         }
         bool oppositeExit = false;
         if(initializeCandidate && SignalCanBeTracked(candidateStatus))
            oppositeExit = HasOppositeExit(i, direction, rates_total, time, open, high, low, close);
         bool unknownExit = HistoricalSignalGapIndex > 0 && HistoricalSignalGapIndex < i;
         bool unknownStatus = StringFind(candidateStatus, "n/d (") == 0
                              && candidateStatus != "n/d (ASK)";
         if(initializeCandidate && (unknownStatus || unknownExit))
            unknownInitialStatus = true;
         if(initializeCandidate && SignalCanBeTracked(candidateStatus)
            && !oppositeExit && !unknownExit)
         {
            latestActiveTime = time[i];
            latestActiveDirection = direction;
         }
      }

      latestSignalIndex = i;
      LatestSignalTime = time[i];
      LatestEntry1Price = entry1;
      LatestEntry1Risk = entry1Risk;
      LatestSignalDirection = direction;
      LatestSignalName = patternName;
      LatestPatternLength = patternLength;
      LatestStopPrice = stopPrice;
   }


   if(HistoricalSignalGapIndex > 0 && latestSignalIndex > HistoricalSignalGapIndex)
   {
      latestSignalIndex = -1;
      LatestSignalTime = 0;
      LatestSignalDirection = 0;
      LatestSignalName = "";
      LatestPatternLength = 0;
      LatestEntry1Price = 0.0;
      LatestEntry1Risk = EMPTY_VALUE;
      LatestStopPrice = EMPTY_VALUE;
   }
   int initialMaxAge = EffectiveMaxSignalAgeBars();
   if(HistoricalSignalGapIndex > 0
      && (initialMaxAge <= 0 || HistoricalSignalGapIndex - 1 <= initialMaxAge))
      unknownInitialStatus = true;

    int displayedIndex = DisplayedSignalIndex(latestSignalIndex,
                                              (fullRecalculation && (!InpInternalBufferOnly || InpInternalVisualAlerts))
                                              || (HistoricalSignalGapIndex > 0 && previousShift > HistoricalSignalGapIndex)
                                              ? -1 : previousShift,
                                              scanOldestIndex);
   if(displayedIndex != latestSignalIndex)
   {
      latestSignalIndex = displayedIndex;
      LatestSignalTime = previousTime;
      LatestSignalDirection = previousDirection;
      LatestSignalName = previousName;
      LatestPatternLength = previousPatternLength;
      LatestEntry1Price = previousEntry;
      LatestEntry1Risk = previousRisk;
      LatestStopPrice = previousStop;
      LatestTakeProfit1 = previousTakeProfit1;
      LatestTakeProfit2 = previousTakeProfit2;
   }
   if(latestSignalIndex >= 1)
   {
      bool targetsReady = ContextTargetsAtSignal(LatestEntry1Price, LatestStopPrice, LatestSignalDirection,
                                                time[latestSignalIndex - 1], latestSignalIndex,
                                                LatestTakeProfit1, LatestTakeProfit2);
      LatestSignalStatus = targetsReady
                           ? SignalStatus(latestSignalIndex, LatestSignalDirection,
                                          LatestEntry1Price, LatestStopPrice,
                                          LatestTakeProfit1, LatestTakeProfit2, high, low)
                           : "n/d (HISTORIQUE)";
      if(SignalCanBeTracked(LatestSignalStatus))
      {
         if(HasOppositeExit(latestSignalIndex, LatestSignalDirection, rates_total,
                            time, open, high, low, close))
            LatestSignalStatus = "SORTIE CONTRAIRE";
         else if(HistoricalSignalGapIndex > 0 && HistoricalSignalGapIndex < latestSignalIndex)
            LatestSignalStatus = "n/d (HISTORIQUE)";
      }
      if(previousShift > oldestSignalIndex && ActiveSignalTime == LatestSignalTime
         && ActiveSignalDirection == LatestSignalDirection)
      {
         trackedSignalFound = true;
         trackedSignalActive = SignalCanBeTracked(LatestSignalStatus);
      }
   }

   if(fullRecalculation)
      PrintFormat("SilentWolf : patterns=%d acceptes=%d non classes=%d swing=%d zone=%d confirmation=%d stop=%d geometrie=%d donnees=%d range=%d force=%d",
                  FoundPatternCount, AcceptedSignalCount,
                  UnclassifiedRejectionCount, RejectedByReason[REJECT_SWING],
                  RejectedByReason[REJECT_ZONE], RejectedByReason[REJECT_CONFIRMATION],
                  RejectedByReason[REJECT_STOP], RejectedByReason[REJECT_GEOMETRY],
                  RejectedByReason[REJECT_DATA], RejectedByReason[REJECT_RANGE],
                  RejectedByReason[REJECT_FORCE]);

   if(!SwZoneHistoryUnblocked(ZoneHistoryPath()))
   {
      SignalsDirty = true;
      if(InpInternalBufferOnly)
      {
         ArrayInitialize(SignalReadyBuffer, 0.0);
         ArrayInitialize(ForceExitReadyBuffer, 0.0);
      }
      SignalReadyBuffer[1] = 0.0;
      return 0;
   }
   if(!InpInternalBufferOnly)
   {
      SwInfoForceContext = fullRecalculation || newBar;
      SwRefreshInfo();
      SwInfoForceContext = false;
   }
   if(!IndicatorDataPending && ActiveSignalDirection != 0
      && (!trackedSignalFound || !trackedSignalActive))
   {
      ActiveSignalDirection = 0;
      ActiveSignalTime = 0;
   }

   if(HistoricalSignalGapIndex > 0
      && (initialMaxAge <= 0 || HistoricalSignalGapIndex - 1 <= initialMaxAge))
      unknownInitialStatus = true;
   if(!IndicatorDataPending && !PositionStateInitialized && !unknownInitialStatus)
   {
      ActiveSignalDirection = latestActiveDirection;
      ActiveSignalTime = latestActiveTime;
      PositionStateInitialized = true;
   }

   if(!InpInternalBufferOnly)
   {
      UpdatePatternArrow(latestSignalIndex, LatestPatternLength, LatestSignalDirection,
                         rates_total, time, high, low);
      UpdateDelayedStructuralMarker();
      UpdateSignalTable();
   }

   if(InpInternalBufferOnly)
   {
      ReplayPreviousSignalTime = replayPreviousTime;
      ReplayPreviousSignalDirection = replayPreviousDirection;
      ReplayPreviousSignalKnown = replayPreviousKnown;
      if(IndicatorDataPending)
      {
         SignalReadyBuffer[1] = 0.0;
         ForceExitReadyBuffer[1] = 0.0;
      }
   }

   // C8 : PendingNewBarAlert est consommé ici, après un recalcul complet.
   PendingNewBarAlert = false;
   int confirmationIndex = 1;

   // P3 (a) étendu à la SORTIE : l'évaluation de sortie n'est plus
   // conditionnée par PendingNewBarAlert mais par la barre de confirmation
   // déjà traitée. L'évaluation est idempotente.
   if(LastExitProcessedBarTime != time[confirmationIndex])
   {
      int direction, patternIndex, patternLength;
      string patternName;
      double alertStopPrice;

      // P1 : recherche de SORTIE -> requireZone = false ET
      // applyStopCheck = false. Les inside bars ne déclenchent pas de sortie.
      bool confirmedPattern = FindConfirmedSignal(confirmationIndex, rates_total,
                                                   time, open, high, low, close,
                                                   false, false,
                                                   false,
                                                   direction, patternIndex,
                                                   patternLength, patternName,
                                                   alertStopPrice);
      if(!IndicatorDataPending && confirmedPattern && ActiveSignalDirection != 0
         && direction != ActiveSignalDirection)
      {
         LastExitProcessedBarTime = time[confirmationIndex];
         ActiveSignalDirection = 0;
         ActiveSignalTime = 0;
      }
   }

   // P3 (a) + C-R1 : l'alerte d'ENTRÉE est émise uniquement si la barre de
   // confirmation courante est ARMÉE. Le marquage EntryAlertArmedBarTime
   // n'est posé qu'à l'ouverture d'une barre ; les recalculs en cours de
   // barre ne peuvent donc que rattraper une alerte armée non consommée
   // (données manquantes à l'ouverture), jamais en émettre une nouvelle pour
   // la même barre fermée. Une fois la passe achevée avec des données
   // exploitables, le marqueur d'armement est consommé, ET
   // LastEntryAlertBarTime est posé : aucun doublon possible, ni par
   // recalcul complet ultérieur ni par relance.
   if(!IndicatorDataPending && currentBarEntrySignal
      && EntryAlertArmedBarTime == time[confirmationIndex]
      && LastEntryAlertBarTime != time[confirmationIndex])
   {
      LastEntryAlertBarTime = time[confirmationIndex];
      // P3 : l'entrée de cette barre est traitée, la question de la sortie
      // de la même barre est réglée.
      LastExitProcessedBarTime = time[confirmationIndex];
      EntryAlertArmedBarTime = 0;
      if(LatestSignalTime == time[confirmationIndex] && SignalCanBeTracked(LatestSignalStatus))
      {
         ActiveSignalDirection = LatestSignalDirection;
         ActiveSignalTime = LatestSignalTime;
      }
      else
      {
         ActiveSignalDirection = 0;
         ActiveSignalTime = 0;
      }
      if(!InpInternalBufferOnly)
      {
         int direction = currentBarEntryDirection;
         string patternLabel = SignalDisplayName(currentBarEntryName, direction);
         double rsi7 = EMPTY_VALUE, rsi14 = EMPTY_VALUE;
         SwRead(SwRsi7[0], currentBarEntryPatternIndex, rsi7);
         SwRead(SwRsi14[0], currentBarEntryPatternIndex, rsi14);
         string side = direction > 0 ? "achat" : "vente";
         bool strengthened = IsRsiStrengthened(direction, rsi7, rsi14);
         string rsiStatus = rsi7 == EMPTY_VALUE || rsi14 == EMPTY_VALUE
                            ? "qualité RSI indisponible"
                            : (strengthened ? "signal renforcé" : "signal standard");
         MultiAlertChartEntryTime = time[confirmationIndex];
         MultiAlertChartEntryDirection = direction;
         MultiAlertChartEntryMessage = StringFormat("ENTRÉE %s : %s confirmé sur %s (%s), RSI7=%s RSI14=%s, %s",
                                                     side, patternLabel, _Symbol,
                                                     EnumToString((ENUM_TIMEFRAMES)_Period),
                                                     rsi7 == EMPTY_VALUE ? "n/d" : DoubleToString(rsi7, 1),
                                                     rsi14 == EMPTY_VALUE ? "n/d" : DoubleToString(rsi14, 1),
                                                     rsiStatus);
         if(InpAlertOnZoneChange && !newBar && !firstCalculation)
            QueueChartZoneChangeAlerts();
      }
   }

   if(latestSignalIndex >= 1 && !InpInternalBufferOnly)
   {
      if(LatestSignalDirection > 0)
         BullishBuffer[latestSignalIndex] = low[latestSignalIndex]
                                            - AdaptiveArrowOffset(high[latestSignalIndex] - low[latestSignalIndex]);
      else
         BearishBuffer[latestSignalIndex] = high[latestSignalIndex]
                                            + AdaptiveArrowOffset(high[latestSignalIndex] - low[latestSignalIndex]);
   }

   // C-R1 : consommation de l'armement quand la passe s'achève sans alerte
   // émise (pas de signal, ou signal déjà alerté). IndicatorDataPending est
   // faux quand toutes les données sont exploitables ; s'il reste vrai,
   // l'armement persiste et la prochaine relance pourra émettre
   // l'alerte en rattrapage.
   if(EntryAlertArmedBarTime == time[confirmationIndex] && !IndicatorDataPending)
      EntryAlertArmedBarTime = 0;

   if(IndicatorDataPending || ContextDataPending)
      NextDataRetryMs = GetTickCount64() + 5000;
   else
      NextDataRetryMs = 0;

   if(!InpInternalBufferOnly)
      SignalReadyBuffer[1] = IndicatorDataPending ? 0.0 : 1.0;
   return rates_total;
}

void OnChartEvent(const int id, const long &lparam,
                  const double &dparam, const string &sparam)
{
   if(id == CHARTEVENT_OBJECT_CREATE || id == CHARTEVENT_OBJECT_DELETE
      || id == CHARTEVENT_OBJECT_CHANGE || id == CHARTEVENT_OBJECT_DRAG)
   {
      if(sparam == TablePanelName || sparam == TableHandleName || sparam == TableTitleName
         || StringFind(sparam, TableCellPrefix) == 0)
         TableRenderCacheValid = false;
   }
   if(id == CHARTEVENT_OBJECT_DELETE)
   {
      if(StringFind(sparam, "SilentWolfPreviousDaily") == 0)
         SwPreviousDailyCacheInvalid = true;
      else if(StringFind(sparam, "SilentWolfPreviousWeekly") == 0)
         SwPreviousWeeklyCacheInvalid = true;
      else if(StringFind(sparam, "SilentWolfPreviousMonthly") == 0)
         SwPreviousMonthlyCacheInvalid = true;
   }
   bool manualZone = StringFind(sparam, InpBullishZonePrefix) == 0
                     || StringFind(sparam, InpBearishZonePrefix) == 0;
   if(!manualZone && (StringFind(sparam, AutoLiquidityPrefix) == 0
      || StringFind(sparam, "SilentWolfLiquidityForex_") == 0
      || StringFind(sparam, "SilentWolfSwingSweepForex_") == 0
      || StringFind(sparam, "PatternFusionPinBarSweepForex_") == 0))
      return;
   if(!InpInternalBufferOnly)
      DrawingChartEvent(id, lparam, dparam, sparam);
   if(!InpInternalBufferOnly && id == CHARTEVENT_OBJECT_DRAG && sparam == TableHandleName)
   {
      TableX = (int)ObjectGetInteger(0, TableHandleName, OBJPROP_XDISTANCE);
      TableY = (int)ObjectGetInteger(0, TableHandleName, OBJPROP_YDISTANCE);

      long chartWidth = ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
      long chartHeight = ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
      int maxX = (int)chartWidth - TableTotalWidth();
      int maxY = (int)chartHeight - TableTotalHeight();
      if(maxX < 0) maxX = 0;
      if(maxY < 0) maxY = 0;
      if(TableX < 0) TableX = 0;
      if(TableY < 0) TableY = 0;
      if(TableX > maxX) TableX = maxX;
      if(TableY > maxY) TableY = maxY;

      ObjectSetInteger(0, TableHandleName, OBJPROP_SELECTED, false);
      TablePositionCustomized = true;
      if(GlobalVariableSet(TablePositionKey("x"), TableX) == 0
         || GlobalVariableSet(TablePositionKey("y"), TableY) == 0)
         Print("Impossible d'enregistrer la position du panneau. Erreur: ", GetLastError());
      UpdateSignalTable();
      return;
   }
   if(!InpInternalBufferOnly && id == CHARTEVENT_CHART_CHANGE)
   {
      long chartWidth = ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
      long chartHeight = ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
      int maxX = (int)chartWidth - TableTotalWidth() - 12;
      int maxY = (int)chartHeight - TableTotalHeight() - 12;
      if(maxX < 0) maxX = 0;
      if(maxY < 0) maxY = 0;
      if(TablePositionCustomized)
      {
         if(TableX > maxX) TableX = maxX;
         if(TableY > maxY) TableY = maxY;
      }
      else
      {
         TableX = maxX;
         TableY = maxY;
      }
      // B4 : le rendu réapplique l'auto-compaction (TableSectionCount lit
      // CHART_HEIGHT_IN_PIXELS à chaque appel).
      UpdateSignalTable();
      return;
   }

   if(id == CHARTEVENT_OBJECT_CREATE || id == CHARTEVENT_OBJECT_DELETE
      || id == CHARTEVENT_OBJECT_CHANGE || id == CHARTEVENT_OBJECT_DRAG)
   {
      // Seuls les préfixes des zones directionnelles déclenchent un recalcul.
      //
      // P7 : cas du renommage manuel. NON CONFIRMÉ par la documentation
      // officielle. La page « OnChartEvent - Event Handling - MQL5 Reference »
      // (https://www.mql5.com/en/docs/event_handlers/onchartevent, consultée
      // le 2026-11-12) indique seulement que sparam porte le nom de l'objet
      // créé, modifié ou supprimé ; elle ne dit rien du renommage. Le MQL5
      // Book, source secondaire, affirme : « When renaming an object manually
      // (from the properties dialog), the terminal generates a sequence of
      // events CHARTEVENT_OBJECT_DELETE, CHARTEVENT_OBJECT_CREATE,
      // CHARTEVENT_OBJECT_CHANGE » (« Graphical object events »,
      // https://www.mql5.com/en/book/applications/events/events_objects). Si
      // cette séquence est exacte, un renommage vers OU depuis le préfixe
      // produit au moins un événement ; mais AUCUNE source consultée ne
      // précise si chaque événement porte l'ancien ou le nouveau nom. Le
      // filtre ci-dessous ne peut donc pas être déclaré exhaustif : un
      // renommage dont tous les événements porteraient un nom hors préfixe ne
      // serait rafraîchi qu'au prochain recalcul complet. sparam vide est
      // traité comme inconnu, donc conservateur.
      if(StringFind(sparam, "PatternFusionPinBar") == 0)
         return;
      if(sparam == "SilentWolfCurrentStructureRangeForex"
         || sparam == "SilentWolfCurrentStructureRangeIndices")
         return;
      if(sparam == "" || StringFind(sparam, InpBullishZonePrefix) == 0
         || StringFind(sparam, InpBearishZonePrefix) == 0)
      {
         SignalsDirty = true;
         if(ArraySize(SignalReadyBuffer) > 1)
            SignalReadyBuffer[1] = 0.0;
         if(!InpInternalBufferOnly)
           ReleaseMultiAlerts();
         if(!InpInternalBufferOnly && !ZoneHistoryObservationFailed)
         {
            ChartZone barrier;
            ZeroMemory(barrier);
            barrier.id = sparam == "" ? 1 : ZoneObjectId(sparam);
            int kind = sparam == "" ? ZONE_HISTORY_RESET : ZONE_HISTORY_DELETE;
            if(!AppendZoneHistoryRecord(kind, barrier))
            {
               if(ArraySize(SignalReadyBuffer) > 1)
                  SignalReadyBuffer[1] = 0.0;
               Print("SilentWolf : événement de zone en attente d’archivage ; signaux bloqués.");
               return;
            }
         }
         bool zonesChanged = false;
         if(!RefreshZonesIfChanged(zonesChanged))
         {
            SignalsDirty = true;
            if(ArraySize(SignalReadyBuffer) > 1)
               SignalReadyBuffer[1] = 0.0;
         }
      }
   }
}

void OnDeinit(const int reason)
{
   EventKillTimer();
   if(!InpInternalBufferOnly
      && (reason == REASON_CHARTCHANGE || MultiAlertProgressDirty)
      && SaveMultiAlertsCheckpoint())
      MultiAlertProgressDirty = false;
   if(!InpInternalBufferOnly && reason == REASON_CHARTCHANGE)
   {
      if(!MultiAlertProgressDirty)
         DrainMultiAlerts();
      if(ArraySize(MultiAlertStaging) > 0)
         Print("SilentWolf : push non persisté ; reprise après redémarrage par le curseur en attente.");
   }
   SwReleaseHandles();
   ReleaseMultiAlerts();
   if(!InpInternalBufferOnly)
      SwDeletePreviousDailyLevels("SilentWolfPreviousDailyForex_");
   if(!InpInternalBufferOnly)
   {
      SwDeletePreviousDailyLevels("SilentWolfPreviousWeeklyForex_");
      SwDeletePreviousDailyLevels("SilentWolfPreviousMonthlyForex_");
   }
   if(InpInternalBufferOnly)
   {
      if(AtrHandle != INVALID_HANDLE)
         IndicatorRelease(AtrHandle);
      return;
   }
   if(ZoneHistoryWriter == INVALID_HANDLE)
      return;
   ObjectsDeleteAll(0, SessionObjectPrefix);
   ObjectDelete(0, "SilentWolfPatternArrowForex");
   ObjectDelete(0, "SilentWolfDelayedStructureForex");
   DrawingDeinit();
   // P5 : on ne restaure QUE ce que cet indicateur a lui-même forcé dans
   // OnInit, et seulement si la propriété est encore vraie (si un autre
   // programme l'a déjà remise à false, il n'y a rien à défaire).
   //
   // Choix de conception : la restauration a lieu pour TOUS les codes de
   // `reason`, y compris les ré-initialisations (REASON_RECOMPILE = 2,
   // REASON_CHARTCHANGE = 3, REASON_PARAMETERS = 5, REASON_TEMPLATE = 7).
   // Justification : « OnDeinit - Event Handling - MQL5 Reference »
   // (https://www.mql5.com/en/docs/event_handlers/ondeinit, consultée le
   // 2026-11-12) indique que l'événement Deinit précède « a re-initialization
   // due to the change of a symbol or a chart period » et le changement des
   // entrées ; le programme est donc déchargé et ses variables globales
   // perdues. Ne pas restaurer dans ces cas ferait perdre la mémoire de
   // l'état d'origine : la propriété resterait forcée à true indéfiniment si
   // le rechargement échoue (OnInit renvoyant INIT_PARAMETERS_INCORRECT, par
   // exemple). La même page ne dit rien d'une restauration automatique des
   // propriétés du graphique par le terminal, et aucune page officielle
   // consultée ne documente une telle restauration : point NON VÉRIFIÉ,
   // d'où le choix prudent de restaurer nous-mêmes. Conséquence sur un
   // changement d'unité de temps : la propriété est remise à false puis
   // forcée par le nouvel OnInit ; les commandes de propriétés de graphique
   // étant placées dans la file d'attente du graphique (« Chart Operations -
   // MQL5 Reference », https://www.mql5.com/en/docs/chart_operations), l'ordre
   // est préservé et la valeur finale est correcte. Les codes de `reason`
   // sont répertoriés dans « Uninitialization Reason Codes - Named Constants -
   // MQL5 Reference » (https://www.mql5.com/en/docs/constants/namedconstants/
   // uninit, consultée le 2026-11-12).
   if(ChartEventCreateForced
      && ChartGetInteger(0, CHART_EVENT_OBJECT_CREATE) != 0)
      ChartSetInteger(0, CHART_EVENT_OBJECT_CREATE, false);
   if(ChartEventDeleteForced
      && ChartGetInteger(0, CHART_EVENT_OBJECT_DELETE) != 0)
      ChartSetInteger(0, CHART_EVENT_OBJECT_DELETE, false);
   ChartEventCreateForced = false;
   ChartEventDeleteForced = false;

   if(AtrHandle != INVALID_HANDLE)
      IndicatorRelease(AtrHandle);

   // P6 : nettoyage par DeleteTableObjects, qui balaye les bornes maximales
   // et supprime aussi cadre, poignée et titre. Une boucle utilisant
   // TableColumnCount(section) vaudrait 0 pour une section masquée : avec
   // le panneau réduit à une section, les cellules de la section PRÉCÉDENT
   // auraient survécu au retrait de l'indicateur.
   DeleteTableObjects();

   for(int row = 0; row < 3; ++row)
      for(int column = 0; column < 10; ++column)
      {
         string cellName = TableCellPrefix + IntegerToString(row) + "_"
            + IntegerToString(column);
         ObjectDelete(0, cellName + "_bg");
         ObjectDelete(0, cellName + "_text");

         string oldCellName = "PatternFusionPinBarCell" + IntegerToString(row)
            + "_" + IntegerToString(column);
         ObjectDelete(0, oldCellName + "_bg");
         ObjectDelete(0, oldCellName + "_text");
      }
   for(int row = 0; row < 3; ++row)
      for(int column = 0; column < 7; ++column)
      {
         string oldCellName = "PatternFusionPinBarCellV2" + IntegerToString(row)
            + "_" + IntegerToString(column);
         ObjectDelete(0, oldCellName + "_bg");
         ObjectDelete(0, oldCellName + "_text");
      }

   ObjectDelete(0, "PatternFusionPinBarTableBackground");
   ObjectDelete(0, "PatternFusionPinBarTableHeader");
   ObjectDelete(0, "PatternFusionPinBarTableLatest");
   ObjectDelete(0, "PatternFusionPinBarTablePrevious");
   ResetLastError();
   FileClose(ZoneHistoryWriter);
   if(GetLastError() != 0)
      Print("SilentWolf : fermeture du verrou de source incertaine : ", GetLastError());
   ZoneHistoryWriter = INVALID_HANDLE;
}

input group "Couleurs des rectangles"
input color Rectangle1Color = clrDodgerBlue;     // Rectangle haussier
input color Rectangle3Color = clrMediumSeaGreen; // Rectangle baissier

input group "Couleurs des lignes de tendance"
input color Trendline1Color = clrDeepSkyBlue; // Ligne haussiere
input color Trendline3Color = clrLimeGreen;   // Ligne baissiere

input group "Aimant des rectangles et lignes"
input int MagnetDistancePixels = 12; // 0 desactive l'aimant

#define PREFIX "MT5_DRAWING_TOOLS_"
#define BUTTON_WIDTH 120
#define BUTTON_HEIGHT 25
#define BUTTON_GAP 8
#define TOOL_COUNT 4
#define PANEL_X 12
#define PANEL_Y 34
#define BULL_ZONE ("Zone_Haussi" + ShortToString(232) + "re_")
#define BEAR_ZONE ("Zone_Baissi" + ShortToString(232) + "re_")
#define BULL_LINE ("Ligne_Haussi" + ShortToString(232) + "re_")
#define BEAR_LINE ("Ligne_Baissi" + ShortToString(232) + "re_")

enum DrawingTool
{
   TOOL_NONE = -1,
   TOOL_RECTANGLE_BULL,
   TOOL_RECTANGLE_BEAR,
   TOOL_TRENDLINE_BULL,
   TOOL_TRENDLINE_BEAR
};

DrawingTool active_tool = TOOL_NONE;
bool waiting_for_second_point = false;
datetime first_time;
double first_price;
uint object_counter = 0;

int DrawingInit()
{
   if(MagnetDistancePixels < 0 || MagnetDistancePixels > 200)
   {
      Print("La distance de l'aimant doit etre comprise entre 0 et 200 pixels.");
      return INIT_PARAMETERS_INCORRECT;
   }
   for(int i = 0; i < TOOL_COUNT; i++)
   {
      if(!CreateToolButton(i))
      {
         Print("Impossible de creer le bouton de dessin ", i + 1, " : erreur ", GetLastError());
         DrawingDeinit();
         return INIT_FAILED;
      }
   }

   ChartRedraw(0);
   return INIT_SUCCEEDED;
}

void DrawingDeinit()
{
   for(int i = 0; i < TOOL_COUNT; i++)
      ObjectDelete(0, ButtonName(i));
   ChartRedraw(0);
}

void DrawingChartEvent(const int id,
                  const long &lparam,
                  const double &dparam,
                  const string &sparam)
{
   if(id == CHARTEVENT_OBJECT_DRAG)
   {
      if(MagnetDistancePixels > 0)
      {
         ENUM_OBJECT type = (ENUM_OBJECT)ObjectGetInteger(0, sparam, OBJPROP_TYPE);
         if(((StringFind(sparam, InpBullishZonePrefix) == 0 ||
              StringFind(sparam, InpBearishZonePrefix) == 0 ||
              StringFind(sparam, "ZONE_") == 0 ||
              StringFind(sparam, BULL_ZONE) == 0 ||
              StringFind(sparam, BEAR_ZONE) == 0 ||
              StringFind(sparam, "Zone_Haussi" + ShortToString(232) + "e_") == 0 ||
              StringFind(sparam, "Zone_Baissi" + ShortToString(232) + "e_") == 0) && type == OBJ_RECTANGLE) ||
            ((StringFind(sparam, BULL_LINE) == 0 ||
              StringFind(sparam, BEAR_LINE) == 0 ||
              StringFind(sparam, "Ligne_Haussi" + ShortToString(232) + "e_") == 0 ||
              StringFind(sparam, "Ligne_Baissi" + ShortToString(232) + "e_") == 0) && type == OBJ_TREND) ||
            (StringFind(sparam, PREFIX + "SHAPE_") == 0 &&
             (type == OBJ_RECTANGLE || type == OBJ_TREND)))
            SnapObject(sparam);
      }
      return;
   }

   if(id == CHARTEVENT_OBJECT_CLICK)
   {
      int tool = ToolFromButton(sparam);
      if(tool >= 0)
      {
         active_tool = (active_tool == (DrawingTool)tool) ? TOOL_NONE : (DrawingTool)tool;
         waiting_for_second_point = false;
         UpdateButtonStates();
      }
      return;
   }

   if(id == CHARTEVENT_CLICK && active_tool != TOOL_NONE)
   {
      // The button click also generates a chart click.
      int chartWidth = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS, 0);
      int panelLeft = chartWidth - PANEL_X - 2 * BUTTON_WIDTH - BUTTON_GAP;
      if(lparam >= panelLeft && lparam < chartWidth - PANEL_X &&
         dparam >= PANEL_Y && dparam < PANEL_Y + 2 * BUTTON_HEIGHT + BUTTON_GAP)
      {
         int y_offset = (int)dparam - PANEL_Y;
         int x_offset = (int)lparam - panelLeft;
         if(y_offset % (BUTTON_HEIGHT + BUTTON_GAP) < BUTTON_HEIGHT &&
            x_offset % (BUTTON_WIDTH + BUTTON_GAP) < BUTTON_WIDTH)
            return;
      }
      if(InpShowTable && ObjectFind(0, TablePanelName) >= 0 &&
         lparam >= TableX && lparam < TableX + TableTotalWidth() &&
         dparam >= TableY && dparam < TableY + TableTotalHeight())
         return;
      int sub_window;
      datetime clicked_time;
      double clicked_price;
      if(!ChartXYToTimePrice(0, (int)lparam, (int)dparam,
                             sub_window, clicked_time, clicked_price) || sub_window != 0)
         return;

      SnapPoint((int)lparam, (int)dparam, clicked_time, clicked_price);

      if(!waiting_for_second_point)
      {
         first_time = clicked_time;
         first_price = clicked_price;
         waiting_for_second_point = true;
         UpdateButtonStates();
         return;
      }

      if(DrawSelectedTool(clicked_time, clicked_price))
      {
         waiting_for_second_point = false;
         active_tool = TOOL_NONE;
         UpdateButtonStates();
      }
   }
}

bool SnapPoint(const int x, const int y, datetime &point_time, double &point_price)
{
   if(MagnetDistancePixels == 0)
      return false;

   int width = (int)ChartGetInteger(0, CHART_WIDTH_IN_PIXELS, 0);
   if(width <= 0 || x < 0 || x >= width)
      return false;

   int left_x = (int)MathMax(0, x - MagnetDistancePixels);
   int right_x = (int)MathMin(width - 1, x + MagnetDistancePixels);
   int window;
   datetime left_time, right_time;
   double unused_price;
   if(!ChartXYToTimePrice(0, left_x, y, window, left_time, unused_price) || window != 0 ||
      !ChartXYToTimePrice(0, right_x, y, window, right_time, unused_price) || window != 0)
      return false;

   int bars = Bars(_Symbol, _Period);
   if(bars <= 0)
   {
      Print("Aimant indisponible : historique des bougies non charge.");
      return false;
   }
   int left_shift = iBarShift(_Symbol, _Period, left_time, false);
   int right_shift = iBarShift(_Symbol, _Period, right_time, false);
   // A screen edge can lie before the oldest available candle.
   if(left_shift < 0) left_shift = bars - 1;
   if(right_shift < 0) right_shift = bars - 1;
   int start = (int)MathMax(0, MathMin(left_shift, right_shift) - 1);
   int end = (int)MathMin(bars - 1, MathMax(left_shift, right_shift) + 1);

   MqlRates rates[];
   ResetLastError();
   int copied = CopyRates(_Symbol, _Period, start, end - start + 1, rates);
   if(copied <= 0)
   {
      Print("Aimant indisponible : lecture des bougies impossible, erreur ", GetLastError());
      return false;
   }

   long best_distance = (long)MagnetDistancePixels * MagnetDistancePixels + 1;
   bool found = false;
   for(int i = 0; i < copied; i++)
   {
      for(int extreme = 0; extreme < 2; extreme++)
      {
         double price = extreme == 0 ? rates[i].high : rates[i].low;
         int candle_x, candle_y;
         if(!ChartTimePriceToXY(0, 0, rates[i].time, price, candle_x, candle_y))
            continue;
         long dx = (long)candle_x - x;
         long dy = (long)candle_y - y;
         long distance = dx * dx + dy * dy;
         if(distance < best_distance)
         {
            best_distance = distance;
            point_time = rates[i].time;
            point_price = price;
            found = true;
         }
      }
   }
   return found;
}

void SnapObject(const string name)
{
   bool changed = false;
   for(int point = 0; point < 2; point++)
   {
      datetime time = (datetime)ObjectGetInteger(0, name, OBJPROP_TIME, point);
      double price = ObjectGetDouble(0, name, OBJPROP_PRICE, point);
      int x, y;
      if(ChartTimePriceToXY(0, 0, time, price, x, y) &&
         SnapPoint(x, y, time, price))
      {
         if(!ObjectMove(0, name, point, time, price))
            Print("Impossible d'ajuster ", name, " : erreur ", GetLastError());
         else
            changed = true;
      }
   }
   if(changed)
   {
      if(StringFind(name, InpBullishZonePrefix) == 0 ||
         StringFind(name, InpBearishZonePrefix) == 0)
         SignalsDirty = true;
      ChartRedraw(0);
   }
}

bool CreateToolButton(const int index)
{
   string name = ButtonName(index);
   if(ObjectFind(0, name) < 0 && !ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0))
      return false;
   if((ENUM_OBJECT)ObjectGetInteger(0, name, OBJPROP_TYPE) != OBJ_BUTTON)
   {
      Print("Objet incompatible avec le bouton de dessin : ", name);
      return false;
   }

   int row = index / 2;
   int column = index % 2;
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_RIGHT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE,
                    PANEL_X + BUTTON_WIDTH + (1 - column) * (BUTTON_WIDTH + BUTTON_GAP));
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE,
                    PANEL_Y + row * (BUTTON_HEIGHT + BUTTON_GAP));
   ObjectSetInteger(0, name, OBJPROP_XSIZE, BUTTON_WIDTH);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, BUTTON_HEIGHT);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, ToolColor(index));
   ObjectSetInteger(0, name, OBJPROP_COLOR, clrWhite);
   ObjectSetInteger(0, name, OBJPROP_BORDER_COLOR, clrDimGray);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 9);
   ObjectSetString(0, name, OBJPROP_FONT, "Arial");
   ObjectSetString(0, name, OBJPROP_TEXT, ToolLabel(index));
   ObjectSetInteger(0, name, OBJPROP_STATE, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
   return true;
}

void UpdateButtonStates()
{
   for(int i = 0; i < TOOL_COUNT; i++)
   {
      ObjectSetInteger(0, ButtonName(i), OBJPROP_STATE, i == (int)active_tool);
      string text = ToolLabel(i);
      if(i == (int)active_tool)
         text = waiting_for_second_point ? "Point 2 : cliquez" : "Point 1 : cliquez";
      ObjectSetString(0, ButtonName(i), OBJPROP_TEXT, text);
   }
   ChartRedraw(0);
}

bool DrawSelectedTool(const datetime second_time, const double second_price)
{
   string name;
   do
   {
      object_counter++;
      name = ShapePrefix((int)active_tool) + IntegerToString((int)TimeLocal())
             + "_" + IntegerToString((int)object_counter);
   }
   while(ObjectFind(0, name) >= 0);

   color tool_color = ToolColor((int)active_tool);

   if(active_tool <= TOOL_RECTANGLE_BEAR)
   {
      if(!ObjectCreate(0, name, OBJ_RECTANGLE, 0,
                       first_time, first_price, second_time, second_price))
      {
         Alert("Impossible de creer le rectangle : erreur ", GetLastError());
         return false;
      }
      ObjectSetInteger(0, name, OBJPROP_COLOR, tool_color);
      ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_SOLID);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, 2);
      ObjectSetInteger(0, name, OBJPROP_FILL, true);
      ObjectSetInteger(0, name, OBJPROP_BACK, false);
   }
   else
   {
      if(!ObjectCreate(0, name, OBJ_TREND, 0,
                       first_time, first_price, second_time, second_price))
      {
         Alert("Impossible de creer la ligne : erreur ", GetLastError());
         return false;
      }
      ObjectSetInteger(0, name, OBJPROP_COLOR, tool_color);
      ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_SOLID);
      ObjectSetInteger(0, name, OBJPROP_WIDTH, 2);
      ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, true);
      ObjectSetInteger(0, name, OBJPROP_BACK, false);
   }

   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, true);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, false);
   ObjectSetInteger(0, name, OBJPROP_TIMEFRAMES, OBJ_ALL_PERIODS);
   if(active_tool <= TOOL_RECTANGLE_BEAR)
   {
      SignalsDirty = true;
      // Archiver la zone dès sa création par les outils de l'indicateur.
      if(!RefreshChartZones())
      {
         SignalsDirty = true;
         if(ArraySize(SignalReadyBuffer) > 1)
            SignalReadyBuffer[1] = 0.0;
      }
   }
   return true;
}

int ToolFromButton(const string name)
{
   for(int i = 0; i < TOOL_COUNT; i++)
      if(name == ButtonName(i))
         return i;
   return -1;
}

string ButtonName(const int index)
{
   return PREFIX + "BUTTON_" + IntegerToString(index + 1);
}

string ToolLabel(const int index)
{
   string type = index < 2 ? "Rect. " : "Ligne ";
   return type + (index % 2 == 0 ? "hausse" : "baisse");
}

string ShapePrefix(const int index)
{
   bool bullish = index % 2 == 0;
   if(index < 2)
      return bullish ? InpBullishZonePrefix : InpBearishZonePrefix;
   return bullish ? BULL_LINE : BEAR_LINE;
}

color ToolColor(const int index)
{
   switch(index)
   {
      case 0: return Rectangle1Color;
      case 1: return Rectangle3Color;
      case 2: return Trendline1Color;
      case 3: return Trendline3Color;
   }
   return clrWhite;
}

datetime LastSessionDrawBar = 0;
datetime NextSessionRetry = 0;

bool PruneTradingSessions()
{
   datetime now = TimeCurrent();
   datetime base = now - (now % 86400);
   bool ok = true;
   for(int i = ObjectsTotal(0, 0, -1) - 1; i >= 0; --i)
   {
      string name = ObjectName(0, i, 0, -1);
      int startHour;
      bool enabled;
      if(StringFind(name, SessionObjectPrefix + "Asie_") == 0)
      {
         startHour = AsiaStart;
         enabled = ShowAsia;
      }
      else if(StringFind(name, SessionObjectPrefix + "Francfort_") == 0)
      {
         startHour = FrankfurtStart;
         enabled = ShowFrankfurt;
      }
      else if(StringFind(name, SessionObjectPrefix + "Londres_") == 0)
      {
         startHour = LondonStart;
         enabled = ShowLondon;
      }
      else if(StringFind(name, SessionObjectPrefix + "New York_") == 0)
      {
         startHour = NewYorkStart;
         enabled = ShowNewYork;
      }
      else
         continue;
      long startTime = 0;
      if(!ObjectGetInteger(0, name, OBJPROP_TIME, 0, startTime))
      {
         Print("Lecture de la date de session impossible : ", name, " : ", GetLastError());
         ok = false;
         continue;
      }
      datetime oldest = base - (datetime)(DaysToShow - 1) * 86400
                        + (datetime)(startHour + BrokerGMTOffset) * 3600;
      if((!enabled || DaysToShow <= 0 || (datetime)startTime < oldest)
         && !ObjectDelete(0, name))
      {
         Print("Suppression de la session impossible : ", name, " : ", GetLastError());
         ok = false;
      }
   }
   return ok;
}

void OnTimer()
{
   // Rattraper un événement de rectangle manqué sans rescanner les bougies.
   bool zonesChanged = false;
   bool zonesReady = FlushPendingZoneHistoryEvents()
                     && RefreshZonesIfChanged(zonesChanged);
   if(!zonesReady || zonesChanged)
      SignalsDirty = true;
   if((!zonesReady || zonesChanged) && ArraySize(SignalReadyBuffer) > 1)
      SignalReadyBuffer[1] = 0.0;
   if(!zonesReady || zonesChanged)
      ReleaseMultiAlerts();
   if(zonesReady && !ZoneHistoryObservationFailed)
      UpdateMultiAlerts();
   // Limiter les lectures récurrentes aux sessions récentes entre deux bougies M5.
   datetime m5Bar = iTime(_Symbol, PERIOD_M5, 0);
   if(m5Bar > 0 && m5Bar != LastSessionDrawBar && TimeLocal() >= NextSessionRetry)
   {
      if(DrawTradingSessions())
      {
         LastSessionDrawBar = m5Bar;
         NextSessionRetry = 0;
      }
      else
         NextSessionRetry = TimeLocal() + 30;
   }
   else if(m5Bar > 0 && m5Bar == LastSessionDrawBar
           && TimeLocal() >= NextSessionRetry && !DrawTradingSessions(true))
   {
      LastSessionDrawBar = 0;
      NextSessionRetry = TimeLocal() + 30;
   }
   bool infoChanged = SwRefreshInfo();
   if(InpShowTable && infoChanged) UpdateSignalTable();
}

bool DrawTradingSessions(const bool currentOnly = false)
{
   int days = currentOnly ? MathMin(DaysToShow, 2) : DaysToShow;
   bool ok = currentOnly || PruneTradingSessions();
   if(ShowAsia)
      ok = DrawTradingSession("Asie", AsiaStart, AsiaEnd, AsiaColor, days) && ok;
   if(ShowFrankfurt)
      ok = DrawTradingSession("Francfort", FrankfurtStart, FrankfurtEnd, FrankfurtColor, days) && ok;
   if(ShowLondon)
      ok = DrawTradingSession("Londres", LondonStart, LondonEnd, LondonColor, days) && ok;
   if(ShowNewYork)
      ok = DrawTradingSession("New York", NewYorkStart, NewYorkEnd, NewYorkColor, days) && ok;
   ChartRedraw();
   return ok;
}

bool DrawTradingSession(const string name, const int startH, const int endH,
                        const color sessionColor, const int days)
{
   datetime now = TimeCurrent();
   datetime base = now - (now % 86400);
   bool ok = true;

   for(int d = 0; d < days; d++)
   {
      datetime day = base - (datetime)d * 86400;
      datetime t1 = day + (datetime)((startH + BrokerGMTOffset) * 3600);
      datetime t2 = day + (datetime)((endH + BrokerGMTOffset) * 3600);
      if(t2 <= t1)
         t2 += 86400;
      if(t1 > now)
         continue;

      MqlDateTime dt;
      TimeToStruct(t1 - BrokerGMTOffset * 3600, dt);
      if(dt.day_of_week == 0 || dt.day_of_week == 6)
         continue;

      datetime t2c = (t2 > now) ? now : t2;
      double hi[], lo[];
      int n = CopyHigh(_Symbol, PERIOD_M5, t1, t2c, hi);
      if(n <= 0 || CopyLow(_Symbol, PERIOD_M5, t1, t2c, lo) != n)
      {
         Print("Historique M5 indisponible pour la session ", name, " : ", GetLastError());
         ok = false;
         continue;
      }

      double top = hi[ArrayMaximum(hi)];
      double bot = lo[ArrayMinimum(lo)];
      string id = SessionObjectPrefix + name + "_" + TimeToString(t1, TIME_DATE);
      if(ObjectFind(0, id) < 0 && !ObjectCreate(0, id, OBJ_RECTANGLE, 0, t1, top, t2, bot))
      {
         Print("Impossible de créer le rectangle de session ", id, ": erreur ", GetLastError());
         ok = false;
         continue;
      }
      bool configured = true;
      configured = ObjectSetInteger(0, id, OBJPROP_TIME, 0, t1) && configured;
      configured = ObjectSetDouble(0, id, OBJPROP_PRICE, 0, top) && configured;
      configured = ObjectSetInteger(0, id, OBJPROP_TIME, 1, t2) && configured;
      configured = ObjectSetDouble(0, id, OBJPROP_PRICE, 1, bot) && configured;
      configured = ObjectSetInteger(0, id, OBJPROP_COLOR, sessionColor) && configured;
      configured = ObjectSetInteger(0, id, OBJPROP_FILL, FillRectangles) && configured;
      configured = ObjectSetInteger(0, id, OBJPROP_BACK, true) && configured;
      configured = ObjectSetInteger(0, id, OBJPROP_SELECTABLE, false) && configured;
      configured = ObjectSetString(0, id, OBJPROP_TOOLTIP, name) && configured;

      if(ShowLabels)
      {
         string labelId = id + "_lbl";
         if(ObjectFind(0, labelId) < 0 && !ObjectCreate(0, labelId, OBJ_TEXT, 0, t1, top))
         {
            Print("Impossible de créer l'étiquette de session ", labelId,
                  ": erreur ", GetLastError());
            ok = false;
            continue;
         }
         configured = ObjectSetInteger(0, labelId, OBJPROP_TIME, 0, t1) && configured;
         configured = ObjectSetDouble(0, labelId, OBJPROP_PRICE, 0, top) && configured;
         configured = ObjectSetString(0, labelId, OBJPROP_TEXT, name) && configured;
         configured = ObjectSetInteger(0, labelId, OBJPROP_COLOR, sessionColor) && configured;
         configured = ObjectSetInteger(0, labelId, OBJPROP_FONTSIZE, 8) && configured;
         configured = ObjectSetInteger(0, labelId, OBJPROP_ANCHOR, ANCHOR_LEFT_LOWER) && configured;
         configured = ObjectSetInteger(0, labelId, OBJPROP_SELECTABLE, false) && configured;
      }
      if(!configured)
      {
         Print("Mise à jour de la session impossible : ", id, " : ", GetLastError());
         ok = false;
      }
   }
   return ok;
}

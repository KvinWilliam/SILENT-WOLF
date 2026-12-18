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

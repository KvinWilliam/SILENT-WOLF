// Liquidity levels are inferred from OHLC pivots, not observed stop orders.
struct AutoLiquidityLine
{
   int older;
   int newer;
   double first;
   double second;
   int state; // 0 active, 1 sweep, 2 breakout, 3 close on level
};

struct AutoTrackedTrend
{
   bool active;
   datetime olderTime, newerTime, lastClosedTime;
   double first, second;
};

AutoTrackedTrend AutoTrackedTrends[2];
datetime AutoLiquidityLastBar = 0;
datetime AutoLiquidityTrendEventTime = 0;
int AutoLiquidityTrendEventStates[2] = {0, 0};
bool AutoLiquidityTrendEventFound[2] = {false, false};
double AutoLiquidityTrendEventLevels[2] = {0.0, 0.0};
datetime AutoLiquiditySignalTrendTime = 0;
int AutoLiquiditySignalTrendStates[2] = {0, 0};
bool AutoLiquiditySignalTrendFound[2] = {false, false};
double AutoLiquiditySignalTrendLevels[2] = {0.0, 0.0};
datetime AutoLiquiditySeenBar = 0;
ulong AutoLiquidityRetryAt = 0;
bool AutoLiquidityPendingNotification = false;
ulong AutoLiquidityNextDataWarning = 0;
ulong AutoLiquidityNextEmaWarning = 0;
datetime AutoLiquidityPeriodTime = 0;
double AutoLiquidityPeriodLevels[6];
int AutoLiquidityPeriodStates[6];
ulong AutoLiquidityPeriodRetryAt = 0;
bool AutoLiquidityPeriodPending = false;
ulong AutoLiquidityNextPeriodWarning = 0;

bool RefreshAutoLiquidityPeriods(const int signal, const datetime &time[])
{
   if(AutoLiquidityPeriodTime == time[signal])
      return true;
   if(GetTickCount64() < AutoLiquidityPeriodRetryAt)
      return false;
   double levels[6];
   int states[6];
   ENUM_TIMEFRAMES periods[3] = {PERIOD_D1, PERIOD_W1, PERIOD_MN1};
   datetime end = SignalBarEndTime(time[signal], signal, 1);
   long firstDate = 0, synchronized = 0;
   bool ready = end > time[signal]
                && SeriesInfoInteger(_Symbol, PERIOD_M5, SERIES_SYNCHRONIZED, synchronized)
                && synchronized != 0
                && SeriesInfoInteger(_Symbol, PERIOD_M5, SERIES_FIRSTDATE, firstDate)
                && firstDate > 0;
   for(int i = 0; ready && i < 3; ++i)
   {
      int shift = iBarShift(_Symbol, periods[i], time[signal], false);
      MqlRates current[1], previous[1], bars[];
      if(shift < 0 || CopyRates(_Symbol, periods[i], shift, 1, current) != 1
         || CopyRates(_Symbol, periods[i], shift + 1, 1, previous) != 1
         || current[0].time <= 0 || current[0].time > time[signal]
         || previous[0].time <= 0 || previous[0].time >= current[0].time
         || firstDate > current[0].time || !MathIsValidNumber(previous[0].high)
         || !MathIsValidNumber(previous[0].low) || previous[0].high == EMPTY_VALUE
         || previous[0].low == EMPTY_VALUE || previous[0].high < previous[0].low)
      {
         ready = false;
         break;
      }
      levels[2 * i] = previous[0].high;
      levels[2 * i + 1] = previous[0].low;
      states[2 * i] = 0;
      states[2 * i + 1] = 0;
      int count = CopyRates(_Symbol, PERIOD_M5, current[0].time, end - 1, bars);
      if(count <= 0 || Bars(_Symbol, PERIOD_M5, current[0].time, end - 1) != count)
      {
         ready = false;
         break;
      }
      int seconds = PeriodSeconds(PERIOD_M5);
      datetime lastEnd = 0;
      for(int bar = 0; bar < count; ++bar)
      {
         if(bars[bar].time < current[0].time || bars[bar].time >= end
            || (bar > 0 && bars[bar].time <= bars[bar - 1].time))
         {
            ready = false;
            break;
         }
         datetime barEnd = bars[bar].time + seconds;
         if(barEnd > end) continue;
         if(seconds <= 0 || !MathIsValidNumber(bars[bar].high)
            || !MathIsValidNumber(bars[bar].low) || !MathIsValidNumber(bars[bar].close)
            || bars[bar].high == EMPTY_VALUE || bars[bar].low == EMPTY_VALUE
            || bars[bar].close == EMPTY_VALUE || bars[bar].high < bars[bar].low
            || bars[bar].close > bars[bar].high || bars[bar].close < bars[bar].low)
         {
            ready = false;
            break;
         }
         lastEnd = barEnd;
         for(int side = 0; side < 2; ++side)
         {
            int state = AutoLiquidityState(side == 0, levels[2 * i + side],
                                           bars[bar].high, bars[bar].low, bars[bar].close);
            if(state != 0)
               states[2 * i + side] = state;
         }
      }
      if(lastEnd <= 0 || end - lastEnd >= seconds)
         ready = false;
   }
   if(!ready)
   {
      if(GetTickCount64() >= AutoLiquidityNextPeriodWarning)
      {
         Print("SilentWolf : historique de liquidité périodique indisponible ; nouvelle tentative.");
         AutoLiquidityNextPeriodWarning = GetTickCount64() + 60000;
      }
      AutoLiquidityPeriodRetryAt = GetTickCount64() + 5000;
      AutoLiquidityPeriodPending = true;
      return false;
   }
   for(int i = 0; i < 6; ++i)
   {
      AutoLiquidityPeriodLevels[i] = levels[i];
      AutoLiquidityPeriodStates[i] = states[i];
   }
   AutoLiquidityPeriodTime = time[signal];
   AutoLiquidityPeriodRetryAt = 0;
   AutoLiquidityPeriodPending = false;
   return true;
}

// 2 means unavailable; 0 means the three displayed EMA slopes disagree or are flat.
int AutoLiquidityEmaTrend(const int shift)
{
   string fast = SwEmaDirection(SwEma[0], shift);
   string medium = SwEmaDirection(SwEma[1], shift);
   string slow = SwEmaDirection(SwEma[2], shift);
   if(fast == "n/d" || medium == "n/d" || slow == "n/d")
      return 2;
   if(fast == "HAUSS" && medium == "HAUSS" && slow == "HAUSS")
      return 1;
   if(fast == "BAISS" && medium == "BAISS" && slow == "BAISS")
      return -1;
   return 0;
}

bool AutoLiquidityStructure(const int direction, const int signal, const int total,
                            const double &high[], const double &low[])
{
   if(direction != 1 && direction != -1)
      return false;
   double highRecent = EMPTY_VALUE, highOlder = EMPTY_VALUE;
   double lowRecent = EMPTY_VALUE, lowOlder = EMPTY_VALUE;
   int oldest = MathMin(total - 3, signal + 300);
   for(int pivot = signal + 3; pivot <= oldest; ++pivot)
   {
      if(highOlder == EMPTY_VALUE && LiquidityPivot(pivot, true, high, low))
      {
         if(highRecent == EMPTY_VALUE) highRecent = high[pivot];
         else highOlder = high[pivot];
      }
      if(lowOlder == EMPTY_VALUE && LiquidityPivot(pivot, false, high, low))
      {
         if(lowRecent == EMPTY_VALUE) lowRecent = low[pivot];
         else lowOlder = low[pivot];
      }
      if(highOlder != EMPTY_VALUE && lowOlder != EMPTY_VALUE)
         break;
   }
   if(highOlder == EMPTY_VALUE || lowOlder == EMPTY_VALUE)
      return false;
   return direction > 0 ? highRecent > highOlder && lowRecent > lowOlder
                        : highRecent < highOlder && lowRecent < lowOlder;
}

double AutoLiquidityPrice(const AutoLiquidityLine &line, const datetime when,
                          const datetime &time[])
{
   double duration = (double)(time[line.newer] - time[line.older]);
   return line.first + (line.second - line.first)
          * (double)(when - time[line.older]) / duration;
}

int AutoLiquidityState(const bool highSide, const double level,
                       const double high, const double low, const double close)
{
   bool crossed = highSide ? high > level : low < level;
   if(!crossed)
      return 0;
   bool reclaimed = highSide ? close < level : close > level;
   if(reclaimed)
      return 1;
   return close == level ? 3 : 2;
}

bool FindAutoLiquiditySwing(const int signal, const int total, const bool highSide,
                            const datetime &time[], const double &high[], const double &low[],
                            const double &close[], AutoLiquidityLine &line)
{
   int oldest = MathMin(total - 3, signal + 300);
   for(int pivot = signal + 3; pivot <= oldest; ++pivot)
   {
      if(!LiquidityPivot(pivot, highSide, high, low))
         continue;
      double price = highSide ? high[pivot] : low[pivot];
      bool consumed = false;
      for(int bar = pivot - 3; bar > signal; --bar)
         if(highSide ? high[bar] > price : low[bar] < price)
         {
            consumed = true;
            break;
         }
      if(consumed)
         continue;
      line.older = pivot;
      line.newer = signal;
      line.first = price;
      line.second = price;
      line.state = AutoLiquidityState(highSide, price, high[signal], low[signal], close[signal]);
      return time[pivot] < time[signal];
   }
   return false;
}

int FindAutoEqualAnchor(const int signal, const int total, const bool highSide,
                        const double level, const double &high[], const double &low[])
{
   int oldest = total - 15;
   double extreme = highSide ? -DBL_MAX : DBL_MAX;
   for(int recent = signal + 3; recent <= oldest; ++recent)
   {
      int bar = recent - 3;
      if(bar > signal)
         extreme = highSide ? MathMax(extreme, high[bar]) : MathMin(extreme, low[bar]);
      if(highSide ? extreme > level : extreme < level)
         break;
      if(!LiquidityPivot(recent, highSide, high, low))
         continue;
      double recentPrice = highSide ? high[recent] : low[recent];
      double recentTolerance = LiquidityTolerance(recent, high, low);
      if((highSide ? recentPrice > level : recentPrice < level)
         || MathAbs(recentPrice - level) > recentTolerance)
         continue;
      for(int older = recent + 1; older <= oldest; ++older)
      {
         if(!LiquidityPivot(older, highSide, high, low))
            continue;
         double olderPrice = highSide ? high[older] : low[older];
         if((highSide ? MathMax(recentPrice, olderPrice) : MathMin(recentPrice, olderPrice)) != level
            || MathAbs(recentPrice - olderPrice) > MathMin(recentTolerance, LiquidityTolerance(older, high, low)))
            continue;
         return older;
      }
   }
   return -1;
}

bool FindAutoLiquidityTrend(const int signal, const int total, const bool highSide,
                            const datetime &time[], const double &high[], const double &low[],
                            const double &close[], AutoLiquidityLine &line)
{
   int direction = AutoLiquidityEmaTrend(signal + 1);
   if(direction != (highSide ? -1 : 1)
      || !AutoLiquidityStructure(direction, signal, total, high, low))
      return false;
   int oldest = MathMin(total - 17, signal + 300);
   int recentCandidates = 0;
   for(int recent = signal + 3; recent <= oldest - 5; ++recent)
   {
      if(!LiquidityPivot(recent, highSide, high, low))
         continue;
      if(++recentCandidates > 12)
         break;
      double recentPrice = highSide ? high[recent] : low[recent];
      double tolerance = LiquidityTolerance(recent, high, low);
      int olderCandidates = 0;
      for(int older = recent + 5; older <= oldest; ++older)
      {
         if(!LiquidityPivot(older, highSide, high, low) || time[older] >= time[recent])
            continue;
         if(++olderCandidates > 12)
            break;
         double oldPrice = highSide ? high[older] : low[older];
         if(highSide ? recentPrice >= oldPrice - tolerance
                     : recentPrice <= oldPrice + tolerance)
            continue;
         line.older = older;
         line.newer = recent;
         line.first = oldPrice;
         line.second = recentPrice;
         bool valid = true;
         for(int bar = older - 1; bar > recent; --bar)
         {
            double level = AutoLiquidityPrice(line, time[bar], time);
            if(highSide ? close[bar] > level + tolerance : close[bar] < level - tolerance)
            {
               valid = false;
               break;
            }
         }
         if(!valid)
            continue;
         for(int bar = recent - 1; bar > signal; --bar)
         {
            double level = AutoLiquidityPrice(line, time[bar], time);
            if(highSide ? high[bar] > level : low[bar] < level)
            {
               valid = false;
               break;
            }
         }
         if(!valid)
            continue;
         double level = AutoLiquidityPrice(line, time[signal], time);
         if(!MathIsValidNumber(level))
            continue;
         line.state = AutoLiquidityState(highSide, level, high[signal], low[signal], close[signal]);
         return true;
      }
   }
   return false;
}

bool ResolveTrackedLiquidityTrend(const int side, const int total, const datetime &time[],
                                  const double &high[], const double &low[], const double &close[],
                                  AutoLiquidityLine &line)
{
   if(!AutoTrackedTrends[side].active)
      return false;
   int older = -1, newer = -1, lastClosed = -1;
   int limit = MathMin(total - 1, 318);
   for(int bar = 1; bar <= limit; ++bar)
   {
      if(time[bar] == AutoTrackedTrends[side].olderTime) older = bar;
      if(time[bar] == AutoTrackedTrends[side].newerTime) newer = bar;
      if(time[bar] == AutoTrackedTrends[side].lastClosedTime) lastClosed = bar;
   }
   if(older <= newer || newer < 1 || lastClosed < 1)
      return false;
   line.older = older;
   line.newer = newer;
   line.first = AutoTrackedTrends[side].first;
   line.second = AutoTrackedTrends[side].second;
   line.state = 0;
   for(int bar = lastClosed - 1; bar >= 1; --bar)
   {
      if(bar > 1)
      {
         int direction = side == 0 ? -1 : 1;
         if(AutoLiquidityEmaTrend(bar) != direction
            || AutoLiquidityEmaTrend(bar + 1) != direction
            || !AutoLiquidityStructure(direction, bar, total, high, low))
            return false;
      }
      double level = AutoLiquidityPrice(line, time[bar], time);
      if(!MathIsValidNumber(level))
         return false;
      int state = AutoLiquidityState(side == 0, level, high[bar], low[bar], close[bar]);
      if(state != 0)
      {
         if(bar != 1)
            return false;
         line.state = state;
         break;
      }
   }
   return true;
}

bool AutoLiquidityDataValid(const int signal, const int total, const datetime &time[],
                            const double &high[], const double &low[], const double &close[])
{
   if(signal < 1 || signal + 20 >= total)
      return false;
   int oldest = MathMin(total - 1, signal + 317);
   for(int bar = signal; bar <= oldest; ++bar)
      if(time[bar] <= 0 || (bar > signal && time[bar] >= time[bar - 1])
         || !MathIsValidNumber(high[bar]) || !MathIsValidNumber(low[bar])
         || !MathIsValidNumber(close[bar]) || high[bar] == EMPTY_VALUE
         || low[bar] == EMPTY_VALUE || close[bar] == EMPTY_VALUE
         || high[bar] < low[bar] || close[bar] < low[bar] || close[bar] > high[bar])
         return false;
   return true;
}

bool DrawAutoLiquidityLine(const string suffix, const string description,
                           const AutoLiquidityLine &line, const datetime &time[])
{
   string name = AutoLiquidityPrefix + suffix;
   datetime end = line.state == 0 ? time[line.newer] : time[1];
   double endPrice = AutoLiquidityPrice(line, end, time);
   if(!ObjectCreate(0, name, OBJ_TREND, 0, time[line.older], line.first, end, endPrice))
   {
      Print("SilentWolf : création du niveau de liquidité impossible : ", name, " : ", GetLastError());
      return false;
   }
   string state = line.state == 0 ? "active" : line.state == 1 ? "balayée"
                  : line.state == 2 ? "cassée" : "clôture sur ligne";
   color lineColor = line.state == 2 ? clrRed : clrBlue;
   bool ok = ObjectSetInteger(0, name, OBJPROP_RAY_RIGHT, line.state == 0);
   ok = ObjectSetInteger(0, name, OBJPROP_COLOR, lineColor) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_STYLE, STYLE_DOT) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_HIDDEN, true) && ok;
   ok = ObjectSetString(0, name, OBJPROP_TOOLTIP, description + " : " + state) && ok;
   if(!ok)
   {
      Print("SilentWolf : mise à jour du niveau de liquidité impossible : ", name, " : ", GetLastError());
      if(!ObjectDelete(0, name))
         Print("SilentWolf : suppression du niveau invalide impossible : ", name, " : ", GetLastError());
   }
   return ok;
}

string AutoLiquidityReference(const int signal, const int total, const bool highSide,
                              const double entry, const datetime &time[], const double &high[],
                              const double &low[], const double &close[])
{
   double best = EMPTY_VALUE;
   string kind = "";
   AutoLiquidityLine line;
   if(FindAutoLiquiditySwing(signal, total, highSide, time, high, low, close, line)
      && line.state == 0 && (highSide ? line.first > entry : line.first < entry))
   {
      best = line.first;
      kind = highSide ? "Intact SELLER" : "Intact BUYER";
   }
   int side = highSide ? 0 : 1;
   double equal = EqualLiquidityLevel[side];
   bool crossed = highSide ? high[signal] > equal : low[signal] < equal;
   if(EqualLiquidityDrawn[side] && !crossed && MathIsValidNumber(equal) && equal != EMPTY_VALUE
      && (highSide ? equal > entry : equal < entry)
      && (best == EMPTY_VALUE || MathAbs(equal - entry) < MathAbs(best - entry)))
   {
      best = equal;
      kind = highSide ? "EQH" : "EQL";
   }
   bool found = false;
   double trend = EMPTY_VALUE;
   if(AutoLiquiditySignalTrendTime == time[signal])
   {
      found = AutoLiquiditySignalTrendFound[side] && AutoLiquiditySignalTrendStates[side] == 0;
      if(found) trend = AutoLiquiditySignalTrendLevels[side];
   }
   else if(signal == 1)
   {
      found = AutoLiquidityTrendEventTime == time[signal]
              && AutoLiquidityTrendEventFound[side] && AutoLiquidityTrendEventStates[side] == 0;
      if(found) trend = AutoLiquidityTrendEventLevels[side];
   }
   else
   {
      int signalTrend = AutoLiquidityEmaTrend(signal);
      int previousTrend = AutoLiquidityEmaTrend(signal + 1);
      if(signalTrend != 0 && signalTrend == previousTrend
         && FindAutoLiquidityTrend(signal, total, highSide, time, high, low, close, line)
         && line.state == 0)
      {
         trend = AutoLiquidityPrice(line, time[signal], time);
         found = true;
      }
   }
   if(found && MathIsValidNumber(trend) && trend != EMPTY_VALUE
      && (highSide ? trend > entry : trend < entry)
      && (best == EMPTY_VALUE || MathAbs(trend - entry) < MathAbs(best - entry)))
   {
      best = trend;
      kind = highSide ? "Trend H" : "Trend L";
   }
   if(AutoLiquidityPeriodTime == time[signal])
      for(int period = 0; period < 3; ++period)
      {
         int index = 2 * period + side;
         double level = AutoLiquidityPeriodLevels[index];
         if(AutoLiquidityPeriodStates[index] == 0
            && (highSide ? level > entry : level < entry)
            && (best == EMPTY_VALUE || MathAbs(level - entry) < MathAbs(best - entry)))
         {
            best = level;
            kind = (period == 0 ? "Jour" : period == 1 ? "Semaine" : "Mois")
                   + (highSide ? " H" : " L");
         }
      }
   return best == EMPTY_VALUE ? "n/d" : kind + " " + DoubleToString(best, _Digits);
}

bool UpdateAutoLiquidity(const int total, const datetime &time[], const double &high[],
                         const double &low[], const double &close[], const bool notify)
{
   if(ObjectsDeleteAll(0, AutoLiquidityPrefix) < 0)
   {
      Print("SilentWolf : suppression des niveaux de liquidité impossible : ", GetLastError());
      return false;
   }
   if(!AutoLiquidityDataValid(1, total, time, high, low, close))
   {
      ulong now = GetTickCount64();
      if(now >= AutoLiquidityNextDataWarning)
      {
         Print("SilentWolf : données insuffisantes ou invalides pour les niveaux de liquidité.");
         AutoLiquidityNextDataWarning = now + 60000;
      }
      return false;
   }
   bool ok = true;
   int currentTrend = AutoLiquidityEmaTrend(1);
   int priorTrend = AutoLiquidityEmaTrend(2);
   bool emaReady = currentTrend != 2 && priorTrend != 2;
   if(!emaReady)
   {
      ulong now = GetTickCount64();
      if(now >= AutoLiquidityNextEmaWarning)
      {
         Print("SilentWolf : EMA indisponibles pour les lignes de liquidité ; nouvelle tentative.");
         AutoLiquidityNextEmaWarning = now + 60000;
      }
      ok = false;
   }
   bool coherentTrend = emaReady && currentTrend != 0 && currentTrend == priorTrend
                        && AutoLiquidityStructure(priorTrend, 1, total, high, low);
   int trendState[2] = {0, 0};
   bool trendFound[2] = {false, false};
   double trendLevel[2] = {0.0, 0.0};
   AutoTrackedTrend nextTrends[2];
   for(int side = 0; side < 2; ++side)
   {
      bool highSide = side == 0;
      string shortSide = highSide ? "H" : "L";
      AutoLiquidityLine line;
      if(FindAutoLiquiditySwing(1, total, highSide, time, high, low, close, line)
         && line.state == 0)
         ok = DrawAutoLiquidityLine("Swing" + shortSide,
                                    highSide ? "Intact SELLER" : "Intact BUYER",
                                    line, time) && ok;
      double level;
      bool swept;
      int limit = MathMin(total, 318);
      if(FindEqualLiquidity(1, limit, highSide, high, low, close, level, swept))
      {
         int anchor = FindAutoEqualAnchor(1, limit, highSide, level, high, low);
         if(anchor < 0)
         {
            Print("SilentWolf : pivots EQH/EQL introuvables pour le niveau sélectionné.");
            ok = false;
         }
         else
         {
            line.older = anchor;
            line.newer = 1;
            line.first = level;
            line.second = level;
            line.state = AutoLiquidityState(highSide, level, high[1], low[1], close[1]);
            ok = DrawAutoLiquidityLine("EQ" + shortSide, "EQ" + shortSide, line, time) && ok;
         }
      }
      else if(EqualLiquiditySearchError)
         ok = false;
      nextTrends[side] = AutoTrackedTrends[side];
      bool eligible = coherentTrend && (highSide ? priorTrend < 0 : priorTrend > 0);
      bool foundTrend = eligible && ResolveTrackedLiquidityTrend(side, total, time, high, low, close, line);
      if(eligible && !foundTrend)
         foundTrend = FindAutoLiquidityTrend(1, total, highSide, time, high, low, close, line);
      if(foundTrend)
      {
         trendState[side] = line.state;
         trendFound[side] = true;
         trendLevel[side] = AutoLiquidityPrice(line, time[1], time);
         ok = DrawAutoLiquidityLine("Trend" + shortSide, "Ligne de tendance " + shortSide, line, time) && ok;
         nextTrends[side].active = line.state == 0;
         if(nextTrends[side].active)
         {
            nextTrends[side].olderTime = time[line.older];
            nextTrends[side].newerTime = time[line.newer];
            nextTrends[side].lastClosedTime = time[1];
            nextTrends[side].first = line.first;
            nextTrends[side].second = line.second;
         }
      }
      else
         nextTrends[side].active = false;
   }
   if(ok)
   {
      for(int side = 0; side < 2; ++side)
      {
         AutoTrackedTrends[side] = nextTrends[side];
         AutoLiquidityTrendEventStates[side] = trendState[side];
         AutoLiquidityTrendEventFound[side] = trendFound[side];
         AutoLiquidityTrendEventLevels[side] = trendLevel[side];
      }
      AutoLiquidityTrendEventTime = time[1];
   }
   if(ok && notify)
      for(int side = 0; side < 2; ++side)
         if(trendState[side] != 0)
            RaiseAlert(StringFormat("Liquidité %s %s sur %s (%s)",
                       side == 0 ? "résistance" : "support",
                       trendState[side] == 1 ? "balayée"
                       : trendState[side] == 2 ? "cassée" : "franchie, clôture sur ligne", _Symbol,
                       EnumToString((ENUM_TIMEFRAMES)_Period)));
   return ok;
}

#property strict
#property indicator_chart_window
#property indicator_buffers 0
#property indicator_plots   0
#property version "1.20"

const string PatternObjectPrefix = "SWCP_";
const int MaximumBreakoutLookback = 2000;
const int MinimumFlagBars = 5;
const int MinimumChartPatternBars = 8;
const int MinimumTriangleChannelBars = 10;
const int MaximumChartPatternBars = 30;
const int PoleBars = 8;
const int ContextBars = 12;
const int MinimumTouchSeparation = 3;

struct PatternDetection
{
   bool found;
   int direction;
   int breakoutShift;
   int startShift;
   int endShift;
   double high;
   double low;
   string name;
   double topStart;
   double topEnd;
   double bottomStart;
   double bottomEnd;
};

struct PriceRange
{
   double high;
   double low;
};

struct TrendLine
{
   double slope;
   double intercept;
};

struct Boundaries
{
   double highSlope;
   double highIntercept;
   double lowSlope;
   double lowIntercept;
   double average;
   double tolerance;
   int topTouches;
   int bottomTouches;
   int switches;
   int older;
   int newer;
};

const ENUM_TIMEFRAMES TrackedPeriods[] = {
   PERIOD_M1, PERIOD_M2, PERIOD_M3, PERIOD_M4, PERIOD_M5, PERIOD_M6,
   PERIOD_M10, PERIOD_M12, PERIOD_M15, PERIOD_M20, PERIOD_M30,
   PERIOD_H1, PERIOD_H2, PERIOD_H3, PERIOD_H4, PERIOD_H6, PERIOD_H8,
   PERIOD_H12, PERIOD_D1, PERIOD_W1, PERIOD_MN1
};
const int PeriodFlags[] = {
   OBJ_PERIOD_M1, OBJ_PERIOD_M2, OBJ_PERIOD_M3, OBJ_PERIOD_M4, OBJ_PERIOD_M5, OBJ_PERIOD_M6,
   OBJ_PERIOD_M10, OBJ_PERIOD_M12, OBJ_PERIOD_M15, OBJ_PERIOD_M20, OBJ_PERIOD_M30,
   OBJ_PERIOD_H1, OBJ_PERIOD_H2, OBJ_PERIOD_H3, OBJ_PERIOD_H4, OBJ_PERIOD_H6, OBJ_PERIOD_H8,
   OBJ_PERIOD_H12, OBJ_PERIOD_D1, OBJ_PERIOD_W1, OBJ_PERIOD_MN1
};

struct PeriodState
{
   bool active;
   bool stale;
   datetime lastBar;
   datetime retryAfter;
   datetime breakout;
   datetime start;
   datetime end;
   string name;
   int direction;
   double high;
   double low;
   double topStart;
   double topEnd;
   double bottomStart;
   double bottomEnd;
};

PeriodState PeriodStates[];

string PeriodPrefix(const ENUM_TIMEFRAMES timeframe)
{
   return PatternObjectPrefix + _Symbol + "_" + EnumToString(timeframe) + "_";
}

int VisibilityForPeriod(const ENUM_TIMEFRAMES timeframe)
{
   int mask = 0;
   for(int i = 0; i < ArraySize(TrackedPeriods); ++i)
   {
      mask |= PeriodFlags[i];
      if(TrackedPeriods[i] == timeframe)
         return mask;
   }
   Print("SilentWolf Chart Patterns : TF non pris en charge : ", EnumToString(timeframe));
   return OBJ_NO_PERIODS;
}

void ResetDetection(PatternDetection &detection)
{
   detection.found = false;
   detection.direction = 0;
   detection.breakoutShift = -1;
   detection.startShift = -1;
   detection.endShift = -1;
   detection.high = 0.0;
   detection.low = 0.0;
   detection.name = "";
}

bool ValidBar(const int shift, const int ratesTotal, const double &high[],
              const double &low[], const double &close[])
{
   return shift >= 0 && shift < ratesTotal
          && MathIsValidNumber(high[shift]) && MathIsValidNumber(low[shift])
          && MathIsValidNumber(close[shift])
          && high[shift] != EMPTY_VALUE && low[shift] != EMPTY_VALUE
          && close[shift] != EMPTY_VALUE
          && high[shift] >= low[shift]
          && close[shift] >= low[shift] && close[shift] <= high[shift];
}

double MeanRange(const int olderShift, const int newerShift,
                 const int ratesTotal, const double &high[], const double &low[])
{
   if(olderShift < newerShift || newerShift < 1 || olderShift >= ratesTotal)
      return 0.0;
   double total = 0.0;
   int count = 0;
   for(int shift = olderShift; shift >= newerShift; --shift)
   {
      if(!MathIsValidNumber(high[shift]) || !MathIsValidNumber(low[shift])
         || high[shift] == EMPTY_VALUE || low[shift] == EMPTY_VALUE
         || high[shift] < low[shift])
         return 0.0;
      total += high[shift] - low[shift];
      ++count;
   }
   return count > 0 ? total / count : 0.0;
}

double MeanVolume(const int olderShift, const int newerShift,
                  const int ratesTotal, const long &volume[])
{
   if(olderShift < newerShift || newerShift < 1 || olderShift >= ratesTotal)
      return 0.0;
   double total = 0.0;
   for(int shift = olderShift; shift >= newerShift; --shift)
   {
      if(volume[shift] <= 0)
         return 0.0;
      total += (double)volume[shift];
   }
   return total / (olderShift - newerShift + 1);
}

bool WindowRange(const int olderShift, const int newerShift, const int ratesTotal,
                 const double &high[], const double &low[], PriceRange &range)
{
   if(olderShift < newerShift || newerShift < 1 || olderShift >= ratesTotal)
      return false;
   range.high = -DBL_MAX;
   range.low = DBL_MAX;
   for(int shift = olderShift; shift >= newerShift; --shift)
   {
      if(!MathIsValidNumber(high[shift]) || !MathIsValidNumber(low[shift])
         || high[shift] == EMPTY_VALUE || low[shift] == EMPTY_VALUE
         || high[shift] < low[shift])
         return false;
      range.high = MathMax(range.high, high[shift]);
      range.low = MathMin(range.low, low[shift]);
   }
   return range.high > range.low;
}

// Volume must contract during the consolidation and expand on the breakout bar.
bool VolumeSupports(const int olderShift, const int newerShift, const int breakoutShift,
                    const int ratesTotal, const long &volume[])
{
   int middle = (int)MathFloor((olderShift + newerShift) / 2.0);
   double early = MeanVolume(olderShift, middle + 1, ratesTotal, volume);
   double late = MeanVolume(middle, newerShift, ratesTotal, volume);
   double all = MeanVolume(olderShift, newerShift, ratesTotal, volume);
   return early > 0.0 && late <= early && all > 0.0
          && (double)volume[breakoutShift] > all;
}

bool PoleVolumeHigher(const int olderShift, const int newerShift,
                      const int ratesTotal, const long &volume[])
{
   double pole = MeanVolume(olderShift + PoleBars, olderShift + 1, ratesTotal, volume);
   double window = MeanVolume(olderShift, newerShift, ratesTotal, volume);
   return window > 0.0 && pole > window;
}

// Pole directly preceding the formation: a fast, one-directional move.
double PoleHeight(const int direction, const int patternOlder, const int ratesTotal,
                  const double &open[], const double &high[], const double &low[],
                  const double &close[])
{
   int newer = patternOlder + 1;
   int older = patternOlder + PoleBars;
   if(older >= ratesTotal || !ValidBar(older, ratesTotal, high, low, close)
      || !ValidBar(newer, ratesTotal, high, low, close))
      return 0.0;
   double average = MeanRange(older, newer, ratesTotal, high, low);
   if(average <= 0.0)
      return 0.0;
   double movement = direction * (close[newer] - close[older]);
   if(movement < average * 4.0)
      return 0.0;
   int aligned = 0;
   for(int shift = older; shift >= newer; --shift)
      if((close[shift] - open[shift]) * direction > 0.0)
         ++aligned;
   if(aligned * 10 < PoleBars * 6)
      return 0.0;
   return movement;
}

bool HasTrend(const int direction, const int patternOlder, const int ratesTotal,
              const double &high[], const double &low[], const double &close[])
{
   int newer = patternOlder + 1;
   int older = patternOlder + ContextBars;
   if(older >= ratesTotal || !ValidBar(older, ratesTotal, high, low, close)
      || !ValidBar(newer, ratesTotal, high, low, close))
      return false;
   double average = MeanRange(older, newer, ratesTotal, high, low);
   if(average <= 0.0 || direction * (close[newer] - close[older]) < average * 2.0)
      return false;
   double early = 0.0;
   double late = 0.0;
   int advances = 0;
   for(int shift = older; shift >= newer; --shift)
   {
      if(!ValidBar(shift, ratesTotal, high, low, close))
         return false;
      if(shift >= newer + ContextBars / 2)
         early += close[shift];
      else
         late += close[shift];
      if(shift > newer && direction * (close[shift - 1] - close[shift]) > 0.0)
         ++advances;
   }
   return advances >= 3 && direction * (late - early) / (ContextBars / 2) >= average * 0.5;
}

void SetDetection(PatternDetection &detection, const int direction,
                  const int breakoutShift, const int startShift, const int endShift,
                  const double high, const double low, const string name)
{
   detection.found = true;
   detection.direction = direction;
   detection.breakoutShift = breakoutShift;
   detection.startShift = startShift;
   detection.endShift = endShift;
   detection.high = high;
   detection.low = low;
   detection.name = name;
}

bool IsConfirmedBreakout(const int breakoutShift, const int direction,
                         const double boundary, const double tolerance,
                         const double &close[])
{
   if(direction > 0)
      return close[breakoutShift] > boundary + tolerance
             && close[breakoutShift + 1] <= boundary + tolerance;
   return close[breakoutShift] < boundary - tolerance
          && close[breakoutShift + 1] >= boundary - tolerance;
}

// Local extremes at least MinimumTouchSeparation bars apart; the more extreme wins when too close.
int CollectPivots(const int olderShift, const int newerShift, const double &values[],
                  const bool upper, int &pivots[])
{
   ArrayResize(pivots, 0);
   int last = -1;
   for(int shift = olderShift; shift >= newerShift; --shift)
   {
      bool isPivot = true;
      if(shift < olderShift)
         isPivot = upper ? values[shift] >= values[shift + 1] : values[shift] <= values[shift + 1];
      if(isPivot && shift > newerShift)
         isPivot = upper ? values[shift] >= values[shift - 1] : values[shift] <= values[shift - 1];
      if(!isPivot)
         continue;
      int count = ArraySize(pivots);
      if(count > 0 && last - shift < MinimumTouchSeparation)
      {
         if(upper ? values[shift] > values[last] : values[shift] < values[last])
         {
            pivots[count - 1] = shift;
            last = shift;
         }
         continue;
      }
      ArrayResize(pivots, count + 1);
      pivots[count] = shift;
      last = shift;
   }
   return ArraySize(pivots);
}

void CopyShifts(const int &source[], int &target[])
{
   int count = ArraySize(source);
   ArrayResize(target, count);
   for(int i = 0; i < count; ++i)
      target[i] = source[i];
}

bool FitLine(const int olderShift, const double &values[], const int &pivots[],
             TrendLine &line)
{
   int count = ArraySize(pivots);
   if(count < 2)
      return false;
   double sumX = 0.0, sumY = 0.0, sumXX = 0.0, sumXY = 0.0;
   for(int i = 0; i < count; ++i)
   {
      double x = olderShift - pivots[i];
      double y = values[pivots[i]];
      sumX += x;
      sumY += y;
      sumXX += x * x;
      sumXY += x * y;
   }
   double denominator = count * sumXX - sumX * sumX;
   if(denominator == 0.0)
      return false;
   line.slope = (count * sumXY - sumX * sumY) / denominator;
   line.intercept = (sumY - line.slope * sumX) / count;
   return MathIsValidNumber(line.slope) && MathIsValidNumber(line.intercept);
}

// Find the line supported by the most separated pivots, rather than fitting
// internal swings as if they were boundary contacts.
bool FitBoundary(const int olderShift, const int newerShift, const double &values[],
                 const double &close[], const bool upper, const double tolerance, TrendLine &line,
                 int &touches[])
{
   int pivots[];
   int count = CollectPivots(olderShift, newerShift, values, upper, pivots);
   if(count < 2)
      return false;
   int bestCount = 0;
   double bestError = DBL_MAX;
   int bestTouches[];
   for(int i = 0; i < count - 1; ++i)
   {
      for(int j = i + 1; j < count; ++j)
      {
         double slope = (values[pivots[j]] - values[pivots[i]]) / (pivots[i] - pivots[j]);
         double intercept = values[pivots[i]] - slope * (olderShift - pivots[i]);
         bool containsCloses = true;
         for(int shift = olderShift; shift >= newerShift; --shift)
         {
            double fitted = intercept + slope * (olderShift - shift);
            if(upper ? close[shift] > fitted + tolerance : close[shift] < fitted - tolerance)
            {
               containsCloses = false;
               break;
            }
         }
         if(!containsCloses)
            continue;
         int selected[];
         double error = 0.0;
         for(int k = 0; k < count; ++k)
         {
            double fitted = intercept + slope * (olderShift - pivots[k]);
            double residual = MathAbs(values[pivots[k]] - fitted);
            if(residual <= tolerance)
            {
               int size = ArraySize(selected);
               ArrayResize(selected, size + 1);
               selected[size] = pivots[k];
               error += residual;
            }
         }
         int size = ArraySize(selected);
         if(size > bestCount || (size == bestCount && error < bestError))
         {
            bestCount = size;
            bestError = error;
            CopyShifts(selected, bestTouches);
         }
      }
   }
   if(bestCount < 2 || !FitLine(olderShift, values, bestTouches, line))
      return false;
   CopyShifts(bestTouches, touches);
   return true;
}

int CountSwitches(const int &topTouches[], const int &bottomTouches[])
{
   int topCount = ArraySize(topTouches);
   int bottomCount = ArraySize(bottomTouches);
   int i = 0, j = 0, side = 0, switches = 0;
   while(i < topCount || j < bottomCount)
   {
      int current;
      if(i < topCount && j < bottomCount && topTouches[i] == bottomTouches[j])
      {
         ++i;
         ++j;
         continue;
      }
      if(j >= bottomCount || (i < topCount && topTouches[i] >= bottomTouches[j]))
      {
         current = 1;
         ++i;
      }
      else
      {
         current = -1;
         ++j;
      }
      if(side != 0 && current != side)
         ++switches;
      side = current;
   }
   return switches;
}

double UpperAt(const Boundaries &b, const int shift)
{
   return b.highIntercept + b.highSlope * (b.older - shift);
}

double LowerAt(const Boundaries &b, const int shift)
{
   return b.lowIntercept + b.lowSlope * (b.older - shift);
}

// Two separated touches per boundary, alternating between them, closes kept inside.
bool BuildBoundaries(const int breakoutShift, const int length, const int ratesTotal,
                     const double &high[], const double &low[], const double &close[],
                     Boundaries &b)
{
   b.older = breakoutShift + length;
   b.newer = breakoutShift + 1;
   if(b.older >= ratesTotal)
      return false;
   for(int shift = b.older; shift >= b.newer; --shift)
      if(!ValidBar(shift, ratesTotal, high, low, close))
         return false;
   b.average = MeanRange(b.older, b.newer, ratesTotal, high, low);
   if(b.average <= 0.0)
      return false;
   b.tolerance = MathMax(_Point, b.average * 0.30);
   TrendLine upperLine;
   TrendLine lowerLine;
   int topTouches[];
   int bottomTouches[];
   if(!FitBoundary(b.older, b.newer, high, close, true, b.tolerance, upperLine, topTouches)
      || !FitBoundary(b.older, b.newer, low, close, false, b.tolerance, lowerLine, bottomTouches))
      return false;
   b.highSlope = upperLine.slope;
   b.highIntercept = upperLine.intercept;
   b.lowSlope = lowerLine.slope;
   b.lowIntercept = lowerLine.intercept;
   b.topTouches = ArraySize(topTouches);
   b.bottomTouches = ArraySize(bottomTouches);
   b.switches = CountSwitches(topTouches, bottomTouches);
   if(b.topTouches < 2 || b.bottomTouches < 2 || b.switches < 2
      || UpperAt(b, b.older) <= LowerAt(b, b.older)
      || UpperAt(b, b.newer) <= LowerAt(b, b.newer))
      return false;
   for(int shift = b.older; shift >= b.newer; --shift)
      if(close[shift] > UpperAt(b, shift) + b.tolerance
         || close[shift] < LowerAt(b, shift) - b.tolerance)
         return false;
   return true;
}

bool ConfirmedLineBreakout(const int breakoutShift, const int direction,
                           const Boundaries &b, const double &open[],
                           const double &close[])
{
   if((close[breakoutShift] - open[breakoutShift]) * direction < b.average * 0.5)
      return false;
   // Fakeout: the next closed bar must not fall back inside the boundary.
   if(breakoutShift > 1)
   {
      double next = direction > 0 ? UpperAt(b, breakoutShift - 1) : LowerAt(b, breakoutShift - 1);
      if(direction > 0 ? close[breakoutShift - 1] <= next : close[breakoutShift - 1] >= next)
         return false;
   }
   if(direction > 0)
      return close[breakoutShift] > UpperAt(b, breakoutShift) + b.tolerance
             && close[breakoutShift + 1] <= UpperAt(b, breakoutShift + 1) + b.tolerance;
   return close[breakoutShift] < LowerAt(b, breakoutShift) - b.tolerance
          && close[breakoutShift + 1] >= LowerAt(b, breakoutShift + 1) - b.tolerance;
}

int BreakoutDirection(const int breakoutShift, const Boundaries &b,
                      const double &open[], const double &close[])
{
   if(ConfirmedLineBreakout(breakoutShift, 1, b, open, close))
      return 1;
   if(ConfirmedLineBreakout(breakoutShift, -1, b, open, close))
      return -1;
   return 0;
}

bool DetectRectangle(const int breakoutShift, const int ratesTotal, const Boundaries &b,
                     const double &open[], const double &high[], const double &low[],
                     const double &close[], const long &volume[],
                     PatternDetection &detection)
{
   double span = b.older - b.newer;
   double top = (UpperAt(b, b.older) + UpperAt(b, b.newer)) / 2.0;
   double bottom = (LowerAt(b, b.older) + LowerAt(b, b.newer)) / 2.0;
   if(b.switches < 3 || top - bottom < b.average * 2.0
      || MathAbs(b.highSlope) * span > b.tolerance
      || MathAbs(b.lowSlope) * span > b.tolerance)
      return false;
   int direction = BreakoutDirection(breakoutShift, b, open, close);
   if(direction == 0 || !HasTrend(direction, b.older, ratesTotal, high, low, close)
      || !VolumeSupports(b.older, b.newer, breakoutShift, ratesTotal, volume))
      return false;
   SetDetection(detection, direction, breakoutShift, b.older, b.newer, top, bottom,
                direction > 0 ? "Rectangle haussier" : "Rectangle baissier");
   detection.topStart = UpperAt(b, b.older);
   detection.topEnd = UpperAt(b, b.newer);
   detection.bottomStart = LowerAt(b, b.older);
   detection.bottomEnd = LowerAt(b, b.newer);
   return true;
}

bool DetectTriangle(const int breakoutShift, const int ratesTotal, const Boundaries &b,
                    const bool requirePole, const double &open[], const double &high[],
                    const double &low[], const double &close[], const long &volume[],
                    PatternDetection &detection)
{
   double span = b.older - b.newer;
   double oldWidth = UpperAt(b, b.older) - LowerAt(b, b.older);
   double newWidth = UpperAt(b, b.newer) - LowerAt(b, b.newer);
   double flat = b.tolerance / span;
   double slopeDifference = b.lowSlope - b.highSlope;
   if(newWidth <= 0.0 || newWidth > oldWidth * 0.75 || slopeDifference <= 0.0
      || b.highSlope > flat || b.lowSlope < -flat)
      return false;
   double breakoutPosition = (b.older - breakoutShift) / (oldWidth / slopeDifference);
   if(requirePole)
   {
      if(breakoutPosition > 2.0 / 3.0)
         return false;
   }
   else if(breakoutPosition < 0.5 || breakoutPosition > 0.75)
      return false;
   int direction = BreakoutDirection(breakoutShift, b, open, close);
   if(direction == 0 || !VolumeSupports(b.older, b.newer, breakoutShift, ratesTotal, volume))
      return false;
   if(requirePole)
   {
      double pole = PoleHeight(direction, b.older, ratesTotal, open, high, low, close);
      if(pole <= 0.0 || oldWidth > pole * 0.5
         || direction * (b.highSlope + b.lowSlope) > 2.0 * flat
         || !PoleVolumeHigher(b.older, b.newer, ratesTotal, volume))
         return false;
   }
   else if(!HasTrend(direction, b.older, ratesTotal, high, low, close))
      return false;
   SetDetection(detection, direction, breakoutShift, b.older, b.newer,
                MathMax(UpperAt(b, b.older), UpperAt(b, b.newer)),
                MathMin(LowerAt(b, b.older), LowerAt(b, b.newer)),
                requirePole
                ? (direction > 0 ? "Pennant haussier" : "Pennant baissier")
                : (direction > 0 ? "Triangle haussier" : "Triangle baissier"));
   detection.topStart = UpperAt(b, b.older);
   detection.topEnd = UpperAt(b, b.newer);
   detection.bottomStart = LowerAt(b, b.older);
   detection.bottomEnd = LowerAt(b, b.newer);
   return true;
}

bool DetectChannel(const int breakoutShift, const int ratesTotal, const Boundaries &b,
                   const bool requirePole, const double &open[], const double &high[],
                   const double &low[], const double &close[], const long &volume[],
                   PatternDetection &detection)
{
   double span = b.older - b.newer;
   double width = ((UpperAt(b, b.older) - LowerAt(b, b.older))
                   + (UpperAt(b, b.newer) - LowerAt(b, b.newer))) / 2.0;
   double middleSlope = (b.highSlope + b.lowSlope) / 2.0;
   if(MathAbs(b.highSlope - b.lowSlope) * span > MathMax(b.tolerance * 2.0, width * 0.2)
      || b.highSlope * b.lowSlope <= 0.0
      || MathAbs(middleSlope) * span < b.tolerance)
      return false;
   int direction = BreakoutDirection(breakoutShift, b, open, close);
   if(direction == 0 || direction * middleSlope >= 0.0)
      return false;
   if(requirePole)
   {
      PriceRange range;
      double pole = PoleHeight(direction, b.older, ratesTotal, open, high, low, close);
      if(pole <= 0.0
         || !WindowRange(b.older, b.newer, ratesTotal, high, low, range)
         || !PoleVolumeHigher(b.older, b.newer, ratesTotal, volume)
         || !VolumeSupports(b.older, b.newer, breakoutShift, ratesTotal, volume))
         return false;
      double retracement = direction > 0 ? close[b.older + 1] - range.low
                                         : range.high - close[b.older + 1];
      if(retracement > pole * 0.5)
         return false;
   }
   else if(!HasTrend(direction, b.older, ratesTotal, high, low, close))
      return false;
   SetDetection(detection, direction, breakoutShift, b.older, b.newer,
                MathMax(UpperAt(b, b.older), UpperAt(b, b.newer)),
                MathMin(LowerAt(b, b.older), LowerAt(b, b.newer)),
                requirePole
                ? (direction > 0 ? "Flag haussière" : "Flag baissière")
                : (middleSlope > 0.0 ? "Canal haussier" : "Canal baissier"));
   detection.topStart = UpperAt(b, b.older);
   detection.topEnd = UpperAt(b, b.newer);
   detection.bottomStart = LowerAt(b, b.older);
   detection.bottomEnd = LowerAt(b, b.newer);
   return true;
}

void KeepBest(PatternDetection &best, const PatternDetection &candidate)
{
   if(candidate.found && (!best.found || candidate.startShift > best.startShift))
      best = candidate;
}

bool DetectAtBreakout(const int breakoutShift, const int ratesTotal,
                      const double &open[], const double &high[],
                      const double &low[], const double &close[],
                      const long &volume[], PatternDetection &best)
{
   ResetDetection(best);
   PatternDetection candidate;
   Boundaries b;
   double body = MathAbs(close[breakoutShift] - open[breakoutShift]);
   for(int length = 1; length <= MaximumChartPatternBars; ++length)
   {
      int shift = breakoutShift + length;
      if(shift >= ratesTotal || !ValidBar(shift, ratesTotal, high, low, close))
         break;
      if(length < MinimumFlagBars
         || body < MeanRange(shift, breakoutShift + 1, ratesTotal, high, low) * 0.5)
         continue;
      if(!BuildBoundaries(breakoutShift, length, ratesTotal, high, low, close, b))
         continue;
      if(length >= MinimumChartPatternBars)
      {
         ResetDetection(candidate);
         DetectRectangle(breakoutShift, ratesTotal, b, open, high, low, close, volume,
                         candidate);
         KeepBest(best, candidate);
      }
      if(length >= MinimumTriangleChannelBars)
      {
         ResetDetection(candidate);
         DetectTriangle(breakoutShift, ratesTotal, b, false, open, high, low, close,
                        volume, candidate);
         KeepBest(best, candidate);
         ResetDetection(candidate);
         DetectChannel(breakoutShift, ratesTotal, b, false, open, high, low, close,
                       volume, candidate);
         KeepBest(best, candidate);
      }
      if(length <= PoleBars)
      {
         ResetDetection(candidate);
         DetectTriangle(breakoutShift, ratesTotal, b, true, open, high, low, close,
                        volume, candidate);
         KeepBest(best, candidate);
         ResetDetection(candidate);
         DetectChannel(breakoutShift, ratesTotal, b, true, open, high, low, close,
                       volume, candidate);
         KeepBest(best, candidate);
      }
   }
   return best.found;
}

bool FindLatestDetection(const int ratesTotal, const double &open[],
                         const double &high[], const double &low[],
                         const double &close[], const long &volume[],
                         PatternDetection &latest)
{
   ResetDetection(latest);
   int oldestBreakout = (int)MathMin((double)(ratesTotal - 10),
                                     (double)MaximumBreakoutLookback);
   for(int breakout = 2; breakout <= oldestBreakout; ++breakout)
   {
      if(!ValidBar(breakout, ratesTotal, high, low, close)
         || !ValidBar(breakout + 1, ratesTotal, high, low, close)
         || !ValidBar(breakout - 1, ratesTotal, high, low, close)
         || !MathIsValidNumber(open[breakout]) || open[breakout] == EMPTY_VALUE
         || open[breakout] < low[breakout] || open[breakout] > high[breakout]
         || close[breakout] == close[breakout + 1]
         || close[breakout] == open[breakout])
         continue;
      PatternDetection candidate;
      if(DetectAtBreakout(breakout, ratesTotal, open, high, low, close, volume, candidate))
      {
         latest = candidate;
         return true;
      }
   }
   return false;
}

color DetectionColor(const int direction)
{
   return direction > 0 ? clrDodgerBlue : clrTomato;
}

bool DrawDetection(const PatternDetection &detection, const datetime &time[],
                   const ENUM_TIMEFRAMES timeframe)
{
   string prefix = PeriodPrefix(timeframe);
   string upperName = prefix + "Upper";
   string lowerName = prefix + "Lower";
   string labelName = prefix + "Label";
   int visibility = VisibilityForPeriod(timeframe);
   datetime leftTime = time[detection.startShift];
   datetime rightTime = time[detection.endShift];
   if(leftTime >= rightTime || rightTime <= 0)
      return false;

   if(!ObjectCreate(0, upperName, OBJ_TREND, 0, leftTime, detection.topStart,
                    rightTime, detection.topEnd)
      || !ObjectCreate(0, lowerName, OBJ_TREND, 0, leftTime, detection.bottomStart,
                       rightTime, detection.bottomEnd))
   {
      Print("SilentWolf Chart Patterns : création des bornes impossible : ", GetLastError());
      ObjectsDeleteAll(0, prefix);
      return false;
   }
   bool ok = true;
   ok = ObjectSetInteger(0, upperName, OBJPROP_RAY_RIGHT, false) && ok;
   ok = ObjectSetInteger(0, lowerName, OBJPROP_RAY_RIGHT, false) && ok;
   ok = ObjectSetInteger(0, upperName, OBJPROP_COLOR, DetectionColor(detection.direction)) && ok;
   ok = ObjectSetInteger(0, lowerName, OBJPROP_COLOR, DetectionColor(detection.direction)) && ok;
   ok = ObjectSetInteger(0, upperName, OBJPROP_STYLE, STYLE_DASH) && ok;
   ok = ObjectSetInteger(0, lowerName, OBJPROP_STYLE, STYLE_DASH) && ok;
   ok = ObjectSetInteger(0, upperName, OBJPROP_SELECTABLE, false) && ok;
   ok = ObjectSetInteger(0, lowerName, OBJPROP_SELECTABLE, false) && ok;
   ok = ObjectSetInteger(0, upperName, OBJPROP_HIDDEN, true) && ok;
   ok = ObjectSetInteger(0, lowerName, OBJPROP_HIDDEN, true) && ok;
   ok = ObjectSetInteger(0, upperName, OBJPROP_TIMEFRAMES, visibility) && ok;
   ok = ObjectSetInteger(0, lowerName, OBJPROP_TIMEFRAMES, visibility) && ok;

   double labelPrice = detection.direction > 0
                       ? detection.low - 10.0 * _Point
                       : detection.high + 10.0 * _Point;
   if(!ObjectCreate(0, labelName, OBJ_TEXT, 0, time[detection.breakoutShift], labelPrice))
   {
      Print("SilentWolf Chart Patterns : création de l'étiquette impossible : ", GetLastError());
      ObjectsDeleteAll(0, prefix);
      return false;
   }
   string periodName = StringSubstr(EnumToString(timeframe), 7);
   ok = ObjectSetString(0, labelName, OBJPROP_TEXT, detection.name + " [" + periodName + "]") && ok;
   ok = ObjectSetInteger(0, labelName, OBJPROP_COLOR, DetectionColor(detection.direction)) && ok;
   ok = ObjectSetInteger(0, labelName, OBJPROP_FONTSIZE, 9) && ok;
   ok = ObjectSetInteger(0, labelName, OBJPROP_ANCHOR,
                         detection.direction > 0 ? ANCHOR_UPPER : ANCHOR_LOWER) && ok;
   ok = ObjectSetInteger(0, labelName, OBJPROP_SELECTABLE, false) && ok;
   ok = ObjectSetInteger(0, labelName, OBJPROP_HIDDEN, true) && ok;
   ok = ObjectSetInteger(0, labelName, OBJPROP_TIMEFRAMES, visibility) && ok;
   string tooltip = detection.name + " | TF " + EnumToString(timeframe)
                    + " | cassure confirmée " + TimeToString(time[detection.breakoutShift],
                                                               TIME_DATE | TIME_MINUTES);
   ok = ObjectSetString(0, labelName, OBJPROP_TOOLTIP, tooltip) && ok;
   if(!ok)
   {
      Print("SilentWolf Chart Patterns : configuration de l'affichage impossible : ", GetLastError());
      ObjectsDeleteAll(0, prefix);
      return false;
   }
   ChartRedraw(0);
   return true;
}

bool ClearDetection(const int index)
{
   if(ObjectsDeleteAll(0, PeriodPrefix(TrackedPeriods[index])) < 0)
   {
      Print("SilentWolf Chart Patterns : suppression de l'ancienne détection impossible : ", GetLastError());
      return false;
   }
   PeriodStates[index].breakout = 0;
   PeriodStates[index].start = 0;
   PeriodStates[index].name = "";
   return true;
}

bool PriorDetectionHistoryAvailable(const int index, const int ratesTotal, const datetime &time[])
{
   string label = PeriodPrefix(TrackedPeriods[index]) + "Label";
   if(ObjectFind(0, label) < 0)
      return true;
   long previousTime = 0;
   if(!ObjectGetInteger(0, label, OBJPROP_TIME, 0, previousTime))
   {
      Print("SilentWolf Chart Patterns : date de la détection indisponible : ", GetLastError());
      return false;
   }
   if((datetime)previousTime > time[0])
      return false;
   if((datetime)previousTime < time[ratesTotal - 1])
      return ratesTotal >= MaximumBreakoutLookback + 10;
   for(int shift = 1; shift < ratesTotal; ++shift)
   {
      if(time[shift] == (datetime)previousTime)
         return ratesTotal - shift >= MaximumChartPatternBars + ContextBars + 2;
      if(time[shift] < (datetime)previousTime)
         return true;
   }
   return false;
}

bool DetectionObjectsIntact(const int index)
{
   string prefix = PeriodPrefix(TrackedPeriods[index]);
   return ObjectFind(0, prefix + "Label") >= 0
          && ObjectFind(0, prefix + "Upper") >= 0
          && ObjectFind(0, prefix + "Lower") >= 0;
}

bool PublishLatestDetection(const int index, const int ratesTotal, const datetime &time[],
                            const double &open[], const double &high[],
                            const double &low[], const double &close[],
                            const long &volume[])
{
   PatternDetection detection;
   if(!FindLatestDetection(ratesTotal, open, high, low, close, volume, detection))
   {
      if(!PriorDetectionHistoryAvailable(index, ratesTotal, time))
      {
         Print("SilentWolf Chart Patterns : historique incomplet pour ", EnumToString(TrackedPeriods[index]));
         MarkSourceStatus(index, true);
         return false;
      }
      return ClearDetection(index);
   }
   datetime breakoutTime = time[detection.breakoutShift];
   datetime startTime = time[detection.startShift];
   datetime endTime = time[detection.endShift];
   if(breakoutTime == PeriodStates[index].breakout && startTime == PeriodStates[index].start
      && endTime == PeriodStates[index].end
      && detection.name == PeriodStates[index].name
      && detection.direction == PeriodStates[index].direction
      && detection.high == PeriodStates[index].high && detection.low == PeriodStates[index].low
      && detection.topStart == PeriodStates[index].topStart && detection.topEnd == PeriodStates[index].topEnd
      && detection.bottomStart == PeriodStates[index].bottomStart && detection.bottomEnd == PeriodStates[index].bottomEnd
      && DetectionObjectsIntact(index))
      return true;

   if(!ClearDetection(index))
      return false;
   if(DrawDetection(detection, time, TrackedPeriods[index]))
   {
      PeriodStates[index].breakout = breakoutTime;
      PeriodStates[index].start = startTime;
      PeriodStates[index].end = endTime;
      PeriodStates[index].name = detection.name;
      PeriodStates[index].direction = detection.direction;
      PeriodStates[index].high = detection.high;
      PeriodStates[index].low = detection.low;
      PeriodStates[index].topStart = detection.topStart;
      PeriodStates[index].topEnd = detection.topEnd;
      PeriodStates[index].bottomStart = detection.bottomStart;
      PeriodStates[index].bottomEnd = detection.bottomEnd;
      return true;
   }
   return false;
}

bool RestoreTimeframeVisibility()
{
   bool ok = true;
   for(int i = 0; i < ArraySize(TrackedPeriods); ++i)
   {
      string prefix = PeriodPrefix(TrackedPeriods[i]);
      string names[3] = { prefix + "Label", prefix + "Upper", prefix + "Lower" };
      int visibility = VisibilityForPeriod(TrackedPeriods[i]);
      for(int j = 0; j < 3; ++j)
         if(ObjectFind(0, names[j]) >= 0
            && !ObjectSetInteger(0, names[j], OBJPROP_TIMEFRAMES, visibility))
            ok = false;
   }
   if(!ok)
   {
      Print("SilentWolf Chart Patterns : visibilité des figures impossible : ", GetLastError());
      return false;
   }
   ChartRedraw(0);
   return true;
}

int OnInit()
{
   IndicatorSetString(INDICATOR_SHORTNAME, "SilentWolf Chart Patterns");
   ArrayResize(PeriodStates, ArraySize(TrackedPeriods));
   string symbolPrefix = PatternObjectPrefix + _Symbol + "_PERIOD_";
   for(int i = ObjectsTotal(0, 0, -1) - 1; i >= 0; --i)
   {
      string name = ObjectName(0, i, 0, -1);
      if(StringFind(name, PatternObjectPrefix) == 0 && StringFind(name, symbolPrefix) != 0)
         if(!ObjectDelete(0, name))
            Print("SilentWolf Chart Patterns : suppression d'un ancien symbole impossible : ", GetLastError());
   }
   for(int i = 0; i < ArraySize(TrackedPeriods); ++i)
   {
      string prefix = PeriodPrefix(TrackedPeriods[i]);
      bool incomplete = ObjectFind(0, prefix + "Label") >= 0
                        && (ObjectFind(0, prefix + "Upper") < 0
                            || ObjectFind(0, prefix + "Lower") < 0);
      if((ObjectFind(0, prefix + "Area") >= 0 || incomplete)
         && ObjectsDeleteAll(0, prefix) < 0)
      {
         Print("SilentWolf Chart Patterns : suppression d'anciens objets impossible : ", GetLastError());
         return INIT_FAILED;
      }
      PeriodStates[i].active = ObjectFind(0, PeriodPrefix(TrackedPeriods[i]) + "Label") >= 0;
      PeriodStates[i].stale = false;
      PeriodStates[i].lastBar = 0;
      PeriodStates[i].retryAfter = 0;
      PeriodStates[i].breakout = 0;
      PeriodStates[i].start = 0;
      PeriodStates[i].name = "";
   }
   if(!RestoreTimeframeVisibility())
      return INIT_FAILED;
   return INIT_SUCCEEDED;
}

void OnDeinit(const int reason)
{
   if(reason != REASON_CHARTCHANGE && ObjectsDeleteAll(0, PatternObjectPrefix) < 0)
      Print("SilentWolf Chart Patterns : nettoyage à la fermeture impossible : ", GetLastError());
}

void MarkSourceStatus(const int index, const bool unavailable)
{
   PeriodStates[index].stale = unavailable;
   string label = PeriodPrefix(TrackedPeriods[index]) + "Label";
   if(ObjectFind(0, label) < 0)
      return;
   string text = "";
   if(!ObjectGetString(0, label, OBJPROP_TEXT, 0, text))
   {
      Print("SilentWolf Chart Patterns : lecture de l'étiquette impossible : ", GetLastError());
      return;
   }
   string marker = " [données indisponibles]";
   int position = StringFind(text, marker);
   if(unavailable && position < 0)
      text += marker;
   else if(!unavailable && position >= 0)
      text = StringSubstr(text, 0, position);
   else
      return;
   if(!ObjectSetString(0, label, OBJPROP_TEXT, text))
      Print("SilentWolf Chart Patterns : état de l'historique impossible à afficher : ", GetLastError());
}

// Recalculate only periods that have already produced a visible detection.
void RefreshOtherPeriods(const ENUM_TIMEFRAMES current)
{
   for(int i = 0; i < ArraySize(TrackedPeriods); ++i)
   {
      ENUM_TIMEFRAMES tf = TrackedPeriods[i];
      if(!PeriodStates[i].active || tf == current || TimeLocal() < PeriodStates[i].retryAfter)
         continue;
      datetime sourceBar = iTime(_Symbol, tf, 0);
      if(sourceBar != 0 && sourceBar == PeriodStates[i].lastBar && !PeriodStates[i].stale
         && (PeriodStates[i].breakout == 0 || DetectionObjectsIntact(i)))
         continue;

      MqlRates rates[];
      ArraySetAsSeries(rates, true);
      int requested = MaximumBreakoutLookback + MaximumChartPatternBars + ContextBars + 10;
      int copied = CopyRates(_Symbol, tf, 0, requested, rates);
      long synchronized = 0;
      int available = Bars(_Symbol, tf);
      if(copied < 11 || available <= 0
         || copied < MathMin(requested, available)
         || !SeriesInfoInteger(_Symbol, tf, SERIES_SYNCHRONIZED, synchronized)
         || synchronized == 0)
      {
         Print("SilentWolf Chart Patterns : historique indisponible pour ", EnumToString(tf),
               ", conservation du dernier affichage ; erreur ", GetLastError());
         MarkSourceStatus(i, true);
         PeriodStates[i].retryAfter = TimeLocal() + 30;
         continue;
      }
      datetime times[];
      double opens[], highs[], lows[], closes[];
      long volumes[];
      ArrayResize(times, copied);
      ArrayResize(opens, copied);
      ArrayResize(highs, copied);
      ArrayResize(lows, copied);
      ArrayResize(closes, copied);
      ArrayResize(volumes, copied);
      ArraySetAsSeries(times, true);
      ArraySetAsSeries(opens, true);
      ArraySetAsSeries(highs, true);
      ArraySetAsSeries(lows, true);
      ArraySetAsSeries(closes, true);
      ArraySetAsSeries(volumes, true);
      for(int bar = 0; bar < copied; ++bar)
      {
         times[bar] = rates[bar].time;
         opens[bar] = rates[bar].open;
         highs[bar] = rates[bar].high;
         lows[bar] = rates[bar].low;
         closes[bar] = rates[bar].close;
         volumes[bar] = rates[bar].tick_volume;
      }
      if(PublishLatestDetection(i, copied, times, opens, highs, lows, closes, volumes))
      {
         MarkSourceStatus(i, false);
         PeriodStates[i].lastBar = times[0];
         PeriodStates[i].retryAfter = 0;
      }
      else
         PeriodStates[i].retryAfter = TimeLocal() + 30;
   }
}

int OnCalculate(const int rates_total, const int prev_calculated,
                const datetime &time[], const double &open[],
                const double &high[], const double &low[],
                const double &close[], const long &tick_volume[],
                const long &volume[], const int &spread[])
{
   ArraySetAsSeries(time, true);
   ArraySetAsSeries(open, true);
   ArraySetAsSeries(high, true);
   ArraySetAsSeries(low, true);
   ArraySetAsSeries(close, true);
   ArraySetAsSeries(tick_volume, true);

   ENUM_TIMEFRAMES current = (ENUM_TIMEFRAMES)_Period;
   for(int i = 0; i < ArraySize(TrackedPeriods); ++i)
   {
      if(TrackedPeriods[i] != current)
         continue;
      PeriodStates[i].active = true;
      if(rates_total < 11)
         MarkSourceStatus(i, true);
      if(rates_total >= 11 && (prev_calculated == 0 || PeriodStates[i].lastBar != time[0]
                               || PeriodStates[i].stale
                               || (PeriodStates[i].breakout != 0 && !DetectionObjectsIntact(i)))
         && TimeLocal() >= PeriodStates[i].retryAfter)
      {
         if(prev_calculated == 0)
            PeriodStates[i].breakout = 0;
         if(PublishLatestDetection(i, rates_total, time, open, high, low, close, tick_volume))
         {
            MarkSourceStatus(i, false);
            PeriodStates[i].lastBar = time[0];
            PeriodStates[i].retryAfter = 0;
         }
         else
            PeriodStates[i].retryAfter = TimeLocal() + 30;
      }
      break;
   }
   RefreshOtherPeriods(current);
   return rates_total;
}

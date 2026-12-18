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

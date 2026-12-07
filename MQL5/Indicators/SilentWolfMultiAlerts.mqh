// The visual indicator owns these readers; internal readers never start monitors.
struct MultiAlertState
{
   ENUM_TIMEFRAMES timeframe;
   int handle;
   datetime observedBar;
   datetime pendingBar;
};

MultiAlertState MultiAlertStates[];
MqlParam MultiAlertParameters[];
datetime MultiAlertWarningTime = 0;

void MultiAlertWarning(const string message)
{
   datetime now = TimeLocal();
   if(MultiAlertWarningTime == 0 || now - MultiAlertWarningTime >= 60)
   {
      Print("SilentWolf alertes multi-TF : ", message, " Erreur: ", GetLastError());
      MultiAlertWarningTime = now;
   }
}

bool InitMultiAlerts()
{
   ENUM_TIMEFRAMES supported[] = {
      PERIOD_M1, PERIOD_M2, PERIOD_M3, PERIOD_M4, PERIOD_M5, PERIOD_M6,
      PERIOD_M10, PERIOD_M12, PERIOD_M15, PERIOD_M20, PERIOD_M30, PERIOD_H1,
      PERIOD_H2, PERIOD_H3, PERIOD_H4, PERIOD_H6, PERIOD_H8, PERIOD_H12,
      PERIOD_D1, PERIOD_W1, PERIOD_MN1
   };
   string configured = InpAlertTimeframes;
   StringReplace(configured, ";", ",");
   StringReplace(configured, "/", ",");
   if(configured == "")
      return true;
   string names[];
   int count = StringSplit(configured, ',', names);
   for(int i = 0; i < count; ++i)
   {
      StringTrimLeft(names[i]);
      StringTrimRight(names[i]);
      StringToUpper(names[i]);
      ENUM_TIMEFRAMES period = PERIOD_CURRENT;
      for(int j = 0; j < ArraySize(supported); ++j)
         if(names[i] == StringSubstr(EnumToString(supported[j]), 7))
            period = supported[j];
      if(period == PERIOD_CURRENT)
      {
         Print("SilentWolf : unité de temps d'alerte invalide : ", names[i]);
         return false;
      }
      if(period == _Period)
         continue;
      bool duplicate = false;
      for(int j = 0; j < ArraySize(MultiAlertStates); ++j)
         if(MultiAlertStates[j].timeframe == period)
            duplicate = true;
      if(duplicate)
         continue;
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
   }
   return true;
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
   string ownName = MQLInfoString(MQL_PROGRAM_NAME);
   int found = 0;
   for(int i = 0; i < ChartIndicatorsTotal(0, 0); ++i)
      if(ChartIndicatorName(0, 0, i) == ownName)
         ++found;
   if(found != 1)
   {
      MultiAlertWarning("un seul indicateur du même type doit être attaché au graphique.");
      return false;
   }
   int visual = ChartIndicatorGet(0, 0, ownName);
   if(visual == INVALID_HANDLE)
   {
      MultiAlertWarning("lecture des paramètres de l'indicateur impossible.");
      return false;
   }
   ENUM_INDICATOR kind = IND_CUSTOM;
   MqlParam parameters[];
   int count = IndicatorParameters(visual, kind, parameters);
   IndicatorRelease(visual);
   if(kind != IND_CUSTOM || count < 40 || ArraySize(parameters) < 40
      || parameters[0].type != TYPE_STRING || parameters[1].type != TYPE_BOOL
      || parameters[2].type != TYPE_LONG || parameters[38].type != TYPE_STRING
      || parameters[39].type != TYPE_BOOL || parameters[1].integer_value != 0)
   {
      MultiAlertWarning("paramètres incompatibles ; recompilez l'indicateur.");
      return false;
   }
   string path = parameters[0].string_value;
   StringReplace(path, "/", "\\");
   string lower = path;
   StringToLower(lower);
   if(StringFind(lower, "indicators\\") == 0)
      path = StringSubstr(path, StringLen("indicators\\"));
   parameters[0].string_value = path;
   parameters[1].integer_value = 1;
   parameters[2].integer_value = ChartID();
   parameters[39].integer_value = 1;
   if(ArrayResize(MultiAlertParameters, 40) != 40)
   {
      ArrayResize(MultiAlertParameters, 0);
      MultiAlertWarning("copie des paramètres impossible.");
      return false;
   }
   for(int i = 0; i < 40; ++i)
      MultiAlertParameters[i] = parameters[i];
   return true;
}

void UpdateMultiAlerts()
{
   if(ArraySize(MultiAlertStates) == 0 || MQLInfoInteger(MQL_TESTER))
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
         MultiAlertStates[i].observedBar = current;
      else if(current != MultiAlertStates[i].observedBar)
      {
         if(MultiAlertStates[i].pendingBar != 0)
            MultiAlertWarning("bougie non évaluée sur " + EnumToString(period) + ".");
         int shift = iBarShift(_Symbol, period, MultiAlertStates[i].observedBar, true);
         if(shift > 1 || shift < 0)
            MultiAlertWarning("des bougies intermédiaires ne sont pas alertées sur " + EnumToString(period) + ".");
         MultiAlertStates[i].observedBar = current;
         MultiAlertStates[i].pendingBar = current;
      }
      if(MultiAlertStates[i].handle == INVALID_HANDLE)
      {
         if(!PrepareMultiAlertParameters())
            continue;
         ResetLastError();
         MultiAlertStates[i].handle = IndicatorCreate(_Symbol, period, IND_CUSTOM,
                                                       ArraySize(MultiAlertParameters), MultiAlertParameters);
         if(MultiAlertStates[i].handle == INVALID_HANDLE)
         {
            MultiAlertWarning("création impossible sur " + EnumToString(period) + ".");
            continue;
         }
      }
      double ready[1], buy[1], sell[1];
      int handle = MultiAlertStates[i].handle;
      if(CopyBuffer(handle, 7, 1, 1, ready) != 1 || ready[0] != 1.0
         || CopyBuffer(handle, 0, 1, 1, buy) != 1
         || CopyBuffer(handle, 1, 1, 1, sell) != 1)
      {
         if(MultiAlertStates[i].pendingBar != 0)
            MultiAlertWarning("calcul en attente sur " + EnumToString(period) + ".");
         continue;
      }
      if(MultiAlertStates[i].pendingBar == 0 || iTime(_Symbol, period, 0) != current)
         continue;
      if((buy[0] != EMPTY_VALUE && !MathIsValidNumber(buy[0]))
         || (sell[0] != EMPTY_VALUE && !MathIsValidNumber(sell[0])))
      {
         MultiAlertWarning("buffer invalide sur " + EnumToString(period) + ".");
         continue;
      }
      bool isBuy = buy[0] != EMPTY_VALUE;
      bool isSell = sell[0] != EMPTY_VALUE;
      if(isBuy && isSell)
      {
         MultiAlertWarning("signaux contradictoires sur " + EnumToString(period) + ".");
         continue;
      }
      MultiAlertStates[i].pendingBar = 0;
      if(isBuy || isSell)
         RaiseAlert(StringFormat("ENTRÉE %s : signal confirmé sur %s (%s)",
                                 isBuy ? "achat" : "vente", _Symbol, EnumToString(period)));
   }
}

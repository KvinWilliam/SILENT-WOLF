datetime SwEmaAlertBar = 0;
string SwEmaAlertState = "";
string SwEmaAlertPendingMessage = "";
string SwEmaAlertPendingState = "";
datetime SwEmaAlertPendingBar = 0;

bool SwReadEmaAlertState(string &state)
{
   double values[3], previous;
   string slopes[3];
   for(int i = 0; i < 3; ++i)
   {
      if(!SwRead(SwEma[i], 1, values[i]) || !SwRead(SwEma[i], 2, previous))
         return false;
      slopes[i] = values[i] > previous ? "HAUSSIER"
                  : values[i] < previous ? "BAISSIER" : "PLAT";
   }
   string alignment = "NON ALIGNE";
   if(values[0] > values[1] && values[1] > values[2]
      && slopes[0] == "HAUSSIER" && slopes[1] == "HAUSSIER" && slopes[2] == "HAUSSIER")
      alignment = "HAUSSIER";
   else if(values[0] < values[1] && values[1] < values[2]
           && slopes[0] == "BAISSIER" && slopes[1] == "BAISSIER" && slopes[2] == "BAISSIER")
      alignment = "BAISSIER";
   state = StringFormat("50 %s, 100 %s, 200 %s, filtre %s",
                        slopes[0], slopes[1], slopes[2], alignment);
   return true;
}

void SwUpdateEmaAlerts()
{
   if(SwEmaAlertPendingMessage != "")
   {
      if(!EnqueueMultiAlert(SwEmaAlertPendingMessage))
         return;
      SwEmaAlertState = SwEmaAlertPendingState;
      SwEmaAlertBar = SwEmaAlertPendingBar;
      SwEmaAlertPendingMessage = "";
   }

   datetime bar = iTime(_Symbol, _Period, 1);
   datetime closeTime = iTime(_Symbol, _Period, 0);
   if(bar <= 0 || closeTime <= bar)
   {
      MultiAlertWarning("bougies EMA indisponibles ; alerte en attente.");
      return;
   }
   if(bar == SwEmaAlertBar)
      return;
   if(TimeLocal() >= SwNextHandleRetry
      && (SwEma[0] == INVALID_HANDLE || SwEma[1] == INVALID_HANDLE
          || SwEma[2] == INVALID_HANDLE))
      SwInitHandles();
   string state;
   if(!SwReadEmaAlertState(state) || iTime(_Symbol, _Period, 1) != bar
      || iTime(_Symbol, _Period, 0) != closeTime)
   {
      MultiAlertWarning("données EMA indisponibles ou bougie modifiée ; alerte en attente.");
      return;
   }
   if(SwEmaAlertBar == 0 || state == SwEmaAlertState)
   {
      SwEmaAlertState = state;
      SwEmaAlertBar = bar;
      return;
   }
   SwEmaAlertPendingMessage = StringFormat("EMA : %s (%s), %s, clôture %s",
                                          _Symbol, SwTimeframeName(), state,
                                          TimeToString(closeTime, TIME_DATE | TIME_MINUTES));
   SwEmaAlertPendingState = state;
   SwEmaAlertPendingBar = bar;
   if(EnqueueMultiAlert(SwEmaAlertPendingMessage))
   {
      SwEmaAlertState = SwEmaAlertPendingState;
      SwEmaAlertBar = SwEmaAlertPendingBar;
      SwEmaAlertPendingMessage = "";
   }
}

datetime SwEmaAlertBar = 0;
string SwEmaAlertPendingMessage = "";
datetime SwEmaAlertPendingBar = 0;

// Alerte EMA : les 3 EMA alignées (ordre ET pentes) sur la dernière bougie
// close ET PAS sur la précédente — un alignement neuf —, cette même bougie
// formant un marubozu de même sens, et tous les filtres d'entrée (VWAP, Force
// Index, Elder Ray, divergence RSI) concordant sur cette bougie. Ce n'est plus
// un changement de pente qui déclenche l'alerte, mais exactement la condition
// de la deuxième forme de signal, avec les mêmes seuils.
// direction vaut 1, -1, ou 0 lorsque la condition n'est pas réunie. La
// fonction ne renvoie faux que si les données manquent : l'alerte est alors
// retentée plutôt que perdue.
bool SwReadEmaAlertSignal(int &direction)
{
   direction = 0;
   int side = SwEmaAlignment(1, 1);
   if(side < 0)
      return false;
   if(side == 0)
   {
      int bearish = SwEmaAlignment(-1, 1);
      if(bearish < 0)
         return false;
      if(bearish == 0)
         return true;
      side = -1;
   }
   // Alignement neuf : non aligné dans ce sens sur la bougie précédente. Même
   // règle que la deuxième forme de signal, pour que l'alerte et le signal
   // décrivent le même événement.
   int before = SwEmaAlignment(side, 2);
   if(before < 0)
      return false;
   if(before == 1)
      return true;
   MqlRates bars[];
   ArraySetAsSeries(bars, true);
   if(CopyRates(_Symbol, _Period, 1, 2, bars) != 2)
      return false;
   if(!MathIsValidNumber(bars[0].open) || !MathIsValidNumber(bars[0].high)
      || !MathIsValidNumber(bars[0].low) || !MathIsValidNumber(bars[0].close))
      return false;
   if(!SwIsMarubozuGeometry(bars[0].open, bars[0].high, bars[0].low, bars[0].close, side))
      return true;
   // Mêmes filtres que la deuxième forme de signal, sur la bougie du marubozu :
   // VWAP, Force Index, EMA, Elder Ray et divergence RSI dans le sens de
   // l'alignement. contextOnly évite de marquer une relance de signal, et une
   // donnée manquante fait retenter l'alerte au lieu de la perdre.
   // SwEntryConvergence lit desormais la divergence RSI directement dans high[]
   // et low[], sans CopyRates : le bloc doit couvrir les 104 bougies closes a
   // partir de l'indice 1, donc les indices 0 a 104. Copier depuis l'indice 0
   // conserve l'indexation du graphique, celle qu'attendent SwEntryConvergence
   // et PassesMinRangeFilter ; la bougie en cours, indice 0, n'est lue par
   // aucun des deux. Deux blocs de 105 doubles remplacent le CopyRates de 104
   // MqlRates que SwEntryConvergence faisait lui-meme : autant d'appels, bien
   // moins d'octets, une fois par bougie close.
   const int emaSpan = 105;
   double high[], low[];
   ArraySetAsSeries(high, true);
   ArraySetAsSeries(low, true);
   if(CopyHigh(_Symbol, _Period, 0, emaSpan, high) != emaSpan
      || CopyLow(_Symbol, _Period, 0, emaSpan, low) != emaSpan)
      return false;
   ENUM_REJECTION_REASON savedRejection = CandidateRejection;
   bool aligned = SwEntryConvergence(side, 1, high, low, true);
   bool unavailable = !aligned && CandidateRejection == REJECT_DATA;
   CandidateRejection = savedRejection;
   if(unavailable)
      return false;
   if(!aligned)
      return true;
   // Même filtre de taille que la deuxième forme de signal, sur la même
   // bougie et contre l'ATR de cette bougie. Sans lui, l'alerte annonçait un
   // marubozu que le signal refusait pour amplitude insuffisante, dès que
   // InpMinRangeAtr était porté au-dessus de zéro, sa valeur par défaut :
   // l'alerte prétendait pourtant décrire exactement la condition de la
   // forme 2. contextOnly évite d'armer une relance du calcul des signaux
   // depuis le minuteur de l'alerte, et une donnée manquante fait retenter
   // l'alerte au lieu de la perdre, comme pour la convergence ci-dessus.
   ENUM_REJECTION_REASON rangeRejection;
   if(!PassesMinRangeFilter(1, 1, Bars(_Symbol, _Period), 1, high, low,
                            rangeRejection, true))
      return rangeRejection != REJECT_DATA;
   direction = side;
   return true;
}

void SwUpdateEmaAlerts()
{
   if(SwEmaAlertPendingMessage != "")
   {
      if(!EnqueueMultiAlert(SwEmaAlertPendingMessage))
         return;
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
   int direction = 0;
   if(!SwReadEmaAlertSignal(direction) || iTime(_Symbol, _Period, 1) != bar
      || iTime(_Symbol, _Period, 0) != closeTime)
   {
      MultiAlertWarning("données EMA indisponibles ou bougie modifiée ; alerte en attente.");
      return;
   }
   // La première bougie observée sert de référence : pas d'alerte historique
   // au démarrage, comme pour le suivi de sortie FI.
   if(SwEmaAlertBar == 0 || direction == 0)
   {
      SwEmaAlertBar = bar;
      return;
   }
   SwEmaAlertPendingMessage = StringFormat("EMA alignées + marubozu : %s (%s), %s, clôture %s",
                                          _Symbol, SwTimeframeName(),
                                          direction > 0 ? "HAUSSIER" : "BAISSIER",
                                          TimeToString(closeTime, TIME_DATE | TIME_MINUTES));
   SwEmaAlertPendingBar = bar;
   if(EnqueueMultiAlert(SwEmaAlertPendingMessage))
   {
      SwEmaAlertBar = SwEmaAlertPendingBar;
      SwEmaAlertPendingMessage = "";
   }
}

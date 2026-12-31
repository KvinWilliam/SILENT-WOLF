//+------------------------------------------------------------------+
//| SilentWolfMoneyManager.mqh                                        |
//| Plafonds de perte, limites d'exposition et droit d'entrer.        |
//|                                                                  |
//| La decision est isolee dans SwRiskVeto, fonction pure : elle ne    |
//| lit ni le compte ni l'historique et recoit tout en parametres,    |
//| ce qui la rend verifiable hors terminal (tests/risk.test.js). La  |
//| collecte des chiffres reels est faite par l'Expert Advisor.        |
//|                                                                  |
//| Convention : une limite a 0 ou negative est DESACTIVEE. Aucun      |
//| plafond n'est applique par defaut sans valeur explicite.           |
//+------------------------------------------------------------------+
#ifndef SILENTWOLF_MONEY_MANAGER_MQH
#define SILENTWOLF_MONEY_MANAGER_MQH

//+------------------------------------------------------------------+
//| Perte realisee d'une periode, en pourcentage du solde de debut.   |
//|                                                                  |
//| realizedResult est le resultat NET de la periode, negatif en cas  |
//| de perte. Un gain renvoie 0.0 : seules les pertes sont plafonnees.|
//+------------------------------------------------------------------+
double SwLossPercent(const double realizedResult, const double periodStartBalance)
{
   if(!MathIsValidNumber(realizedResult) || realizedResult >= 0.0
      || !MathIsValidNumber(periodStartBalance) || periodStartBalance <= 0.0)
      return 0.0;
   return -realizedResult / periodStartBalance * 100.0;
}

//+------------------------------------------------------------------+
//| Solde au debut de la periode, deduit du solde courant.            |
//|                                                                  |
//| Le terminal ne conserve pas l'historique du solde : il est        |
//| reconstitue en retirant le resultat realise de la periode. Un     |
//| depot ou un retrait effectue pendant la periode fausse ce calcul  |
//| s'il n'est pas compte dans realizedResult.                        |
//+------------------------------------------------------------------+
double SwPeriodStartBalance(const double currentBalance, const double realizedResult)
{
   if(!MathIsValidNumber(currentBalance) || !MathIsValidNumber(realizedResult))
      return 0.0;
   return currentBalance - realizedResult;
}

//+------------------------------------------------------------------+
//| Droit d'ouvrir une nouvelle position.                             |
//|                                                                  |
//| Renvoie "" si l'entree est autorisee, sinon la raison du refus,   |
//| destinee au journal et au panneau. Les controles sont evalues du  |
//| plus structurel au plus local, et le premier refus arrete la      |
//| chaine : la raison affichee est donc la plus grave.                |
//|                                                                  |
//| unknownRiskPositions compte les positions de cet EA dont le stop  |
//| est absent. Leur perte maximale n'etant pas calculable, le risque |
//| total ne l'est pas non plus : toute nouvelle entree est refusee   |
//| tant qu'il en reste une, plutot que de cumuler un risque partiel  |
//| presente comme complet.                                            |
//+------------------------------------------------------------------+
string SwRiskVeto(const double dailyLossPercent, const double maxDailyLossPercent,
                  const double weeklyLossPercent, const double maxWeeklyLossPercent,
                  const int consecutiveLosses, const int maxConsecutiveLosses,
                  const int openPositions, const int maxOpenPositions,
                  const int symbolPositions, const int maxPositionsPerSymbol,
                  const double openRiskPercent, const double newRiskPercent,
                  const double maxTotalRiskPercent,
                  const int unknownRiskPositions)
{
   if(unknownRiskPositions > 0)
      return StringFormat("%d position(s) de cet EA sans stop : risque total incalculable",
                          unknownRiskPositions);

   if(maxDailyLossPercent > 0.0 && dailyLossPercent >= maxDailyLossPercent)
      return StringFormat("perte du jour %.2f%% >= plafond %.2f%%",
                          dailyLossPercent, maxDailyLossPercent);

   if(maxWeeklyLossPercent > 0.0 && weeklyLossPercent >= maxWeeklyLossPercent)
      return StringFormat("perte de la semaine %.2f%% >= plafond %.2f%%",
                          weeklyLossPercent, maxWeeklyLossPercent);

   if(maxConsecutiveLosses > 0 && consecutiveLosses >= maxConsecutiveLosses)
      return StringFormat("%d pertes consecutives >= plafond %d",
                          consecutiveLosses, maxConsecutiveLosses);

   if(maxOpenPositions > 0 && openPositions >= maxOpenPositions)
      return StringFormat("%d positions ouvertes >= plafond %d",
                          openPositions, maxOpenPositions);

   if(maxPositionsPerSymbol > 0 && symbolPositions >= maxPositionsPerSymbol)
      return StringFormat("%d position(s) sur ce symbole >= plafond %d",
                          symbolPositions, maxPositionsPerSymbol);

   if(maxTotalRiskPercent > 0.0
      && openRiskPercent + newRiskPercent > maxTotalRiskPercent)
      return StringFormat("risque cumule %.2f%% + %.2f%% > plafond %.2f%%",
                          openRiskPercent, newRiskPercent, maxTotalRiskPercent);

   return "";
}

#endif // SILENTWOLF_MONEY_MANAGER_MQH

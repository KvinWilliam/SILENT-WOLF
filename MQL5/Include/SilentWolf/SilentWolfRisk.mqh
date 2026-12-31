//+------------------------------------------------------------------+
//| SilentWolfRisk.mqh                                               |
//| Calculs de taille de position et de niveaux, sans etat.          |
//|                                                                  |
//| Toutes les fonctions de ce fichier sont pures : elles ne lisent  |
//| ni le compte, ni le marche, ni l'historique. Les proprietes du    |
//| symbole et du compte sont passees en parametres par l'appelant,   |
//| ce qui les rend verifiables hors terminal (tests/risk.test.js).   |
//|                                                                  |
//| Conventions de lecture, non normatives : « risque » designe ici   |
//| la perte en devise du compte si le stop est touche au prix        |
//| demande, hors commission, swap et glissement. « R » designe la    |
//| distance entree-stop en prix.                                     |
//+------------------------------------------------------------------+
#ifndef SILENTWOLF_RISK_MQH
#define SILENTWOLF_RISK_MQH

//+------------------------------------------------------------------+
//| Nombre de decimales du pas de volume du courtier.                |
//|                                                                  |
//| SYMBOL_VOLUME_STEP est un double (« Minimal volume change step   |
//| for deal execution », Symbol Properties, MQL5 Reference,         |
//| https://www.mql5.com/en/docs/constants/environment_state/        |
//| marketinfoconstants, consultee le 2026-12-31). Le terminal ne    |
//| fournit pas de « digits » de volume : ils sont deduits du pas.   |
//+------------------------------------------------------------------+
int SwVolumeDigits(const double stepVolume)
{
   if(!MathIsValidNumber(stepVolume) || stepVolume <= 0.0)
      return 2;
   double step = stepVolume;
   int digits = 0;
   while(digits < 8 && MathAbs(step - MathRound(step)) > 0.0000001)
   {
      step *= 10.0;
      ++digits;
   }
   return digits;
}

//+------------------------------------------------------------------+
//| Volume aligne sur les contraintes du courtier.                   |
//|                                                                  |
//| L'arrondi se fait VERS LE BAS : arrondir au pas superieur         |
//| depasserait le risque autorise. Un volume calcule inferieur au    |
//| minimum du courtier renvoie 0.0, et jamais le minimum : prendre   |
//| le lot minimum risquerait plus que demande. L'appelant refuse     |
//| alors la position et le signale, au lieu de la redimensionner     |
//| en silence.                                                       |
//+------------------------------------------------------------------+
double SwNormalizedVolume(const double rawVolume, const double minVolume,
                          const double maxVolume, const double stepVolume)
{
   if(!MathIsValidNumber(rawVolume) || rawVolume <= 0.0
      || !MathIsValidNumber(minVolume) || minVolume <= 0.0
      || !MathIsValidNumber(stepVolume) || stepVolume <= 0.0
      || !MathIsValidNumber(maxVolume) || maxVolume < minVolume)
      return 0.0;

   double capped = MathMin(rawVolume, maxVolume);
   double steps = MathFloor(capped / stepVolume + 0.0000001);
   double volume = NormalizeDouble(steps * stepVolume, SwVolumeDigits(stepVolume));
   if(!MathIsValidNumber(volume) || volume + 0.0000001 < minVolume)
      return 0.0;
   if(volume > maxVolume)
      return 0.0;
   return volume;
}

//+------------------------------------------------------------------+
//| Perte en devise du compte pour un volume de 1.0, a cette distance.|
//|                                                                  |
//| Meme forme que EstimateLoss dans les indicateurs : distance en    |
//| prix / taille de tick x valeur de tick. La valeur de tick depend  |
//| du courtier et du taux de conversion qu'il fournit.               |
//+------------------------------------------------------------------+
double SwLossPerLot(const double riskDistance, const double tickSize,
                    const double tickValue)
{
   if(!MathIsValidNumber(riskDistance) || riskDistance <= 0.0
      || !MathIsValidNumber(tickSize) || tickSize <= 0.0
      || !MathIsValidNumber(tickValue) || tickValue <= 0.0)
      return 0.0;
   return riskDistance / tickSize * tickValue;
}

//+------------------------------------------------------------------+
//| Montant risque autorise pour une position.                       |
//+------------------------------------------------------------------+
double SwRiskAmount(const double accountBase, const double riskPercent)
{
   if(!MathIsValidNumber(accountBase) || accountBase <= 0.0
      || !MathIsValidNumber(riskPercent) || riskPercent <= 0.0)
      return 0.0;
   return accountBase * riskPercent / 100.0;
}

//+------------------------------------------------------------------+
//| Volume a demander pour risquer exactement riskAmount au stop.     |
//|                                                                  |
//| Renvoie 0.0 quand le risque demande ne couvre meme pas le lot     |
//| minimum : c'est un refus, pas une position reduite.               |
//+------------------------------------------------------------------+
double SwPositionVolume(const double riskAmount, const double riskDistance,
                        const double tickSize, const double tickValue,
                        const double minVolume, const double maxVolume,
                        const double stepVolume)
{
   double lossPerLot = SwLossPerLot(riskDistance, tickSize, tickValue);
   if(lossPerLot <= 0.0 || !MathIsValidNumber(riskAmount) || riskAmount <= 0.0)
      return 0.0;
   return SwNormalizedVolume(riskAmount / lossPerLot, minVolume, maxVolume, stepVolume);
}

//+------------------------------------------------------------------+
//| Risque effectif d'un volume deja normalise, en devise du compte.  |
//|                                                                  |
//| Le volume etant arrondi vers le bas, ce montant est au plus egal  |
//| au montant demande : c'est lui qu'il faut journaliser et cumuler, |
//| pas le montant theorique.                                         |
//+------------------------------------------------------------------+
double SwVolumeRisk(const double volume, const double riskDistance,
                    const double tickSize, const double tickValue)
{
   double lossPerLot = SwLossPerLot(riskDistance, tickSize, tickValue);
   if(lossPerLot <= 0.0 || !MathIsValidNumber(volume) || volume <= 0.0)
      return 0.0;
   return volume * lossPerLot;
}

//+------------------------------------------------------------------+
//| Multiple de R atteint par un prix donne.                         |
//|                                                                  |
//| Negatif tant que le prix est du cote du stop. Renvoie false si la |
//| geometrie entree/stop/sens est incoherente, plutot que 0.0, qui   |
//| se confondrait avec « prix exactement a l'entree ».               |
//+------------------------------------------------------------------+
bool SwRMultiple(const double entry, const double stop, const int direction,
                 const double price, double &multiple)
{
   multiple = 0.0;
   if(!MathIsValidNumber(entry) || !MathIsValidNumber(stop)
      || !MathIsValidNumber(price)
      || (direction != 1 && direction != -1)
      || direction * (entry - stop) <= 0.0)
      return false;
   double risk = MathAbs(entry - stop);
   if(risk <= 0.0)
      return false;
   multiple = direction * (price - entry) / risk;
   return true;
}

//+------------------------------------------------------------------+
//| Cible a rMultiple fois le risque, depuis le prix d'entree reel.  |
//|                                                                  |
//| Meme arrondi que ContextTargetPrice dans les indicateurs : vers   |
//| le tick favorable, de sorte que la cible atteigne au moins le     |
//| multiple demande quand il tombe entre deux ticks.                 |
//+------------------------------------------------------------------+
double SwTargetAtR(const double entry, const double stop, const int direction,
                   const double rMultiple, const double tickSize)
{
   if(!MathIsValidNumber(entry) || !MathIsValidNumber(stop)
      || !MathIsValidNumber(rMultiple) || rMultiple <= 0.0
      || !MathIsValidNumber(tickSize) || tickSize <= 0.0
      || (direction != 1 && direction != -1)
      || direction * (entry - stop) <= 0.0)
      return 0.0;

   double distance = rMultiple * MathAbs(entry - stop);
   double rawTarget = entry + direction * distance;
   double ticks = direction > 0 ? MathCeil(rawTarget / tickSize)
                                : MathFloor(rawTarget / tickSize);
   double target = ticks * tickSize;
   if(!MathIsValidNumber(target) || direction * (target - entry) <= 0.0)
      return 0.0;
   return target;
}

//+------------------------------------------------------------------+
//| Stop au point mort, decale dans le sens du trade.                |
//+------------------------------------------------------------------+
double SwBreakEvenStop(const double entry, const int direction,
                       const double offsetPoints, const double point)
{
   if(!MathIsValidNumber(entry) || (direction != 1 && direction != -1)
      || !MathIsValidNumber(point) || point <= 0.0
      || !MathIsValidNumber(offsetPoints) || offsetPoints < 0.0)
      return 0.0;
   return entry + direction * offsetPoints * point;
}

//+------------------------------------------------------------------+
//| Stop suiveur place a distanceR derriere le prix courant.          |
//+------------------------------------------------------------------+
double SwTrailingStop(const double entry, const double stop, const int direction,
                      const double price, const double distanceR)
{
   if(!MathIsValidNumber(price) || !MathIsValidNumber(distanceR) || distanceR <= 0.0
       || !MathIsValidNumber(entry) || !MathIsValidNumber(stop)
       || (direction != 1 && direction != -1)
       || direction * (entry - stop) <= 0.0)
      return 0.0;
   double risk = MathAbs(entry - stop);
   return price - direction * distanceR * risk;
}

//+------------------------------------------------------------------+
//| Un stop ne recule jamais : il n'avance que dans le sens du trade. |
//|                                                                  |
//| Un stop courant absent (0.0) est toujours ameliore par un         |
//| candidat valide ; c'est le seul cas ou l'absence vaut « pire ».   |
//+------------------------------------------------------------------+
bool SwStopImproves(const double currentStop, const double candidate,
                    const int direction, const double tickSize)
{
   if(!MathIsValidNumber(candidate) || candidate <= 0.0
      || (direction != 1 && direction != -1)
      || !MathIsValidNumber(tickSize) || tickSize <= 0.0)
      return false;
   if(!MathIsValidNumber(currentStop) || currentStop <= 0.0)
      return true;
   return direction * (candidate - currentStop) >= tickSize;
}

//+------------------------------------------------------------------+
//| Distance minimale imposee par le courtier entre prix et SL/TP.    |
//|                                                                  |
//| SYMBOL_TRADE_STOPS_LEVEL : « Minimal indention in points from the |
//| current close price to place Stop orders » (Symbol Properties,    |
//| MQL5 Reference, consultee le 2026-12-31). Un niveau trop proche   |
//| est refuse par le serveur : l'appelant renonce a la position      |
//| plutot que d'ecarter le stop, ce qui changerait le risque.        |
//+------------------------------------------------------------------+
bool SwRespectsStopsLevel(const double price, const double level,
                          const long stopsLevelPoints, const double point)
{
   if(!MathIsValidNumber(price) || !MathIsValidNumber(level) || level <= 0.0
      || !MathIsValidNumber(point) || point <= 0.0)
      return false;
   if(stopsLevelPoints <= 0)
      return true;
   return MathAbs(price - level) >= (double)stopsLevelPoints * point - point * 0.0000001;
}

#endif // SILENTWOLF_RISK_MQH

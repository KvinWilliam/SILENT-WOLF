//+------------------------------------------------------------------+
//| SilentWolfTrader.mq5                                              |
//| Expert Advisor : prend position sur les signaux publies par les   |
//| indicateurs SilentWolf, avec dimensionnement et money management. |
//|                                                                  |
//| POURQUOI UN EXPERT ADVISOR ET PAS L'INDICATEUR                    |
//| OrderSend(), OrderCheck(), OrderCalcMargin() et OrderCalcProfit() |
//| sont interdits aux indicateurs (« Program Running », MQL5         |
//| Reference, section « Functions prohibited in Indicators and       |
//| Expert Advisors », https://www.mql5.com/en/docs/runtime/running,  |
//| consultee le 2026-12-31). Les indicateurs ne peuvent donc pas     |
//| passer d'ordre, et un EA ne peut pas declarer de buffer : les     |
//| deux programmes sont obligatoirement separes, l'EA lisant les     |
//| buffers de l'indicateur.                                          |
//|                                                                  |
//| CE QUE CET EA NE FAIT PAS                                         |
//| - Il ne recalcule aucun signal : la logique reste dans les        |
//|   indicateurs, source unique. Il lit leurs buffers 5 a 8.         |
//| - Il n'entre pas au prix du signal, qui est la cloture d'une      |
//|   bougie deja fermee : il entre au marche, et refuse l'entree si  |
//|   le prix s'en est trop ecarte (InpMaxEntryDriftR).               |
//| - Il ne place pas d'ordre en attente.                             |
//| - Il ne garantit ni execution, ni prix, ni resultat.              |
//+------------------------------------------------------------------+
#property copyright "SILENT-WOLF"
#property link      "https://github.com/KvinWilliam/SILENT-WOLF"
#property version   "1.00"
#property description "Prend les signaux SilentWolf avec risque par position et money management."
#property description "Mode SIMULATION par defaut : aucun ordre n'est envoye tant qu'il n'est pas change."

// TESTEUR DE STRATEGIE. Les indicateurs charges par IndicatorCreate ne sont pas
// detectes automatiquement par le testeur : seul iCustom avec une chaine
// constante l'est (« Program Properties (#property) », MQL5 Reference, ligne
// tester_indicator, consultee le 2026-12-31). Pour backtester, decommentez la
// ligne de la variante testee. NON VERIFIE : il n'a pas ete possible de
// controler ici si MetaEditor accepte deux declarations tester_indicator ;
// decommentez-en une seule, et compilez pour vous en assurer.
//#property tester_indicator "Forex\\silentwolfforex.ex5"
//#property tester_indicator "SyntheticIndices\\silentwolfindices.ex5"

#include <Trade\Trade.mqh>
#include "../../Include/SilentWolf/SilentWolfRisk.mqh"
#include "../../Include/SilentWolf/SilentWolfMoneyManager.mqh"

//--- Numeros des buffers publies par les indicateurs SilentWolf.
//    Ce sont les memes que ceux des lecteurs d'alertes internes ; ils font
//    partie du contrat entre les indicateurs et cet EA et sont verrouilles
//    par tests/multi-alerts.test.js et tests/indicator-logic.test.js.
#define SW_BUFFER_BULLISH     0
#define SW_BUFFER_BEARISH     1
#define SW_BUFFER_READY       2
#define SW_BUFFER_EXIT        3
#define SW_BUFFER_EXIT_READY  4
#define SW_BUFFER_ENTRY       5
#define SW_BUFFER_STOP        6
#define SW_BUFFER_TARGET      7
#define SW_BUFFER_DIRECTION   8

//--- Nombre de parametres transmis aux instances lectrices. Voir
//    PrepareMultiAlertParameters dans SilentWolfMultiAlerts.mqh : la liste et
//    son ordre doivent rester identiques, sinon les valeurs tombent sur les
//    mauvais parametres sans erreur visible.
#define SW_READER_PARAM_COUNT 43

//--- Garde-fou : chaque couple symbole x unite de temps cree une instance
//    complete de l'indicateur. Au-dela, le terminal ralentit fortement.
#define SW_MAX_FEEDS 64

enum ENUM_SW_TRADE_MODE
{
   SW_TRADE_SIMULATION = 0, // SIMULATION : journalise la decision, n'envoie rien
   SW_TRADE_SEMI       = 1, // SEMI-AUTO : propose dans le panneau, attend un clic
   SW_TRADE_AUTO       = 2  // AUTOMATIQUE : envoie l'ordre sans validation
};

enum ENUM_SW_RISK_BASE
{
   SW_RISK_BALANCE = 0, // Solde (ACCOUNT_BALANCE)
   SW_RISK_EQUITY  = 1  // Capital courant (ACCOUNT_EQUITY)
};

enum ENUM_SW_TARGET_MODE
{
   SW_TARGET_SIGNAL    = 0, // Cible publiee par l'indicateur (2R depuis l'entree du signal)
   SW_TARGET_FROM_FILL = 1  // Recalculee a InpTargetR depuis le prix d'entree reel
};

enum ENUM_SW_STOP_BUFFER_MODE_PROXY
{
   SW_STOP_BUFFER_FIXED_POINTS = 0, // Points fixes
   SW_STOP_BUFFER_ATR          = 1  // Fraction d'ATR
};

enum ENUM_SW_VWAP_ANCHOR_PROXY
{
   SW_VWAP_AUTO  = 0, // AUTO (deduit de l'unite de temps)
   SW_VWAP_DAY   = 1, // Jour
   SW_VWAP_WEEK  = 2, // Semaine
   SW_VWAP_MONTH = 3, // Mois
   SW_VWAP_YEAR  = 4  // Annee
};

//+------------------------------------------------------------------+
//| Parametres                                                        |
//+------------------------------------------------------------------+
input group "Execution"
input ENUM_SW_TRADE_MODE InpTradeMode = SW_TRADE_SIMULATION; // Mode : commencez en SIMULATION, puis demo
input long   InpMagicNumber        = 870412;  // Magic number : identifie les positions de cet EA
input ulong  InpDeviationPoints    = 20;      // Glissement tolere a l'envoi, en points
input int    InpMaxSpreadPoints    = 0;       // Spread maximal a l'entree, en points (0 = pas de controle)
input int    InpPollSeconds        = 5;       // Intervalle de lecture des indicateurs, en secondes
input int    InpSignalMaxAgeSecond = 900;     // Age maximal d'un signal depuis la cloture (0 = pas de limite)
input double InpMaxEntryDriftR     = 0.50;    // Elargissement maximal du stop depuis le signal, en R
input bool   InpVerboseLog         = true;    // Journaliser aussi les refus

input group "Source des signaux"
input bool   InpUseChartIndicator = true;     // Lire l'indicateur deja pose sur le graphique (sans chemin)
input string InpForexSymbols      = "CHART";  // Symboles Forex : CHART, vide, ou liste (EURUSD,GBPUSD)
input string InpForexIndicator    = "Forex\\silentwolfforex.ex5"; // Chemin sous MQL5\Indicators
input string InpIndicesSymbols    = "";       // Symboles indices synthetiques : CHART, vide, ou liste
input string InpIndicesIndicator  = "SyntheticIndices\\silentwolfindices.ex5"; // Chemin sous MQL5\Indicators
input string InpTimeframes        = "CHART";  // CHART ou liste (M15,H1,H4)

input group "Risque par position"
input ENUM_SW_RISK_BASE InpRiskBase = SW_RISK_BALANCE; // Base de calcul du risque
input double InpRiskPercent        = 1.0;     // Risque par position, en % de la base
input double InpMaxLot             = 0.0;     // Volume maximal impose (0 = celui du courtier)
input double InpMaxMarginPercent   = 50.0;    // Marge maximale d'une position, en % de la marge libre
input ENUM_SW_TARGET_MODE InpTargetMode = SW_TARGET_FROM_FILL; // Origine de la cible
input double InpTargetR            = 2.0;     // Cible en multiples de R, si recalculee

input group "Money management"
input double InpMaxDailyLossPct    = 3.0;     // Plafond de perte du jour, en % (0 = desactive)
input double InpMaxWeeklyLossPct   = 6.0;     // Plafond de perte de la semaine, en % (0 = desactive)
input int    InpMaxConsecLosses    = 4;       // Pertes consecutives avant arret (0 = desactive)
input int    InpMaxOpenPositions   = 5;       // Positions simultanees de cet EA (0 = desactive)
input int    InpMaxPerSymbol       = 1;       // Positions simultanees par symbole (0 = desactive)
input double InpMaxTotalRiskPct    = 5.0;     // Risque cumule des positions ouvertes, en % (0 = desactive)

input group "Gestion en cours de trade"
input double InpBreakEvenAtR       = 1.0;     // Point mort a partir de ce multiple de R (0 = desactive)
input double InpBreakEvenOffsetPts = 0.0;     // Decalage du point mort, en points
input double InpTrailingStartR     = 1.5;     // Stop suiveur a partir de ce multiple de R (0 = desactive)
input double InpTrailingDistanceR  = 1.0;     // Distance du stop suiveur, en R
input double InpPartialCloseAtR    = 0.0;     // Sortie partielle a ce multiple de R (0 = desactive)
input double InpPartialClosePct    = 50.0;    // Part fermee lors de la sortie partielle, en %
input bool   InpUseForceIndexExit  = true;    // Fermer sur alerte de sortie FI de l'indicateur
input bool   InpCloseOnOpposite    = false;   // Fermer la position opposee quand un signal contraire arrive

input group "Signal : parametres transmis aux indicateurs"
input double InpWickBodyRatio       = 2.0;    // Doit correspondre a l'instance du graphique
input ENUM_SW_STOP_BUFFER_MODE_PROXY InpStopBufferMode = SW_STOP_BUFFER_FIXED_POINTS;
input double InpStopBufferPoints    = 1.0;
input int    InpAtrPeriod           = 14;
input double InpAtrMultiplier       = 0.10;
input double InpRsiOversold         = 30.0;
input double InpRsiOverbought       = 70.0;
input double InpMinWickRangeRatio   = 0.0;
input double InpMaxOppositeWickRatio = 1.0;
input double InpHaramiCrossMaxBodyRatio = 0.10;
input double InpMarubozuBodyRatio   = 0.80;
input double InpMarubozuWickRatio   = 0.10;
input int    InpZigZagDepth         = 12;
input int    InpZigZagDeviation     = 5;
input int    InpZigZagBackstep      = 0;
input ENUM_SW_VWAP_ANCHOR_PROXY InpVwapAnchor = SW_VWAP_AUTO;
input bool   InpRejectIfStopTouched = true;
input bool   InpRequireCloseBeyondPattern = true;
input double InpMinRangeAtr         = 0.0;
input int    InpMaxSignalAgeBars    = 10;
input int    InpMaxSignalAgeBarsM5  = 12;
input int    InpMaxSignalAgeBarsM15 = 8;
input int    InpMaxSignalAgeBarsM30 = 6;
input int    InpMaxSignalAgeBarsH1  = 6;
input bool   InpIncludeSpreadInRisk = false;
input double InpInsideBarMaxRatio   = 1.0;
input int    InpElderEmaPeriod      = 13;
input int    InpForceIndexShort     = 2;
input int    InpForceIndexTrend     = 13;

//+------------------------------------------------------------------+
//| Etat                                                              |
//+------------------------------------------------------------------+
struct SwFeed
{
   string          symbol;
   ENUM_TIMEFRAMES timeframe;
   bool            indices;
   int             handle;
   datetime        lastEntryBar;     // bougie de confirmation deja traitee
   datetime        lastExitBar;      // bougie de sortie FI deja traitee
   datetime        lastWarningBar;   // un seul avertissement de lecture par bougie
};

struct SwProposal
{
   bool            active;
   int             feed;
   int             direction;
   double          signalEntry;
   double          signalStop;
   double          signalTarget;
   datetime        barTime;
   datetime        createdAt;
   string          preview;
};

SwFeed     Feeds[];
SwProposal Proposals[];
CTrade     Trade;
ulong      NextPollMs = 0;
bool       PanelDirty = true;
string     LastVetoReason = "";
datetime   LastVetoTime = 0;

ENUM_TIMEFRAMES SwSupportedTimeframes[] =
{
   PERIOD_M1, PERIOD_M2, PERIOD_M3, PERIOD_M4, PERIOD_M5, PERIOD_M6,
   PERIOD_M10, PERIOD_M12, PERIOD_M15, PERIOD_M20, PERIOD_M30, PERIOD_H1,
   PERIOD_H2, PERIOD_H3, PERIOD_H4, PERIOD_H6, PERIOD_H8, PERIOD_H12,
   PERIOD_D1, PERIOD_W1, PERIOD_MN1
};

//+------------------------------------------------------------------+
//| Journal                                                           |
//+------------------------------------------------------------------+
void SwLog(const string message)
{
   Print("SilentWolfTrader : ", message);
}

// Echec fatal d'initialisation. Print() n'ecrit que dans le journal des Expert
// Advisors (« It enters a message in the Expert Advisor log », MQL5 Reference,
// https://www.mql5.com/en/docs/common/print, consultee le 2026-12-31), un
// fichier distinct du journal du terminal : un utilisateur qui regarde l'onglet
// Journal ne voit donc QUE « initializing ... failed », sans la cause. Alert
// l'affiche dans une fenetre a part. Appele une seule fois par tentative, juste
// avant le return, pour ne pas enchainer les fenetres.
void SwFatal(const string message)
{
   Print("SilentWolfTrader : ", message);
   Alert("SilentWolfTrader : ", message);
}

void SwLogRefusal(const string message)
{
   if(InpVerboseLog)
      Print("SilentWolfTrader : refus - ", message);
}

//+------------------------------------------------------------------+
//| Nom court d'une unite de temps, sans le prefixe PERIOD_.          |
//+------------------------------------------------------------------+
string SwTimeframeLabel(const ENUM_TIMEFRAMES timeframe)
{
   string name = EnumToString(timeframe);
   StringReplace(name, "PERIOD_", "");
   return name;
}

//+------------------------------------------------------------------+
//| Unite de temps correspondant a un nom, PERIOD_CURRENT si inconnue.|
//+------------------------------------------------------------------+
ENUM_TIMEFRAMES SwParseTimeframe(const string text)
{
   string name = text;
   StringTrimLeft(name);
   StringTrimRight(name);
   StringToUpper(name);
   if(name == "")
      return PERIOD_CURRENT;
   if(StringFind(name, "PERIOD_") == 0)
      name = StringSubstr(name, 7);
   for(int i = 0; i < ArraySize(SwSupportedTimeframes); ++i)
      if(name == SwTimeframeLabel(SwSupportedTimeframes[i]))
         return SwSupportedTimeframes[i];
   return PERIOD_CURRENT;
}

//+------------------------------------------------------------------+
//| Liste d'unites de temps demandee. Renvoie false si une entree est  |
//| invalide : aucune valeur n'est devinee.                            |
//+------------------------------------------------------------------+
bool SwParseTimeframeList(const string text, ENUM_TIMEFRAMES &result[])
{
   ArrayResize(result, 0);
   string trimmed = text;
   StringTrimLeft(trimmed);
   StringTrimRight(trimmed);
   StringToUpper(trimmed);
   if(trimmed == "" || trimmed == "CHART")
   {
      ArrayResize(result, 1);
      result[0] = (ENUM_TIMEFRAMES)Period();
      return true;
   }

   string parts[];
   int count = StringSplit(trimmed, StringGetCharacter(",", 0), parts);
   if(count <= 0)
      return false;
   for(int i = 0; i < count; ++i)
   {
      string piece = parts[i];
      StringTrimLeft(piece);
      StringTrimRight(piece);
      if(piece == "")
         continue;
      ENUM_TIMEFRAMES timeframe = SwParseTimeframe(piece);
      if(timeframe == PERIOD_CURRENT)
      {
         SwLog("unite de temps inconnue : " + piece);
         return false;
      }
      bool known = false;
      for(int j = 0; j < ArraySize(result); ++j)
         if(result[j] == timeframe)
            known = true;
      if(known)
         continue;
      int size = ArraySize(result);
      if(ArrayResize(result, size + 1) != size + 1)
         return false;
      result[size] = timeframe;
   }
   return ArraySize(result) > 0;
}

//+------------------------------------------------------------------+
//| Liste de symboles demandee. Chaque symbole doit exister chez le    |
//| courtier et est ajoute a la Observation du marche.                 |
//+------------------------------------------------------------------+
bool SwParseSymbolList(const string text, string &result[])
{
   ArrayResize(result, 0);
   string trimmed = text;
   StringTrimLeft(trimmed);
   StringTrimRight(trimmed);
   if(trimmed == "")
      return true;

   string upper = trimmed;
   StringToUpper(upper);
   if(upper == "CHART")
   {
      ArrayResize(result, 1);
      result[0] = Symbol();
      return true;
   }

   string parts[];
   int count = StringSplit(trimmed, StringGetCharacter(",", 0), parts);
   if(count <= 0)
      return false;
   for(int i = 0; i < count; ++i)
   {
      string piece = parts[i];
      StringTrimLeft(piece);
      StringTrimRight(piece);
      if(piece == "")
         continue;
      if(!SymbolSelect(piece, true))
      {
         SwLog("symbole inconnu ou non selectionnable : " + piece
               + " (erreur " + IntegerToString(GetLastError()) + ")");
         return false;
      }
      bool known = false;
      for(int j = 0; j < ArraySize(result); ++j)
         if(result[j] == piece)
            known = true;
      if(known)
         continue;
      int size = ArraySize(result);
      if(ArrayResize(result, size + 1) != size + 1)
         return false;
      result[size] = piece;
   }
   return true;
}

//+------------------------------------------------------------------+
//| Parametres transmis a une instance lectrice de l'indicateur.      |
//|                                                                  |
//| L'ORDRE EST CELUI DE PrepareMultiAlertParameters, dans            |
//| SilentWolfMultiAlerts.mqh : les lecteurs d'alertes internes de    |
//| l'indicateur transmettent exactement cette liste de 43 entrees.    |
//| Un decalage ne provoque aucune erreur, il applique simplement les  |
//| valeurs aux mauvais parametres : toute modification de la liste    |
//| des parametres de l'indicateur doit etre reportee ici.             |
//|                                                                  |
//| Les quatre canaux d'alerte et le panneau sont mis a false : la     |
//| lecture par l'EA ne doit pas dupliquer les notifications deja      |
//| emises par l'instance du graphique.                                |
//+------------------------------------------------------------------+
bool SwBuildReaderParameters(const string indicatorPath, MqlParam &parameters[])
{
   if(ArrayResize(parameters, SW_READER_PARAM_COUNT) != SW_READER_PARAM_COUNT)
      return false;

   int index = 0;
#define SW_PARAM_INT(value, datatype) parameters[index].type = datatype; parameters[index++].integer_value = (long)(value);
#define SW_PARAM_DOUBLE(value) parameters[index].type = TYPE_DOUBLE; parameters[index++].double_value = (value);
#define SW_PARAM_STRING(value) parameters[index].type = TYPE_STRING; parameters[index++].string_value = (value);
   SW_PARAM_STRING(indicatorPath)                       //  1 nom de l'indicateur
   SW_PARAM_INT(true, TYPE_BOOL)                        //  2 InpInternalBufferOnly
   SW_PARAM_DOUBLE(InpWickBodyRatio)                    //  3
   SW_PARAM_DOUBLE(0.10)                                //  4 InpArrowOffsetRangeRatio
   SW_PARAM_INT(InpStopBufferMode, TYPE_INT)            //  5
   SW_PARAM_DOUBLE(InpStopBufferPoints)                 //  6
   SW_PARAM_INT(InpAtrPeriod, TYPE_INT)                 //  7
   SW_PARAM_DOUBLE(InpAtrMultiplier)                    //  8
   SW_PARAM_DOUBLE(InpRsiOversold)                      //  9
   SW_PARAM_DOUBLE(InpRsiOverbought)                    // 10
   SW_PARAM_DOUBLE(InpMinWickRangeRatio)                // 11
   SW_PARAM_DOUBLE(InpMaxOppositeWickRatio)             // 12
   SW_PARAM_INT(false, TYPE_BOOL)                       // 13 InpEnableSound
   SW_PARAM_STRING("alert.wav")                         // 14 InpSoundFile
   SW_PARAM_INT(false, TYPE_BOOL)                       // 15 InpEnablePush
   SW_PARAM_INT(false, TYPE_BOOL)                       // 16 InpEnableAlertPopup
   SW_PARAM_INT(false, TYPE_BOOL)                       // 17 InpEnableEmail
   SW_PARAM_DOUBLE(InpHaramiCrossMaxBodyRatio)          // 18
   SW_PARAM_DOUBLE(InpMarubozuBodyRatio)                // 19
   SW_PARAM_DOUBLE(InpMarubozuWickRatio)                // 20
   SW_PARAM_INT(InpZigZagDepth, TYPE_INT)               // 21
   SW_PARAM_INT(InpZigZagDeviation, TYPE_INT)           // 22
   SW_PARAM_INT(InpZigZagBackstep, TYPE_INT)            // 23
   SW_PARAM_INT(InpVwapAnchor, TYPE_INT)                // 24
   SW_PARAM_INT(InpRejectIfStopTouched, TYPE_BOOL)      // 25
   SW_PARAM_INT(InpRequireCloseBeyondPattern, TYPE_BOOL)// 26
   SW_PARAM_DOUBLE(InpMinRangeAtr)                      // 27
   SW_PARAM_INT(InpMaxSignalAgeBars, TYPE_INT)          // 28
   SW_PARAM_INT(InpMaxSignalAgeBarsM5, TYPE_INT)        // 29
   SW_PARAM_INT(InpMaxSignalAgeBarsM15, TYPE_INT)       // 30
   SW_PARAM_INT(InpMaxSignalAgeBarsM30, TYPE_INT)       // 31
   SW_PARAM_INT(InpMaxSignalAgeBarsH1, TYPE_INT)        // 32
   SW_PARAM_INT(InpIncludeSpreadInRisk, TYPE_BOOL)      // 33
   SW_PARAM_INT(false, TYPE_BOOL)                       // 34 InpShowTable
   SW_PARAM_DOUBLE(InpInsideBarMaxRatio)                // 35
   SW_PARAM_INT(true, TYPE_BOOL)                        // 36 InpAutoCompactTable
   SW_PARAM_STRING("ALL")                               // 37 InpAlertTimeframes
   SW_PARAM_INT(true, TYPE_BOOL)                        // 38 InpInternalVisualAlerts
   SW_PARAM_INT(InpElderEmaPeriod, TYPE_INT)            // 39
   SW_PARAM_STRING("")                                  // 40 intitule du groupe Force Index
   SW_PARAM_INT(InpForceIndexShort, TYPE_INT)           // 41
   SW_PARAM_INT(InpForceIndexTrend, TYPE_INT)           // 42
   SW_PARAM_INT(0, TYPE_DATETIME)                       // 43 InpInternalReplayFrom
#undef SW_PARAM_INT
#undef SW_PARAM_DOUBLE
#undef SW_PARAM_STRING
   return index == SW_READER_PARAM_COUNT;
}

//+------------------------------------------------------------------+
//| Ajoute un couple symbole x unite de temps a la liste des sources.  |
//+------------------------------------------------------------------+
bool SwAddFeed(const string symbol, const ENUM_TIMEFRAMES timeframe, const bool indices)
{
   int size = ArraySize(Feeds);
   if(size >= SW_MAX_FEEDS)
   {
      SwLog(StringFormat("plus de %d sources demandees : chaque couple symbole x unite de temps"
                         " cree une instance complete de l'indicateur.", SW_MAX_FEEDS));
      return false;
   }
   if(ArrayResize(Feeds, size + 1) != size + 1)
   {
      SwLog("allocation de la table des sources impossible.");
      return false;
   }
   Feeds[size].symbol = symbol;
   Feeds[size].timeframe = timeframe;
   Feeds[size].indices = indices;
   Feeds[size].handle = INVALID_HANDLE;
   Feeds[size].lastEntryBar = 0;
   Feeds[size].lastExitBar = 0;
   Feeds[size].lastWarningBar = 0;
   return true;
}

//+------------------------------------------------------------------+
//| Controle des parametres, avant toute creation de source.          |
//+------------------------------------------------------------------+
bool SwValidateInputs()
{
   bool valid = true;
   if(InpRiskPercent <= 0.0 || InpRiskPercent > 100.0)
   {
      SwLog("InpRiskPercent doit etre strictement positif et au plus 100.");
      valid = false;
   }
   if(InpPollSeconds < 1)
   {
      SwLog("InpPollSeconds doit valoir au moins 1.");
      valid = false;
   }
   if(InpMaxEntryDriftR < 0.0)
   {
      SwLog("InpMaxEntryDriftR ne peut pas etre negatif.");
      valid = false;
   }
   if(InpTargetMode == SW_TARGET_FROM_FILL && InpTargetR <= 0.0)
   {
      SwLog("InpTargetR doit etre strictement positif quand la cible est recalculee.");
      valid = false;
   }
   if(InpPartialCloseAtR > 0.0 && (InpPartialClosePct <= 0.0 || InpPartialClosePct >= 100.0))
   {
      SwLog("InpPartialClosePct doit etre strictement compris entre 0 et 100.");
      valid = false;
   }
   if(InpTrailingStartR > 0.0 && InpTrailingDistanceR <= 0.0)
   {
      SwLog("InpTrailingDistanceR doit etre strictement positif quand le stop suiveur est actif.");
      valid = false;
   }
   if(InpMagicNumber <= 0)
   {
      SwLog("InpMagicNumber doit etre strictement positif : il identifie les positions de cet EA.");
      valid = false;
   }
   if(InpMaxMarginPercent <= 0.0 || InpMaxMarginPercent > 100.0)
   {
      SwLog("InpMaxMarginPercent doit etre strictement positif et au plus 100.");
      valid = false;
   }
   // Memes bornes que les indicateurs : une periode hors limites y empeche
   // l'initialisation, donc la source ne serait jamais creee.
   if(InpForceIndexShort < 1 || InpForceIndexShort > 1000
      || InpForceIndexTrend < 1 || InpForceIndexTrend > 1000)
   {
      SwLog("Les periodes Force Index doivent etre comprises entre 1 et 1000.");
      valid = false;
   }
   if(InpElderEmaPeriod < 1 || InpElderEmaPeriod > 10000)
   {
      SwLog("InpElderEmaPeriod doit etre compris entre 1 et 10000.");
      valid = false;
   }
   if(InpMaxLot < 0.0)
   {
      SwLog("InpMaxLot ne peut pas etre negatif ; 0 laisse la limite du courtier.");
      valid = false;
   }
   return valid;
}

//+------------------------------------------------------------------+
//| Initialisation                                                    |
//+------------------------------------------------------------------+
// Cherche une instance de SilentWolf DEJA POSEE sur ce graphique et renvoie son
// handle. Aucun chemin de fichier n'intervient : ChartIndicatorGet identifie
// l'indicateur par le nom court qu'il declare lui-meme dans INDICATOR_SHORTNAME
// (« Returns the handle of the indicator with the specified short name in the
// specified chart window », MQL5 Reference,
// https://www.mql5.com/en/docs/chart_operations/chartindicatorget, consultee le
// 2026-12-31). C'est la voie la plus sure : l'EA lit alors exactement les
// reglages de l'instance que vous voyez, sans risque de divergence, et sans
// creer d'instance supplementaire.
//
// Le handle obtenu incremente le compteur d'usage de l'indicateur ; OnDeinit le
// relache comme les autres, ce que la documentation demande explicitement.
int SwChartIndicatorHandle(string &foundName)
{
   foundName = "";
   long windows = ChartGetInteger(0, CHART_WINDOWS_TOTAL);
   for(int w = 0; w < (int)windows; ++w)
   {
      int total = ChartIndicatorsTotal(0, w);
      for(int k = 0; k < total; ++k)
      {
         string shortName = ChartIndicatorName(0, w, k);
         string lower = shortName;
         StringToLower(lower);
         if(StringFind(lower, "silentwolf") != 0)
            continue;
         ResetLastError();
         int handle = ChartIndicatorGet(0, w, shortName);
         if(handle == INVALID_HANDLE)
         {
            SwLog(StringFormat("indicateur « %s » present sur le graphique mais son handle"
                               " est indisponible (erreur %d).", shortName, GetLastError()));
            continue;
         }
         // L'instance doit publier les buffers de niveaux. Une version compilee
         // avant leur ajout n'en declare que cinq : la lecture du buffer 8
         // echoue alors. Le controle n'a de sens qu'une fois l'indicateur
         // calcule, sinon un demarrage a froid le rejetterait a tort.
         if(BarsCalculated(handle) > 0)
         {
            double probe[1];
            if(CopyBuffer(handle, SW_BUFFER_DIRECTION, 0, 1, probe) != 1)
            {
               SwLog(StringFormat("indicateur « %s » pose sur le graphique mais sans buffers"
                                  " de niveaux : recompilez-le, puis rechargez cet EA.",
                                  shortName));
               IndicatorRelease(handle);
               continue;
            }
         }
         foundName = shortName;
         return handle;
      }
   }
   return INVALID_HANDLE;
}

int OnInit()
{
   ArrayResize(Feeds, 0);
   ArrayResize(Proposals, 0);
   NextPollMs = 0;
   PanelDirty = true;

   if(!SwValidateInputs())
   {
      SwFatal("parametres invalides ; le detail est dans l'onglet Experts.");
      return INIT_PARAMETERS_INCORRECT;
   }

   ENUM_TIMEFRAMES timeframes[];
   if(!SwParseTimeframeList(InpTimeframes, timeframes))
   {
      SwFatal("InpTimeframes invalide : attendu CHART ou une liste comme M15,H1,H4.");
      return INIT_PARAMETERS_INCORRECT;
   }

   string forexSymbols[], indicesSymbols[];
   if(!SwParseSymbolList(InpForexSymbols, forexSymbols)
      || !SwParseSymbolList(InpIndicesSymbols, indicesSymbols))
   {
      SwFatal("liste de symboles invalide ; le detail est dans l'onglet Experts.");
      return INIT_PARAMETERS_INCORRECT;
   }

   if(ArraySize(forexSymbols) == 0 && ArraySize(indicesSymbols) == 0)
   {
      SwFatal("aucun symbole : renseignez InpForexSymbols et/ou InpIndicesSymbols.");
      return INIT_PARAMETERS_INCORRECT;
   }

   // Un meme symbole dans les deux listes creerait deux sources concurrentes sur
   // le meme couple symbole x unite de temps, avec deux variantes d'indicateur :
   // le signal serait compte deux fois et pourrait ouvrir deux positions.
   for(int f = 0; f < ArraySize(forexSymbols); ++f)
      for(int d = 0; d < ArraySize(indicesSymbols); ++d)
         if(forexSymbols[f] == indicesSymbols[d])
         {
            SwFatal("symbole present dans InpForexSymbols et InpIndicesSymbols : "
                    + forexSymbols[f] + ". Choisissez une seule variante d'indicateur.");
            return INIT_PARAMETERS_INCORRECT;
         }

   for(int s = 0; s < ArraySize(forexSymbols); ++s)
      for(int t = 0; t < ArraySize(timeframes); ++t)
         if(!SwAddFeed(forexSymbols[s], timeframes[t], false))
         {
            SwFatal("creation des sources Forex impossible ; detail dans l'onglet Experts.");
            return INIT_PARAMETERS_INCORRECT;
         }
   for(int s = 0; s < ArraySize(indicesSymbols); ++s)
      for(int t = 0; t < ArraySize(timeframes); ++t)
         if(!SwAddFeed(indicesSymbols[s], timeframes[t], true))
         {
            SwFatal("creation des sources indices impossible ; detail dans l'onglet Experts.");
            return INIT_PARAMETERS_INCORRECT;
         }

   MqlParam forexParameters[], indicesParameters[];
   if(!SwBuildReaderParameters(InpForexIndicator, forexParameters)
      || !SwBuildReaderParameters(InpIndicesIndicator, indicesParameters))
   {
      SwFatal("construction des parametres des lecteurs impossible.");
      return INIT_FAILED;
   }

   // Repli d'une variante d'indicateur sur l'autre. Ce n'est pas une supposition :
   // les 42 positions de parametres transmises par SwBuildReaderParameters sont
   // IDENTIQUES dans les deux indicateurs - la premiere divergence est en
   // position 43, et c'est un simple intitule de groupe - et leur logique de
   // signal l'est aussi. Ils ne different que par les prefixes de leurs objets
   // graphiques et, cote Forex, le dessin des sessions de marche, qui ne touche
   // aucun buffer. Une variante absente ou non compilee ne doit donc pas
   // empecher de lire les signaux. L'invariant des 42 positions est verrouille
   // par tests/risk.test.js : y toucher fait echouer la suite.
   for(int i = 0; i < ArraySize(Feeds); ++i)
   {
      // Voie la plus simple, et la premiere essayee : l'indicateur deja pose sur
      // ce graphique, identifie par son nom court. Elle ne vaut que pour le
      // couple symbole x unite de temps du graphique ; les autres sources
      // passent par IndicatorCreate, qui a besoin d'un chemin.
      if(InpUseChartIndicator && Feeds[i].symbol == Symbol()
         && Feeds[i].timeframe == (ENUM_TIMEFRAMES)Period())
      {
         string foundName = "";
         int chartHandle = SwChartIndicatorHandle(foundName);
         if(chartHandle != INVALID_HANDLE)
         {
            Feeds[i].handle = chartHandle;
            SwLog(StringFormat("source %s %s : lecture de « %s », deja pose sur ce"
                               " graphique. Aucun chemin n'a servi, et les reglages de"
                               " signal sont exactement ceux de cette instance.",
                               Feeds[i].symbol, SwTimeframeLabel(Feeds[i].timeframe),
                               foundName));
            continue;
         }
      }

      ResetLastError();
      if(Feeds[i].indices)
         Feeds[i].handle = IndicatorCreate(Feeds[i].symbol, Feeds[i].timeframe, IND_CUSTOM,
                                           SW_READER_PARAM_COUNT, indicesParameters);
      else
         Feeds[i].handle = IndicatorCreate(Feeds[i].symbol, Feeds[i].timeframe, IND_CUSTOM,
                                           SW_READER_PARAM_COUNT, forexParameters);
      if(Feeds[i].handle != INVALID_HANDLE)
         continue;

      int firstError = GetLastError();
      string asked = Feeds[i].indices ? InpIndicesIndicator : InpForexIndicator;
      string other = Feeds[i].indices ? InpForexIndicator : InpIndicesIndicator;
      ResetLastError();
      int fallback = INVALID_HANDLE;
      if(Feeds[i].indices)
         fallback = IndicatorCreate(Feeds[i].symbol, Feeds[i].timeframe, IND_CUSTOM,
                                    SW_READER_PARAM_COUNT, forexParameters);
      else
         fallback = IndicatorCreate(Feeds[i].symbol, Feeds[i].timeframe, IND_CUSTOM,
                                    SW_READER_PARAM_COUNT, indicesParameters);
      if(fallback != INVALID_HANDLE)
      {
         SwLog(StringFormat("source %s %s : « %s » indisponible (erreur %d), repli sur"
                            " « %s ». Les signaux sont les memes ; seuls les objets"
                            " graphiques de l'indicateur different.",
                            Feeds[i].symbol, SwTimeframeLabel(Feeds[i].timeframe),
                            asked, firstError, other));
         Feeds[i].indices = !Feeds[i].indices;
         Feeds[i].handle = fallback;
         continue;
      }

      SwFatal(StringFormat("source %s %s indisponible : ni « %s » (erreur %d) ni « %s »"
                           " (erreur %d) n'ont pu etre creees."
                           "  LE PLUS SIMPLE : posez l'indicateur SilentWolf sur CE graphique"
                           " (glissez-le depuis le Navigateur) et rechargez cet EA - il le"
                           " lira directement, sans aucun chemin."
                           "  Sinon, corrigez InpForexIndicator / InpIndicesIndicator :"
                           " le chemin part de MQL5\\Indicators et doit finir par .ex5.",
                           Feeds[i].symbol, SwTimeframeLabel(Feeds[i].timeframe),
                           asked, firstError, other, GetLastError()));
      return INIT_FAILED;
   }

   Trade.SetExpertMagicNumber((ulong)InpMagicNumber);
   Trade.SetDeviationInPoints(InpDeviationPoints);
   Trade.SetAsyncMode(false);
   Trade.SetMarginMode();
   Trade.LogLevel(InpVerboseLog ? LOG_LEVEL_ERRORS : LOG_LEVEL_NO);

   SwLog(StringFormat("mode %s, %d source(s), risque %.2f%% de %s, magic %I64d.",
                      InpTradeMode == SW_TRADE_SIMULATION ? "SIMULATION"
                      : InpTradeMode == SW_TRADE_SEMI ? "SEMI-AUTO" : "AUTOMATIQUE",
                      ArraySize(Feeds), InpRiskPercent,
                      InpRiskBase == SW_RISK_BALANCE ? "solde" : "capital courant",
                      InpMagicNumber));
   SwLog("les parametres de signal de cet EA doivent correspondre a ceux de l'instance"
         " de l'indicateur posee sur le graphique, sinon les deux ne voient pas les memes signaux.");

   if(InpTradeMode == SW_TRADE_SIMULATION)
      SwLog("SIMULATION : aucune position ne sera ouverte ni modifiee.");
   else
   {
      if(!TerminalInfoInteger(TERMINAL_TRADE_ALLOWED))
         SwLog("le trading automatique est desactive dans le terminal : aucun ordre ne partira.");
      if(!MQLInfoInteger(MQL_TRADE_ALLOWED))
         SwLog("le trading automatique est desactive pour cet EA : autorisez-le dans ses proprietes.");
      if(!AccountInfoInteger(ACCOUNT_TRADE_EXPERT))
         SwLog("le compte n'autorise pas les Expert Advisors : aucun ordre ne partira.");
   }

   EventSetTimer(1);
   return INIT_SUCCEEDED;
}

//+------------------------------------------------------------------+
//| Arret                                                             |
//+------------------------------------------------------------------+
void OnDeinit(const int reason)
{
   EventKillTimer();
   for(int i = 0; i < ArraySize(Feeds); ++i)
      if(Feeds[i].handle != INVALID_HANDLE)
      {
         IndicatorRelease(Feeds[i].handle);
         Feeds[i].handle = INVALID_HANDLE;
      }
   ObjectsDeleteAll(0, "SWT_");
   ChartRedraw();
}

//+------------------------------------------------------------------+
//| Debut de la journee et de la semaine, heure du SERVEUR.           |
//|                                                                  |
//| L'heure du serveur, et non l'heure locale : c'est elle qui date    |
//| les deals de l'historique. La semaine commence le dimanche, meme   |
//| convention que l'ancrage hebdomadaire du VWAP des indicateurs.     |
//+------------------------------------------------------------------+
datetime SwDayStart()
{
   MqlDateTime now;
   TimeToStruct(TimeCurrent(), now);
   now.hour = 0;
   now.min = 0;
   now.sec = 0;
   return StructToTime(now);
}

datetime SwWeekStart()
{
   datetime dayStart = SwDayStart();
   MqlDateTime start;
   TimeToStruct(dayStart, start);
   return dayStart - (datetime)(start.day_of_week * 86400);
}

//+------------------------------------------------------------------+
//| Resultat net realise par cet EA depuis une date, en devise du     |
//| compte : profit + swap + commission de tous ses deals.             |
//|                                                                  |
//| Les operations de solde (depot, retrait) ne portent pas le magic  |
//| de l'EA et ne sont donc pas comptees ; un mouvement de fonds en    |
//| cours de periode fausse le solde de debut reconstitue.             |
//+------------------------------------------------------------------+
bool SwRealizedResult(const datetime from, double &result)
{
   result = 0.0;
   if(!HistorySelect(from, TimeCurrent() + 1))
      return false;
   int total = HistoryDealsTotal();
   for(int i = 0; i < total; ++i)
   {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0)
         return false;
      if(HistoryDealGetInteger(ticket, DEAL_MAGIC) != InpMagicNumber)
         continue;
      result += HistoryDealGetDouble(ticket, DEAL_PROFIT)
                + HistoryDealGetDouble(ticket, DEAL_SWAP)
                + HistoryDealGetDouble(ticket, DEAL_COMMISSION);
   }
   return true;
}

//+------------------------------------------------------------------+
//| Nombre de positions perdantes consecutives les plus recentes.     |
//|                                                                  |
//| Le compte se fait par POSITION et non par deal : une sortie       |
//| partielle produit plusieurs deals pour une seule position, qui ne  |
//| doit compter que pour une. Les resultats sont regroupes par        |
//| DEAL_POSITION_ID, puis parcourus de la plus recente cloture a la   |
//| plus ancienne jusqu'au premier resultat positif ou nul.            |
//+------------------------------------------------------------------+
bool SwConsecutiveLosses(const int lookbackDays, int &count)
{
   count = 0;
   datetime from = TimeCurrent() - (datetime)((long)lookbackDays * 86400);
   if(!HistorySelect(from, TimeCurrent() + 1))
      return false;

   long   positionIds[];
   double positionNet[];
   long   positionClose[];
   int known = 0;

   int total = HistoryDealsTotal();
   for(int i = 0; i < total; ++i)
   {
      ulong ticket = HistoryDealGetTicket(i);
      if(ticket == 0)
         return false;
      if(HistoryDealGetInteger(ticket, DEAL_MAGIC) != InpMagicNumber)
         continue;
      long entry = HistoryDealGetInteger(ticket, DEAL_ENTRY);
      if(entry != DEAL_ENTRY_OUT && entry != DEAL_ENTRY_OUT_BY && entry != DEAL_ENTRY_INOUT)
         continue;
      long positionId = HistoryDealGetInteger(ticket, DEAL_POSITION_ID);
      double net = HistoryDealGetDouble(ticket, DEAL_PROFIT)
                   + HistoryDealGetDouble(ticket, DEAL_SWAP)
                   + HistoryDealGetDouble(ticket, DEAL_COMMISSION);
      // DEAL_TIME_MSC plutot que DEAL_TIME : a la seconde pres, deux positions
      // fermees sur le meme tick sont ex aequo (ENUM_DEAL_PROPERTY_INTEGER,
      // MQL5 Reference, https://www.mql5.com/en/docs/constants/tradingconstants/
      // dealproperties, consultee le 2026-12-31).
      long closed = HistoryDealGetInteger(ticket, DEAL_TIME_MSC);

      int slot = -1;
      for(int j = 0; j < known; ++j)
         if(positionIds[j] == positionId)
            slot = j;
      if(slot < 0)
      {
         if(ArrayResize(positionIds, known + 1) != known + 1
            || ArrayResize(positionNet, known + 1) != known + 1
            || ArrayResize(positionClose, known + 1) != known + 1)
            return false;
         slot = known;
         positionIds[slot] = positionId;
         positionNet[slot] = 0.0;
         positionClose[slot] = 0;
         ++known;
      }
      positionNet[slot] += net;
      if(closed > positionClose[slot])
         positionClose[slot] = closed;
   }

   // Parcours de la cloture la plus recente vers la plus ancienne. Un drapeau
   // par position, et non un curseur temporel : avec « positionClose[j] < cursor »,
   // deux positions closes a la meme milliseconde faisaient sauter la seconde ET
   // arretaient le parcours (plus aucune date n'etait strictement inferieure au
   // curseur), ce qui sous-comptait la serie de pertes - donc autorisait a trader
   // alors que le plafond etait atteint.
   bool consumed[];
   if(known > 0 && ArrayResize(consumed, known) != known)
      return false;
   for(int j = 0; j < known; ++j)
      consumed[j] = false;
   for(int step = 0; step < known; ++step)
   {
      int best = -1;
      for(int j = 0; j < known; ++j)
         if(!consumed[j] && (best < 0 || positionClose[j] > positionClose[best]))
            best = j;
      if(best < 0)
         break;
      consumed[best] = true;
      if(positionNet[best] >= 0.0)
         break;
      ++count;
   }
   return true;
}

//+------------------------------------------------------------------+
//| Inventaire des positions de cet EA.                               |
//|                                                                  |
//| openRisk est la perte cumulee si tous les stops sont touches, en   |
//| devise du compte. unknownRisk compte les positions sans stop :     |
//| leur perte maximale n'est pas calculable et SwRiskVeto refuse      |
//| alors toute nouvelle entree.                                       |
//+------------------------------------------------------------------+
void SwPositionInventory(const string symbol, int &openPositions, int &symbolPositions,
                         double &openRisk, int &unknownRisk)
{
   openPositions = 0;
   symbolPositions = 0;
   openRisk = 0.0;
   unknownRisk = 0;

   for(int i = PositionsTotal() - 1; i >= 0; --i)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagicNumber)
         continue;
      ++openPositions;
      string positionSymbol = PositionGetString(POSITION_SYMBOL);
      if(positionSymbol == symbol)
         ++symbolPositions;

      double stop = PositionGetDouble(POSITION_SL);
      if(stop <= 0.0)
      {
         ++unknownRisk;
         continue;
      }
      double tickSize = SymbolInfoDouble(positionSymbol, SYMBOL_TRADE_TICK_SIZE);
      double tickValue = SymbolInfoDouble(positionSymbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
      if(tickValue <= 0.0)
         tickValue = SymbolInfoDouble(positionSymbol, SYMBOL_TRADE_TICK_VALUE);
      if(tickSize <= 0.0 || tickValue <= 0.0)
      {
         // Proprietes de tick indisponibles : le risque de cette position n'est
         // pas chiffrable. Inconnu n'est pas nul, donc il bloque.
         ++unknownRisk;
         continue;
      }
      // Exposition SIGNEE : un stop porte au point mort ou au-dela ne risque
      // plus rien. Mesurer MathAbs(open - stop) donnait 0 au point mort exact,
      // donc un risque nul, donc une position comptee « sans stop » - et le
      // veto refusait alors TOUTE nouvelle entree. Avec InpBreakEvenAtR = 1.0 et
      // InpBreakEvenOffsetPts = 0.0 (les valeurs par defaut), cela se produisait
      // des le premier trade atteignant 1 R.
      double open = PositionGetDouble(POSITION_PRICE_OPEN);
      double volume = PositionGetDouble(POSITION_VOLUME);
      int positionDirection = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      double exposure = positionDirection * (open - stop);
      if(exposure <= 0.0)
         continue;
      openRisk += SwVolumeRisk(volume, exposure, tickSize, tickValue);
   }
}

//+------------------------------------------------------------------+
//| Base de calcul du risque.                                         |
//+------------------------------------------------------------------+
double SwRiskBaseAmount()
{
   return InpRiskBase == SW_RISK_BALANCE
          ? AccountInfoDouble(ACCOUNT_BALANCE)
          : AccountInfoDouble(ACCOUNT_EQUITY);
}

//+------------------------------------------------------------------+
//| Plan d'ordre complet, ou refus motive.                            |
//+------------------------------------------------------------------+
struct SwPlan
{
   string symbol;
   ENUM_TIMEFRAMES timeframe;
   int    direction;
   double volume;
   double price;
   double stop;
   double target;
   double stopDistance;
   double riskAmount;
   double riskPercent;
   double signalEntry;
   datetime barTime;
   string reason;
};

//+------------------------------------------------------------------+
//| Construit le plan d'ordre a partir d'un signal, ou le refuse.      |
//|                                                                  |
//| Le prix du signal est la cloture d'une bougie DEJA FERMEE : il     |
//| n'est plus disponible. L'entree se fait au marche, et le volume    |
//| est calcule sur la distance REELLE entre le prix courant et le     |
//| stop du signal, pour que le montant risque reste celui demande.    |
//+------------------------------------------------------------------+
bool SwBuildPlan(const int feedIndex, const int direction, const double signalEntry,
                 const double signalStop, const double signalTarget,
                 const datetime barTime, SwPlan &plan)
{
   string symbol = Feeds[feedIndex].symbol;
   plan.symbol = symbol;
   plan.timeframe = Feeds[feedIndex].timeframe;
   plan.direction = direction;
   plan.signalEntry = signalEntry;
   plan.barTime = barTime;
   plan.volume = 0.0;
   plan.price = 0.0;
   plan.stop = signalStop;
   plan.target = 0.0;
   plan.stopDistance = 0.0;
   plan.riskAmount = 0.0;
   plan.riskPercent = 0.0;
   plan.reason = "";

   MqlTick tick;
   if(!SymbolInfoTick(symbol, tick) || tick.ask <= 0.0 || tick.bid <= 0.0)
   {
      plan.reason = "cotation indisponible";
      return false;
   }
   double price = direction > 0 ? tick.ask : tick.bid;

   if(InpMaxSpreadPoints > 0)
   {
      long spread = SymbolInfoInteger(symbol, SYMBOL_SPREAD);
      if(spread > (long)InpMaxSpreadPoints)
      {
         plan.reason = StringFormat("spread %d points > %d", (int)spread, InpMaxSpreadPoints);
         return false;
      }
   }

   // Les proprietes du symbole sont lues avant tout calcul de distance : le
   // stop doit d'abord etre ramene sur le pas de cotation, sinon le volume
   // serait dimensionne sur une distance que le serveur refuse.
   double tickSize = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
   double tickValue = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tickValue <= 0.0)
      tickValue = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_VALUE);
   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   double minVolume = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
   double maxVolume = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MAX);
   double stepVolume = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);
   if(tickSize <= 0.0 || tickValue <= 0.0 || point <= 0.0
      || minVolume <= 0.0 || stepVolume <= 0.0 || maxVolume < minVolume)
   {
      plan.reason = "proprietes de volume ou de tick indisponibles";
      return false;
   }
   if(InpMaxLot > 0.0 && InpMaxLot < minVolume)
   {
      plan.reason = StringFormat("InpMaxLot %.2f est sous le lot minimum %.2f du symbole",
                                 InpMaxLot, minVolume);
      return false;
   }
   if(InpMaxLot > 0.0)
      maxVolume = MathMin(maxVolume, InpMaxLot);

   double stop = SwStopToTick(signalStop, direction, tickSize);
   plan.stop = stop;

   // Le stop du signal doit encore etre du bon cote du prix.
   if(direction * (price - stop) <= 0.0)
   {
      plan.reason = "le prix a deja traverse le stop du signal";
      return false;
   }

   double signalRisk = MathAbs(signalEntry - stop);
   double stopDistance = MathAbs(price - stop);
   if(signalRisk <= 0.0 || stopDistance <= 0.0)
   {
      plan.reason = "distance de risque nulle";
      return false;
   }
   if(stopDistance > (1.0 + InpMaxEntryDriftR) * signalRisk)
   {
      plan.reason = StringFormat("stop elargi a %.2f R depuis le signal, plafond %.2f R",
                                 stopDistance / signalRisk - 1.0, InpMaxEntryDriftR);
      return false;
   }

   double target = InpTargetMode == SW_TARGET_SIGNAL
                   ? SwTargetToTick(signalTarget, direction, tickSize)
                   : SwTargetAtR(price, stop, direction, InpTargetR, tickSize);
   if(target <= 0.0 || direction * (target - price) <= 0.0)
   {
      plan.reason = "cible inexploitable depuis le prix courant";
      return false;
   }

   long stopsLevel = SymbolInfoInteger(symbol, SYMBOL_TRADE_STOPS_LEVEL);
   if(!SwRespectsStopsLevel(price, stop, stopsLevel, point))
   {
      plan.reason = StringFormat("stop a moins de %d points du prix, minimum du courtier",
                                 (int)stopsLevel);
      return false;
   }
   if(!SwRespectsStopsLevel(price, target, stopsLevel, point))
   {
      plan.reason = StringFormat("cible a moins de %d points du prix, minimum du courtier",
                                 (int)stopsLevel);
      return false;
   }

   double base = SwRiskBaseAmount();
   double riskAmount = SwRiskAmount(base, InpRiskPercent);
   double volume = SwPositionVolume(riskAmount, stopDistance, tickSize, tickValue,
                                    minVolume, maxVolume, stepVolume);
   if(volume <= 0.0)
   {
      double lossPerLot = SwLossPerLot(stopDistance, tickSize, tickValue);
      plan.reason = StringFormat("risque de %.2f ne couvre pas le lot minimum %.2f"
                                 " (%.2f par lot a ce stop)",
                                 riskAmount, minVolume, lossPerLot);
      return false;
   }

   // SYMBOL_VOLUME_LIMIT : volume cumule maximal dans un sens, positions et
   // ordres en attente confondus.
   double volumeLimit = SymbolInfoDouble(symbol, SYMBOL_VOLUME_LIMIT);
   if(volumeLimit > 0.0)
   {
      double sameDirection = 0.0;
      for(int i = PositionsTotal() - 1; i >= 0; --i)
      {
         ulong ticket = PositionGetTicket(i);
         if(ticket == 0 || !PositionSelectByTicket(ticket))
            continue;
         if(PositionGetString(POSITION_SYMBOL) != symbol)
            continue;
         long type = PositionGetInteger(POSITION_TYPE);
         int positionDirection = type == POSITION_TYPE_BUY ? 1 : -1;
         if(positionDirection == direction)
            sameDirection += PositionGetDouble(POSITION_VOLUME);
      }
      if(sameDirection + volume > volumeLimit + 0.0000001)
      {
         plan.reason = StringFormat("volume cumule %.2f + %.2f depasse la limite %.2f du symbole",
                                    sameDirection, volume, volumeLimit);
         return false;
      }
   }

   double margin = 0.0;
   ENUM_ORDER_TYPE orderType = direction > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   if(!OrderCalcMargin(orderType, symbol, volume, price, margin))
   {
      plan.reason = StringFormat("marge non calculable (erreur %d)", GetLastError());
      return false;
   }
   double freeMargin = AccountInfoDouble(ACCOUNT_MARGIN_FREE);
   if(margin > freeMargin * InpMaxMarginPercent / 100.0)
   {
      plan.reason = StringFormat("marge requise %.2f > %.0f%% de la marge libre %.2f",
                                 margin, InpMaxMarginPercent, freeMargin);
      return false;
   }

   plan.volume = volume;
   plan.price = price;
   plan.target = target;
   plan.stopDistance = stopDistance;
   plan.riskAmount = SwVolumeRisk(volume, stopDistance, tickSize, tickValue);
   plan.riskPercent = base > 0.0 ? plan.riskAmount / base * 100.0 : 0.0;
   return true;
}

//+------------------------------------------------------------------+
//| Money management : droit d'ouvrir cette position.                 |
//+------------------------------------------------------------------+
bool SwMoneyManagerAllows(const SwPlan &plan, string &reason)
{
   reason = "";
   double dailyResult = 0.0, weeklyResult = 0.0;
   if(!SwRealizedResult(SwDayStart(), dailyResult)
      || !SwRealizedResult(SwWeekStart(), weeklyResult))
   {
      reason = "historique des deals illisible : plafonds de perte non verifiables";
      return false;
   }

   int consecutiveLosses = 0;
   if(InpMaxConsecLosses > 0 && !SwConsecutiveLosses(90, consecutiveLosses))
   {
      reason = "historique des deals illisible : pertes consecutives non verifiables";
      return false;
   }

   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   double dailyBase = SwPeriodStartBalance(balance, dailyResult);
   double weeklyBase = SwPeriodStartBalance(balance, weeklyResult);

   int openPositions = 0, symbolPositions = 0, unknownRisk = 0;
   double openRisk = 0.0;
   SwPositionInventory(plan.symbol, openPositions, symbolPositions, openRisk, unknownRisk);
   double base = SwRiskBaseAmount();
   double openRiskPercent = base > 0.0 ? openRisk / base * 100.0 : 0.0;

   reason = SwRiskVeto(SwLossPercent(dailyResult, dailyBase), InpMaxDailyLossPct,
                       SwLossPercent(weeklyResult, weeklyBase), InpMaxWeeklyLossPct,
                       consecutiveLosses, InpMaxConsecLosses,
                       openPositions, InpMaxOpenPositions,
                       symbolPositions, InpMaxPerSymbol,
                       openRiskPercent, plan.riskPercent, InpMaxTotalRiskPct,
                       unknownRisk);
   return reason == "";
}

//+------------------------------------------------------------------+
//| Description lisible d'un plan, pour le journal et le panneau.     |
//+------------------------------------------------------------------+
string SwPlanText(const SwPlan &plan)
{
   int digits = (int)SymbolInfoInteger(plan.symbol, SYMBOL_DIGITS);
   return StringFormat("%s %s %s  vol %.2f  entree %s  SL %s  TP %s  risque %.2f (%.2f%%)",
                       plan.direction > 0 ? "ACHAT" : "VENTE",
                       plan.symbol, SwTimeframeLabel(plan.timeframe),
                       plan.volume,
                       DoubleToString(plan.price, digits),
                       DoubleToString(plan.stop, digits),
                       DoubleToString(plan.target, digits),
                       plan.riskAmount, plan.riskPercent);
}

//+------------------------------------------------------------------+
//| Envoi effectif de l'ordre.                                        |
//|                                                                  |
//| PositionOpen ne renvoie true que pour la validite des structures  |
//| envoyees : le resultat du serveur se lit dans ResultRetcode       |
//| (« CTrade::PositionOpen », MQL5 Reference, consultee le           |
//| 2026-12-31). Les deux sont donc controles.                        |
//+------------------------------------------------------------------+
bool SwSendPlan(const SwPlan &plan)
{
   if(!Trade.SetTypeFillingBySymbol(plan.symbol))
      SwLog("politique de remplissage indeterminee sur " + plan.symbol
            + " : la valeur courante est conservee.");

   ENUM_ORDER_TYPE orderType = plan.direction > 0 ? ORDER_TYPE_BUY : ORDER_TYPE_SELL;
   string comment = "SW " + SwTimeframeLabel(plan.timeframe);

   bool sent = Trade.PositionOpen(plan.symbol, orderType, plan.volume, plan.price,
                                  plan.stop, plan.target, comment);
   uint retcode = Trade.ResultRetcode();
   if(!sent || (retcode != TRADE_RETCODE_DONE && retcode != TRADE_RETCODE_PLACED
                && retcode != TRADE_RETCODE_DONE_PARTIAL))
   {
      SwLog(StringFormat("envoi refuse : %s | %u %s", SwPlanText(plan),
                         retcode, Trade.ResultRetcodeDescription()));
      return false;
   }

   double filled = Trade.ResultVolume();
   SwLog(StringFormat("ordre envoye : %s | execute %.2f a %s | deal %I64u | %u %s",
                      SwPlanText(plan), filled,
                      DoubleToString(Trade.ResultPrice(),
                                     (int)SymbolInfoInteger(plan.symbol, SYMBOL_DIGITS)),
                      Trade.ResultDeal(), retcode, Trade.ResultRetcodeDescription()));
   if(retcode == TRADE_RETCODE_DONE_PARTIAL && filled > 0.0 && filled < plan.volume)
      SwLog(StringFormat("execution partielle : %.2f sur %.2f demandes, le risque reel est"
                         " donc inferieur au risque calcule.", filled, plan.volume));
   return true;
}

//+------------------------------------------------------------------+
//| Ferme les positions de cet EA de sens donne sur un symbole.       |
//+------------------------------------------------------------------+
// timeframeScope limite la fermeture aux positions ouvertes par une source
// donnee, sous la forme du commentaire pose par SwSendPlan (« SW H1 ») ; "" ferme
// toutes les positions du symbole dans ce sens.
int SwClosePositions(const string symbol, const int direction, const string why,
                     const string timeframeScope)
{
   int closed = 0;
   for(int i = PositionsTotal() - 1; i >= 0; --i)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagicNumber)
         continue;
      if(PositionGetString(POSITION_SYMBOL) != symbol)
         continue;
      int positionDirection = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
      if(positionDirection != direction)
         continue;
      // Une sortie FI sur M15 ne doit pas fermer la position ouverte par la
      // source H1 : chaque unite de temps a sa propre logique de sortie. Le
      // commentaire vient de SwSendPlan, mais un courtier peut le reecrire ; un
      // commentaire qui ne commence pas par « SW » n'est donc pas filtre, car
      // ignorer une sortie est plus risque que fermer trop tot.
      if(timeframeScope != "")
      {
         string positionComment = PositionGetString(POSITION_COMMENT);
         if(StringFind(positionComment, "SW ") == 0 && positionComment != timeframeScope)
            continue;
      }

      if(InpTradeMode == SW_TRADE_SIMULATION)
      {
         SwLog(StringFormat("SIMULATION - fermerait %s %s (ticket %I64u) : %s",
                            direction > 0 ? "ACHAT" : "VENTE", symbol, ticket, why));
         ++closed;
         continue;
      }
      Trade.SetTypeFillingBySymbol(symbol);
      if(Trade.PositionClose(ticket) && Trade.ResultRetcode() == TRADE_RETCODE_DONE)
      {
         SwLog(StringFormat("position %I64u fermee (%s %s) : %s",
                            ticket, direction > 0 ? "ACHAT" : "VENTE", symbol, why));
         ++closed;
      }
      else
         SwLog(StringFormat("fermeture de %I64u refusee : %u %s", ticket,
                            Trade.ResultRetcode(), Trade.ResultRetcodeDescription()));
   }
   return closed;
}

//+------------------------------------------------------------------+
//| Execution d'un plan valide : fermeture de l'oppose puis envoi.    |
//+------------------------------------------------------------------+
void SwExecutePlan(const SwPlan &plan)
{
   if(InpCloseOnOpposite)
      // Portee vide : on ne veut pas etre long et court a la fois sur le
      // symbole, quelle que soit la source qui a ouvert la position contraire.
      SwClosePositions(plan.symbol, -plan.direction, "signal contraire confirme", "");

   if(InpTradeMode == SW_TRADE_SIMULATION)
   {
      SwLog("SIMULATION - enverrait : " + SwPlanText(plan));
      return;
   }
   SwSendPlan(plan);
}

//+------------------------------------------------------------------+
//| Propositions en attente de validation (mode SEMI-AUTO).           |
//+------------------------------------------------------------------+
void SwAddProposal(const int feedIndex, const int direction, const double signalEntry,
                   const double signalStop, const double signalTarget,
                   const datetime barTime, const string preview)
{
   int slot = -1;
   for(int i = 0; i < ArraySize(Proposals); ++i)
      if(!Proposals[i].active)
         slot = i;
   if(slot < 0)
   {
      slot = ArraySize(Proposals);
      if(ArrayResize(Proposals, slot + 1) != slot + 1)
         return;
   }
   Proposals[slot].active = true;
   Proposals[slot].feed = feedIndex;
   Proposals[slot].direction = direction;
   Proposals[slot].signalEntry = signalEntry;
   Proposals[slot].signalStop = signalStop;
   Proposals[slot].signalTarget = signalTarget;
   Proposals[slot].barTime = barTime;
   Proposals[slot].createdAt = TimeCurrent();
   Proposals[slot].preview = preview;
   PanelDirty = true;
   SwLog("SEMI-AUTO - en attente de votre validation : " + preview);
}

//+------------------------------------------------------------------+
//| Age d'un signal depuis la cloture de sa bougie de confirmation.   |
//+------------------------------------------------------------------+
long SwSignalAgeSeconds(const ENUM_TIMEFRAMES timeframe, const datetime barTime)
{
   datetime closedAt = barTime + (datetime)PeriodSeconds(timeframe);
   return (long)(TimeCurrent() - closedAt);
}

//+------------------------------------------------------------------+
//| Un signal trop ancien n'est plus negociable au prix courant.      |
//+------------------------------------------------------------------+
bool SwSignalTooOld(const ENUM_TIMEFRAMES timeframe, const datetime barTime)
{
   if(InpSignalMaxAgeSecond <= 0)
      return false;
   return SwSignalAgeSeconds(timeframe, barTime) >= (long)InpSignalMaxAgeSecond;
}

//+------------------------------------------------------------------+
//| Traitement d'un signal d'entree confirme.                         |
//+------------------------------------------------------------------+
void SwHandleEntrySignal(const int feedIndex, const int direction, const double signalEntry,
                         const double signalStop, const double signalTarget,
                         const datetime barTime)
{
   string label = StringFormat("%s %s", Feeds[feedIndex].symbol,
                               SwTimeframeLabel(Feeds[feedIndex].timeframe));
   if(SwSignalTooOld(Feeds[feedIndex].timeframe, barTime))
   {
      SwLogRefusal(StringFormat("%s : signal clos depuis %d s, plafond %d s", label,
                                (int)SwSignalAgeSeconds(Feeds[feedIndex].timeframe, barTime),
                                InpSignalMaxAgeSecond));
      return;
   }

   SwPlan plan;
   if(!SwBuildPlan(feedIndex, direction, signalEntry, signalStop, signalTarget, barTime, plan))
   {
      SwLogRefusal(label + " : " + plan.reason);
      return;
   }

   string veto = "";
   if(!SwMoneyManagerAllows(plan, veto))
   {
      LastVetoReason = veto;
      LastVetoTime = TimeCurrent();
      PanelDirty = true;
      SwLogRefusal(label + " : money management - " + veto);
      return;
   }

   if(InpTradeMode == SW_TRADE_SEMI)
   {
      SwAddProposal(feedIndex, direction, signalEntry, signalStop, signalTarget,
                    barTime, SwPlanText(plan));
      return;
   }
   SwExecutePlan(plan);
}

//+------------------------------------------------------------------+
//| Lecture d'un buffer de l'indicateur, sur une bougie donnee.       |
//|                                                                  |
//| EMPTY_VALUE est une valeur de lecture VALIDE qui signifie          |
//| « rien a cette bougie » : elle est renvoyee telle quelle, et       |
//| distinguee d'un echec de lecture, qui renvoie false.               |
//+------------------------------------------------------------------+
// EMPTY_VALUE vaut DBL_MAX : un niveau absent est donc un nombre positif
// enorme, qui franchirait les controles de signe de SwBuildPlan et partirait au
// serveur comme stop ou cible. L'indicateur publie ses quatre niveaux ensemble
// ou pas du tout, mais l'EA ne s'en remet pas a cette garantie.
bool SwUsableLevel(const double value)
{
   return MathIsValidNumber(value) && value != EMPTY_VALUE && value > 0.0;
}

bool SwReadBuffer(const int handle, const int buffer, const int shift, double &value)
{
   value = EMPTY_VALUE;
   if(handle == INVALID_HANDLE || shift < 0)
      return false;
   if(BarsCalculated(handle) <= shift)
      return false;
   double data[1];
   if(CopyBuffer(handle, buffer, shift, 1, data) != 1)
      return false;
   value = data[0];
   return true;
}

//+------------------------------------------------------------------+
//| Lecture d'une source : entree puis sortie FI, sur la derniere     |
//| bougie clôturee.                                                   |
//+------------------------------------------------------------------+
void SwPollFeed(const int index)
{
   string symbol = Feeds[index].symbol;
   ENUM_TIMEFRAMES timeframe = Feeds[index].timeframe;
   int handle = Feeds[index].handle;

   datetime barTime = iTime(symbol, timeframe, 1);
   if(barTime <= 0)
      return;

   // Premiere lecture : la bougie deja close au chargement sert de reference,
   // sans declencher d'ordre. Meme principe que les indicateurs, qui n'emettent
   // pas d'alerte pour un signal purement historique au chargement.
   if(Feeds[index].lastEntryBar == 0)
   {
      Feeds[index].lastEntryBar = barTime;
      Feeds[index].lastExitBar = barTime;
      SwLog(StringFormat("source %s %s prete ; la bougie du %s sert de reference, sans ordre.",
                         symbol, SwTimeframeLabel(timeframe),
                         TimeToString(barTime, TIME_DATE | TIME_MINUTES)));
      return;
   }

   if(barTime != Feeds[index].lastEntryBar)
   {
      double ready = EMPTY_VALUE;
      if(!SwReadBuffer(handle, SW_BUFFER_READY, 1, ready))
      {
         if(Feeds[index].lastWarningBar != barTime)
         {
            Feeds[index].lastWarningBar = barTime;
            SwLogRefusal(StringFormat("%s %s : buffer de disponibilite illisible, nouvelle"
                                      " tentative au prochain passage.",
                                      symbol, SwTimeframeLabel(timeframe)));
         }
      }
      else if(ready == 1.0)
      {
         double direction = EMPTY_VALUE;
         if(!SwReadBuffer(handle, SW_BUFFER_DIRECTION, 1, direction))
         {
            if(Feeds[index].lastWarningBar != barTime)
            {
               Feeds[index].lastWarningBar = barTime;
               SwLogRefusal(StringFormat("%s %s : buffer de sens illisible, nouvelle"
                                         " tentative au prochain passage.",
                                         symbol, SwTimeframeLabel(timeframe)));
            }
         }
         else if(direction != 1.0 && direction != -1.0)
            // Aucun signal sur cette bougie, ce qui est le cas de l'immense
            // majorite d'entre elles : les trois buffers de niveaux ne sont pas
            // lus. Chaque CopyBuffer force le calcul de l'instance lectrice, et
            // l'EA peut suivre jusqu'a 64 sources. La bougie est marquee
            // traitee, signal ou non.
            Feeds[index].lastEntryBar = barTime;
         else
         {
            double entry = EMPTY_VALUE, stop = EMPTY_VALUE, target = EMPTY_VALUE;
            bool read = SwReadBuffer(handle, SW_BUFFER_ENTRY, 1, entry)
                        && SwReadBuffer(handle, SW_BUFFER_STOP, 1, stop)
                        && SwReadBuffer(handle, SW_BUFFER_TARGET, 1, target);
            if(!read)
            {
               if(Feeds[index].lastWarningBar != barTime)
               {
                  Feeds[index].lastWarningBar = barTime;
                  SwLogRefusal(StringFormat("%s %s : buffers de niveaux illisibles, nouvelle"
                                            " tentative au prochain passage.",
                                            symbol, SwTimeframeLabel(timeframe)));
               }
            }
            else
            {
               Feeds[index].lastEntryBar = barTime;
               if(SwUsableLevel(entry) && SwUsableLevel(stop) && SwUsableLevel(target))
                  SwHandleEntrySignal(index, (int)direction, entry, stop, target, barTime);
               else
                  SwLogRefusal(StringFormat("%s %s : signal sans niveaux exploitables"
                                            " (entree %s, stop %s, cible %s), ignore.",
                                            symbol, SwTimeframeLabel(timeframe),
                                            SwUsableLevel(entry) ? "ok" : "absente",
                                            SwUsableLevel(stop) ? "ok" : "absent",
                                            SwUsableLevel(target) ? "ok" : "absente"));
            }
         }
      }
   }

   if(!InpUseForceIndexExit || barTime == Feeds[index].lastExitBar)
      return;

   double exitReady = EMPTY_VALUE, exitValue = EMPTY_VALUE;
   if(!SwReadBuffer(handle, SW_BUFFER_EXIT_READY, 1, exitReady) || exitReady != 1.0)
      return;
   if(!SwReadBuffer(handle, SW_BUFFER_EXIT, 1, exitValue))
      return;

   Feeds[index].lastExitBar = barTime;
   if(exitValue != 1.0 && exitValue != -1.0)
      return;
   if(SwSignalTooOld(timeframe, barTime))
   {
      SwLogRefusal(StringFormat("%s %s : sortie FI trop ancienne, ignoree.",
                                symbol, SwTimeframeLabel(timeframe)));
      return;
   }
   // La valeur du buffer est le sens du signal a SORTIR, pas celui du nouveau.
   SwClosePositions(symbol, (int)exitValue, "sortie FI confirmee sur "
                    + SwTimeframeLabel(timeframe), "SW " + SwTimeframeLabel(timeframe));
}

//+------------------------------------------------------------------+
//| Suivi des positions de cet EA.                                    |
//|                                                                  |
//| Le stop d'ORIGINE est indispensable : des que le point mort ou le  |
//| stop suiveur l'a deplace, la distance entree-stop courante ne vaut |
//| plus R et ne peut plus servir de reference. Il est relu une fois   |
//| dans l'historique de la position, sur son deal d'entree            |
//| (DEAL_SL, « Deal Properties », MQL5 Reference, consultee le        |
//| 2026-12-31), ce qui survit a un redemarrage du terminal.           |
//+------------------------------------------------------------------+
ulong  TrackedTicket[];
double TrackedStop[];
double TrackedSimStop[];  // stop simule, mode SIMULATION uniquement
bool   TrackedPartial[];
bool   TrackedWarned[];
datetime TrackedRetry[];   // prochaine relecture d'un stop d'origine illisible

// Renvoie l'emplacement de cache de la position, ou -1 si le stop d'origine
// n'est pas lisible. L'echec est MIS EN CACHE : sans cela, une position dont le
// deal d'entree ne porte pas de DEAL_SL - certains courtiers posent le stop dans
// un second temps - relancait HistorySelectByPosition a chaque tick, et
// SwManagePosition journalisait un refus a chaque tick. La relecture est
// retentee au plus une fois par minute, pour recuperer d'un historique encore
// non synchronise au demarrage sans interroger le serveur en boucle.
int SwTrackedIndex(const ulong ticket, const long positionId)
{
   int slot = -1;
   for(int i = 0; i < ArraySize(TrackedTicket); ++i)
      if(TrackedTicket[i] == ticket)
      {
         slot = i;
         break;
      }
   if(slot >= 0)
   {
      if(TrackedStop[slot] > 0.0)
         return slot;
      if(TimeCurrent() < TrackedRetry[slot])
         return -1;
   }

   double originalStop = 0.0;
   bool partial = false;
   if(HistorySelectByPosition(positionId))
   {
      int total = HistoryDealsTotal();
      for(int d = 0; d < total; ++d)
      {
         ulong deal = HistoryDealGetTicket(d);
         if(deal == 0)
            continue;
         long entry = HistoryDealGetInteger(deal, DEAL_ENTRY);
         if(entry == DEAL_ENTRY_IN)
         {
            double level = HistoryDealGetDouble(deal, DEAL_SL);
            if(level > 0.0)
               originalStop = level;
         }
         else if(entry == DEAL_ENTRY_OUT || entry == DEAL_ENTRY_OUT_BY)
            partial = true; // la position etant encore ouverte, c'etait une sortie partielle
      }
   }
   if(slot < 0)
   {
      int size = ArraySize(TrackedTicket);
      if(ArrayResize(TrackedTicket, size + 1) != size + 1
         || ArrayResize(TrackedStop, size + 1) != size + 1
         || ArrayResize(TrackedSimStop, size + 1) != size + 1
         || ArrayResize(TrackedPartial, size + 1) != size + 1
         || ArrayResize(TrackedWarned, size + 1) != size + 1
         || ArrayResize(TrackedRetry, size + 1) != size + 1)
         return -1;
      slot = size;
      TrackedTicket[slot] = ticket;
      TrackedSimStop[slot] = 0.0;
      TrackedWarned[slot] = false;
   }
   TrackedStop[slot] = originalStop;
   TrackedPartial[slot] = partial;
   TrackedRetry[slot] = TimeCurrent() + 60;
   if(originalStop > 0.0)
      return slot;
   // Journalise ici, et non dans SwManagePosition : le message suit alors la
   // cadence de relecture (au plus une fois par minute) au lieu de se repeter a
   // chaque tick.
   SwLogRefusal(StringFormat("position %I64u sans stop d'origine lisible : ni point mort,"
                             " ni stop suiveur, ni sortie partielle ne sont appliques ;"
                             " nouvelle lecture dans 60 s.", ticket));
   return -1;
}

void SwPruneTracked()
{
   for(int i = ArraySize(TrackedTicket) - 1; i >= 0; --i)
   {
      if(PositionSelectByTicket(TrackedTicket[i]))
         continue;
      int last = ArraySize(TrackedTicket) - 1;
      TrackedTicket[i] = TrackedTicket[last];
      TrackedStop[i] = TrackedStop[last];
      TrackedSimStop[i] = TrackedSimStop[last];
      TrackedPartial[i] = TrackedPartial[last];
      TrackedWarned[i] = TrackedWarned[last];
      TrackedRetry[i] = TrackedRetry[last];
      ArrayResize(TrackedTicket, last);
      ArrayResize(TrackedStop, last);
      ArrayResize(TrackedSimStop, last);
      ArrayResize(TrackedPartial, last);
      ArrayResize(TrackedWarned, last);
      ArrayResize(TrackedRetry, last);
   }
}

//+------------------------------------------------------------------+
//| Gestion d'une position ouverte : sortie partielle, point mort,    |
//| stop suiveur. Le stop ne recule jamais.                            |
//+------------------------------------------------------------------+
void SwManagePosition(const ulong ticket)
{
   string symbol = PositionGetString(POSITION_SYMBOL);
   int direction = PositionGetInteger(POSITION_TYPE) == POSITION_TYPE_BUY ? 1 : -1;
   double open = PositionGetDouble(POSITION_PRICE_OPEN);
   double stop = PositionGetDouble(POSITION_SL);
   double target = PositionGetDouble(POSITION_TP);
   double volume = PositionGetDouble(POSITION_VOLUME);
   long positionId = PositionGetInteger(POSITION_IDENTIFIER);

   // SwTrackedIndex journalise lui-meme son refus, a sa propre cadence.
   int slot = SwTrackedIndex(ticket, positionId);
   if(slot < 0)
      return;
   double originalStop = TrackedStop[slot];

   MqlTick tick;
   if(!SymbolInfoTick(symbol, tick) || tick.ask <= 0.0 || tick.bid <= 0.0)
      return;
   // Prix auquel la position se fermerait.
   double price = direction > 0 ? tick.bid : tick.ask;

   double multiple = 0.0;
   if(!SwRMultiple(open, originalStop, direction, price, multiple))
      return;

   double point = SymbolInfoDouble(symbol, SYMBOL_POINT);
   double tickSize = SymbolInfoDouble(symbol, SYMBOL_TRADE_TICK_SIZE);
   int digits = (int)SymbolInfoInteger(symbol, SYMBOL_DIGITS);
   long stopsLevel = SymbolInfoInteger(symbol, SYMBOL_TRADE_STOPS_LEVEL);
   long freezeLevel = SymbolInfoInteger(symbol, SYMBOL_TRADE_FREEZE_LEVEL);
   if(point <= 0.0 || tickSize <= 0.0)
      return;

   //--- Sortie partielle
   if(InpPartialCloseAtR > 0.0 && !TrackedPartial[slot] && multiple >= InpPartialCloseAtR)
   {
      double minVolume = SymbolInfoDouble(symbol, SYMBOL_VOLUME_MIN);
      double stepVolume = SymbolInfoDouble(symbol, SYMBOL_VOLUME_STEP);
      double closeVolume = SwNormalizedVolume(volume * InpPartialClosePct / 100.0,
                                              minVolume, volume, stepVolume);
      double remainder = volume - closeVolume;
      if(closeVolume <= 0.0 || remainder + 0.0000001 < minVolume)
      {
         TrackedPartial[slot] = true; // volume indivisible : inutile de reessayer
         SwLogRefusal(StringFormat("position %I64u : volume %.2f non divisible en %.0f%%"
                                   " au-dessus du minimum %.2f, sortie partielle abandonnee.",
                                   ticket, volume, InpPartialClosePct, minVolume));
      }
      else if(InpTradeMode == SW_TRADE_SIMULATION)
      {
         TrackedPartial[slot] = true;
         SwLog(StringFormat("SIMULATION - fermerait %.2f de la position %I64u a %.2f R.",
                            closeVolume, ticket, multiple));
      }
      else
      {
         Trade.SetTypeFillingBySymbol(symbol);
         if(Trade.PositionClosePartial(ticket, closeVolume)
            && Trade.ResultRetcode() == TRADE_RETCODE_DONE)
         {
            TrackedPartial[slot] = true;
            SwLog(StringFormat("position %I64u : %.2f ferme a %.2f R, reste %.2f.",
                               ticket, closeVolume, multiple, remainder));
            volume = remainder;
         }
         else
            SwLogRefusal(StringFormat("sortie partielle de %I64u refusee : %u %s", ticket,
                                      Trade.ResultRetcode(), Trade.ResultRetcodeDescription()));
      }
   }

   //--- Point mort puis stop suiveur : on garde le plus avance des deux.
   double candidate = 0.0;
   if(InpBreakEvenAtR > 0.0 && multiple >= InpBreakEvenAtR)
      candidate = SwBreakEvenStop(open, direction, InpBreakEvenOffsetPts, point);
   if(InpTrailingStartR > 0.0 && multiple >= InpTrailingStartR)
   {
      double trailing = SwTrailingStop(open, originalStop, direction, price,
                                       InpTrailingDistanceR);
      if(trailing > 0.0 && (candidate <= 0.0 || direction * (trailing - candidate) > 0.0))
         candidate = trailing;
   }
   if(candidate <= 0.0)
      return;

   // Grille du symbole d'abord, decimales ensuite : NormalizeDouble seul laisse
   // un stop hors pas de cotation la ou tickSize n'est pas egal a point.
   candidate = NormalizeDouble(SwStopToTick(candidate, direction, tickSize), digits);
   // En SIMULATION le stop reel ne bouge jamais : la comparaison se fait sur le
   // stop simule, sinon le meme deplacement serait journalise a chaque tick.
   double reference = InpTradeMode == SW_TRADE_SIMULATION && TrackedSimStop[slot] > 0.0
                      ? TrackedSimStop[slot] : stop;
   if(!SwStopImproves(reference, candidate, direction, tickSize))
      return;
   if(!SwRespectsStopsLevel(price, candidate, stopsLevel, point))
      return;
   // SYMBOL_TRADE_FREEZE_LEVEL : zone dans laquelle les niveaux en place ne
   // peuvent plus etre modifies. La modification est reportee, pas abandonnee.
   if(freezeLevel > 0 && stop > 0.0 && !SwRespectsStopsLevel(price, stop, freezeLevel, point))
      return;
   if(freezeLevel > 0 && target > 0.0 && !SwRespectsStopsLevel(price, target, freezeLevel, point))
      return;

   if(InpTradeMode == SW_TRADE_SIMULATION)
   {
      TrackedSimStop[slot] = candidate;
      SwLog(StringFormat("SIMULATION - deplacerait le stop de %I64u a %s (%.2f R).",
                         ticket, DoubleToString(candidate, digits), multiple));
      return;
   }
   if(Trade.PositionModify(ticket, candidate, target)
      && Trade.ResultRetcode() == TRADE_RETCODE_DONE)
      SwLog(StringFormat("position %I64u : stop porte a %s (%.2f R).",
                         ticket, DoubleToString(candidate, digits), multiple));
   else if(!TrackedWarned[slot])
   {
      TrackedWarned[slot] = true;
      SwLogRefusal(StringFormat("deplacement du stop de %I64u refuse : %u %s", ticket,
                                Trade.ResultRetcode(), Trade.ResultRetcodeDescription()));
   }
}

void SwManagePositions()
{
   if(InpBreakEvenAtR <= 0.0 && InpTrailingStartR <= 0.0 && InpPartialCloseAtR <= 0.0)
      return;
   for(int i = PositionsTotal() - 1; i >= 0; --i)
   {
      ulong ticket = PositionGetTicket(i);
      if(ticket == 0 || !PositionSelectByTicket(ticket))
         continue;
      if(PositionGetInteger(POSITION_MAGIC) != InpMagicNumber)
         continue;
      SwManagePosition(ticket);
   }
}

//+------------------------------------------------------------------+
//| Panneau : etat du money management et, en SEMI-AUTO, les           |
//| propositions en attente de validation.                             |
//+------------------------------------------------------------------+
double CachedDailyLossPct = 0.0;
double CachedWeeklyLossPct = 0.0;
double CachedOpenRiskPct = 0.0;
int    CachedOpenPositions = 0;
int    CachedUnknownRisk = 0;
bool   CachedStateReadable = false;

void SwRefreshState()
{
   double dailyResult = 0.0, weeklyResult = 0.0;
   CachedStateReadable = SwRealizedResult(SwDayStart(), dailyResult)
                         && SwRealizedResult(SwWeekStart(), weeklyResult);
   double balance = AccountInfoDouble(ACCOUNT_BALANCE);
   CachedDailyLossPct = CachedStateReadable
                        ? SwLossPercent(dailyResult, SwPeriodStartBalance(balance, dailyResult))
                        : 0.0;
   CachedWeeklyLossPct = CachedStateReadable
                         ? SwLossPercent(weeklyResult, SwPeriodStartBalance(balance, weeklyResult))
                         : 0.0;

   int symbolPositions = 0;
   double openRisk = 0.0;
   SwPositionInventory(Symbol(), CachedOpenPositions, symbolPositions, openRisk,
                       CachedUnknownRisk);
   double base = SwRiskBaseAmount();
   CachedOpenRiskPct = base > 0.0 ? openRisk / base * 100.0 : 0.0;
   PanelDirty = true;
}

// Fond opaque du panneau. Sans lui, le panneau est bel et bien dessine mais
// illisible sur le fond BLANC par defaut de MetaTrader 5 : clrSilver y est a
// peine visible et clrWhite ne se voit pas du tout. Le fond est pose avant les
// libelles, car l'ordre de creation fixe l'ordre d'affichage : il doit rester
// dessous.
void SwPanelBackdrop(const int height)
{
   string name = "SWT_BG";
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, 6);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, 14);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, 480);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, height);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, C'28,28,34');
   ObjectSetInteger(0, name, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, name, OBJPROP_COLOR, C'70,70,82');
   ObjectSetInteger(0, name, OBJPROP_WIDTH, 1);
   ObjectSetInteger(0, name, OBJPROP_BACK, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
}

void SwPanelLabel(const string name, const string text, const int x, const int y,
                  const color textColor, const int size = 8)
{
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_COLOR, textColor);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, size);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
   ObjectSetString(0, name, OBJPROP_FONT, "Consolas");
   ObjectSetString(0, name, OBJPROP_TEXT, text);
}

void SwPanelButton(const string name, const string text, const int x, const int y,
                   const int width, const color background)
{
   if(ObjectFind(0, name) < 0)
      ObjectCreate(0, name, OBJ_BUTTON, 0, 0, 0);
   ObjectSetInteger(0, name, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, name, OBJPROP_XDISTANCE, x);
   ObjectSetInteger(0, name, OBJPROP_YDISTANCE, y);
   ObjectSetInteger(0, name, OBJPROP_XSIZE, width);
   ObjectSetInteger(0, name, OBJPROP_YSIZE, 18);
   ObjectSetInteger(0, name, OBJPROP_BGCOLOR, background);
   ObjectSetInteger(0, name, OBJPROP_COLOR, clrWhite);
   ObjectSetInteger(0, name, OBJPROP_FONTSIZE, 8);
   ObjectSetInteger(0, name, OBJPROP_STATE, false);
   ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, name, OBJPROP_HIDDEN, true);
   ObjectSetString(0, name, OBJPROP_TEXT, text);
}

void SwDrawPanel()
{
   if(!PanelDirty)
      return;
   PanelDirty = false;

   string modeText = InpTradeMode == SW_TRADE_SIMULATION ? "SIMULATION (aucun ordre)"
                     : InpTradeMode == SW_TRADE_SEMI ? "SEMI-AUTO (validation requise)"
                     : "AUTOMATIQUE";
   color modeColor = InpTradeMode == SW_TRADE_AUTO ? clrTomato
                     : InpTradeMode == SW_TRADE_SEMI ? clrGold : clrSilver;

   // Le fond est dimensionne avant d'etre dessine : cinq lignes fixes, puis
   // 42 pixels par proposition affichee.
   int activeProposals = 0;
   for(int i = 0; i < ArraySize(Proposals); ++i)
      if(Proposals[i].active)
         ++activeProposals;
   SwPanelBackdrop(90 + 42 * activeProposals);

   int y = 20;
   SwPanelLabel("SWT_L0", "SILENT WOLF TRADER - " + modeText, 10, y, modeColor, 9);
   y += 16;
   SwPanelLabel("SWT_L1", StringFormat("Sources %d  |  Risque %.2f%% de %s  |  Magic %I64d",
                                       ArraySize(Feeds), InpRiskPercent,
                                       InpRiskBase == SW_RISK_BALANCE ? "solde" : "equity",
                                       InpMagicNumber), 10, y, clrSilver);
   y += 14;
   if(CachedStateReadable)
      SwPanelLabel("SWT_L2", StringFormat("Perte jour %.2f%%/%.2f%%  semaine %.2f%%/%.2f%%",
                                          CachedDailyLossPct, InpMaxDailyLossPct,
                                          CachedWeeklyLossPct, InpMaxWeeklyLossPct),
                   10, y,
                   (InpMaxDailyLossPct > 0.0 && CachedDailyLossPct >= InpMaxDailyLossPct)
                   ? clrTomato : clrSilver);
   else
      SwPanelLabel("SWT_L2", "Perte jour/semaine : n/d (historique illisible)", 10, y, clrGold);
   y += 14;
   SwPanelLabel("SWT_L3", StringFormat("Positions %d/%d  |  Risque engage %.2f%%/%.2f%%%s",
                                       CachedOpenPositions, InpMaxOpenPositions,
                                       CachedOpenRiskPct, InpMaxTotalRiskPct,
                                       CachedUnknownRisk > 0
                                       ? StringFormat("  |  %d SANS STOP", CachedUnknownRisk) : ""),
                10, y, CachedUnknownRisk > 0 ? clrTomato : clrSilver);
   y += 14;
   SwPanelLabel("SWT_L4", LastVetoReason == "" ? "Dernier refus : aucun"
                : StringFormat("Dernier refus %s : %s",
                               TimeToString(LastVetoTime, TIME_MINUTES), LastVetoReason),
                10, y, LastVetoReason == "" ? clrSilver : clrGold);
   y += 18;

   for(int i = 0; i < ArraySize(Proposals); ++i)
   {
      string row = StringFormat("SWT_P%d", i);
      string ok = StringFormat("SWT_OK%d", i);
      string no = StringFormat("SWT_NO%d", i);
      if(!Proposals[i].active)
      {
         ObjectDelete(0, row);
         ObjectDelete(0, ok);
         ObjectDelete(0, no);
         continue;
      }
      SwPanelLabel(row, Proposals[i].preview, 10, y + 2, clrWhite);
      SwPanelButton(ok, "PRENDRE", 10, y + 18, 70, clrSeaGreen);
      SwPanelButton(no, "IGNORER", 86, y + 18, 70, clrGray);
      y += 42;
   }
   ChartRedraw();
}

//+------------------------------------------------------------------+
//| Les propositions non validees expirent comme les signaux.          |
//+------------------------------------------------------------------+
void SwExpireProposals()
{
   for(int i = 0; i < ArraySize(Proposals); ++i)
   {
      if(!Proposals[i].active)
         continue;
      if(!SwSignalTooOld(Feeds[Proposals[i].feed].timeframe, Proposals[i].barTime))
         continue;
      Proposals[i].active = false;
      PanelDirty = true;
      SwLog("proposition expiree sans validation : " + Proposals[i].preview);
   }
}

//+------------------------------------------------------------------+
//| Validation manuelle : le plan est RECONSTRUIT au prix courant.     |
//|                                                                  |
//| Le prix a bouge depuis la proposition : reutiliser le volume et le  |
//| prix affiches risquerait un ordre dont le risque n'est plus celui   |
//| annonce. Tous les controles sont donc repasses.                     |
//+------------------------------------------------------------------+
void SwAcceptProposal(const int index)
{
   if(index < 0 || index >= ArraySize(Proposals) || !Proposals[index].active)
      return;
   Proposals[index].active = false;
   PanelDirty = true;

   SwPlan plan;
   if(!SwBuildPlan(Proposals[index].feed, Proposals[index].direction,
                   Proposals[index].signalEntry, Proposals[index].signalStop,
                   Proposals[index].signalTarget, Proposals[index].barTime, plan))
   {
      SwLog("validation abandonnee, le plan n'est plus valide : " + plan.reason);
      return;
   }
   string veto = "";
   if(!SwMoneyManagerAllows(plan, veto))
   {
      LastVetoReason = veto;
      LastVetoTime = TimeCurrent();
      SwLog("validation abandonnee, money management : " + veto);
      return;
   }
   SwExecutePlan(plan);
}

//+------------------------------------------------------------------+
//| Boucle principale                                                 |
//+------------------------------------------------------------------+
void SwProcess()
{
   SwPruneTracked();
   SwManagePositions();

   if(GetTickCount64() < NextPollMs)
   {
      SwExpireProposals();
      SwDrawPanel();
      return;
   }
   NextPollMs = GetTickCount64() + (ulong)InpPollSeconds * 1000;

   for(int i = 0; i < ArraySize(Feeds); ++i)
      SwPollFeed(i);

   SwExpireProposals();
   SwRefreshState();
   SwDrawPanel();
}

void OnTick()
{
   SwProcess();
}

//+------------------------------------------------------------------+
//| Le minuteur est indispensable en multi-symboles : les ticks des    |
//| autres symboles n'appellent pas OnTick de ce graphique.            |
//+------------------------------------------------------------------+
void OnTimer()
{
   SwProcess();
}

void OnChartEvent(const int id, const long &lparam, const double &dparam,
                  const string &sparam)
{
   if(id != CHARTEVENT_OBJECT_CLICK)
      return;
   if(StringFind(sparam, "SWT_OK") == 0)
   {
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      SwAcceptProposal((int)StringToInteger(StringSubstr(sparam, 6)));
      SwDrawPanel();
      return;
   }
   if(StringFind(sparam, "SWT_NO") == 0)
   {
      ObjectSetInteger(0, sparam, OBJPROP_STATE, false);
      int index = (int)StringToInteger(StringSubstr(sparam, 6));
      if(index >= 0 && index < ArraySize(Proposals) && Proposals[index].active)
      {
         Proposals[index].active = false;
         PanelDirty = true;
         SwLog("proposition ignoree manuellement : " + Proposals[index].preview);
      }
      SwDrawPanel();
   }
}

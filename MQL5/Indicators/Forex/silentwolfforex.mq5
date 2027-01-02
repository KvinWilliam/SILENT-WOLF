#property strict
#property indicator_chart_window
#property version   "1.00"
#property indicator_buffers 5
#property indicator_plots   5

#property indicator_label1  "Bullish pin bar fusion"
#property indicator_type1   DRAW_NONE
#property indicator_color1  clrLimeGreen
#property indicator_width1  2

#property indicator_label2  "Bearish pin bar fusion"
#property indicator_type2   DRAW_NONE
#property indicator_color2  clrTomato
#property indicator_width2  2

#property indicator_type3   DRAW_NONE
#property indicator_type4   DRAW_NONE
#property indicator_type5   DRAW_NONE

// Buffers 2-4 are hidden multi-timeframe alert outputs.

enum ENUM_STOP_BUFFER_MODE
{
   STOP_BUFFER_FIXED_POINTS = 0,
   STOP_BUFFER_ATR = 1
};

enum ENUM_SW_VWAP_ANCHOR
{
   SW_VWAP_ANCHOR_AUTO    = 0, // Auto : selon l'unité de temps du graphique
   SW_VWAP_ANCHOR_DAILY   = 1, // Jour : scalping et intraday
   SW_VWAP_ANCHOR_WEEKLY  = 2, // Semaine : swing court
   SW_VWAP_ANCHOR_MONTHLY = 3, // Mois : swing
   SW_VWAP_ANCHOR_YEARLY  = 4  // Année : position, unités de temps longues
};

enum ENUM_REJECTION_REASON
{
   REJECT_NONE = 0,
   REJECT_SWING,
   REJECT_CONFIRMATION,
   REJECT_STOP,
   REJECT_GEOMETRY,
   REJECT_DATA,
   REJECT_RANGE,
   REJECT_FORCE
};

// P4 : etat d'une lecture de buffer d'indicateur.
//  OK          : valeur exploitable.
//  PENDING     : l'indicateur n'a pas fini de calculer -> relance utile.
//  UNAVAILABLE : serie calculee mais barre sans valeur (debut d'historique)
//                -> rejet du signal, sans relance ni trace repetee.
enum ENUM_INDICATOR_READ
{
   INDICATOR_READ_OK = 0,
   INDICATOR_READ_PENDING = 1,
   INDICATOR_READ_UNAVAILABLE = 2
};

input bool   InpInternalBufferOnly  = false;     // Réservé aux lecteurs internes multi-unités : laisser faux
input double InpWickBodyRatio       = 2.0;       // Pin bar : mèche dominante / corps, strictement supérieur
input double InpArrowOffsetRangeRatio = 0.10;    // Flèche : décalage en fraction de l'amplitude de la bougie
input ENUM_STOP_BUFFER_MODE InpStopBufferMode = STOP_BUFFER_FIXED_POINTS; // Tampon du stop : points fixes ou ATR
input double InpStopBufferPoints    = 1.0;       // Tampon du stop en points (mode points fixes)
input int    InpAtrPeriod            = 14;       // ATR : période, pour le tampon du stop et le filtre de taille
input double InpAtrMultiplier        = 0.10;     // Tampon du stop en fraction d'ATR (mode ATR)
input double InpRsiOversold          = 30.0;     // RSI : seuil SURVENTE du panneau, ne filtre aucun signal
input double InpRsiOverbought        = 70.0;     // RSI : seuil SURACHAT du panneau, ne filtre aucun signal
input double InpMinWickRangeRatio    = 0.0;      // Mèche dominante mini / amplitude (0 = filtre inactif)
input double InpMaxOppositeWickRatio = 1.0;      // Mèche opposée maxi / amplitude (1 = filtre inactif)
input bool   InpEnableSound          = true;     // Alertes : jouer un son
input string InpSoundFile            = "alert.wav"; // Son d'alerte : fichier .wav de <terminal>\Sounds
input bool   InpEnablePush           = true;     // Alertes : notification push, à configurer dans MT5
input bool   InpEnableAlertPopup     = true;     // Alertes : fenêtre Alert() du terminal
input bool   InpEnableEmail          = false;    // Alertes : e-mail, onglet Email du terminal
input double InpHaramiCrossMaxBodyRatio = 0.10; // Corps du doji / amplitude maximale
input double InpMarubozuBodyRatio    = 0.80;     // Marubozu : corps mini / amplitude
input double InpMarubozuWickRatio    = 0.10;     // Marubozu : mèche maxi / amplitude, chaque côté
input int    InpZigZagDepth          = 12;       // ZigZag : fenêtre de recherche des extrêmes, en bougies
input int    InpZigZagBackstep       = 0;        // ZigZag : dégroupement des extrêmes voisins (0 = publication immédiate)
input ENUM_SW_VWAP_ANCHOR InpVwapAnchor = SW_VWAP_ANCHOR_AUTO; // VWAP : ancrage de la séance
input bool   InpRejectIfStopTouched  = true;     // Invalider le signal si la confirmation touche déjà le stop
input bool   InpRequireCloseBeyondPattern = true; // Exiger une clôture au-delà de l'extrême de la figure
input double InpMinRangeAtr          = 0.0;      // Amplitude mini de la figure en ATR (0 = filtre inactif)
input int    InpMaxSignalAgeBars     = 10;       // Âge maxi du signal, en bougies ; 0 = pas d'expiration
input int    InpMaxSignalAgeBarsM5   = 12;       // Âge maxi en M5 ; 0 = pas d'expiration
input int    InpMaxSignalAgeBarsM15  = 8;        // Âge maxi en M15 ; 0 = pas d'expiration
input int    InpMaxSignalAgeBarsM30  = 6;        // Âge maxi en M30 ; 0 = pas d'expiration
input int    InpMaxSignalAgeBarsH1   = 6;        // Âge maxi en H1 ; 0 = pas d'expiration
input bool   InpIncludeSpreadInRisk  = false;    // Inclure le spread de la bougie dans le risque (achat seul)
input bool   InpShowTable            = true;     // Afficher le panneau de confirmations
// A1 : inside bar activée par défaut avec validation de la pin fusionnée.
// Définition retenue (convention courante, PAS une norme) : range de la
// bougie inside entièrement contenu dans celui de la mère. La couleur des
// bougies est sans importance. Ce n'est PAS un Harami (corps + couleurs).
input double InpInsideBarMaxRatio       = 1.0;   // Inside bar : amplitude inside / amplitude mère maximum
input bool   InpAutoCompactTable        = true;  // Adapter le nombre de lignes à la hauteur du graphique
input string InpAlertTimeframes         = "ALL"; // Unités alertées : ALL, ou liste séparée par des virgules
input bool   InpInternalVisualAlerts    = false; // Réservé aux instances internes d'alerte
input int    InpElderEmaPeriod          = 13;    // Elder Ray : période de l'EMA des clôtures
input group "Force Index (Elder)"
input int InpForceIndexShortPeriod = 2;  // EMA court terme, Force Index sur volume tick
input int InpForceIndexTrendPeriod = 13; // EMA intermédiaire, Force Index sur volume tick
input datetime InpInternalReplayFrom = 0; // Réservé aux lecteurs internes
input group "Journalisation des signaux"
// PLACÉ APRÈS InpInternalReplayFrom, dernier paramètre transmis aux lecteurs
// internes. L'ordre de déclaration des `input` est un CONTRAT POSITIONNEL avec
// MultiAlertParameters : IndicatorCreate les passe par rang, pas par nom.
// Inséré plus haut, ce paramètre décalait les quatre suivants et les 21
// lecteurs recevaient chacun la valeur du paramètre voisin. Ici, il n'est pas
// transmis du tout et garde sa valeur par défaut chez les lecteurs : ils ne
// journalisent jamais, ce que InpInternalBufferOnly garantit déjà par ailleurs.
//
// Par défaut INACTIF : un indicateur ne doit pas écrire de fichier sans qu'on
// le lui demande. Activer pour mesurer si les écarts séparent les signaux
// gagnants des perdants.
input bool   InpJournalSignals          = false; // Journaliser chaque signal et son issue (CSV dans MQL5\Files)
input group "Lecture de la fragilité"
// PLACÉ APRÈS InpInternalReplayFrom, comme InpJournalSignals : l'ordre de
// déclaration des `input` est un CONTRAT POSITIONNEL avec MultiAlertParameters.
//
// DEUX BORNES D'UNE ÉCHELLE DE LECTURE, PAS DES SEUILS MESURÉS. Aucune donnée
// disponible ici ne relie une marge à un taux de réussite : ces valeurs ne
// disent pas « au-dessus de 0,10 ATR le signal gagne plus souvent », elles
// découpent seulement l'axe en trois classes lisibles. Les valeurs par défaut
// sont une CONVENTION, choisie pour que les trois classes soient effectivement
// peuplées : les pentes d'EMA dominent la marge minimale et se comptent en
// centièmes d'ATR, si bien qu'un découpage à 0,25 / 1,00 ATR classerait
// presque tout en fragilité élevée et ne distinguerait rien.
//
// POUR LES REMPLACER PAR DES SEUILS MESURÉS : activer InpJournalSignals, qui
// écrit `fragilite_atr` à côté de l'issue de chaque signal, puis comparer le
// taux de réussite des signaux au-dessus et en dessous d'une borne candidate
// au seuil de rentabilité de 33,33 % (TP = 2R). Tant que ce travail n'est pas
// fait, la classe reste un repère de lecture.
input double InpFragilityHighAtr        = 0.02; // Fragilite ELEVEE en dessous de (ATR)
input double InpFragilityLowAtr         = 0.10; // Fragilite FAIBLE a partir de (ATR)
input group "Sessions de marché"
input int   BrokerGMTOffset = 2;    // Décalage GMT du serveur broker (heures, ex: 2 hiver / 3 été)
input int   DaysToShow      = 5;    // Nombre de jours affichés
input bool  FillRectangles  = true; // Remplir les rectangles
input bool  ShowLabels      = true; // Afficher le nom de la session
input bool  ShowAsia        = true; // Session Asie : afficher le rectangle
input int   AsiaStart       = 0;    // Asie : heure GMT de début (0 à 24)
input int   AsiaEnd         = 9;    // Asie : heure GMT de fin (0 à 24)
input color AsiaColor       = clrDodgerBlue; // Asie : couleur du rectangle
input bool  ShowFrankfurt   = true; // Session Francfort : afficher le rectangle
input int   FrankfurtStart  = 7;    // Francfort : heure GMT de début (0 à 24)
input int   FrankfurtEnd    = 16;   // Francfort : heure GMT de fin (0 à 24)
input color FrankfurtColor  = clrGold; // Francfort : couleur du rectangle
input bool  ShowLondon      = true; // Session Londres : afficher le rectangle
input int   LondonStart     = 8;    // Londres : heure GMT de début (0 à 24)
input int   LondonEnd       = 17;   // Londres : heure GMT de fin (0 à 24)
input color LondonColor     = clrLimeGreen; // Londres : couleur du rectangle
input bool  ShowNewYork     = true; // Session New York : afficher le rectangle
input int   NewYorkStart    = 13;   // New York : heure GMT de début (0 à 24)
input int   NewYorkEnd      = 22;   // New York : heure GMT de fin (0 à 24)
input color NewYorkColor    = clrTomato; // New York : couleur du rectangle
const string SessionObjectPrefix = "TS_";

double BullishBuffer[];
double BearishBuffer[];
double SignalReadyBuffer[];
double ForceExitBuffer[];
double ForceExitReadyBuffer[];
int StructuralDirection[];
int StructuralExtremeIndex[];
#include "../../Include/SilentWolf/SilentWolfLegacyCleanup.mqh"
int StructuralCachedRates = 0;
datetime StructuralCachedBarTime = 0;
double StructuralCachedPoint = 0.0;
int AtrHandle = INVALID_HANDLE;
datetime LastBarTime = 0;
bool SignalsDirty = true;
bool PositionStateInitialized = false;
int ActiveSignalDirection = 0;
datetime ActiveSignalTime = 0;
datetime LatestSignalTime = 0;
string LatestSignalStatus = "--";
// Prix auquel l'issue du DERNIER signal s'est jouée, EMPTY_VALUE tant
// qu'elle n'est pas jouée ou qu'elle n'est pas déterminable.
double LatestSignalExitPrice = EMPTY_VALUE;
double LatestEntry1Price = 0.0;
double LatestEntry1Risk = EMPTY_VALUE;
double LatestTakeProfitAmount = EMPTY_VALUE;
int LatestSignalDirection = 0;
string LatestSignalName = "";
int LatestPatternLength = 0;
// Decalage de la FIGURE par rapport a la bougie du signal, en bougies.
// Forme 1 (pin bar et fusions) : 1, la figure precede sa bougie de
// confirmation. Forme 2 (marubozu) : 0, la figure EST la bougie du signal.
// Un decalage et non un indice absolu : les indices de serie glissent a chaque
// nouvelle bougie, alors que ce decalage, comme LatestPatternLength, ne change
// pas. Il est la seule chose qui dise a UpdatePatternArrow ou se trouve la
// figure ; la deduire valait a la forme 2 une fleche sur la bougie d'avant.
int LatestPatternOffset = 1;
double LatestStopPrice = EMPTY_VALUE;      // C12
bool PendingNewBarAlert = false;           // C8
bool IndicatorDataPending = false;         // C10
bool ContextDataPending = false;
int HistoricalSignalGapIndex = 0;
ulong SignalReadFailureSerial = 0;
ulong NextDataRetryMs = 0;
datetime LastDataWarningTime = 0;          // C10
datetime LastContextWarningTime = 0;
datetime LastSoundWarningTime = 0;         // C9
datetime LastEntryAlertBarTime = 0;        // P3 : dernière barre alertée en ENTRÉE
datetime LastExitProcessedBarTime = 0;     // Dernière barre de sortie traitée
datetime ReplayPreviousSignalTime = 0;
int ReplayPreviousSignalDirection = 0;
bool ReplayPreviousSignalKnown = true;
// C-R1 : barre de confirmation pour laquelle l'alerte d'ENTRÉE est armée.
// Armée uniquement à l'ouverture d'une barre ; consommée dès qu'une passe
// complète s'achève avec des données exploitables (alerte émise, ou
// désarmement définitif si aucun signal). Persiste tant que des données
// manquent : la relance au tick suivant peut encore émettre l'alerte
// (rattrapage).
datetime EntryAlertArmedBarTime = 0;       // C-R1

// C12: field indexes determine panel rows and colorization.
const int FieldCount     = 17;
double LatestTakeProfit1 = EMPTY_VALUE;
ENUM_REJECTION_REASON CandidateRejection = REJECT_NONE;
bool CandidatePatternFound = false;
int RejectedByReason[8];
int FoundPatternCount = 0;
int AcceptedSignalCount = 0;
int UnclassifiedRejectionCount = 0;

string TableCellPrefix = "PatternFusionPinBarCellV2";
string TablePanelName = "PatternFusionPinBarFloatingPanel";
string TableHandleName = "PatternFusionPinBarFloatingHandle";
string TableTitleName = "PatternFusionPinBarFloatingTitle";
string TableRenderCacheKey = "";
bool TableRenderCacheValid = false;
bool TableObjectsPresent = false;
// P6 : le panneau n'a qu'UNE section (TableSectionCount vaut 1). Le nettoyage
// de la section 1 ne sert qu'à effacer les cellules d'une version antérieure
// qui en affichait deux. Il tournait à CHAQUE rendu : 88 ObjectDelete pour
// des objets qui n'existent pas, donc autant de codes d'erreur laissés
// derrière, qu'un Print sans rapport pouvait ensuite rapporter comme siens.
// Une fois par chargement suffit : rien ne recrée ces cellules.
bool TableLegacySectionsCleared = false;
int TableX = 0;
int TableY = 12;
bool TablePositionCustomized = false;
string TablePositionKey(const string axis)
{
   return "PBF.table." + IntegerToString(ChartID()) + "." + axis;
}

uint SwIdentityHash(const string value)
{
   uint hash = 2166136261;
   for(int i = 0; i < StringLen(value); ++i)
      hash = (hash ^ (uint)StringGetCharacter(value, i)) * 16777619;
   return hash;
}

int EffectiveMaxSignalAgeBars()
{
   if(_Period == PERIOD_M5)  return InpMaxSignalAgeBarsM5;
   if(_Period == PERIOD_M15) return InpMaxSignalAgeBarsM15;
   if(_Period == PERIOD_M30) return InpMaxSignalAgeBarsM30;
   if(_Period == PERIOD_H1)  return InpMaxSignalAgeBarsH1;
   return InpMaxSignalAgeBars;
}

// B2/B3 : métriques du panneau. Largeurs mesurées dans OnInit via TextGetSize
// sur les textes les plus longs ; valeurs ci-dessous = replis prudents si la
// mesure échoue (largeurs de repli, hauteur texte Arial Black 8 ~11 px).
string TableFontName = "Arial Black";
const int TableFontSizePoints = 7;
const int TableTextPaddingX = 6;      // B3 : padding horizontal
const int TableBottomMargin = 8;      // B3 : marge basse sous la dernière ligne
const int TableSectionGap = 8;        // B3 : espace vertical entre sections
const int TableTitleBarHeight = 28;   // B3 : bandeau de titre du panneau
int TableTextHeight = 12;             // B2 : hauteur de texte mesurée (repli 12)
int TableHeaderRowHeight = 20;        // B3 : dérivée de TableTextHeight
int TableRowHeight = 18;              // B3 : dérivée de TableTextHeight
int TableLabelColumnWidth = 96;       // B2 : largeur mesurée (repli 96)
int TableValueColumnWidth = 140;      // B2 : largeur mesurée (repli 140)

// Panneau de MARCHÉ : objets, cache de rendu et nombre de rubriques. Préfixe
// distinct de celui des signaux, afin que les deux jeux d'objets ne se
// marchent jamais dessus au nettoyage.
const int MarketFieldCount = 8;
string MarketTableCellPrefix = "SilentWolfMarketCellV1_";
string MarketTablePanelName  = "SilentWolfMarketPanel";
string MarketTableHandleName = "SilentWolfMarketHandle";
string MarketTableTitleName  = "SilentWolfMarketTitle";
string MarketTableRenderCacheKey = "";
bool MarketTableRenderCacheValid = false;
bool MarketTableObjectsPresent = false;
// Ordre relatif des trois EMA sur la dernière bougie close. SwCurrentTrend n'en
// donne que les PENTES ; le stade de marché exige aussi l'ordre, et c'est lui
// qui sépare une tendance établie d'un simple rebond dans un range.
string SwEmaOrder = "n/d";
// Écarts normalisés en ATR, relus une fois par bougie close. Ils quantifient ce
// que les rubriques qualitatives ne disent que par oui ou non : de combien les
// deux filtres obligatoires sont franchis, et où le prix se trouve par rapport
// à sa moyenne courte.
string SwEmaBeamText = "n/d";
string SwExtensionText = "n/d";
string SwVwapGapText = "n/d";
datetime SwMarketGapsBar = 0;
bool SwMarketGapsReady = false;

// C10 : signale une donnée d'indicateur indisponible. Trace limitée à une fois
// par minute pour ne pas inonder le journal à chaque tick.
void ReportDataIssue(const string context)
{
   ++SignalReadFailureSerial;
   IndicatorDataPending = true;
   datetime now = TimeCurrent();
   if(LastDataWarningTime == 0 || now - LastDataWarningTime >= 60)
   {
      LastDataWarningTime = now;
      Print("Données indicateur indisponibles (", context, "). Erreur: ",
            GetLastError(), ". Nouvelle tentative différée au prochain tick.");
   }
}

void ReportContextIssue(const string context)
{
   ContextDataPending = true;
   datetime now = TimeCurrent();
   if(LastContextWarningTime == 0 || now - LastContextWarningTime >= 60)
   {
      LastContextWarningTime = now;
      Print("Données de contexte indisponibles (", context, "). Erreur: ",
            GetLastError(), ". Nouvelle tentative différée au prochain tick.");
   }
}

void ReportSignalReadFailure(const string context, const int confirmationIndex)
{
   if(confirmationIndex > 1)
   {
      ++SignalReadFailureSerial;
      if(HistoricalSignalGapIndex == 0 || confirmationIndex < HistoricalSignalGapIndex)
         HistoricalSignalGapIndex = confirmationIndex;
      return;
   }
   ReportDataIssue(context);
}

bool IndicatorRetryDue()
{
   return (IndicatorDataPending || ContextDataPending)
          && GetTickCount64() >= NextDataRetryMs;
}

// SilentWolf: contexte informatif sur le TF du graphique.
int SwRsi7[1] = {INVALID_HANDLE};
int SwRsi14[1] = {INVALID_HANDLE};
int SwEma[3] = {INVALID_HANDLE, INVALID_HANDLE, INVALID_HANDLE};
int SwElderEma = INVALID_HANDLE;
int SwForceIndex[2] = {INVALID_HANDLE, INVALID_HANDLE};
#include "../../Include/SilentWolf/SilentWolfElderRay.mqh"
datetime SwNextHandleRetry = 0;
datetime SwForceIndexSignalTime = 0;
int SwForceIndexPatternLength = 0;
int SwForceIndexSignalDirection = 0;
string SwForceIndexSignalName = "", SwForceIndexCached = "";
string SwLatestRsi;
string SwLatestDivergence = "n/d";
string SwLatestDiv7 = "AUCUN";
// Marge la plus serrée du signal, en ATR. Figée à l'instant du signal.
string SwLatestFragility = "n/d";
// La MARGE brute, que l'interprétation relit : la classe affichée dépend de
// bornes réglables, et le verdict doit suivre leur réglage sans attendre un
// nouveau signal. EMPTY_VALUE = indisponible.
double SwLatestFragilityMargin = EMPTY_VALUE;
string SwLatestDiv14 = "AUCUN";
string SwCurrentTrend = "n/d";

string SwTimeframeName()
{
   string name = EnumToString((ENUM_TIMEFRAMES)_Period);
   StringReplace(name, "PERIOD_", "");
   return name;
}

void SwReleaseHandles()
{
   for(int i = 0; i < 2; ++i)
   {
      if(SwForceIndex[i] != INVALID_HANDLE) IndicatorRelease(SwForceIndex[i]);
      SwForceIndex[i] = INVALID_HANDLE;
   }
   if(SwElderEma != INVALID_HANDLE) IndicatorRelease(SwElderEma);
   SwElderEma = INVALID_HANDLE;
   if(SwRsi7[0] != INVALID_HANDLE) IndicatorRelease(SwRsi7[0]);
   if(SwRsi14[0] != INVALID_HANDLE) IndicatorRelease(SwRsi14[0]);
   SwRsi7[0] = INVALID_HANDLE;
   SwRsi14[0] = INVALID_HANDLE;
   for(int i = 0; i < 3; ++i)
   {
      if(SwEma[i] != INVALID_HANDLE) IndicatorRelease(SwEma[i]);
      SwEma[i] = INVALID_HANDLE;
   }
}

bool SwInitHandles()
{
   int forcePeriods[2] = {InpForceIndexShortPeriod, InpForceIndexTrendPeriod};
   for(int i = 0; i < 2; ++i)
      if(SwForceIndex[i] == INVALID_HANDLE && forcePeriods[i] >= 1 && forcePeriods[i] <= 1000)
         SwForceIndex[i] = iForce(_Symbol, _Period, forcePeriods[i], MODE_EMA, VOLUME_TICK);
   if(SwForceIndex[0] == INVALID_HANDLE || SwForceIndex[1] == INVALID_HANDLE)
      Print("SilentWolf : Force Index indisponible : ", GetLastError());
   if(SwElderEma == INVALID_HANDLE && InpElderEmaPeriod >= 1 && InpElderEmaPeriod <= 10000)
      SwElderEma = iMA(_Symbol, _Period, InpElderEmaPeriod, 0, MODE_EMA, PRICE_CLOSE);
   if(SwElderEma == INVALID_HANDLE)
      Print("SilentWolf : EMA Elder Ray indisponible : ", GetLastError());
   if(SwRsi7[0] == INVALID_HANDLE)
      SwRsi7[0] = iRSI(_Symbol, _Period, 7, PRICE_CLOSE);
   if(SwRsi14[0] == INVALID_HANDLE)
      SwRsi14[0] = iRSI(_Symbol, _Period, 14, PRICE_CLOSE);
   if(SwRsi7[0] == INVALID_HANDLE || SwRsi14[0] == INVALID_HANDLE)
      Print("SilentWolf : RSI indisponible sur ", SwTimeframeName(),
            ", erreur ", GetLastError());
   for(int i = 0; i < 3; ++i)
   {
      int period = i == 0 ? 50 : i == 1 ? 100 : 200;
      if(SwEma[i] == INVALID_HANDLE)
         SwEma[i] = iMA(_Symbol, _Period, period, 0, MODE_EMA, PRICE_CLOSE);
      if(SwEma[i] == INVALID_HANDLE)
         Print("SilentWolf : EMA ", period, " indisponible, erreur ", GetLastError());
   }
   SwNextHandleRetry = TimeLocal() + 5;
   return true;
}

bool SwRead(const int handle, const int shift, double &value)
{
   value = EMPTY_VALUE;
   if(handle == INVALID_HANDLE || shift < 0 || BarsCalculated(handle) <= shift)
      return false;
   double data[1];
   if(CopyBuffer(handle, 0, shift, 1, data) != 1
      || data[0] == EMPTY_VALUE || !MathIsValidNumber(data[0]))
      return false;
   value = data[0];
   return true;
}

// Lit deux valeurs consecutives d'un buffer en UN seul appel, la plus recente
// a l'index shift. Remplace deux SwRead, soit deux CopyBuffer et deux
// BarsCalculated. SwEmaAlignment en faisait six, l'Elder Ray deux, a chaque
// candidat ; la convergence est evaluee une fois par candidat, deux fois pour
// un marubozu.
//
// Indexation : ArraySetAsSeries(dest, true) avant CopyBuffer rend dest[i] egal
// a la valeur du decalage shift + i, le meme idiome que CopyRates ailleurs
// dans ce fichier. Source : bibliotheque standard MetaQuotes, ou
// CDoubleBuffer appelle ArraySetAsSeries(m_data, true) dans son constructeur
// (MQL5/Include/Indicators/Series.mqh) tandis que CIndicatorBuffer::Refresh y
// recopie m_size valeurs d'un coup et que RefreshCurrent place la valeur la
// plus recente en m_data[0] (MQL5/Include/Indicators/Indicator.mqh). Lu sur
// deux miroirs GitHub independants de cette bibliotheque, versions 2012 et
// 2000-2023, mql5.com etant inaccessible depuis cet environnement : source
// secondaire, mais c'est le code du fournisseur lui-meme.
bool SwRead2(const int handle, const int shift, double &current, double &previous)
{
   current = EMPTY_VALUE;
   previous = EMPTY_VALUE;
   if(handle == INVALID_HANDLE || shift < 0)
      return false;
   double data[];
   ArraySetAsSeries(data, true);
   // SwRead, lui, refuse d'avance un décalage au-dela de BarsCalculated. Ici la
   // garde utile est différente : BarsCalculated vaut rates_total dès qu'une
   // moyenne mobile est calculée, bougies de chauffe comprises, et ne les
   // distingue donc pas. Ce qui les distingue est la VALEUR : un tampon non
   // calcule se lit 0.0, et SwEmaAlignment comme SwElderDirection s'en
   // remettaient jusqu'ici à ce que 0.0 produise « non aligné » - une pente
   // nulle - et à ce que SwElderDirection refuse ema <= 0. Un garde-fou
   // indirect, qui tombait dès qu'un de ces tests changeait. Les deux seuls
   // appelants lisent des moyennes mobiles de PRIX, strictement positives :
   // une valeur non positive y est une donnée absente, pas une mesure.
   if(CopyBuffer(handle, 0, shift, 2, data) != 2
      || data[0] == EMPTY_VALUE || data[1] == EMPTY_VALUE
      || !MathIsValidNumber(data[0]) || !MathIsValidNumber(data[1])
      || data[0] <= 0.0 || data[1] <= 0.0)
      return false;
   current = data[0];
   previous = data[1];
   return true;
}

bool SwForceExitSignal(const int oldDirection, const double oldShort,
                       const double oldTrend, const int newDirection,
                       const double newShort)
{
   return oldDirection != 0 && newDirection == -oldDirection
          && oldShort * oldDirection > 0.0 && oldTrend * oldDirection > 0.0
          && newShort * newDirection > 0.0;
}

bool SwPrepareForceExitHandles()
{
   int periods[2] = {InpForceIndexShortPeriod, InpForceIndexTrendPeriod};
   for(int i = 0; i < 2; ++i)
      if(SwForceIndex[i] == INVALID_HANDLE && periods[i] >= 1 && periods[i] <= 1000)
         SwForceIndex[i] = iForce(_Symbol, _Period, periods[i], MODE_EMA, VOLUME_TICK);
   return SwForceIndex[0] != INVALID_HANDLE && SwForceIndex[1] != INVALID_HANDLE;
}

void SwPublishReplayBar(const int index, const datetime barTime, const int direction,
                        const bool signalReady, datetime &previousTime,
                        int &previousDirection, bool &previousKnown)
{
   bool exitReady = signalReady;
   double exitValue = EMPTY_VALUE;
   if(!signalReady)
      previousKnown = false;
   else if(direction != 0)
   {
      if(!previousKnown)
         exitReady = false;
      else if(previousTime > 0 && previousDirection == -direction)
      {
         int previousShift = iBarShift(_Symbol, _Period, previousTime, true);
         double oldShort, oldTrend, newShort;
         exitReady = previousShift > index && SwPrepareForceExitHandles()
                     && SwRead(SwForceIndex[0], previousShift, oldShort)
                     && SwRead(SwForceIndex[1], previousShift, oldTrend)
                     && SwRead(SwForceIndex[0], index, newShort);
         if(exitReady && SwForceExitSignal(previousDirection, oldShort, oldTrend,
                                          direction, newShort))
            exitValue = (double)previousDirection;
      }
      previousTime = barTime;
      previousDirection = direction;
      previousKnown = true;
   }
   if(barTime < InpInternalReplayFrom)
      return;
   BullishBuffer[index] = signalReady && direction > 0 ? 1.0 : EMPTY_VALUE;
   BearishBuffer[index] = signalReady && direction < 0 ? 1.0 : EMPTY_VALUE;
   SignalReadyBuffer[index] = signalReady ? 1.0 : 0.0;
   ForceExitBuffer[index] = exitValue;
   ForceExitReadyBuffer[index] = exitReady ? 1.0 : 0.0;
   if(!signalReady || !exitReady)
      ReportContextIssue("rejeu des alertes");
}

datetime SwElderPowerSignalTime = 0;
int SwElderPowerSignalDirection = 0, SwElderPowerPatternLength = 0;
string SwElderPowerSignalName = "", SwElderPowerCached = "";

// Ancrage du VWAP de séance. L'indicateur ne connaît pas le style du trader ;
// il le déduit de l'unité de temps du graphique, seul indice observable.
// AUTO applique :
//   M1 à H1        scalping et intraday -> jour    (24 à 1440 bougies cumulées)
//   H2 et H3       swing court          -> semaine (40 à 60 bougies)
//   H4 à D1        swing                -> mois    (22 à 132 bougies)
//   W1 et au-delà  position             -> année   (12 à 52 bougies)
// Les seuils ne sont pas arbitraires : ils maintiennent partout un cumul
// exploitable. Avec un ancrage journalier, H6 ne cumulerait que 4 bougies, H8
// trois et H12 deux ; avec un ancrage mensuel, W1 n'en cumulerait que 4 et MN1
// une seule. Le VWAP y vaudrait presque le prix typique de la bougie courante
// et ne filtrerait plus rien. Les quatre valeurs manuelles forcent l'ancrage
// quelle que soit l'unité de temps.
int SwVwapAnchorMode()
{
   if(InpVwapAnchor != SW_VWAP_ANCHOR_AUTO)
      return (int)InpVwapAnchor;
   int seconds = PeriodSeconds(_Period);
   // PeriodSeconds renvoie 0 sur une période inconnue ; l'ancrage journalier
   // sert alors de repli, c'est le comportement historique de l'indicateur.
   if(seconds <= 3600) return SW_VWAP_ANCHOR_DAILY;
   if(seconds <= 10800) return SW_VWAP_ANCHOR_WEEKLY;
   if(seconds <= 86400) return SW_VWAP_ANCHOR_MONTHLY;
   return SW_VWAP_ANCHOR_YEARLY;
}

// Identifiant de la séance qui ancre le VWAP : il change exactement au début
// de chaque séance. Renvoie -1 lorsque l'horodatage ne peut pas être converti ;
// un identifiant réel est toujours positif, les horodatages nuls ou négatifs
// étant refusés en amont.
long SwVwapAnchorKey(const datetime barTime, const int mode)
{
   long day = (long)barTime / 86400;
   if(mode == SW_VWAP_ANCHOR_DAILY) return day;
   // Le 1er janvier 1970 était un jeudi : décaler de 4 jours place le début de
   // semaine sur le dimanche plutôt que sur le jeudi de l'époque Unix.
   if(mode == SW_VWAP_ANCHOR_WEEKLY) return (day + 4) / 7;
   MqlDateTime parts;
   if(!TimeToStruct(barTime, parts)) return -1;
   if(mode == SW_VWAP_ANCHOR_YEARLY) return (long)parts.year;
   return (long)parts.year * 12 + parts.mon;
}

string SwVwapAnchorText()
{
   int mode = SwVwapAnchorMode();
   string name = mode == SW_VWAP_ANCHOR_WEEKLY ? "semaine"
                 : (mode == SW_VWAP_ANCHOR_MONTHLY ? "mois"
                    : (mode == SW_VWAP_ANCHOR_YEARLY ? "année" : "jour"));
   return InpVwapAnchor == SW_VWAP_ANCHOR_AUTO ? name + " (auto)" : name;
}

string SwElderPowerText()
{
   if(LatestSignalTime <= 0)
   {
      SwElderPowerSignalTime = 0;
      return "AUCUN";
   }
   if(SwElderPowerSignalTime == LatestSignalTime
      && SwElderPowerSignalDirection == LatestSignalDirection
      && SwElderPowerPatternLength == LatestPatternLength
      && SwElderPowerSignalName == LatestSignalName)
      return SwElderPowerCached;
   int shift = iBarShift(_Symbol, _Period, LatestSignalTime, true);
   if(shift < 1)
      return "n/d";
   double ema, previousEma, high[2], low[2];
   if(!SwRead(SwElderEma, shift, ema) || !SwRead(SwElderEma, shift + 1, previousEma)
      || CopyHigh(_Symbol, _Period, shift, 2, high) != 2
      || CopyLow(_Symbol, _Period, shift, 2, low) != 2
      || !MathIsValidNumber(high[0]) || !MathIsValidNumber(high[1])
      || !MathIsValidNumber(low[0]) || !MathIsValidNumber(low[1])
      || high[0] == EMPTY_VALUE || high[1] == EMPTY_VALUE
      || low[0] <= 0.0 || low[1] <= 0.0
      || high[0] < low[0] || high[1] < low[1]
      || ema <= 0.0 || previousEma <= 0.0
      || iTime(_Symbol, _Period, shift) != LatestSignalTime)
      return "n/d";
   int direction = SwElderDirection(ema, previousEma, high[1], high[0], low[1], low[0]);
   SwElderPowerSignalTime = LatestSignalTime;
   SwElderPowerSignalDirection = LatestSignalDirection;
   SwElderPowerPatternLength = LatestPatternLength;
   SwElderPowerSignalName = LatestSignalName;
   SwElderPowerCached = direction > 0 ? "HAUSSIER"
                         : direction < 0 ? "BAISSIER" : "INDECIS";
   return SwElderPowerCached;
}

string SwForceIndexText()
{
   if(LatestSignalTime <= 0)
   {
      SwForceIndexSignalTime = 0;
      SwForceIndexSignalDirection = 0;
      return "AUCUN";
   }
   if(SwForceIndexSignalTime == LatestSignalTime
      && SwForceIndexPatternLength == LatestPatternLength
      && SwForceIndexSignalDirection == LatestSignalDirection
      && SwForceIndexSignalName == LatestSignalName)
      return SwForceIndexCached;
   int shift = iBarShift(_Symbol, _Period, LatestSignalTime, true);
   if(shift < 1)
      return "n/d";
   double shortForce, trendForce;
   if(!SwRead(SwForceIndex[0], shift, shortForce)
      || !SwRead(SwForceIndex[1], shift, trendForce)
      || iTime(_Symbol, _Period, shift) != LatestSignalTime)
      return "n/d";
   string shortDirection = shortForce > 0.0 ? "HAUSSIER"
                           : shortForce < 0.0 ? "BAISSIER" : "INDECIS";
   string trendDirection = trendForce > 0.0 ? "HAUSSIER"
                           : trendForce < 0.0 ? "BAISSIER" : "INDECIS";
   SwForceIndexSignalTime = LatestSignalTime;
   SwForceIndexPatternLength = LatestPatternLength;
   SwForceIndexSignalDirection = LatestSignalDirection;
   SwForceIndexSignalName = LatestSignalName;
   SwForceIndexCached = StringFormat("%d: %s | %d: %s",
                                     InpForceIndexShortPeriod, shortDirection,
                                     InpForceIndexTrendPeriod, trendDirection);
   return SwForceIndexCached;
}

string SwForceIndexTradePlanTooltip()
{
   if(LatestSignalTime <= 0)
      return "Aucun signal confirmé : aucun plan indicatif.";
   return "PLAN INDICATIF — aucune exécution d'ordre. SENS: "
          + (LatestSignalDirection > 0 ? "ACHAT" : "VENTE")
          + " | FI à la confirmation : " + SwForceIndexText()
          + " | Entrée de référence (clôture de la bougie de confirmation) : "
          + PriceText(LatestEntry1Price)
          + " | SL initial : " + PriceText(LatestStopPrice)
          + " | TP indicatif à 2R : " + TakeProfitText()
          + " | MONTANT TP MIN : estimation au volume minimum, hors commission et swap."
          + " | VWAP ancré sur : " + SwVwapAnchorText()
          + " | Les FI utilisent le volume de ticks.";
}

int SwLastClosedShift(const ENUM_TIMEFRAMES tf, const datetime at)
{
   int shift = iBarShift(_Symbol, tf, at, false);
   if(shift < 0) return -1;
   datetime barStart = iTime(_Symbol, tf, shift);
   int seconds = PeriodSeconds(tf);
   if(barStart <= 0 || seconds <= 0) return -1;
   datetime barEnd = barStart + seconds;
   if(tf == PERIOD_MN1)
   {
      MqlDateTime month;
      if(!TimeToStruct(barStart, month)) return -1;
      month.day = 1;
      month.mon++;
      if(month.mon > 12)
      {
         month.mon = 1;
         month.year++;
      }
      barEnd = StructToTime(month);
   }
   // Sans bougie suivante, la cloture D1/W1 peut varier avec l'heure du broker.
   if((tf == PERIOD_D1 || tf == PERIOD_W1) && barEnd <= at)
      return -1;
   if(barEnd > at) ++shift;
   return shift;
}

string SwRsiAt(const datetime at, double &rsi7, double &rsi14)
{
   rsi7 = EMPTY_VALUE;
   rsi14 = EMPTY_VALUE;
   int shift = SwLastClosedShift((ENUM_TIMEFRAMES)_Period, at);
   if(shift < 0 || Bars(_Symbol, _Period) <= shift + 14)
      return "n/d";
   bool fastReady = SwRead(SwRsi7[0], shift, rsi7);
   bool slowReady = SwRead(SwRsi14[0], shift, rsi14);
   if(!fastReady || !slowReady)
   {
      if(shift <= 1) ReportContextIssue("RSI de confirmation");
      return "n/d";
   }
   string state = "RANGE";
   if(rsi7 <= InpRsiOversold && rsi14 <= InpRsiOversold) state = "SURVENTE";
   else if(rsi7 >= InpRsiOverbought && rsi14 >= InpRsiOverbought) state = "SURACHAT";
   return StringFormat("%s (%.1f / %.1f)", state, rsi7, rsi14);
}

// Pivot de divergence lu directement dans les series de prix, en indexation
// SERIE : `shift` croit vers le passe, donc shift - offset designe la bougie
// plus RECENTE et shift + offset la plus ancienne. La divergence n'a jamais lu
// autre chose que les hauts et les bas ; le MqlRates[] qu'elle recevait
// imposait un CopyRates de 104 structures de 60 octets, meme aux appelants qui
// tenaient deja les series d'OnCalculate.
bool SwDivergencePivot(const double &high[], const double &low[],
                       const int shift, const bool isHigh)
{
   for(int offset = 1; offset <= 2; ++offset)
   {
      if(isHigh && (high[shift] <= high[shift - offset]
                    || high[shift] <= high[shift + offset]))
         return false;
      if(!isHigh && (low[shift] >= low[shift - offset]
                     || low[shift] >= low[shift + offset]))
         return false;
   }
   return true;
}

// Lit une valeur du bloc RSI deja copie, avec les memes refus que SwRead :
// hors bornes, EMPTY_VALUE ou non numerique.
bool SwRsiAt(const double &rsi[], const int index, double &value)
{
   value = EMPTY_VALUE;
   if(index < 0 || index >= ArraySize(rsi)
      || rsi[index] == EMPTY_VALUE || !MathIsValidNumber(rsi[index]))
      return false;
   value = rsi[index];
   return true;
}

// priceOffset est l'indice, dans high[] et low[], de la bougie de reference ;
// rsiShift est le decalage de cette meme bougie sur le graphique, pour la
// lecture du buffer RSI. Les deux coincident quand les series sont celles du
// graphique (calcul des signaux, alerte EMA) et priceOffset vaut zero quand le
// bloc de prix commence a la bougie de reference (rubrique du panneau).
string SwDivergenceFor(const int handle, const double &high[], const double &low[],
                       const int priceOffset, const int rsiShift, const int count)
{
   // Bornes d'abord : la boucle ci-dessous lit jusqu'a priceOffset + count - 1,
   // et un handle mort rend toute la recherche inutile. Ce controle de handle
   // se faisait auparavant APRES le balayage, pour le meme resultat.
   if(handle == INVALID_HANDLE || rsiShift < 0 || priceOffset < 0 || count < 5
      || ArraySize(high) < priceOffset + count
      || ArraySize(low) < priceOffset + count)
      return "n/d";
   int highRecent = -1, highOlder = -1, lowRecent = -1, lowOlder = -1;
   for(int i = 2; i < count - 2; ++i)
   {
      if(highOlder < 0 && SwDivergencePivot(high, low, priceOffset + i, true))
      {
         if(highRecent < 0) highRecent = i;
         else highOlder = i;
      }
      if(lowOlder < 0 && SwDivergencePivot(high, low, priceOffset + i, false))
      {
         if(lowRecent < 0) lowRecent = i;
         else lowOlder = i;
      }
      if(highOlder >= 0 && lowOlder >= 0) break;
   }
   // UNE seule lecture de buffer au lieu de cinq. La bougie de reference et
   // les quatre pivots tombent tous dans [firstShift, firstShift + span) :
   // highRecent precede toujours highOlder, idem cote bas, donc le plus grand
   // indice utile est le plus ancien des deux pivots. Cette fonction est
   // appelee deux fois par evaluation de convergence, elle-meme evaluee une
   // fois par candidat et deux fois pour un marubozu. Meme idiome
   // d'indexation que SwRead2, dont le commentaire porte la source.
   int span = 1;
   if(highOlder + 1 > span) span = highOlder + 1;
   if(lowOlder + 1 > span) span = lowOlder + 1;
   double rsi[];
   ArraySetAsSeries(rsi, true);
   if(CopyBuffer(handle, 0, rsiShift, span, rsi) != span)
      return "n/d";
   // Seules les valeurs reellement utilisees sont validees, comme avec les
   // lectures unitaires : un RSI aberrant ailleurs dans le bloc ne doit pas
   // invalider une divergence correcte.
   // La valeur de la bougie de référence n'entre dans AUCUNE comparaison : elle
   // sert uniquement de CONTRÔLE DE VALIDITE. Si le RSI n'est pas lisible sur la
   // bougie de confirmation elle-même, le bloc copie n'est pas exploitable et la
   // divergence est declaree inconnue plutôt que deduite de pivots isoles. La
   // variable est donc volontairement sans autre usage.
   double currentRsi = EMPTY_VALUE;
   if(!SwRsiAt(rsi, 0, currentRsi))
      return "n/d";
   double rh1 = EMPTY_VALUE, rh2 = EMPTY_VALUE, rl1 = EMPTY_VALUE, rl2 = EMPTY_VALUE;
   if((highOlder >= 0
       && (!SwRsiAt(rsi, highRecent, rh1) || !SwRsiAt(rsi, highOlder, rh2)))
      || (lowOlder >= 0
          && (!SwRsiAt(rsi, lowRecent, rl1) || !SwRsiAt(rsi, lowOlder, rl2))))
      return "n/d";
   bool bullish = lowOlder >= 0
                  && low[priceOffset + lowRecent] < low[priceOffset + lowOlder] && rl1 > rl2;
   bool bearish = highOlder >= 0
                  && high[priceOffset + highRecent] > high[priceOffset + highOlder] && rh1 < rh2;
   if(bullish && bearish) return "INDECIS";
   if(bullish) return "HAUSSIER";
   if(bearish) return "BAISSIER";
   return "AUCUN";
}

string SwDivergenceAt(const datetime at, string &rsi7, string &rsi14)
{
   rsi7 = "n/d";
   rsi14 = "n/d";
   int shift = SwLastClosedShift((ENUM_TIMEFRAMES)_Period, at);
   const int count = 104;
   if(shift < 0 || Bars(_Symbol, _Period) < shift + count)
      return "7:n/d 14:n/d";
   // Deux blocs de prix au lieu d'un bloc de MqlRates : 104 doubles chacun au
   // lieu de 104 structures de 60 octets dont deux champs servaient. Le bloc
   // commence a `shift`, donc son indice 0 decrit la bougie de reference et
   // priceOffset est nul, alors que la lecture du RSI garde `shift`.
   double high[], low[];
   ArraySetAsSeries(high, true);
   ArraySetAsSeries(low, true);
   if(CopyHigh(_Symbol, _Period, shift, count, high) != count
      || CopyLow(_Symbol, _Period, shift, count, low) != count)
   {
      if(shift <= 1) ReportContextIssue("historique divergence RSI");
      return "7:n/d 14:n/d";
   }
   rsi7 = SwDivergenceFor(SwRsi7[0], high, low, 0, shift, count);
   rsi14 = SwDivergenceFor(SwRsi14[0], high, low, 0, shift, count);
   return "7: " + rsi7 + " 14: " + rsi14;
}



// VWAP de séance : prix typique (H+L+C)/3 pondéré par le volume, cumulé depuis
// la première bougie du jour serveur et remis à zéro à chaque changement de
// jour. Le volume est VOLUME_TICK, comme le Force Index : c'est un nombre de
// ticks, pas de contrats échangés. L'indice 0 (bougie en cours) reste
// EMPTY_VALUE : seules les bougies closes sont filtrées. La clôture est
// mémorisée à côté du VWAP parce que SwEntryConvergence ne reçoit que high[]
// et low[], et que les lectures faites depuis OnTimer - SwVwapText et
// SwRefreshMarketStage - n'ont aucun tableau close[] sous la main.
double SwVwapValue[];
double SwVwapClose[];
datetime SwHistoryWarningAt = 0;
bool SwHistoryWarned = false;
int SwVwapCachedRates = 0;
datetime SwVwapCachedBarTime = 0;
int SwVwapCachedAnchor = -1;

// La série VWAP est indexee en SÉRIE : chaque nouvelle bougie decale tous ses
// indices. Or elle n'est reconstruite que par BuildSessionVwap, appelé depuis
// OnCalculate seulement, alors que SwVwapText, SwRefreshMarketStage et
// surtout SwReadEmaAlertSignal - qui ÉMET des alertes - la lisent depuis
// OnTimer, avec des bougies fraîchement relues par CopyRates. Quand
// OnCalculate n'a pas pu rebâtir la série sur la bougie courante (structure
// introuvable, ou SwHandleDataRetry rafraîchissant le panneau avant
// BuildSessionVwap), l'indice 1 decrivait encore la bougie PRÉCÉDENTE pendant
// qu'on lui comparait la clôture de la nouvelle : un filtre obligatoire évalué
// sur la mauvaise bougie, sans trace nulle part. Ce contrôle d'identite fait
// échouer la lecture dans ce cas ; EMPTY_VALUE est déjà traité comme « donnée
// absente, on retente » par tous les appelants.
bool SwVwapSeriesCurrent()
{
   return SwVwapCachedBarTime > 0
          && iTime(_Symbol, _Period, 1) == SwVwapCachedBarTime;
}

double SwSessionVwapAt(const int shift)
{
   if(shift < 1 || shift >= ArraySize(SwVwapValue) || !SwVwapSeriesCurrent())
      return EMPTY_VALUE;
   return SwVwapValue[shift];
}

double SwSessionVwapCloseAt(const int shift)
{
   if(shift < 1 || shift >= ArraySize(SwVwapClose) || !SwVwapSeriesCurrent())
      return EMPTY_VALUE;
   return SwVwapClose[shift];
}

// Lecture VWAP de la derniere bougie close : cote de la cloture par rapport au
// VWAP, et ancrage utilise. Rubrique de contexte, affichee meme sans signal.
// NEUTRE signale une cloture exactement sur le VWAP, qui ne valide aucun sens.
string SwVwapText()
{
   double vwap = SwSessionVwapAt(1);
   double vwapClose = SwSessionVwapCloseAt(1);
   if(vwap == EMPTY_VALUE || vwapClose == EMPTY_VALUE
      || !MathIsValidNumber(vwap) || !MathIsValidNumber(vwapClose))
      return "n/d";
   string side = vwapClose > vwap ? "HAUSSIER"
                 : (vwapClose < vwap ? "BAISSIER" : "NEUTRE");
   return side + " (" + SwVwapAnchorText() + ")";
}

// Alignement des 3 EMA : pente ET ordre dans le sens du signal. Trois états
// plutôt qu'un booléen et un paramètre de sortie : 1 alignées, 0 désalignées,
// -1 lecture impossible (relance, pas rejet).
int SwEmaAlignment(const int direction, const int shift)
{
   if(direction != 1 && direction != -1)
      return 0;
   double fasterEma = 0.0;
   for(int i = 0; i < 3; ++i)
   {
      double current, previous;
      if(!SwRead2(SwEma[i], shift, current, previous))
         return -1;
      if(direction * (current - previous) <= 0.0
         || (i > 0 && direction * (fasterEma - current) <= 0.0))
         return 0;
      fasterEma = current;
   }
   return 1;
}

void SwConvergenceDataFailure(const string context, const int index,
                              const bool contextOnly, const bool initialization = false)
{
   if(contextOnly)
      ReportContextIssue(context);
   else if(initialization)
      ReportDataIssue(context);
   else
      ReportSignalReadFailure(context, index);
}

bool SwEntryConvergence(const int direction, const int confirmationIndex,
                        const double &high[], const double &low[],
                        const bool contextOnly = false)
{
   if(direction != 1 && direction != -1)
      return false;
   if(TimeLocal() >= SwNextHandleRetry
      && (SwForceIndex[0] == INVALID_HANDLE || SwForceIndex[1] == INVALID_HANDLE
          || SwEma[0] == INVALID_HANDLE || SwEma[1] == INVALID_HANDLE
          || SwEma[2] == INVALID_HANDLE || SwElderEma == INVALID_HANDLE
          || SwRsi7[0] == INVALID_HANDLE || SwRsi14[0] == INVALID_HANDLE))
      SwInitHandles();
   if(SwForceIndex[0] == INVALID_HANDLE || SwForceIndex[1] == INVALID_HANDLE
      || SwEma[0] == INVALID_HANDLE || SwEma[1] == INVALID_HANDLE
      || SwEma[2] == INVALID_HANDLE || SwElderEma == INVALID_HANDLE
      || SwRsi7[0] == INVALID_HANDLE || SwRsi14[0] == INVALID_HANDLE
      || BarsCalculated(SwForceIndex[0]) <= 1 || BarsCalculated(SwForceIndex[1]) <= 1
      || BarsCalculated(SwEma[0]) <= 1 || BarsCalculated(SwEma[1]) <= 1
      || BarsCalculated(SwEma[2]) <= 1 || BarsCalculated(SwElderEma) <= 1
      || BarsCalculated(SwRsi7[0]) <= 1 || BarsCalculated(SwRsi14[0]) <= 1)
   {
      SwConvergenceDataFailure("initialisation des indicateurs de convergence", confirmationIndex, contextOnly, true);
      CandidateRejection = REJECT_DATA;
      return false;
   }

   // Filtre VWAP : la clôture de confirmation doit se trouver du côté du
   // signal. Avec l'alignement des 3 EMA ci-dessous, c'est la tendance
   // courante retenue : les deux doivent concorder pour qu'un signal passe.
   double vwap = SwSessionVwapAt(confirmationIndex);
   double vwapClose = SwSessionVwapCloseAt(confirmationIndex);
   if(vwap == EMPTY_VALUE || vwapClose == EMPTY_VALUE
      || !MathIsValidNumber(vwap) || !MathIsValidNumber(vwapClose))
   {
      SwConvergenceDataFailure("VWAP de séance", confirmationIndex, contextOnly);
      CandidateRejection = REJECT_DATA;
      return false;
   }
   if(direction * (vwapClose - vwap) <= 0.0)
   {
      CandidateRejection = REJECT_FORCE;
      return false;
   }

   for(int i = 0; i < 2; ++i)
   {
      double force;
      if(!SwRead(SwForceIndex[i], confirmationIndex, force))
      {
         SwConvergenceDataFailure("Force Index de confirmation", confirmationIndex, contextOnly);
         CandidateRejection = REJECT_DATA;
         return false;
      }
      if(direction * force <= 0.0)
      {
         CandidateRejection = REJECT_FORCE;
         return false;
      }
   }
   int emaAlignment = SwEmaAlignment(direction, confirmationIndex);
   if(emaAlignment < 0)
   {
      SwConvergenceDataFailure("EMA de confirmation", confirmationIndex, contextOnly);
      CandidateRejection = REJECT_DATA;
      return false;
   }
   if(emaAlignment == 0)
   {
      CandidateRejection = REJECT_FORCE;
      return false;
   }
   double ema, previousEma;
   if(!SwRead2(SwElderEma, confirmationIndex, ema, previousEma))
   {
      SwConvergenceDataFailure("Elder Ray de confirmation", confirmationIndex, contextOnly);
      CandidateRejection = REJECT_DATA;
      return false;
   }
   if(SwElderDirection(ema, previousEma, high[confirmationIndex],
                       high[confirmationIndex + 1], low[confirmationIndex],
                       low[confirmationIndex + 1]) != direction)
   {
      CandidateRejection = REJECT_FORCE;
      return false;
   }
   const int count = 104;
   // PLUS DE CopyRates ICI. La divergence ne lit que les hauts et les bas, que
   // high[] et low[] portent deja : les deux appelants du calcul de signal
   // passent les series d'OnCalculate, et l'alerte EMA un bloc copie une fois
   // par bougie close. Ce CopyRates de 104 MqlRates - 60 octets la structure,
   // dont seuls high et low servaient - tournait a chaque candidat evalue,
   // donc sur tout l'historique au rejeu initial.
   // HISTORIQUE TROP COURT : les 104 bougies de divergence n'existent pas pour
   // une bougie trop proche du debut des series. C'est un REFUS, pas une
   // attente : aucune relance n'y changera rien. Le signaler comme une donnee
   // manquante posait un trou d'historique permanent a chaque passe, ce qui,
   // avec InpMaxSignalAgeBars = 0 - expiration desactivee, donc fenetre
   // d'initialisation sans borne -, laissait unknownInitialStatus vrai pour
   // toujours : PositionStateInitialized ne devenait jamais vrai, et chaque
   // nouvelle bougie declenchait un recalcul complet de tout l'historique.
   // La borne porte desormais sur les series recues et non sur Bars() : c'est
   // elle qui decide ce que la fonction peut lire, et elle evite de melanger
   // des prix venus d'au-dela de l'historique calcule par l'indicateur.
   if(ArraySize(high) < confirmationIndex + count
      || ArraySize(low) < confirmationIndex + count)
   {
      CandidateRejection = REJECT_DATA;
      return false;
   }
   // SwDivergenceFor ne renvoie que "n/d", "AUCUN", "HAUSSIER", "BAISSIER" ou
   // "INDECIS" : seul "n/d" signale une donnée manquante.
   string div7 = SwDivergenceFor(SwRsi7[0], high, low, confirmationIndex,
                                 confirmationIndex, count);
   string div14 = SwDivergenceFor(SwRsi14[0], high, low, confirmationIndex,
                                  confirmationIndex, count);
   if(div7 == "n/d" || div14 == "n/d")
   {
      SwConvergenceDataFailure("divergence RSI de confirmation", confirmationIndex, contextOnly);
      CandidateRejection = REJECT_DATA;
      return false;
   }
   string opposite = direction > 0 ? "BAISSIER" : "HAUSSIER";
   if(div7 == opposite || div14 == opposite || div7 == "INDECIS" || div14 == "INDECIS")
   {
      CandidateRejection = REJECT_FORCE;
      return false;
   }
   return true;
}

string SwEmaDirection(const int handle, const int shift)
{
   double current, previous;
   if(shift < 1 || !SwRead(handle, shift, current) || !SwRead(handle, shift + 1, previous))
      return "n/d";
   if(current > previous) return "HAUSSIER";
   if(current < previous) return "BAISSIER";
   return "INDECIS";
}

string SwTrendAt(const int shift)
{
   return "50: " + SwEmaDirection(SwEma[0], shift)
          + " - 100: " + SwEmaDirection(SwEma[1], shift)
          + " - 200: " + SwEmaDirection(SwEma[2], shift);
}

// Ordre relatif des trois EMA sur la bougie `shift`, sans leur pente : les deux
// moitiés de SwEmaAlignment sont affichées séparément dans le panneau de
// marché, sans quoi un « non aligné » ne dirait pas laquelle des deux manque.
string SwEmaOrderAt(const int shift)
{
   if(shift < 0)
      return "n/d";
   double fast, medium, slow;
   if(!SwRead(SwEma[0], shift, fast) || !SwRead(SwEma[1], shift, medium)
      || !SwRead(SwEma[2], shift, slow))
      return "n/d";
   if(fast > medium && medium > slow) return "HAUSSIER (50>100>200)";
   if(fast < medium && medium < slow) return "BAISSIER (50<100<200)";
   return "CROISEES";
}

// Écart signé en multiples d'ATR. Deux décimales : au-delà, le chiffre
// décrirait la précision de l'ATR plutôt que celle de l'écart. AUCUN
// qualificatif (« étroit », « large », « sur-étendu ») : les seuils qui
// sépareraient ces états ne sont pas mesurés sur ces instruments, et un mot
// leur donnerait une autorité qu'ils n'ont pas. Le chiffre est le fait ; la
// journalisation des signaux est là pour établir les seuils ensuite.
string SwGapText(const double gapAtr)
{
   return (gapAtr > 0.0 ? "+" : "") + DoubleToString(gapAtr, 2) + " ATR";
}

// Les trois écarts de la bougie `shift`, normalisés en ATR de la même bougie.
//
// POURQUOI EN ATR. Un écart brut en points n'est comparable ni entre symboles
// (EURUSD à 1,08 contre un indice à 8000), ni entre unités de temps, ni entre
// régimes de volatilité. L'ATR est déjà l'unité du projet : tampon de stop
// (InpAtrMultiplier) et filtre de taille (InpMinRangeAtr).
//
// CE QUE CHAQUE ÉCART MESURE.
//   faisceau   = (EMA50 - EMA200) / ATR : la MARGE du filtre d'alignement des
//                EMA. Juste après un croisement, ce filtre obligatoire passe
//                par un epsilon ; le faisceau dit de combien.
//   extension  = (clôture - EMA50) / ATR : où le prix se trouve par rapport à
//                sa moyenne courte, donc où dans le repli un signal s'est
//                déclenché — la stratégie étant un retournement pris DANS une
//                tendance.
//   ecartVwap  = (clôture - VWAP) / ATR : la MARGE du filtre VWAP, de même.
//                ATTENTION : avec InpVwapAnchor = AUTO, l'ancrage est MENSUEL
//                de H4 à D1. L'écart y est une déviation mensuelle, lente et
//                ample ; la lecture intraday du VWAP ne s'y transpose pas.
//
// La clôture vient de la série VWAP, déjà en mémoire : aucun CopyClose.
// Échec si l'ATR manque, est nul, ou si une lecture échoue : les rubriques
// affichent alors « n/d », jamais un écart estimé.
bool SwGapsAt(const int shift, double &beamAtr, double &extensionAtr,
              double &vwapAtr, double &atr)
{
   beamAtr = 0.0;
   extensionAtr = 0.0;
   vwapAtr = 0.0;
   atr = 0.0;
   if(shift < 1)
      return false;
   double fast, slow;
   if(!SwRead(SwEma[0], shift, fast) || !SwRead(SwEma[2], shift, slow))
      return false;
   if(AtrHandle == INVALID_HANDLE || !SwRead(AtrHandle, shift, atr) || atr <= 0.0)
      return false;
   double vwap = SwSessionVwapAt(shift);
   double vwapClose = SwSessionVwapCloseAt(shift);
   if(vwap == EMPTY_VALUE || vwapClose == EMPTY_VALUE
      || !MathIsValidNumber(vwap) || !MathIsValidNumber(vwapClose))
      return false;
   beamAtr = (fast - slow) / atr;
   extensionAtr = (vwapClose - fast) / atr;
   vwapAtr = (vwapClose - vwap) / atr;
   return MathIsValidNumber(beamAtr) && MathIsValidNumber(extensionAtr)
          && MathIsValidNumber(vwapAtr);
}

// FRAGILITÉ DU SIGNAL : la plus petite marge, en ATR, des conditions
// obligatoires EXPRIMABLES EN PRIX, mesurée sur la bougie de confirmation.
//
// CE QUE C'EST, ET CE QUE CE N'EST PAS. Ce n'est PAS une prévision de
// réussite : aucune donnée disponible ici ne relie une marge à un taux de
// réussite, et la rubrique ne porte donc aucun qualificatif. C'est une mesure
// de REPRODUCTIBILITÉ. Les filtres d'entrée sont booléens : ils ne gardent que
// le SIGNE d'une grandeur continue et jettent l'amplitude. Un signal dont une
// condition obligatoire passe de 0,01 ATR est un signal qu'un autre flux de
// données, une révision d'historique du courtier ou un spread différent peut
// faire DISPARAÎTRE. La marge dit de combien il s'en faut.
//
// DEUX FILTRES OBLIGATOIRES N'Y FIGURENT PAS, et c'est assumé :
//   - le Force Index est en prix x volume de ticks ; le diviser par un ATR en
//     prix ne donnerait pas un nombre interprétable ;
//   - les divergences RSI sont catégorielles (HAUSSIER / BAISSIER / INDECIS) et
//     n'ont pas de marge continue.
// La rubrique mesure donc la fragilité des conditions DE PRIX, pas celle du
// signal entier : une marge confortable ne dit rien des deux filtres exclus.
//
// Les pentes d'EMA sont structurellement les plus petites marges — une EMA 200
// ne bouge que d'une fraction d'ATR par bougie — et seront donc souvent la
// condition nommée. C'est le NOMBRE qu'il faut regarder, pas le nom.
bool SwSignalFragility(const int shift, const int direction,
                       double &marginAtr, string &tightest)
{
   marginAtr = 0.0;
   tightest = "";
   if(shift < 1 || (direction != 1 && direction != -1))
      return false;
   double atr;
   if(AtrHandle == INVALID_HANDLE || !SwRead(AtrHandle, shift, atr) || atr <= 0.0)
      return false;
   double vwap = SwSessionVwapAt(shift);
   double vwapClose = SwSessionVwapCloseAt(shift);
   if(vwap == EMPTY_VALUE || vwapClose == EMPTY_VALUE
      || !MathIsValidNumber(vwap) || !MathIsValidNumber(vwapClose))
      return false;
   double ema[3], previousEma[3];
   for(int i = 0; i < 3; ++i)
      if(!SwRead2(SwEma[i], shift, ema[i], previousEma[i]))
         return false;
   // CopyHigh range en ordre chronologique : l'indice 1 est la bougie de
   // confirmation, l'indice 0 celle qui précède. Même convention que
   // SwElderPowerText, qui passe high[1] en courant et high[0] en précédent.
   double elder, previousElder, high[2], low[2];
   if(!SwRead2(SwElderEma, shift, elder, previousElder)
      || CopyHigh(_Symbol, _Period, shift, 2, high) != 2
      || CopyLow(_Symbol, _Period, shift, 2, low) != 2
      || !MathIsValidNumber(high[0]) || !MathIsValidNumber(high[1])
      || !MathIsValidNumber(low[0]) || !MathIsValidNumber(low[1]))
      return false;
   // Chaque marge est signée pour qu'une valeur POSITIVE signifie « la
   // condition passe » et que zéro soit le point de bascule exact. Les
   // comparaisons reprennent une à une celles de SwEntryConvergence,
   // SwEmaAlignment et SwElderDirection.
   string names[9];
   double margins[9];
   margins[0] = direction * (vwapClose - vwap) / atr;
   names[0] = "VWAP";
   margins[1] = direction * (ema[0] - ema[1]) / atr;
   names[1] = "ORDRE 50/100";
   margins[2] = direction * (ema[1] - ema[2]) / atr;
   names[2] = "ORDRE 100/200";
   margins[3] = direction * (ema[0] - previousEma[0]) / atr;
   names[3] = "PENTE 50";
   margins[4] = direction * (ema[1] - previousEma[1]) / atr;
   names[4] = "PENTE 100";
   margins[5] = direction * (ema[2] - previousEma[2]) / atr;
   names[5] = "PENTE 200";
   margins[6] = direction * (elder - previousElder) / atr;
   names[6] = "PENTE ELDER";
   // Elder Ray : la puissance du camp opposé devait être du mauvais côté de
   // l'EMA à la bougie précédente, puis se réduire sur celle de confirmation.
   double power = direction > 0 ? low[1] - elder : high[1] - elder;
   double previousPower = direction > 0 ? low[0] - previousElder
                                        : high[0] - previousElder;
   margins[7] = -direction * previousPower / atr;
   names[7] = "EXCES ELDER";
   margins[8] = direction * (power - previousPower) / atr;
   names[8] = "REPLI ELDER";
   for(int i = 0; i < 9; ++i)
   {
      if(!MathIsValidNumber(margins[i]))
         return false;
      if(i == 0 || margins[i] < marginAtr)
      {
         marginAtr = margins[i];
         tightest = names[i];
      }
   }
   return true;
}

// L'ÉCHELLE EST INVERSÉE PAR RAPPORT AU NOMBRE : une PETITE marge veut dire
// une GRANDE fragilité. Le signal qui ne tient qu'à 0,01 ATR est le fragile,
// pas celui qui passe de 2 ATR.
//
// Ce que la classe dit : de combien il s'en faut pour que la condition la plus
// serrée bascule. Ce qu'elle NE dit PAS : la probabilité que le trade gagne.
// Les bornes sont deux paramètres de lecture, pas des seuils mesurés ; leur
// commentaire de déclaration explique comment les calibrer sur le journal.
//
// Une marge NÉGATIVE signifie que la condition ne tient PLUS à la relecture :
// c'est le cas le plus fragile qui soit, donc ÉLEVÉE, et le nombre affiché
// garde son signe pour que le cas se distingue d'une marge simplement petite.
string SwFragilityLevel(const double marginAtr)
{
   if(marginAtr < InpFragilityHighAtr)
      return "ELEVEE";
   if(marginAtr < InpFragilityLowAtr)
      return "MOYENNE";
   return "FAIBLE";
}

string SwFragilityText(const double marginAtr, const string tightest)
{
   // La classe d'abord, parce que c'est elle qu'on lit ; le nombre et la
   // condition ensuite, JAMAIS masqués : la classe est une convention, la
   // marge est la mesure.
   return SwFragilityLevel(marginAtr) + " ("
          + (marginAtr > 0.0 ? "+" : "") + DoubleToString(marginAtr, 2)
          + " ATR, " + tightest + ")";
}

// INTERPRÉTATION : un verdict de lecture, assemblé à partir de faits que
// l'indicateur établit déjà. Il ne contient AUCUNE estimation de probabilité.
//
// « FORT » ne veut PAS dire « gagne plus souvent » : aucune donnée disponible
// ici ne permettrait de l'affirmer. Il veut dire que les deux vérifications
// indépendantes que le panneau sait faire CONCORDENT : les conditions de prix
// du signal tiennent avec marge (fragilité FAIBLE) ET le régime actuel du
// marché va dans le sens du signal.
//
// « FAIBLE » est le cas par défaut d'un signal en cours dont tout ne s'aligne
// pas. Ce n'est pas un avertissement : c'est l'absence de la double
// confirmation, qui reste le cas le plus fréquent.
//
// « S'ABSTENIR » couvre TROIS situations distinctes qu'il vaut mieux ne pas
// confondre en lisant le panneau : il n'y a pas de signal ; le signal est clos
// (TP, stop, périmé, sortie contraire, ordre intrabar inconnu) ; ou le régime
// du marché s'est retourné CONTRE lui depuis son émission. Les rubriques
// CONFIRMATION, STADE DU MARCHE et FRAGILITE disent laquelle.
//
// La finalité de l'issue est lue par SwJournalOutcomeIsFinal, la fonction que
// le journal utilise déjà : deux listes d'issues finales finiraient par
// diverger, et le panneau dirait alors autre chose que le CSV.
string SwInterpretation()
{
   if(LatestSignalTime <= 0
      || (LatestSignalDirection != 1 && LatestSignalDirection != -1))
      return "S'ABSTENIR";
   if(SwJournalOutcomeIsFinal(SwJournalOutcomeToken(LatestSignalStatus)))
      return "S'ABSTENIR";
   string agreeing = LatestSignalDirection > 0 ? "HAUSSIER" : "BAISSIER";
   string opposing = LatestSignalDirection > 0 ? "BAISSIER" : "HAUSSIER";
   if(SwMarketStage == opposing)
      return "S'ABSTENIR";
   // Un stade « CONSOLIDATION (RANGE) » ou « n/d » ne contredit pas, mais ne
   // confirme pas non plus : il plafonne le verdict à FAIBLE au lieu de
   // l'interdire. La fragilité est relue depuis sa MARGE, jamais depuis le
   // texte affiché : les bornes de classement sont réglables, et le verdict
   // doit suivre leur réglage sans attendre un nouveau signal.
   bool sturdy = SwMarketStage == agreeing
                 && SwLatestFragilityMargin != EMPTY_VALUE
                 && MathIsValidNumber(SwLatestFragilityMargin)
                 && SwFragilityLevel(SwLatestFragilityMargin) == "FAIBLE";
   return (LatestSignalDirection > 0 ? "ACHAT" : "BAISSE")
          + (sturdy ? " FORT" : " FAIBLE");
}

// Toutes les unites de temps standard MT5 peuvent produire un signal : ce sont
// les regles d'entree qui decident, pas la periode. Seule une valeur hors de
// cette liste est refusee, PERIOD_CURRENT comprise. La liste reprend
// exactement SupportedMultiAlertTimeframes.
bool SwSupportsSignalTimeframe(const ENUM_TIMEFRAMES period)
{
   return period == PERIOD_M1 || period == PERIOD_M2 || period == PERIOD_M3
          || period == PERIOD_M4 || period == PERIOD_M5 || period == PERIOD_M6
          || period == PERIOD_M10 || period == PERIOD_M12 || period == PERIOD_M15
          || period == PERIOD_M20 || period == PERIOD_M30 || period == PERIOD_H1
          || period == PERIOD_H2 || period == PERIOD_H3 || period == PERIOD_H4
          || period == PERIOD_H6 || period == PERIOD_H8 || period == PERIOD_H12
          || period == PERIOD_D1 || period == PERIOD_W1 || period == PERIOD_MN1;
}

bool SwSupportsSignals()
{
   return SwSupportsSignalTimeframe(_Period);
}

// STADE DU MARCHÉ : lecture ABSOLUE du régime sur la dernière bougie close,
// indépendante du sens du dernier signal. Elle remplace l'ancienne rubrique
// STATUT, qui comparait le dernier signal aux filtres d'entrée : celle-ci ne
// décrivait pas le marché mais la survie d'un signal, et un marché sans
// direction pouvait y afficher « EN TENDANCE » du seul fait que les filtres
// restaient du côté d'un signal ancien.
//
// Deux mesures, et deux seulement, décident du stade — les deux filtres de
// TENDANCE du signal, les seuls qui décrivent un régime et non une impulsion :
//   1. l'empilement des trois EMA, ordre ET pentes, par SwEmaAlignment, soit
//      exactement le test du filtre d'entrée, sur la même bougie ;
//   2. le côté de la clôture par rapport au VWAP de séance ancré.
// HAUSSIER exige les deux dans le sens haussier, BAISSIER les deux dans le
// sens baissier ; tout le reste — désaccord des deux mesures, ou EMA non
// empilées — est une CONSOLIDATION (RANGE). Le stade n'a donc que trois
// valeurs, plus « n/d » quand une donnée manque.
//
// Le Force Index, l'Elder Ray et la divergence RSI sont VOLONTAIREMENT hors
// de ce calcul : ce sont des mesures d'impulsion portant sur une seule
// bougie. Un FI(2) change de signe d'une bougie à l'autre en pleine tendance ;
// l'inclure ferait osciller le stade sans que le régime ait bougé. Les cinq
// filtres restent intégralement exigés à l'entrée, qui seule décide des
// signaux : le stade informe, il ne filtre rien.
//
// Coût : l'ancienne rubrique appelait SwEntryConvergence une à deux fois par
// bougie, soit à chaque appel un CopyRates de 104 bougies et deux balayages
// de divergence RSI. Le stade lit trois fois deux valeurs d'EMA et deux
// valeurs de la série VWAP déjà construite. C'est un comptage d'appels
// d'API, pas une mesure de temps : aucune exécution MT5 n'a été faite.
string SwMarketStage = "n/d";
datetime SwMarketStageBar = 0;
bool SwMarketStageReady = false;

void SwRefreshMarketStage()
{
   // Le stade ne dépend d'AUCUN signal : c'est une lecture du régime courant,
   // et le panneau de marché l'affiche même quand il n'y a jamais eu de signal.
   // Il était auparavant forcé à « n/d » dans ce cas, parce que sa seule
   // destination était le panneau des signaux, lui-même retiré du graphique.
   if(!InpShowTable)
   {
      SwMarketStage = "n/d";
      SwMarketStageReady = false;
      return;
   }
   datetime barTime = iTime(_Symbol, _Period, 1);
   if(barTime <= 0)
   {
      SwMarketStage = "n/d";
      SwMarketStageReady = false;
      ReportContextIssue("bougie du stade de marché");
      return;
   }
   // Le cache ne dépend plus du sens du signal : le stade n'en dépend plus.
   if(SwMarketStageReady && SwMarketStageBar == barTime)
      return;

   SwMarketStage = "n/d";
   SwMarketStageReady = false;
   // Pas de relance de handle ici : SwRefreshInfo, seul appelant, vient de la
   // faire pour les mêmes handles, et SwEmaAlignment refuse de toute façon un
   // handle invalide en renvoyant -1, donc « n/d » et nouvelle tentative.
   int bullish = SwEmaAlignment(1, 1);
   if(bullish < 0)
   {
      ReportContextIssue("EMA du stade de marché");
      return;
   }
   // L'empilement ne peut pas être haussier ET baissier : le sens opposé
   // n'est évalué que si le premier a échoué, une lecture de moins.
   int bearish = 0;
   if(bullish == 0)
   {
      bearish = SwEmaAlignment(-1, 1);
      if(bearish < 0)
      {
         ReportContextIssue("EMA du stade de marché");
         return;
      }
   }
   double vwap = SwSessionVwapAt(1);
   double vwapClose = SwSessionVwapCloseAt(1);
   if(vwap == EMPTY_VALUE || vwapClose == EMPTY_VALUE
      || !MathIsValidNumber(vwap) || !MathIsValidNumber(vwapClose))
   {
      ReportContextIssue("VWAP du stade de marché");
      return;
   }
   // Les tampons EMA et la série VWAP ont été lus l'un après l'autre : si une
   // bougie s'est ouverte entre-temps, les deux ne décrivent plus la même et
   // rien n'est publié.
   if(iTime(_Symbol, _Period, 1) != barTime)
   {
      ReportContextIssue("bougie du stade de marché modifiée");
      return;
   }
   if(bullish == 1 && vwapClose > vwap)
      SwMarketStage = "HAUSSIER";
   else if(bearish == 1 && vwapClose < vwap)
      SwMarketStage = "BAISSIER";
   else
      SwMarketStage = "CONSOLIDATION (RANGE)";
   SwMarketStageBar = barTime;
   SwMarketStageReady = true;
}

// Écarts du panneau de marché, relus une fois par bougie close. Même discipline
// que le stade : la bougie est revérifiée APRÈS les lectures, sinon une bougie
// qui s'ouvre pendant la lecture mêlerait deux bougies dans un même écart.
void SwRefreshMarketGaps()
{
   if(!InpShowTable)
   {
      SwEmaBeamText = "n/d";
      SwExtensionText = "n/d";
      SwVwapGapText = "n/d";
      SwMarketGapsReady = false;
      return;
   }
   datetime barTime = iTime(_Symbol, _Period, 1);
   if(barTime <= 0)
   {
      SwEmaBeamText = "n/d";
      SwExtensionText = "n/d";
      SwVwapGapText = "n/d";
      SwMarketGapsReady = false;
      ReportContextIssue("bougie des écarts de marché");
      return;
   }
   if(SwMarketGapsReady && SwMarketGapsBar == barTime)
      return;
   SwEmaBeamText = "n/d";
   SwExtensionText = "n/d";
   SwVwapGapText = "n/d";
   SwMarketGapsReady = false;
   double beam, extension, vwapGap, atr;
   if(!SwGapsAt(1, beam, extension, vwapGap, atr))
   {
      ReportContextIssue("écarts de marché");
      return;
   }
   if(iTime(_Symbol, _Period, 1) != barTime)
   {
      ReportContextIssue("bougie des écarts de marché modifiée");
      return;
   }
   SwEmaBeamText = SwGapText(beam);
   SwExtensionText = SwGapText(extension);
   SwVwapGapText = SwGapText(vwapGap);
   SwMarketGapsBar = barTime;
   SwMarketGapsReady = true;
}

bool SwInfoForceContext = false;
datetime SwInfoContextSignalTime = 0;
int SwInfoContextSignalDirection = 0;
int SwInfoContextPatternLength = 0;
string SwInfoContextSignalName = "";
bool SwInfoContextReady = false;
string SwInfoLastElderText = "";
string SwInfoLastForceText = "";

bool SwRefreshInfo()
{
   string oldRsi = SwLatestRsi;
   string oldFragility = SwLatestFragility;
   string oldDivergence = SwLatestDivergence;
   string oldDiv7 = SwLatestDiv7;
   string oldDiv14 = SwLatestDiv14;
   string oldTrend = SwCurrentTrend;
   string oldStage = SwMarketStage;
   string oldOrder = SwEmaOrder;
   string oldGaps = SwEmaBeamText + "|" + SwExtensionText + "|" + SwVwapGapText;
   if(TimeLocal() >= SwNextHandleRetry
      && (SwRsi7[0] == INVALID_HANDLE || SwRsi14[0] == INVALID_HANDLE
          || SwEma[0] == INVALID_HANDLE || SwEma[1] == INVALID_HANDLE
          || SwEma[2] == INVALID_HANDLE || SwElderEma == INVALID_HANDLE
          || SwForceIndex[0] == INVALID_HANDLE || SwForceIndex[1] == INVALID_HANDLE))
   {
      SwInitHandles();
      SwInfoContextReady = false;
      SwCurrentTrend = "n/d";
      SwEmaOrder = "n/d";
      // Handles recréés : les écarts doivent être relus, même sur la même bougie.
      SwMarketGapsReady = false;
   }

   if(StringFind(SwCurrentTrend, "n/d") >= 0 || SwInfoForceContext)
      SwCurrentTrend = SwTrendAt(1);
   if(StringFind(SwEmaOrder, "n/d") >= 0 || SwInfoForceContext)
      SwEmaOrder = SwEmaOrderAt(1);

   SwRefreshMarketStage();
   SwRefreshMarketGaps();
   if(LatestSignalTime <= 0)
   {
      SwLatestRsi = "n/d";
      SwLatestDivergence = "AUCUN";
      SwLatestDiv7 = "AUCUN";
      SwLatestDiv14 = "AUCUN";
      SwLatestFragility = "n/d";
      SwLatestFragilityMargin = EMPTY_VALUE;
      SwInfoContextSignalTime = 0;
      SwInfoContextSignalDirection = 0;
      SwInfoContextPatternLength = 0;
      SwInfoContextSignalName = "";
      SwInfoContextReady = false;
      bool changed = oldRsi != SwLatestRsi || oldDivergence != SwLatestDivergence
                     || oldDiv7 != SwLatestDiv7 || oldDiv14 != SwLatestDiv14
                     || oldTrend != SwCurrentTrend || oldStage != SwMarketStage
                     || oldOrder != SwEmaOrder
                     || oldGaps != SwEmaBeamText + "|" + SwExtensionText
                                   + "|" + SwVwapGapText
                     || oldFragility != SwLatestFragility;
      return changed;
   }

   bool sameSignal = SwInfoContextSignalTime == LatestSignalTime
                     && SwInfoContextSignalDirection == LatestSignalDirection
                     && SwInfoContextPatternLength == LatestPatternLength
                     && SwInfoContextSignalName == LatestSignalName;
   if(SwInfoForceContext || !sameSignal || !SwInfoContextReady)
   {
      SwLatestRsi = "n/d";
      SwLatestDivergence = "AUCUN";
      SwLatestDiv7 = "AUCUN";
      SwLatestDiv14 = "AUCUN";
      SwInfoContextReady = false;
      int shift = iBarShift(_Symbol, _Period, LatestSignalTime, true);
      if(shift >= 1)
      {
         datetime at = iTime(_Symbol, _Period, shift - 1);
         if(at > 0)
         {
            double rsi7, rsi14;
            SwLatestRsi = SwRsiAt(at, rsi7, rsi14);
            SwLatestDivergence = SwDivergenceAt(at, SwLatestDiv7, SwLatestDiv14);
            if(SwLatestRsi != "n/d" && StringFind(SwLatestDivergence, "n/d") < 0)
            {
               SwInfoContextSignalTime = LatestSignalTime;
               SwInfoContextSignalDirection = LatestSignalDirection;
               SwInfoContextPatternLength = LatestPatternLength;
               SwInfoContextSignalName = LatestSignalName;
               SwInfoContextReady = true;
            }
         }
      }
   }
   // Fragilité : recalculée au changement de signal, et retentée tant qu'une
   // donnée manque. Volontairement HORS de la condition de disponibilité du
   // contexte RSI ci-dessus : sans ATR — le panneau masqué, par exemple — la
   // lier à SwInfoContextReady ferait recalculer le RSI à chaque passage.
   if(!sameSignal || SwInfoForceContext || SwLatestFragility == "n/d")
   {
      SwLatestFragility = "n/d";
      SwLatestFragilityMargin = EMPTY_VALUE;
      int fragilityShift = iBarShift(_Symbol, _Period, LatestSignalTime, true);
      double fragilityMargin;
      string fragilityTightest;
      if(fragilityShift >= 1
         && iTime(_Symbol, _Period, fragilityShift) == LatestSignalTime
         && SwSignalFragility(fragilityShift, LatestSignalDirection,
                              fragilityMargin, fragilityTightest))
      {
         SwLatestFragility = SwFragilityText(fragilityMargin, fragilityTightest);
         SwLatestFragilityMargin = fragilityMargin;
      }
   }

   bool changed = oldRsi != SwLatestRsi || oldDivergence != SwLatestDivergence
                  || oldDiv7 != SwLatestDiv7 || oldDiv14 != SwLatestDiv14
                  || oldTrend != SwCurrentTrend || oldStage != SwMarketStage
                  || oldOrder != SwEmaOrder
                  || oldGaps != SwEmaBeamText + "|" + SwExtensionText
                                + "|" + SwVwapGapText
                  || oldFragility != SwLatestFragility;
   if(InpShowTable)
   {
      string elderText = SwElderPowerText();
      string forceText = SwForceIndexText();
      changed = changed || SwInfoLastElderText != elderText || SwInfoLastForceText != forceText;
      SwInfoLastElderText = elderText;
      SwInfoLastForceText = forceText;
   }
   return changed;
}

void SwHandleDataRetry()
{
   if(!IndicatorRetryDue())
      return;
   if(IndicatorDataPending || InpInternalBufferOnly)
   {
      SignalsDirty = true;
      return;
   }
   ContextDataPending = false;
   bool changed = SwRefreshInfo();
   NextDataRetryMs = ContextDataPending ? GetTickCount64() + 5000 : 0;
   if(InpShowTable && changed)
      UpdateSignalTable();
}

// C13 : extrêmes fusionnés d'une plage de barres (indexation série, donc
// newestIndex <= oldestIndex).
void PatternExtremes(const int newestIndex, const int oldestIndex,
                     const double &high[], const double &low[],
                     double &rangeHigh, double &rangeLow)
{
   rangeHigh = high[newestIndex];
   rangeLow = low[newestIndex];
   for(int bar = newestIndex + 1; bar <= oldestIndex; ++bar)
   {
      rangeHigh = MathMax(rangeHigh, high[bar]);
      rangeLow = MathMin(rangeLow, low[bar]);
   }
}

// C13 : règle « RSI renforcé ». direction <= 0 utilise le seuil de surachat.
// Conventions de géométrie, pas des normes : les seuils proposés sont à tester.
bool PassesWickGeometry(const double dominant, const double opposite,
                        const double range)
{
   return range > 0.0 && dominant / range >= InpMinWickRangeRatio
          && opposite / range <= InpMaxOppositeWickRatio;
}

// Pas de cotation, lu une fois par bougie au lieu d'une fois par bougie
// EXAMINEE. SymbolInfoDouble était appelé dans huit fonctions, dont
// EffectiveBody, évaluée pour chaque bougie de chaque figure candidate de tout
// l'historique à chaque recalcul complet, et IsConfirmedPinBar, appelée par
// candidat. La valeur ne bouge qu'avec les spécifications du contrat, pas en
// cours de séance : un rafraichissement par bougie suffit, et laisse au plus
// une bougie de retard si le courtier la modifie. Une valeur nulle ou négative
// n'est jamais mémorisée, pour que chaque appelant garde son repli sur _Point
// et que la lecture soit retentée.
double SwCachedTickSize = 0.0;

void SwRefreshTickSize()
{
   double reported = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_SIZE);
   SwCachedTickSize = reported > 0.0 ? reported : 0.0;
}

double SwTickSize()
{
   if(SwCachedTickSize <= 0.0)
      SwRefreshTickSize();
   return SwCachedTickSize;
}

double EffectiveBody(const double body)
{
   if(body > 0.0)
      return body;
   double tickSize = SwTickSize();
   return tickSize > 0.0 ? tickSize : _Point;
}

double CandleBody(const int index, const double &open[], const double &close[])
{
   return MathAbs(close[index] - open[index]);
}

double CandleRange(const int index, const double &high[], const double &low[])
{
   return high[index] - low[index];
}



double UpperWick(const int index, const double &open[], const double &close[],
                 const double &high[])
{
   return high[index] - MathMax(open[index], close[index]);
}

double LowerWick(const int index, const double &open[], const double &close[],
                 const double &low[])
{
   return MathMin(open[index], close[index]) - low[index];
}

bool IsBullishEngulfing(const int i, const double &open[], const double &close[])
{
   return close[i + 1] < open[i + 1] && close[i] > open[i]
       && open[i] < close[i + 1]
       && close[i] > open[i + 1];
}

bool IsBearishEngulfing(const int i, const double &open[], const double &close[])
{
   return close[i + 1] > open[i + 1] && close[i] < open[i]
       && open[i] > close[i + 1]
       && close[i] < open[i + 1];
}

bool IsBullishHarami(const int i, const double &open[], const double &close[])
{
   double previousLow  = MathMin(open[i + 1], close[i + 1]);
   double previousHigh = MathMax(open[i + 1], close[i + 1]);
   double currentLow   = MathMin(open[i], close[i]);
   double currentHigh  = MathMax(open[i], close[i]);
   return close[i + 1] < open[i + 1] && close[i] > open[i]
       && currentLow > previousLow && currentHigh < previousHigh;
}

bool IsBearishHarami(const int i, const double &open[], const double &close[])
{
   double previousLow  = MathMin(open[i + 1], close[i + 1]);
   double previousHigh = MathMax(open[i + 1], close[i + 1]);
   double currentLow   = MathMin(open[i], close[i]);
   double currentHigh  = MathMax(open[i], close[i]);
   return close[i + 1] > open[i + 1] && close[i] < open[i]
       && currentLow > previousLow && currentHigh < previousHigh;
}

bool IsHaramiCross(const int i, const double &open[], const double &high[],
                   const double &low[], const double &close[], int &direction)
{
   direction = 0;
   double range = high[i] - low[i];
   if(range <= 0.0 || MathAbs(close[i] - open[i]) >= InpHaramiCrossMaxBodyRatio * range)
      return false;

   double previousLow = MathMin(open[i + 1], close[i + 1]);
   double previousHigh = MathMax(open[i + 1], close[i + 1]);
   double currentLow = MathMin(open[i], close[i]);
   double currentHigh = MathMax(open[i], close[i]);
   if(previousLow == previousHigh || currentLow <= previousLow || currentHigh >= previousHigh
      || low[i] <= low[i + 1] || high[i] >= high[i + 1])
      return false;

   direction = close[i + 1] < open[i + 1] ? 1 : -1;
   return true;
}

bool IsPiercingLine(const int i, const double &open[], const double &close[])
{
   double midpoint = (open[i + 1] + close[i + 1]) / 2.0;
   return close[i + 1] < open[i + 1] && close[i] > open[i]
       && open[i] < close[i + 1]
       && close[i] > midpoint && close[i] < open[i + 1];
}

bool IsDarkCloudCover(const int i, const double &open[], const double &close[])
{
   double midpoint = (open[i + 1] + close[i + 1]) / 2.0;
   return close[i + 1] > open[i + 1] && close[i] < open[i]
       && open[i] > close[i + 1]
       && close[i] < midpoint && close[i] > open[i + 1];
}

// La bougie inside et son range doivent respecter strictement les limites.
bool IsInsideBar(const int i, const double &high[], const double &low[])
{
   double motherRange = high[i + 1] - low[i + 1];
   if(motherRange <= 0.0)
      return false;

   if(high[i] >= high[i + 1] || low[i] <= low[i + 1])
      return false;

   return (high[i] - low[i]) < InpInsideBarMaxRatio * motherRange;
}

bool FindTweezers(const int i, const double &open[], const double &high[],
                  const double &low[], const double &close[], int &direction)
{
   direction = 0;
   double tick = SwTickSize();
   if(tick <= 0.0)
      tick = _Point;
   if(tick <= 0.0 || high[i] <= low[i] || high[i + 1] <= low[i + 1])
      return false;
   if(close[i + 1] < open[i + 1] && close[i] > open[i]
      && MathAbs(low[i] - low[i + 1]) <= tick)
      direction = 1;
   else if(close[i + 1] > open[i + 1] && close[i] < open[i]
           && MathAbs(high[i] - high[i + 1]) <= tick)
      direction = -1;
   return direction != 0;
}

// A2 : reconnaît un nom de pattern inside bar.
bool IsInsideBarName(const string patternName)
{
   return StringFind(patternName, "Inside bar") == 0;
}

// F1 : le commentaire affirmant que la direction de l'inside bar est
// « résolue en aval » était FAUX — aucune ligne ne l'affectait et la
// comparaison au swing (toujours +1/-1) la rejetait systématiquement, donc
// l'inside bar ne produisait jamais de signal. La direction est désormais
// affectée dans FindConfirmedSignal, immédiatement après la résolution du
// swing et AVANT tout usage de direction (cassure, follow-through,
// stop). FindPattern continue de retourner direction = 0 pour l'inside bar :
// ce contrat est documenté ici et consommé par l'appelant.
bool FindPattern(const int i, const int rates_total,
                 const double &open[], const double &high[],
                 const double &low[], const double &close[],
                 const bool allowInsideBar,
                 int &direction, int &patternLength, string &patternName)
{
   direction = 0;
   patternLength = 0;
   patternName = "";

   if(i + 1 < rates_total)
   {
      if(IsHaramiCross(i, open, high, low, close, direction))
      {
         patternLength = 2;
         patternName = direction > 0 ? "Harami Cross haussier" : "Harami Cross baissier";
         return true;
      }
      if(allowInsideBar && IsInsideBar(i, high, low))
      {
         patternLength = 2;
         patternName = "Inside bar";
         return true;
      }
      if(FindTweezers(i, open, high, low, close, direction))
      {
         patternLength = 2;
         patternName = direction > 0 ? "Creux en pinces" : "Sommet en pinces";
         return true;
      }
      if(IsBullishEngulfing(i, open, close))
      {
         direction = 1; patternLength = 2;
         patternName = "Englobante haussiere";
         return true;
      }
      if(IsBearishEngulfing(i, open, close))
      {
         direction = -1; patternLength = 2;
         patternName = "Englobante baissiere";
         return true;
      }
      if(IsBullishHarami(i, open, close))
      {
         direction = 1; patternLength = 2; patternName = "Harami haussier";
         return true;
      }
      if(IsBearishHarami(i, open, close))
      {
         direction = -1; patternLength = 2; patternName = "Harami baissier";
         return true;
      }
      if(IsPiercingLine(i, open, close))
      {
         direction = 1; patternLength = 2; patternName = "Penetrante haussiere";
         return true;
      }
      if(IsDarkCloudCover(i, open, close))
      {
         direction = -1; patternLength = 2; patternName = "Nuage noir";
         return true;
      }
   }

   return false;
}

// Indice de la bougie close INVALIDE la plus récente, ou rates_total quand
// tout l'historique chargé est sain. Les bougies d'indice strictement
// inférieur sont donc exploitables.
//
// BuildSessionVwap et BuildStructuralSwings parcouraient chacun tout
// l'historique et renvoyaient false dès la PREMIÈRE bougie aberrante
// rencontrée. UNE bougie corrompue n'importe où dans l'historique chargé
// supprimait donc tous les signaux de l'unite de temps, indefiniment, avec
// pour seule trace une ligne de journal par minute : rien ne distinguait cette
// panne définitive d'une attente de données passagère. Or les bougies plus
// RÉCENTES que la bougie fautive sont parfaitement exploitables ; seule la
// partie plus ancienne est perdue. Les deux séries sont désormais reconstruites
// sur [1 ; limite - 1] au lieu d'échouer en bloc.
//
// Le test low <= 0 est CONSERVE : la valeur 0.0 est la sentinelle « pas
// d'extrême » du port ZigZag, donc un instrument capable de coter zéro ou un
// prix négatif n'est pas pris en charge par cette structure, et une lecture à
// 0.0 reste par ailleurs le garde-fou contre un tampon non calcule.
// Ce balayage est identique pour BuildSessionVwap et BuildStructuralSwings :
// dans une meme passe d'OnCalculate, les deux recoivent exactement les memes
// tableaux time[], high[], low[] et close[]. Il tournait pourtant DEUX fois
// par bougie nouvelle, chaque fois sur TOUT l'historique, les deux caches de
// serie etant alors invalides (time[1] a change). Le resultat est desormais
// memorise, et OnCalculate remet SwUsableHistoryCachedRates a zero au debut
// de chaque passe : c'est cette remise a zero qui rend la memorisation sure,
// pas la cle. Sans elle, un historique corrige par le courtier - prix revise
// sans qu'aucun horodatage bouge - reutiliserait une borne obsolete, donc
// exactement le cas que ce balayage existe pour detecter.
int SwUsableHistoryCachedRates = 0;
int SwUsableHistoryCachedLimit = 0;

int SwUsableHistoryLimit(const int rates_total, const datetime &time[],
                         const double &high[], const double &low[], const double &close[])
{
   if(rates_total > 0 && SwUsableHistoryCachedRates == rates_total)
      return SwUsableHistoryCachedLimit;
   for(int bar = 1; bar < rates_total; ++bar)
      if(time[bar] <= 0 || !MathIsValidNumber(high[bar]) || !MathIsValidNumber(low[bar])
         || !MathIsValidNumber(close[bar]) || high[bar] == EMPTY_VALUE
         || low[bar] == EMPTY_VALUE || close[bar] == EMPTY_VALUE
         || low[bar] <= 0.0 || high[bar] < low[bar]
         || close[bar] < low[bar] || close[bar] > high[bar])
      {
         // Nommer la bougie fautive : sans elle le message ne permettait pas de
         // distinguer une corruption d'historique d'une attente de données.
         // Une fois par minute au plus, le balayage ayant lieu à chaque
         // recalcul complet.
         datetime now = TimeLocal();
         if(!SwHistoryWarned || now - SwHistoryWarningAt >= 60 || now < SwHistoryWarningAt)
         {
            SwHistoryWarned = true;
            SwHistoryWarningAt = now;
            PrintFormat("SilentWolf : bougie %d invalide (%s) : O/H/L/C %s / %s / %s ; "
                        + "historique exploitable limité aux %d bougies plus récentes.",
                        bar, TimeToString(time[bar], TIME_DATE | TIME_MINUTES),
                        DoubleToString(high[bar], _Digits), DoubleToString(low[bar], _Digits),
                        DoubleToString(close[bar], _Digits), bar - 1);
         }
         SwUsableHistoryCachedRates = rates_total;
         SwUsableHistoryCachedLimit = bar;
         return bar;
      }
   SwUsableHistoryCachedRates = rates_total;
   SwUsableHistoryCachedLimit = rates_total;
   return rates_total;
}

// Un seul passage chronologique ; le cumul repart au début de chaque séance
// d'ancrage, jour, semaine ou mois selon SwVwapAnchorMode. Seules les bougies
// closes sont renseignées.
bool BuildSessionVwap(const int rates_total, const datetime &time[], const double &high[],
                      const double &low[], const double &close[], const long &tick_volume[],
                      const bool fullRecalculation)
{
   if(rates_total < 2)
      return false;
   int anchorMode = SwVwapAnchorMode();
   // Le cache ne compare pas chaque bougie close, contrairement aux swings
   // structurels : une correction d'historique n'est pas notifiée ici, donc
   // tout recalcul complet reconstruit la série plutôt que de la réutiliser.
   // Un changement d'ancrage invalide le cache : la série entière change.
   if(!fullRecalculation && SwVwapCachedRates == rates_total
      && SwVwapCachedBarTime == time[1] && SwVwapCachedAnchor == anchorMode
      && ArraySize(SwVwapValue) == rates_total && ArraySize(SwVwapClose) == rates_total)
      return true;
   SwVwapCachedRates = 0;
   SwVwapCachedBarTime = 0;
   SwVwapCachedAnchor = -1;
   if(ArrayResize(SwVwapValue, rates_total) != rates_total
      || ArrayResize(SwVwapClose, rates_total) != rates_total)
      return false;
   ArrayInitialize(SwVwapValue, EMPTY_VALUE);
   ArrayInitialize(SwVwapClose, EMPTY_VALUE);
   long anchor = 0;
   bool anchorKnown = false;
   double priceVolume = 0.0, volume = 0.0;
   // Seule la bougie de confirmation elle-même rend la série inutilisable : au
   // delà, la partie récente de l'historique garde son VWAP et les bougies
   // perdues restent à EMPTY_VALUE, donc sans signal.
   int usableLimit = SwUsableHistoryLimit(rates_total, time, high, low, close);
   if(usableLimit < 2)
   {
      ReportDataIssue("données VWAP invalides");
      return false;
   }
   for(int bar = usableLimit - 1; bar >= 1; --bar)
   {
      long barAnchor = SwVwapAnchorKey(time[bar], anchorMode);
      if(barAnchor < 0)
      {
         ReportDataIssue("horodatage VWAP invalide");
         return false;
      }
      if(!anchorKnown || barAnchor != anchor)
      {
         anchor = barAnchor;
         anchorKnown = true;
         priceVolume = 0.0;
         volume = 0.0;
      }
      double barVolume = (double)tick_volume[bar];
      if(barVolume > 0.0)
      {
         priceVolume += (high[bar] + low[bar] + close[bar]) / 3.0 * barVolume;
         volume += barVolume;
      }
      SwVwapClose[bar] = close[bar];
      // Une séance encore sans aucun tick ne donne pas de VWAP : la bougie
      // reste EMPTY_VALUE et le signal sera relancé, pas filtré à tort.
      if(volume > 0.0)
         SwVwapValue[bar] = priceVolume / volume;
   }
   SwVwapCachedRates = rates_total;
   SwVwapCachedBarTime = time[1];
   SwVwapCachedAnchor = anchorMode;
   return true;
}

// Détection ZigZag des sommets et creux. Port de l'algorithme ZigZag de
// MetaQuotes : extrême de la fenêtre fixe des InpZigZagDepth dernières
// bougies, dégroupement InpZigZagBackstep, puis alternance sommet / creux.
// Le réglage « Deviation » de MetaQuotes n'est pas porté : voir plus bas, il
// ne peut pas changer la sortie.
//
// Référence : ZigZag.mq5 livré avec MetaTrader 5, en-tête « Copyright
// 2000-2026, MetaQuotes Ltd. », Depth 12, Deviation 5, Backstep 3. Lu sur
// deux miroirs GitHub d'une installation standard, octet pour octet
// identiques ; mql5.com est inaccessible depuis l'environnement de
// développement, c'est donc une source secondaire, mais il s'agit du fichier
// du fournisseur. Correspondance vérifiée ligne par ligne avec la boucle
// « searching for high and low extremes » de ce fichier, y compris le sens
// de parcours : l'officiel indexe en chronologique croissant et regarde
// shift - back, ce port indexe en série décroissante et regarde bar + back,
// les deux désignant les bougies PLUS ANCIENNES, et la fenêtre Lowest/Highest
// y remonte le temps sur Depth bougies finissant à la bougie courante.
//
// Contrat de sortie inchangé : StructuralDirection[r] porte le côté libéré à la
// bougie de confirmation r (-1 sommet, +1 creux) et StructuralExtremeIndex[r]
// l'indice de l'extrême, toujours plus ancien que r.
//
// ZigZag repeint. Deux mécanismes y contribuent et sont tous deux neutralisés
// ici, au prix d'un retard mesuré :
//   1. la jambe en cours glisse tant que l'extrême opposé n'est pas confirmé ;
//      un extrême n'est donc publié qu'à cette confirmation ;
//   2. le dégroupement Backstep efface un extrême candidat jusqu'à
//      InpZigZagBackstep bougies APRÈS l'avoir posé ; aucune libération n'est
//      donc publiée sur les InpZigZagBackstep dernières bougies closes, qui ne
//      sont pas encore figées.
// Par défaut InpZigZagBackstep vaut 0 : publication immédiate, sans retard et
// sans dégroupement, une libération publiée ne changeant alors plus jamais. Le
// porter à N active le dégroupement et retarde toute libération de N bougies
// closes, le temps que les extrêmes candidats soient figés.
//
// La valeur 0.0 sert de sentinelle « pas d'extrême » dans l'algorithme
// d'origine : un prix nul ou négatif est refusé comme donnée invalide.
bool BuildStructuralSwings(const int rates_total, const datetime &time[], const double &high[],
                           const double &low[], const double &close[],
                           const bool fullRecalculation)
{
   // Le cache ne compare pas chaque bougie close : une correction d'historique
   // n'est pas notifiée ici, donc tout recalcul complet reconstruit la série.
   if(!fullRecalculation && rates_total >= 2 && StructuralCachedRates == rates_total
      && StructuralCachedBarTime == time[1] && StructuralCachedPoint == _Point
      && ArraySize(StructuralDirection) == rates_total
      && ArraySize(StructuralExtremeIndex) == rates_total)
      return true;
   StructuralCachedRates = 0;
   StructuralCachedBarTime = 0;
   if(InpZigZagDepth < 2 || InpZigZagBackstep < 0
      || InpZigZagBackstep >= InpZigZagDepth)
   {
      ReportDataIssue("paramètres ZigZag invalides");
      return false;
   }
   if(ArrayResize(StructuralDirection, rates_total) != rates_total
      || ArrayResize(StructuralExtremeIndex, rates_total) != rates_total)
      return false;
   ArrayInitialize(StructuralDirection, 0);
   ArrayInitialize(StructuralExtremeIndex, -1);
   if(rates_total < 2)
      return true;
   double pivotHigh[], pivotLow[];
   if(ArrayResize(pivotHigh, rates_total) != rates_total
      || ArrayResize(pivotLow, rates_total) != rates_total)
      return false;
   ArrayInitialize(pivotHigh, 0.0);
   ArrayInitialize(pivotLow, 0.0);
   // Ce portage n'a PAS de réglage « Deviation ». Le ZigZag de MetaQuotes en
   // porte un, mais il ne peut pas changer la sortie, et ce n'est pas un
   // défaut du portage : un pivot n'est inscrit que si la bougie courante EST
   // l'extrême de sa fenêtre, auquel cas l'écart testé vaut exactement zéro,
   // jamais supérieur à une déviation positive ou nulle. Le test ne peut donc
   // qu'empêcher la boucle de dégroupement de tourner, jamais refuser un
   // pivot. Et cette boucle sautée n'efface jamais un pivot de moins :
   //   pour que le dégroupement efface pivotLow[pos] depuis la bougie `bar`,
   //   il faut pos dans [bar+1, bar+Backstep], donc dans la fenêtre de `bar`,
   //   et low[pos] strictement au-dessus du minimum de cette fenêtre. Ce
   //   minimum est alors atteint à un indice m avec bar <= m < pos, et m est
   //   nécessairement l'extrême de SA propre fenêtre — sinon un creux plus bas
   //   tomberait aussi dans la fenêtre de pos et pivotLow[pos] serait nul.
   //   L'écart testé en m vaut donc zéro : la boucle y tourne quelle que soit
   //   la déviation et y efface déjà pivotLow[pos]. Le passage sur `bar` ne
   //   peut être que redondant. Raisonnement symétrique côté sommets.
   // Retirer le réglage revient à le fixer à l'infini, cas couvert par le
   // test de la suite structurelle : il compare ce portage à une
   // transcription indépendante de ZigZag.mq5 qui, elle, garde le paramètre,
   // et les deux sorties coïncident pour toutes les déviations essayées.
   double lastLowFound = 0.0, lastHighFound = 0.0;

   // Une bougie corrompue borne l'historique exploitable au lieu de supprimer
   // toute la structure : les pivots et les libérations sont reconstruits sur
   // la partie récente, les indices perdus gardent 0 / -1, donc « pas de
   // pivot » et « pas de libération ».
   int usableLimit = SwUsableHistoryLimit(rates_total, time, high, low, close);
   if(usableLimit < 2)
   {
      ReportDataIssue("données de structure invalides");
      return false;
   }

   // Phase 1 : extrêmes candidats. Seules les bougies closes participent.
   for(int bar = usableLimit - 1; bar >= 1; --bar)
   {
      int windowEnd = MathMin(usableLimit - 1, bar + InpZigZagDepth - 1);
      double lowest = low[bar], highest = high[bar];
      for(int w = bar + 1; w <= windowEnd; ++w)
      {
         lowest = MathMin(lowest, low[w]);
         highest = MathMax(highest, high[w]);
      }
      double extremum = lowest;
      if(extremum == lastLowFound)
         extremum = 0.0;
      else
      {
         lastLowFound = extremum;
         for(int back = 1; back <= InpZigZagBackstep; ++back)
         {
            int pos = bar + back;
            if(pos >= usableLimit)
               break;
            if(pivotLow[pos] != 0.0 && pivotLow[pos] > extremum)
               pivotLow[pos] = 0.0;
         }
      }
      pivotLow[bar] = low[bar] == extremum ? extremum : 0.0;
      extremum = highest;
      if(extremum == lastHighFound)
         extremum = 0.0;
      else
      {
         lastHighFound = extremum;
         for(int back = 1; back <= InpZigZagBackstep; ++back)
         {
            int pos = bar + back;
            if(pos >= usableLimit)
               break;
            if(pivotHigh[pos] != 0.0 && pivotHigh[pos] < extremum)
               pivotHigh[pos] = 0.0;
         }
      }
      pivotHigh[bar] = high[bar] == extremum ? extremum : 0.0;
   }

   // Phase 2 : alternance sommet / creux et publication des libérations.
   int lookFor = 0;
   int lastLowPos = -1, lastHighPos = -1;
   double lowValue = 0.0, highValue = 0.0;
   int stopBar = 1 + InpZigZagBackstep;
   for(int bar = usableLimit - 1; bar >= stopBar; --bar)
   {
      switch(lookFor)
      {
         case 0:
            if(pivotHigh[bar] != 0.0)
            {
               highValue = pivotHigh[bar];
               lastHighPos = bar;
               lookFor = -1;
            }
            if(pivotLow[bar] != 0.0)
            {
               lowValue = pivotLow[bar];
               lastLowPos = bar;
               lookFor = 1;
            }
            break;
         case 1:
            // Le creux glisse tant qu'aucun sommet ne le fige : rien n'est publié.
            if(pivotLow[bar] != 0.0 && pivotLow[bar] < lowValue && pivotHigh[bar] == 0.0)
            {
               lastLowPos = bar;
               lowValue = pivotLow[bar];
            }
            if(pivotHigh[bar] != 0.0 && pivotLow[bar] == 0.0)
            {
               if(lastLowPos > bar)
               {
                  StructuralDirection[bar] = 1;
                  StructuralExtremeIndex[bar] = lastLowPos;
               }
               highValue = pivotHigh[bar];
               lastHighPos = bar;
               lookFor = -1;
            }
            break;
         case -1:
            if(pivotHigh[bar] != 0.0 && pivotHigh[bar] > highValue && pivotLow[bar] == 0.0)
            {
               lastHighPos = bar;
               highValue = pivotHigh[bar];
            }
            if(pivotLow[bar] != 0.0 && pivotHigh[bar] == 0.0)
            {
               if(lastHighPos > bar)
               {
                  StructuralDirection[bar] = -1;
                  StructuralExtremeIndex[bar] = lastHighPos;
               }
               lowValue = pivotLow[bar];
               lastLowPos = bar;
               lookFor = 1;
            }
            break;
      }
   }
   StructuralCachedRates = rates_total;
   StructuralCachedBarTime = time[1];
   StructuralCachedPoint = _Point;
   return true;
}

bool FindPatternSwingDirection(const int patternIndex, const int patternLength,
                               const int rates_total,
                               const double &high[], const double &low[],
                               int &direction)
{
   direction = 0;
   int first = patternIndex + patternLength - 1;
   int confirmation = patternIndex - 1;
   if(patternLength < 1 || confirmation < 1 || first >= rates_total
      || confirmation >= ArraySize(StructuralDirection))
      return false;
   for(int event = confirmation; event < first; ++event)
   {
      int extreme = StructuralExtremeIndex[event];
      if(extreme >= patternIndex && extreme <= first)
      {
         direction = StructuralDirection[event];
         if(direction != 0)
            return true;
      }
   }
   return false;
}

bool FindSinglePinBar(const int i, const int rates_total,
                      const double &open[], const double &high[],
                      const double &low[], const double &close[],
                      int &direction, string &patternName)
{
   direction = 0;
   patternName = "";
   double body = CandleBody(i, open, close);
   double range = CandleRange(i, high, low);
   if(range <= 0.0)
      return false;
   double tick = SwTickSize();
   if(tick <= 0.0)
      tick = _Point;
   double ratioBody = EffectiveBody(body);

   double upper = UpperWick(i, open, close, high);
   double lower = LowerWick(i, open, close, low);
   double bodyLow = MathMin(open[i], close[i]);
   double bodyHigh = MathMax(open[i], close[i]);
   double midpoint = (high[i] + low[i]) / 2.0;

   bool lowerWickPin = lower > InpWickBodyRatio * ratioBody
      && bodyLow > midpoint;
   bool upperWickPin = upper > InpWickBodyRatio * ratioBody
      && bodyHigh < midpoint;
   bool dragonflyDoji = body <= tick && upper <= tick && lower > range * 0.5;
   bool gravestoneDoji = body <= tick && lower <= tick && upper > range * 0.5;

   if(!lowerWickPin && !upperWickPin)
      return false;
   CandidatePatternFound = true;
   if(!(lowerWickPin && PassesWickGeometry(lower, upper, range))
      && !(upperWickPin && PassesWickGeometry(upper, lower, range)))
   {
      CandidateRejection = REJECT_GEOMETRY;
      return false;
   }
   lowerWickPin = lowerWickPin && PassesWickGeometry(lower, upper, range);
   upperWickPin = upperWickPin && PassesWickGeometry(upper, lower, range);

   int patternSwingDirection;
   if(!FindPatternSwingDirection(i, 1, rates_total, high, low,
                                 patternSwingDirection))
   {
      CandidateRejection = REJECT_SWING;
      return false;
   }

   direction = patternSwingDirection;
   if(direction > 0)
      patternName = lowerWickPin ? (dragonflyDoji ? "Doji dragon" : "Marteau")
                                 : "Marteau inversé";
   else
      patternName = upperWickPin ? (gravestoneDoji ? "Doji pierre tombale" : "Etoile filante")
                                 : "Pendu";
   return true;
}

// Marubozu « équivalent » : corps dominant et mèches négligeables sur la figure
// fusionnée. Les deux seuils sont complémentaires (corps >= InpMarubozuBodyRatio
// et chaque mèche <= InpMarubozuWickRatio de l'amplitude, 0.80 + 0.10 + 0.10 = 1).
// Ce sont des conventions de lecture paramétrables, pas une définition normative.
// Géométrie marubozu sur des valeurs scalaires. Isolée pour que la détection
// de pattern et l'alerte EMA appliquent exactement les mêmes seuils.
bool SwIsMarubozuGeometry(const double openPrice, const double highPrice,
                          const double lowPrice, const double closePrice,
                          const int direction)
{
   if(direction != 1 && direction != -1)
      return false;
   double range = highPrice - lowPrice;
   if(range <= 0.0)
      return false;
   // Le corps doit aller dans le sens du signal : un marubozu baissier ne
   // valide pas un achat.
   if(direction * (closePrice - openPrice) <= 0.0)
      return false;
   if(MathAbs(closePrice - openPrice) < range * InpMarubozuBodyRatio)
      return false;
   double upper = highPrice - MathMax(openPrice, closePrice);
   double lower = MathMin(openPrice, closePrice) - lowPrice;
   double maxWick = range * InpMarubozuWickRatio;
   return upper <= maxWick && lower <= maxWick;
}

bool IsMarubozuCandle(const int i, const int patternLength, const int direction,
                      const double &open[], const double &high[],
                      const double &low[], const double &close[])
{
   if((direction != 1 && direction != -1) || patternLength < 1)
      return false;
   int first = i + patternLength - 1;
   double fusedHigh, fusedLow;
   PatternExtremes(i, first, high, low, fusedHigh, fusedLow);
   return SwIsMarubozuGeometry(open[first], fusedHigh, fusedLow, close[i], direction);
}

// Marubozu d'une seule bougie : le sens vient du corps.
bool FindSingleMarubozu(const int i, const double &open[], const double &high[],
                        const double &low[], const double &close[], int &direction)
{
   direction = 0;
   int side = close[i] > open[i] ? 1 : (close[i] < open[i] ? -1 : 0);
   if(side == 0 || !IsMarubozuCandle(i, 1, side, open, high, low, close))
      return false;
   direction = side;
   return true;
}

bool IsConfirmedPinBar(const int i, const int patternLength,
                       const int direction, string &pinShape,
                       const double &open[], const double &high[],
                       const double &low[], const double &close[])
{
   pinShape = "";
   int first = i + patternLength - 1;
   double fusedOpen = open[first];
   double fusedClose = close[i];
   double fusedHigh, fusedLow;
   PatternExtremes(i, first, high, low, fusedHigh, fusedLow);

   double body = MathAbs(fusedClose - fusedOpen);
   double range = fusedHigh - fusedLow;
   if(range <= 0.0)
      return false;
   double tick = SwTickSize();
   if(tick <= 0.0)
      tick = _Point;
   double ratioBody = EffectiveBody(body);

   double midpoint = (fusedHigh + fusedLow) / 2.0;
   double upper = fusedHigh - MathMax(fusedOpen, fusedClose);
   double lower = MathMin(fusedOpen, fusedClose) - fusedLow;
   bool dragonflyDoji = patternLength == 1 && body <= tick && upper <= tick
                        && lower > range * 0.5;
   bool gravestoneDoji = patternLength == 1 && body <= tick && lower <= tick
                         && upper > range * 0.5;

   bool lowerWickPin = fusedOpen > midpoint && fusedClose > midpoint
      && lower > InpWickBodyRatio * ratioBody;
   bool upperWickPin = fusedOpen < midpoint && fusedClose < midpoint
      && upper > InpWickBodyRatio * ratioBody;
   if((lowerWickPin || upperWickPin)
      && !(lowerWickPin && PassesWickGeometry(lower, upper, range))
      && !(upperWickPin && PassesWickGeometry(upper, lower, range)))
   {
      CandidateRejection = REJECT_GEOMETRY;
      return false;
   }
   lowerWickPin = lowerWickPin && PassesWickGeometry(lower, upper, range);
   upperWickPin = upperWickPin && PassesWickGeometry(upper, lower, range);

   if(direction > 0 && lowerWickPin && lower > range * 0.5)
      pinShape = dragonflyDoji ? "Doji dragon" : "Marteau";
   else if(direction > 0 && upperWickPin && upper > range * 0.5)
      pinShape = "Marteau inversé";
   else if(direction < 0 && upperWickPin && upper > range * 0.5)
      pinShape = gravestoneDoji ? "Doji pierre tombale" : "Etoile filante";
   else if(direction < 0 && lowerWickPin && lower > range * 0.5)
      pinShape = "Pendu";

   return pinShape != "";
}

bool IsFollowThroughCandle(const int i, const int direction,
                           const double &open[], const double &high[],
                           const double &low[], const double &close[])
{
   double body = CandleBody(i, open, close);
   double range = CandleRange(i, high, low);
   if(body <= 0.0 || range <= 0.0 || body <= range - body)
      return false;

   if(direction > 0)
      return close[i] > open[i];

   return close[i] < open[i];
}

// A3 : la contrainte de cassure s'applique aux Harami (comportement inchangé)
// ET aux inside bars : close de la confirmation au-delà de l'extrême du
// pattern. Pour une inside bar, les extrêmes du pattern sont ceux de la
// MÈRE. Les autres patterns ne sont concernés que si
// InpRequireCloseBeyondPattern = true (C4, inchangé).
bool IsHaramiConfirmationBreakout(const int confirmationIndex,
                                  const int patternIndex,
                                  const int patternLength,
                                  const int direction,
                                  const string patternName,
                                  const double &high[], const double &low[],
                                  const double &close[])
{
   bool requireBreakout = InpRequireCloseBeyondPattern; // C4
   // A3 : Harami et inside bar exigent TOUJOURS la cassure.
   if(StringFind(patternName, "Harami") == 0 || IsInsideBarName(patternName))
      requireBreakout = true;

   if(!requireBreakout)
      return true;

   int patternEnd = patternIndex + patternLength - 1;
   double patternHigh, patternLow;
   PatternExtremes(patternIndex, patternEnd, high, low, patternHigh, patternLow);

   if(direction > 0)
      return close[confirmationIndex] > patternHigh;
   return close[confirmationIndex] < patternLow;
}

// C10 : lecture d'un buffer d'indicateur avec remontée d'erreur explicite.
// Source : « CopyBuffer - Timeseries and Indicators Access - MQL5 Reference »
// (https://www.mql5.com/en/docs/series/copybuffer, consultée le 2026-11-12) :
// « Returns the copied data count or -1 in case of an error » et, pour un
// indicateur, « if requested timeseries are not yet built [...] the function
// will immediately return -1 ». Toute lecture courte est donc un échec.
//
// P4 : trois états. BarsCalculated(handle) <= 0 -> PENDING (série pas encore
// calculée, ou erreur). Source : « BarsCalculated - Timeseries and Indicators
// Access - MQL5 Reference » (https://www.mql5.com/en/docs/series/barscalculated,
// consultée le 2026-11-12) : « Returns the amount of calculated data in the
// indicator buffer or -1 in the case of error (data not calculated yet) ».
// `ratesTotal` n'est volontairement PAS comparé à BarsCalculated : une valeur
// récente exploitable est acceptée même si l'historique ancien n'est pas encore
// calculé. Le paramètre reste dans la signature pour les appelants, mais il
// n'est pas lu ici. Lecture courte -> PENDING. Valeur vide (ou non strictement
// positive quand requirePositive) sur une série calculée -> UNAVAILABLE : rejet
// sans relance ni trace.
//
// Limite assumée : la page « iATR - Technical Indicators - MQL5 Reference »
// (https://www.mql5.com/en/docs/indicators/iatr, consultée le 2026-11-12) ne
// documente NI le nombre de valeurs valides NI l'absence de valeur sur les
// ma_period premières barres ; point NON VÉRIFIÉ dans la doc officielle.
//
// contextOnly route l'echec vers le canal CONTEXTE au lieu du canal SIGNAL,
// exactement comme SwEntryConvergence le fait deja. Un appelant hors
// OnCalculate - l'alerte EMA, qui tourne sur le minuteur - ne doit pas armer
// une relance du calcul des signaux ni poser un trou d'historique : il
// retente de lui-meme. Par defaut faux, donc aucun appelant existant ne
// change de comportement.
ENUM_INDICATOR_READ ReadIndicatorBuffer(const int handle, const int barIndex,
                                        const int ratesTotal, double &value,
                                        const string context,
                                        const bool requirePositive, const int confirmationIndex = 0,
                                        const bool contextOnly = false)
{
   value = EMPTY_VALUE;
   if(handle == INVALID_HANDLE)
   {
      SwConvergenceDataFailure(context + " : handle invalide", confirmationIndex,
                               contextOnly, true);
      return INDICATOR_READ_PENDING;
   }

   int calculated = BarsCalculated(handle);
   if(calculated <= 0)
   {
      SwConvergenceDataFailure(context + " : indicateur pas encore calculé",
                               confirmationIndex, contextOnly, true);
      return INDICATOR_READ_PENDING;
   }

   double buffer[1];
   if(CopyBuffer(handle, 0, barIndex, 1, buffer) != 1)
   {
      SwConvergenceDataFailure(context, confirmationIndex, contextOnly, false);
      return INDICATOR_READ_PENDING;
   }

   if(buffer[0] == EMPTY_VALUE || !MathIsValidNumber(buffer[0])
      || (requirePositive && buffer[0] <= 0.0))
   {
      if(confirmationIndex > 1 || contextOnly)
         SwConvergenceDataFailure(context, confirmationIndex, contextOnly, false);
      return INDICATOR_READ_UNAVAILABLE;
   }

   value = buffer[0];
   return INDICATOR_READ_OK;
}

// C13 : stop calculé AVANT le tracé de la flèche (exigence C3).
bool CalculateStopPrice(const int confirmationIndex, const int pinBarIndex, const int patternLength,
                        const int direction, const int ratesTotal,
                        const double &high[],
                        const double &low[], double &stopPrice, double &spreadPrice)
{
   spreadPrice = 0.0;
   if(direction < 0)
   {
      int spread[1];
      ResetLastError();
      if(CopySpread(_Symbol, _Period, confirmationIndex, 1, spread) != 1 || spread[0] < 0)
      {
         ReportSignalReadFailure("spread historique de confirmation", confirmationIndex);
         return false;
      }
      spreadPrice = spread[0] * _Point;
   }
   int first = pinBarIndex + patternLength - 1;
   double patternHigh, patternLow;
   PatternExtremes(pinBarIndex, first, high, low, patternHigh, patternLow);

   double buffer = InpStopBufferPoints * _Point;
   if(InpStopBufferMode == STOP_BUFFER_ATR)
   {
      double atrValue;
      // P4 : un ATR structurellement absent rend le stop incalculable mais
      // ne déclenche plus de relance.
      if(ReadIndicatorBuffer(AtrHandle, pinBarIndex, ratesTotal, atrValue,
                             "ATR stop", true, confirmationIndex) != INDICATOR_READ_OK)
         return false;
      buffer = atrValue * InpAtrMultiplier;
   }

   stopPrice = direction > 0 ? patternLow - buffer : patternHigh + buffer + spreadPrice;
   return true;
}

// C6 : filtre de taille. InpMinRangeAtr = 0 désactive le filtre.
// A7 : pour une inside bar, le range du pattern étant celui de la mère (les
// extrêmes fusionnés sont ceux de la mère), le filtre s'applique de fait au
// range de la mère, sans code dédié.
bool PassesMinRangeFilter(const int patternIndex, const int patternLength,
                          const int ratesTotal, const int confirmationIndex,
                          const double &high[], const double &low[],
                          ENUM_REJECTION_REASON &rejection,
                          const bool contextOnly = false)
{
   rejection = REJECT_NONE;
   if(InpMinRangeAtr <= 0.0)
      return true;

   double atrValue;
   if(ReadIndicatorBuffer(AtrHandle, patternIndex, ratesTotal, atrValue,
                          "ATR filtre range", true, confirmationIndex,
                          contextOnly) != INDICATOR_READ_OK)
   {
      rejection = REJECT_DATA;
      return false;
   }

   double patternHigh, patternLow;
   PatternExtremes(patternIndex, patternIndex + patternLength - 1, high, low,
                   patternHigh, patternLow);
   if((patternHigh - patternLow) < InpMinRangeAtr * atrValue)
   {
      rejection = REJECT_RANGE;
      return false;
   }
   return true;
}

// Avertissement de spread, limité à une ligne par minute : le balayage appelle
// SwBarSpreadPoints une fois par bougie candidate.
datetime SwSpreadWarningAt = 0;
bool SwSpreadWarned = false;

void SwWarnSpreadAnomaly(const string detail)
{
   datetime now = TimeLocal();
   if(!SwSpreadWarned || now - SwSpreadWarningAt >= 60 || now < SwSpreadWarningAt)
   {
      SwSpreadWarned = true;
      SwSpreadWarningAt = now;
      Print("SilentWolf : ", detail, " ; risque calculé sans spread pour cette bougie.");
   }
}

// Spread ENREGISTRE POUR UNE BOUGIE, en points, lu dans le tableau spread[]
// que MT5 fournit a OnCalculate. Gratuit : aucun appel d'API, contrairement au
// CopySpread de CalculateStopPrice.
//
// Ce tableau est indexe en SERIE par OnCalculate, comme high[] et low[], donc
// spread[index] est bien la bougie index. Sans ce ArraySetAsSeries le tableau
// serait indexe en chronologique, 0 etant la plus ancienne, et la valeur lue
// viendrait silencieusement d'une autre bougie.
//
// Un spread NUL est une lecture légitime : des flux et des indices synthétiques
// le rapportent ainsi. Un indice hors bornes ou une valeur négative, non : les
// deux étaient ramenés à zéro sans un mot, donc un risque sous-estimé sans
// aucune trace. Ils sont désormais signalés, une fois par minute au plus,
// cette fonction etant appelée par bougie candidate.
long SwBarSpreadPoints(const int &spread[], const int index, const int ratesTotal)
{
   if(index < 0 || index >= ratesTotal || index >= ArraySize(spread))
   {
      SwWarnSpreadAnomaly(StringFormat("indice de spread hors bornes : %d (bougies %d, tableau %d)",
                                       index, ratesTotal, ArraySize(spread)));
      return 0;
   }
   int value = spread[index];
   if(value < 0)
   {
      SwWarnSpreadAnomaly(StringFormat("spread négatif sur la bougie %d : %d points",
                                       index, value));
      return 0;
   }
   return (long)value;
}

// Distance de risque en prix : entree-stop, plus le spread de la bougie de
// confirmation si InpIncludeSpreadInRisk est actif. Source unique pour
// EstimateLoss et pour ContextTargetPrice, afin que le TP soit toujours a
// exactement deux fois le risque affiche dans le panneau : sans cela le risque
// incluait le spread et le gain non, et le rapport affiche valait moins de
// 1 pour 2.
//
// C12 : le spread est exprime en points, converti en prix par _Point.
// Desactive par defaut.
//
// POURQUOI LE SPREAD DE LA BOUGIE ET NON SYMBOL_SPREAD. Cette fonction lisait
// SYMBOL_SPREAD, le spread de l'instant, applique a TOUS les signaux : lors
// d'un recalcul complet, un signal vieux de trois mois recevait le spread
// d'aujourd'hui. Et comme le TP vaut deux fois cette distance, le TP d'un
// signal deja publie se deplacait a chaque recalcul. Le spread enregistre
// d'une bougie close, lui, ne change plus : le TP est desormais STABLE, et la
// valeur utilisee est celle qui avait cours au moment du signal. La reserve
// qui figurait ici est donc levee, elle n'est plus une consequence acceptee.
//
// PLAFOND. Sans borne, un spread aberrant - ouverture, annonce, week-end sur
// un synthetique, ou un broker qui elargit - gonfle le risque ET eloigne le
// TP d'autant, puisque le TP vaut deux fois cette distance. La contribution
// du spread est donc plafonnee a la distance entree-stop elle-meme : le
// risque affiche ne peut pas plus que doubler, ni le TP s'eloigner plus du
// double de sa valeur sans spread.
//
// Pourquoi ce plafond-la, et pas un seuil en points. Un seuil absolu
// demanderait de connaitre le spread normal de chaque symbole, inconnu ici et
// different entre une paire de devises et un indice synthetique ; ce plafond
// s'echelonne tout seul. Un plafond plus serre, a la moitie de la distance
// par exemple, ecreterait des cas legitimes : en scalping, un spread de 3
// points sur un stop de 5 points represente 60 % de la distance et reste
// negociable. A 100 %, le plafond ne mord que si le spread depasse le stop
// entier, ce qui n'est jamais un setup negociable.
//
// Il n'y a volontairement PAS de nouveau parametre : la limite de 64
// parametres de creation des lecteurs internes rend toute insertion dans la
// liste couteuse, elle decale les positions suivantes et invalide les
// fichiers .set existants.
//
// Les deux appelants garantissent une distance strictement positive avant
// d'arriver ici : ContextTargetPrice refuse direction * (entry - stop) <= 0 et
// EstimateLoss refuse un stop du mauvais cote. Le plafond ne peut donc pas
// annuler un spread legitime en ecretant a zero.
//
// LE SPREAD N'EST AJOUTE QU'A L'ACHAT, et c'est une correction. Sur un
// graphique Bid :
//   - A L'ACHAT, la position s'ouvre a l'Ask, soit la cloture Bid affichee
//     plus le spread, et le stop se declenche au Bid. La perte en prix vaut
//     donc |entree - stop| PLUS le spread, qui n'est nulle part ailleurs.
//   - A LA VENTE, la position s'ouvre au Bid, soit exactement la cloture
//     affichee, et le stop se declenche a l'Ask. CalculateStopPrice a deja
//     place le stop vendeur a patternHigh + tampon + spread, c'est-a-dire a un
//     niveau Ask : la perte vaut |entree - stop| tout court.
// L'ajouter des deux cotes le comptait DEUX FOIS a la vente. Le risque affiche
// y etait surevalue, et comme le TP vaut deux fois cette distance, le TP
// vendeur s'eloignait davantage que l'acheteur pour une meme geometrie. Les
// deux sens rendent desormais le meme rapport.
double SwRiskDistance(const double entryPrice, const double stopPrice,
                      const int direction, const long spreadPoints)
{
   double distance = MathAbs(entryPrice - stopPrice);
   if(InpIncludeSpreadInRisk && direction > 0)
   {
      if(spreadPoints > 0)
      {
         double spreadPrice = (double)spreadPoints * _Point;
         if(spreadPrice > distance)
            spreadPrice = distance;
         distance += spreadPrice;
      }
   }
   return distance;
}

double ContextTargetPrice(const double entry, const double stop, const int direction,
                          const long spreadPoints)
{
   if(!MathIsValidNumber(entry) || !MathIsValidNumber(stop)
      || entry == EMPTY_VALUE || stop == EMPTY_VALUE
      || (direction != 1 && direction != -1)
      || direction * (entry - stop) <= 0.0)
      return EMPTY_VALUE;

   double tickSize = SwTickSize();
   if(!MathIsValidNumber(tickSize) || tickSize <= 0.0 || tickSize == EMPTY_VALUE)
      return EMPTY_VALUE;

   // R est la distance de risque telle que le panneau l'affiche, spread
   // compris quand l'option est active ET que le signal est un achat, seul cas
   // ou le spread n'est pas deja dans le stop : le TP vaut donc toujours deux
   // fois le RISQUE MIN affiche, quel que soit le sens. Arrondi vers
   // l'exterieur pour atteindre au moins 2R quand 2R tombe entre deux ticks
   // valides.
   double distance = 2.0 * SwRiskDistance(entry, stop, direction, spreadPoints);
   double rawTarget = entry + direction * distance;
   double ticks = direction > 0 ? MathCeil(rawTarget / tickSize)
                                : MathFloor(rawTarget / tickSize);
   double target = NormalizeDouble(ticks * tickSize, _Digits);
   if(!MathIsValidNumber(target) || direction * (target - entry) <= 0.0)
      return EMPTY_VALUE;

   return target;
}

// Cible unique à 2R, conformément au README : « Le statut du signal suit cette
// cible unique. »
bool ContextTargetsAtSignal(const double entry, const double stop, const int direction,
                            const long spreadPoints, double &tp1)
{
   tp1 = ContextTargetPrice(entry, stop, direction, spreadPoints);
   return tp1 != EMPTY_VALUE && MathIsValidNumber(tp1);
}



// P1 : applyStopCheck pilote le seul contrôle C3. Entrées : true. Sortie :
// false, comme dans l'original. Le stop reste calculé dans les deux cas.
bool IsConfirmedSignalCandidate(const int confirmationIndex,
                             const int ratesTotal,
                             const datetime &time[], const double &open[],
                             const double &high[], const double &low[],
                             const double &close[],
                             const bool applyStopCheck,
                             const int patternIndex, const int patternLength,
                             const int direction, const string &patternName,
                             string &pinShape, double &stopPrice)
{
   stopPrice = EMPTY_VALUE;
   pinShape = "";

   // DEUXIÈME FORME DE SIGNAL : un marubozu qui confirme un alignement NEUF
   // des 3 EMA. Géométrie sans mèche dominante, et aucune exigence de sommet
   // ni de creux structurel, contrairement à la première forme. Il est refusé
   // en détection de sortie (applyStopCheck faux).
   //
   // LE MARUBOZU EST SA PROPRE CONFIRMATION. L'appelant lui passe
   // patternIndex == confirmationIndex : la figure et la bougie d'entrée sont
   // la même, l'entrée vaut donc la clôture du marubozu lui-même et aucune
   // bougie supplémentaire n'est attendue. Les trois contrôles qui portent sur
   // une bougie de confirmation DISTINCTE sont donc sautés plus bas, et le
   // commentaire de chacun dit pourquoi.
   bool marubozu = patternName == "Marubozu";
   if(marubozu)
   {
      if(!applyStopCheck
         || !IsMarubozuCandle(patternIndex, patternLength, direction,
                              open, high, low, close))
      {
         CandidateRejection = REJECT_GEOMETRY;
         return false;
      }
      // Les 3 EMA alignées sur la bougie du marubozu et NON alignées sur la
      // précédente : c'est l'alignement neuf que le marubozu confirme. Un
      // alignement déjà en place ne redonne pas de signal à chaque marubozu.
      int alignedNow = SwEmaAlignment(direction, patternIndex);
      int alignedBefore = SwEmaAlignment(direction, patternIndex + 1);
      if(alignedNow < 0 || alignedBefore < 0)
      {
         SwConvergenceDataFailure("EMA du marubozu", patternIndex, false);
         CandidateRejection = REJECT_DATA;
         return false;
      }
      if(alignedNow == 0 || alignedBefore == 1)
      {
         CandidateRejection = REJECT_GEOMETRY;
         return false;
      }
      // Tous les filtres d'entrée doivent concorder SUR LA BOUGIE DU
      // MARUBOZU : VWAP, Force Index, EMA, Elder Ray et divergence RSI dans le
      // sens du signal. C'est la seule évaluation de convergence de cette
      // forme, puisque la bougie du marubozu est aussi celle de l'entrée.
      if(!SwEntryConvergence(direction, patternIndex, high, low))
         return false;
      pinShape = "Marubozu";
   }
   if(!marubozu
      && !IsConfirmedPinBar(patternIndex, patternLength, direction,
                         pinShape, open, high, low, close))
   {
      CandidateRejection = REJECT_GEOMETRY;
      return false;
   }

   // C6 : filtre de taille (désactivé par défaut).
   ENUM_REJECTION_REASON rangeRejection;
   if(!PassesMinRangeFilter(patternIndex, patternLength, ratesTotal, confirmationIndex, high, low,
                            rangeRejection))
   {
      CandidateRejection = rangeRejection;
      return false;
   }

   // Ces deux contrôles décrivent une bougie de confirmation DISTINCTE de la
   // figure : un corps qui prolonge le mouvement, et une clôture au-delà de
   // l'extrême de la figure. Un marubozu étant sa propre confirmation, ils
   // n'ont pas d'objet pour lui, et la cassure serait même impossible à
   // satisfaire : avec InpRequireCloseBeyondPattern actif, valeur par défaut,
   // elle exigerait close[i] > high[i] à l'achat.
   if(!marubozu
      && (!IsFollowThroughCandle(confirmationIndex, direction, open, high, low, close)
          || !IsHaramiConfirmationBreakout(confirmationIndex, patternIndex,
                                           patternLength, direction, patternName,
                                           high, low, close)))
   {
      CandidateRejection = REJECT_CONFIRMATION;
      return false;
   }
   // C3 : le stop est calculé ici, avant le tracé de la flèche. P1 : le
   // calcul a lieu même quand applyStopCheck est faux (panneau, RISQUE).
   double spreadPrice;
   bool stopReady = CalculateStopPrice(confirmationIndex, patternIndex, patternLength,
                                       direction, ratesTotal,
                                       high, low, stopPrice, spreadPrice);
   if(!stopReady)
   {
      stopPrice = EMPTY_VALUE;
      if(applyStopCheck)
      {
         CandidateRejection = REJECT_DATA;
         return false;
      }
   }

   // C3 : contact strict compte comme invalidation. P1 : ENTRÉES uniquement.
   // Hors marubozu : ce contrôle demande si la bougie de confirmation a viole
   // le stop AVANT l'entrée. Pour un marubozu il n'y a rien entre le signal et
   // l'entrée, et le test serait degenere : le stop valant l'extrême de la
   // figure moins le tampon, low[i] <= low[i] - tampon se reduit a
   // tampon <= 0, donc tout marubozu serait rejete des que le tampon est nul.
   if(stopReady && applyStopCheck && InpRejectIfStopTouched && !marubozu)
   {
      if(direction > 0 && low[confirmationIndex] <= stopPrice)
      {
         CandidateRejection = REJECT_STOP;
         return false;
      }
      if(direction < 0 && high[confirmationIndex] + spreadPrice >= stopPrice)
      {
         CandidateRejection = REJECT_STOP;
         return false;
      }
   }

   // Hors marubozu : second passage des filtres sur la bougie de
   // confirmation. Pour un marubozu ce serait le MÊME appel que celui déjà
   // fait plus haut sur sa propre bougie, donc une évaluation de convergence
   // entière pour rien.
   //
   // CE CONTRÔLE VAUT AUSSI POUR LA RECHERCHE DE SORTIE (applyStopCheck faux).
   // Il était conditionné par applyStopCheck, qui ne concerne pourtant que le
   // contrôle « stop déjà touché » : une SORTIE CONTRAIRE ne passait donc
   // AUCUN filtre d'entrée - ni VWAP, ni Force Index, ni alignement EMA, ni
   // Elder Ray, ni divergence RSI. Une simple pin bar geometrique posee sur un
   // swing, que l'indicateur ne publierait jamais comme signal, suffisait a
   // basculer le panneau en SORTIE CONTRAIRE et à vider ActiveSignalDirection.
   // Une figure contraire qui n'est pas un signal ne doit pas clore un signal.
   if(!marubozu && !SwEntryConvergence(direction, confirmationIndex, high, low))
      return false;

   return true;
}

// P1 : true -> ENTRÉE (C3 appliqué) ; false -> SORTIE (C3 non appliqué).
// Les inside bars sont recherchées uniquement en entrée.
// F1 (CORRECTIF MAJEUR) : pour un pattern inside bar, la direction retournée
// par FindPattern vaut 0 (contrat documenté). Elle est affectée ICI, à partir
// du swing résolu, AVANT la comparaison et AVANT tout usage de direction
// (cassure, follow-through, stop). Sans cela, la comparaison
// patternSwingDirection != direction était vraie systématiquement (le swing
// vaut toujours +1 ou -1 quand il est résolu) et l'inside bar ne produisait
// JAMAIS de signal.
bool FindConfirmedSignal(const int confirmationIndex, const int rates_total,
                         const datetime &time[], const double &open[],
                         const double &high[], const double &low[],
                         const double &close[],
                         const bool applyStopCheck,
                         const bool allowInsideBar,
                         int &direction, int &signalPatternIndex,
                         int &patternLength, string &patternName,
                         double &stopPrice)
{
   stopPrice = EMPTY_VALUE;
   // Sortie definie meme en cas d'echec : un appelant qui lirait l'indice de
   // figure sans verifier le retour ne recupere pas une valeur indeterminee.
   signalPatternIndex = -1;
   if(confirmationIndex < 1)
      return false;

   int patternIndex = confirmationIndex + 1;
   if(patternIndex >= rates_total)
      return false;

   if(FindSinglePinBar(patternIndex, rates_total, open, high, low, close,
                       direction, patternName))
   {
      patternLength = 1;
      string pinShape;
      if(IsConfirmedSignalCandidate(confirmationIndex, rates_total, time,
                                    open, high, low, close,
                                    applyStopCheck, patternIndex, patternLength,
                                    direction, patternName, pinShape, stopPrice))
      {
         if(StringFind(patternName, "Doji ") != 0)
            patternName = pinShape;
         signalPatternIndex = patternIndex;
         return true;
      }
   }

   // Exclure aussi les chevauchements avec d'autres patterns en sortie,
   // indépendamment du filtre de taille des inside bars en entrée.
   if(!allowInsideBar && patternIndex + 1 < rates_total
      && high[patternIndex] < high[patternIndex + 1]
      && low[patternIndex] > low[patternIndex + 1])
      return false;

   bool mergedPattern = FindPattern(patternIndex, rates_total, open, high, low,
                                    close, allowInsideBar,
                                    direction, patternLength, patternName);
   bool mergedInsideBar = mergedPattern && IsInsideBarName(patternName);
   if(mergedPattern)
   {
      CandidatePatternFound = true;
      bool mergedAccepted = true;
      int patternSwingDirection;
      if(!FindPatternSwingDirection(patternIndex, patternLength, rates_total,
                                    high, low, patternSwingDirection))
      {
         mergedAccepted = false;
         CandidateRejection = REJECT_SWING;
      }
      else
      {
         // F1 : l'inside bar porte direction = 0 en sortie de FindPattern
         // (contrat documenté). Dès que le swing est résolu, la direction
         // du signal devient celle du swing — avant la comparaison et avant
         // tout usage de direction. Les autres patterns conservent
         // exactement leur comportement (direction != 0 inchangée).
         if(direction == 0 && IsInsideBarName(patternName))
            direction = patternSwingDirection;

         if(patternSwingDirection != direction)
         {
            mergedAccepted = false;
            CandidateRejection = REJECT_SWING;
         }
      }

      string fusedShape = "";
      if(mergedAccepted
         && !IsConfirmedSignalCandidate(confirmationIndex, rates_total, time,
                                        open, high, low, close,
                                        applyStopCheck, patternIndex,
                                        patternLength, direction, patternName,
                                        fusedShape, stopPrice))
      {
         mergedAccepted = false;
      }

      if(mergedAccepted)
      {
         if(fusedShape != "")
            patternName += " - " + fusedShape;
         signalPatternIndex = patternIndex;
         return true;
      }

      direction = 0;
      patternLength = 0;
      patternName = "";
      stopPrice = EMPTY_VALUE;
   }

   // Step 3: when neither a single-candle nor a named two-candle reversal
   // passed validation, test the two-candle fusion, including inside bars.
   if(applyStopCheck && !mergedInsideBar && patternIndex + 1 < rates_total)
   {
      int fusionDirection;
      if(FindPatternSwingDirection(patternIndex, 2, rates_total, high, low,
                                   fusionDirection))
      {
         direction = fusionDirection;
         patternLength = 2;
         patternName = "Fusion sans pattern";
         string unclassifiedShape;
         if(IsConfirmedSignalCandidate(confirmationIndex, rates_total, time,
                                       open, high, low, close,
                                       applyStopCheck, patternIndex, patternLength,
                                       direction, patternName, unclassifiedShape, stopPrice))
         {
            CandidatePatternFound = true;
            patternName += " - " + unclassifiedShape;
            signalPatternIndex = patternIndex;
            return true;
         }
         direction = 0;
         patternLength = 0;
         patternName = "";
         stopPrice = EMPTY_VALUE;
      }
   }

   // DEUXIÈME FORME DE SIGNAL : marubozu confirmant un alignement neuf des 3
   // EMA. Elle n'exige AUCUN sommet ni creux structurel, à la différence de
   // toutes les recherches ci-dessus. Placée en dernier pour ne pré-empter
   // aucun pattern existant : elle n'ajoute des signaux que là où la première
   // forme n'en produit aucun.
   // Le marubozu est cherché SUR la bougie de confirmation elle-même, et non
   // sur la précédente comme toutes les formes ci-dessus : il est sa propre
   // confirmation. L'entrée, SignalEntryPrice(confirmationIndex), vaut donc la
   // clôture du marubozu, et la flèche se pose sur cette bougie.
   //
   // L'alignement neuf reste évalué sur la bougie du marubozu et celle d'avant,
   // soit confirmationIndex et confirmationIndex + 1 : le garde-fou
   // patternIndex >= rates_total plus haut assure que cette dernière existe.
   int marubozuIndex = confirmationIndex;
   int marubozuDirection = 0;
   if(applyStopCheck
      && FindSingleMarubozu(marubozuIndex, open, high, low, close, marubozuDirection))
   {
      CandidatePatternFound = true;
      direction = marubozuDirection;
      patternLength = 1;
      patternName = "Marubozu";
      string marubozuShape;
      if(IsConfirmedSignalCandidate(confirmationIndex, rates_total, time, open, high, low, close,
                                    applyStopCheck, marubozuIndex, patternLength,
                                    direction, patternName, marubozuShape, stopPrice))
      {
         signalPatternIndex = marubozuIndex;
         return true;
      }
   }
   direction = 0;
   patternLength = 0;
   patternName = "";
   stopPrice = EMPTY_VALUE;
   return false;
}

// Informational only: validate the original pattern and its immediate
// follow-through, while resolving its swing at the actual later event.
bool FindDelayedStructuralSignal(const int releaseIndex, const int rates_total,
                                const datetime &time[], const double &open[],
                                const double &high[], const double &low[],
                                const double &close[], int &direction,
                                int &patternIndex, int &patternLength,
                                string &patternName)
{
   int extreme = StructuralExtremeIndex[releaseIndex];
   int side = StructuralDirection[releaseIndex];
   if(side == 0 || extreme < 2)
      return false;
   for(int candidate = extreme; candidate >= extreme - 1; --candidate)
   {
      int confirmation = candidate - 1;
      if(confirmation <= releaseIndex || confirmation < 1)
         continue;
      int savedDirection = StructuralDirection[confirmation];
      int savedExtreme = StructuralExtremeIndex[confirmation];
      StructuralDirection[confirmation] = side;
      StructuralExtremeIndex[confirmation] = extreme;
      int savedGap = HistoricalSignalGapIndex;
      ulong savedReadFailures = SignalReadFailureSerial;
      bool savedPending = IndicatorDataPending;
      ENUM_REJECTION_REASON savedRejection = CandidateRejection;
      bool savedPatternFound = CandidatePatternFound;
      double unusedStop;
      bool found = FindConfirmedSignal(confirmation, rates_total, time, open,
                                       high, low, close, true, true,
                                       direction, patternIndex, patternLength,
                                       patternName, unusedStop);
      // LA FORME 2 N'EXIGE AUCUNE STRUCTURE. L'étape marubozu de
      // FindConfirmedSignal ne tourne que lorsque les étapes 1 à 3 ont échoué,
      // c'est-à-dire précisément quand il n'y a PAS de figure structurelle à
      // libérer ; elle prend en plus sa direction dans le corps de la bougie,
      // pas dans le côté libéré. Un marubozu trouvé ici ne devait donc rien a
      // cette libération tardive : il a déjà été publié comme signal normal sur
      // sa propre bougie, et le marqueur bleu était posé sur l'extrême
      // structurel - donc une marque haussière sous un SOMMET des que les deux
      // sens divergeaient. Cette recherche ne doit decrire que la forme 1,
      // seule à dépendre du swing.
      if(found && patternName == "Marubozu")
      {
         found = false;
         direction = 0;
         patternIndex = -1;
         patternLength = 0;
         patternName = "";
      }
      HistoricalSignalGapIndex = savedGap;
      SignalReadFailureSerial = savedReadFailures;
      IndicatorDataPending = savedPending;
      CandidateRejection = savedRejection;
      CandidatePatternFound = savedPatternFound;
      StructuralDirection[confirmation] = savedDirection;
      StructuralExtremeIndex[confirmation] = savedExtreme;
      if(found)
         return true;
   }
   return false;
}

datetime LatestDelayedRelease = 0;
datetime LatestDelayedPattern = 0;
datetime LatestDelayedExtremeTime = 0;
double LatestDelayedPrice = 0.0;
int LatestDelayedDirection = 0;
string LatestDelayedName = "";

void UpdateDelayedStructuralMarker()
{
   string name = "SilentWolfDelayedStructureForex";
   if(LatestDelayedRelease <= 0 || LatestDelayedExtremeTime <= 0 || LatestDelayedDirection == 0)
   {
      if(ObjectFind(0, name) >= 0 && !ObjectDelete(0, name))
      {
         Print("SilentWolf : suppression du marqueur tardif impossible : ", GetLastError());
         SignalsDirty = true;
      }
      return;
   }
   if(ObjectFind(0, name) < 0
      && !ObjectCreate(0, name, OBJ_ARROW, 0, LatestDelayedExtremeTime, LatestDelayedPrice))
   {
      Print("SilentWolf : création du marqueur tardif impossible : ", GetLastError());
      SignalsDirty = true;
      return;
   }
   bool ok = true;
   if(!ObjectMove(0, name, 0, LatestDelayedExtremeTime, LatestDelayedPrice))
   {
      Print("SilentWolf : déplacement du marqueur tardif impossible : ", GetLastError());
      ok = false;
   }
   if(!ObjectSetInteger(0, name, OBJPROP_ARROWCODE, LatestDelayedDirection > 0 ? 233 : 234))
   {
      Print("SilentWolf : code du marqueur tardif impossible à définir : ", GetLastError());
      ok = false;
   }
   if(!ObjectSetInteger(0, name, OBJPROP_COLOR, clrDodgerBlue))
   {
      Print("SilentWolf : couleur du marqueur tardif impossible à définir : ", GetLastError());
      ok = false;
   }
   if(!ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false))
   {
      Print("SilentWolf : sélection du marqueur tardif impossible à définir : ", GetLastError());
      ok = false;
   }
   if(!ObjectSetInteger(0, name, OBJPROP_HIDDEN, true))
   {
      Print("SilentWolf : visibilité du marqueur tardif impossible à définir : ", GetLastError());
      ok = false;
   }
   if(!ObjectSetString(0, name, OBJPROP_TOOLTIP,
                   "Structure tardive : " + LatestDelayedName
                   + " ; pattern " + TimeToString(LatestDelayedPattern)
                   + " ; confirmation " + TimeToString(LatestDelayedRelease)
                   + " ; information seulement, aucune entrée automatique"))
   {
      Print("SilentWolf : infobulle du marqueur tardif impossible à définir : ", GetLastError());
      ok = false;
   }
   if(!ok)
   {
      if(!ObjectDelete(0, name))
         Print("SilentWolf : suppression du marqueur tardif invalide impossible : ", GetLastError());
      SignalsDirty = true;
   }
}



double SignalEntryPrice(const int confirmationIndex, const double &close[])
{
   return close[confirmationIndex];
}

double EstimateLoss(const double entryPrice, const double stopPrice,
                    const int direction, const long spreadPoints)
{
   double minimumVolume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double tickSize = SwTickSize();
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_LOSS);
   if(tickValue <= 0.0)
      tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);

   if(minimumVolume <= 0.0 || tickSize <= 0.0 || tickValue <= 0.0)
      return EMPTY_VALUE;
   if((direction > 0 && stopPrice >= entryPrice)
      || (direction < 0 && stopPrice <= entryPrice))
      return EMPTY_VALUE;

   // Meme distance que celle qui sert au TP : voir SwRiskDistance.
   double distance = SwRiskDistance(entryPrice, stopPrice, direction, spreadPoints);

   return distance / tickSize * tickValue * minimumVolume;
}

double EstimateProfit(const double entryPrice, const double targetPrice,
                      const int direction)
{
   double minimumVolume = SymbolInfoDouble(_Symbol, SYMBOL_VOLUME_MIN);
   double tickSize = SwTickSize();
   double tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE_PROFIT);
   if(tickValue <= 0.0)
      tickValue = SymbolInfoDouble(_Symbol, SYMBOL_TRADE_TICK_VALUE);
   if(!MathIsValidNumber(entryPrice) || !MathIsValidNumber(targetPrice)
      || entryPrice == EMPTY_VALUE || targetPrice == EMPTY_VALUE
      || (direction != 1 && direction != -1)
      || direction * (targetPrice - entryPrice) <= 0.0
      || !MathIsValidNumber(minimumVolume) || minimumVolume <= 0.0
      || minimumVolume == EMPTY_VALUE
      || !MathIsValidNumber(tickSize) || tickSize <= 0.0 || tickSize == EMPTY_VALUE
      || !MathIsValidNumber(tickValue) || tickValue <= 0.0 || tickValue == EMPTY_VALUE)
      return EMPTY_VALUE;

   double profit = MathAbs(targetPrice - entryPrice) / tickSize
                   * tickValue * minimumVolume;
   if(!MathIsValidNumber(profit) || profit <= 0.0)
      return EMPTY_VALUE;
   return profit;
}

const int TableMaxSections = 2;            // P6 : bornes de nettoyage
const int TableMaxColumns  = 2;            // P6 : bornes de nettoyage

int TableSectionCount()
{
   return 1;
}

int TableColumnCount(const int section)
{
   return section >= 0 && section < TableSectionCount() ? TableMaxColumns : 0;
}

// Nombre de lignes affichées par section, en-tête inclus.
int TableSectionRowCount()
{
   int visibleFields = FieldCount;
   if(InpAutoCompactTable)
   {
      long height = ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
      if(height > 0)
      {
         // Le panneau de marché occupe la bande au-dessus : on retire sa
         // hauteur RÉELLE, pas une marge en dur. Les 24 px d'origine dataient
         // d'avant ce panneau, qui en occupe désormais près de dix fois plus :
         // le compactage croyait disposer d'une place inexistante et laissait
         // les dernières rubriques sous le bas du graphique.
         int available = (int)height - TableTitleBarHeight - TableBottomMargin
                         - SwSignalTableMinY() - TableHeaderRowHeight;
         int dataRows = (int)MathMax(0, MathMin(visibleFields, available / TableRowHeight));
         return 1 + dataRows;
      }
   }
   return visibleFields + 1;
}

// Ordre d'affichage des rubriques, une par ligne. La ligne 0 est l'en-tete et
// ne porte aucun champ. Table explicite plutot qu'arithmetique : inserer une
// rubrique revient a inserer une ligne ici.
int TableFieldForRow(const int row)
{
   switch(row)
   {
      case 1: return 16;  // INTERPRETATION
      case 2: return 0;   // CONFIRMATION
      case 3: return 1;   // SETUP
      case 4: return 2;   // SENS
      case 5: return 12;  // FRAGILITE
      case 6: return 15;  // STADE DU MARCHE
      case 7: return 10;  // TENDANCE EMA
      case 8: return 11;  // VWAP
      case 9: return 13;  // LECTURE ELDER RAY
      case 10: return 3;  // ENTREE
      case 11: return 4;  // STOP
      case 12: return 5;  // RISQUE MIN
      case 13: return 6;  // TP
      case 14: return 7;  // MONTANT TP MIN
      case 15: return 8;  // RSI
      case 16: return 9;  // DIVERGENCE RSI
      case 17: return 14; // LECTURE FI (MT5)
   }
   return -1;
}

int TableColumnWidth(const int section, const int column)
{
   if(section < 0 || section >= 2 || column < 0 || column >= 2)
      return 0;
   return column == 0 ? TableLabelColumnWidth : TableValueColumnWidth;
}

int TableGroupWidth(const int section)
{
   int width = 0;
   for(int column = 0; column < TableColumnCount(section); ++column)
      width += TableColumnWidth(section, column);
   return width;
}

int TableTotalWidth()
{
   int width = 0;
   for(int section = 0; section < TableSectionCount(); ++section)
      width = (int)MathMax(width, TableGroupWidth(section));
   return width + 16;
}

// F3 : hauteur du CONTENU d'une section (sans la marge basse, comptée une
// seule fois, au niveau du panneau, dans TableTotalHeight).
// TableSectionRowCount() inclut déjà la ligne d'en-tête : elle n'est
// ajoutée qu'une fois via TableHeaderRowHeight, puis (lignes - 1) x
// TableRowHeight pour les lignes de données.
int TableSectionHeight()
{
   return TableHeaderRowHeight + (TableSectionRowCount() - 1) * TableRowHeight;
}

// F3 : hauteur totale = bandeau de titre + sections (contenu) + intercalaires
// + UNE marge basse sous la dernière ligne. Formule explicite :
//   TableTitleBarHeight + N x TableSectionHeight() + (N-1) x TableSectionGap
//   + TableBottomMargin
// La hauteur des sections suit le nombre réel de lignes du panneau.
int TableTotalHeight()
{
   return TableTitleBarHeight + TableSectionCount() * TableSectionHeight()
          + (TableSectionCount() - 1) * TableSectionGap + TableBottomMargin;
}

int TableColumnLeftEdge(const int section, const int column)
{
   int edge = TableX + 8;
   for(int index = 0; index < column; ++index)
      edge += TableColumnWidth(section, index);
   return edge;
}

// F3 : cohérent avec la formule de section : l'en-tête occupe
// TableHeaderRowHeight puis chaque ligne de données TableRowHeight.
int TableRowTop(const int section, const int row)
{
   int top = TableY + TableTitleBarHeight
             + section * (TableSectionHeight() + TableSectionGap);
   if(row == 0)
      return top;
   return top + TableHeaderRowHeight + (row - 1) * TableRowHeight;
}

// B6 : libellé d'une ligne. « HEURE » devient « CONFIRMATION » (O5).
// Les lignes RISQUE portent la mention « (spread incl.) » quand
// InpIncludeSpreadInRisk est actif (O6/B6).
string TableLabelCellText(const int field)
{
   if(field == 0) return "CONFIRMATION";
   if(field == 1) return "SETUP";
   if(field == 2) return "SENS";
   if(field == 3) return "ENTREE";
   if(field == 4) return "STOP";
   if(field == 5) return InpIncludeSpreadInRisk ? "RISQUE MIN (spread)" : "RISQUE MIN";
   if(field == 6) return "TP";
   if(field == 7) return "MONTANT TP MIN";
   if(field == 8) return "RSI " + SwTimeframeName();
   if(field == 9) return "DIVERGENCE RSI";
   if(field == 10) return "TENDANCE EMA";
   if(field == 11) return "VWAP";
   if(field == 12) return "FRAGILITE";
   if(field == 13) return "LECTURE ELDER RAY";
   if(field == 14) return "LECTURE FI (MT5)";
   if(field == 15) return "STADE DU MARCHE";
   if(field == 16) return "INTERPRETATION";
   return "";
}

const string AutoLiquidityPrefix = "SilentWolfAutoLiquidityForex_";

double AdaptiveArrowOffset(const double candleRange)
{
   double tick = SwTickSize();
   if(tick <= 0.0)
      tick = _Point;
   return MathMax(tick, MathMax(0.0, candleRange) * InpArrowOffsetRangeRatio);
}

// patternOffset dit ou commence la FIGURE par rapport a la bougie du signal :
// 1 pour la forme 1, dont la figure precede sa bougie de confirmation, 0 pour
// le marubozu, qui est sa propre confirmation. Cette fonction le deduisait,
// en supposant toujours signal + 1 : la fleche d'un marubozu se posait donc
// sur la bougie d'AVANT lui, qui n'appartient pas au signal, alors que le
// README et la recherche de signal disent l'un et l'autre que la figure est
// le marubozu lui-meme. L'indice est desormais transmis, plus devine.
//
// Point d'ancrage de la flèche : l'extrême de la FIGURE, et le prix decale d'un
// cran adaptatif. Les DEUX ecritures en dependent - l'objet graphique et le
// tampon cache -, et elles divergeaient : l'objet se posait sur l'extrême de la
// figure, le tampon sur la bougie de CONFIRMATION, avec son propre décalage
// calcule sur l'amplitude de cette bougie-la. Pour toute forme 1, et plus
// encore pour une figure fusionnée de deux bougies, les deux ne designaient
// donc ni la même bougie ni le même prix : un lecteur du tampon lisait autre
// chose que ce que le graphique montrait. Source unique désormais.
bool SwPatternArrowAnchor(const int signal, const int patternOffset, const int length,
                          const int direction, const int rates_total,
                          const double &high[], const double &low[],
                          int &arrowIndex, double &arrowPrice)
{
   arrowIndex = -1;
   arrowPrice = EMPTY_VALUE;
   int last = signal + patternOffset + length - 1;
   if(signal < 1 || patternOffset < 0 || length < 1 || last >= rates_total
      || direction == 0)
      return false;
   int extremum = signal + patternOffset;
   for(int i = extremum + 1; i <= last; ++i)
      if(direction > 0 ? low[i] < low[extremum] : high[i] > high[extremum])
         extremum = i;
   double offset = AdaptiveArrowOffset(high[extremum] - low[extremum]);
   arrowIndex = extremum;
   arrowPrice = direction > 0 ? low[extremum] - offset : high[extremum] + offset;
   return true;
}

void UpdatePatternArrow(const int signal, const int patternOffset, const int length,
                        const int direction, const int rates_total,
                        const datetime &time[], const double &high[], const double &low[])
{
   string name = "SilentWolfPatternArrowForex";
   int extremum;
   double price;
   if(!SwPatternArrowAnchor(signal, patternOffset, length, direction, rates_total,
                            high, low, extremum, price))
   {
      ObjectDelete(0, name);
      return;
   }
   if(ObjectFind(0, name) < 0 && !ObjectCreate(0, name, OBJ_ARROW, 0, time[extremum], price))
   {
      Print("SilentWolf : impossible de créer la flèche du pattern : ", GetLastError());
      return;
   }
   bool ok = ObjectMove(0, name, 0, time[extremum], price);
   ok = ObjectSetInteger(0, name, OBJPROP_ARROWCODE, direction > 0 ? 233 : 234) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_COLOR, direction > 0 ? clrLimeGreen : clrTomato) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_SELECTABLE, false) && ok;
   ok = ObjectSetInteger(0, name, OBJPROP_HIDDEN, true) && ok;
   if(!ok)
      Print("SilentWolf : impossible d'actualiser la flèche du pattern : ", GetLastError());
}

// A2 : nom court pour le panneau.
string ShortPatternName(const string signalName)
{
   string shortName = signalName;
   if(StringFind(signalName, "Harami Cross") == 0)
      shortName = "Harami Cross";
   else if(StringFind(signalName, "Englobante") == 0)
      shortName = "Englobante";
   else if(StringFind(signalName, "Harami") == 0)
      shortName = "Harami";
   else if(StringFind(signalName, "Penetrante") == 0)
      shortName = "Pénétrante";
   else if(StringFind(signalName, "Nuage noir") == 0)
      shortName = "Nuage noir";
   else if(StringFind(signalName, "Inside bar") == 0)
      shortName = "Inside bar";
   else if(StringFind(signalName, "Fusion sans pattern") == 0)
      shortName = "Fusion libre";
   else if(StringFind(signalName, "Marteau inverse") == 0)
      shortName = "M. inverse";

   int separator = StringFind(signalName, " - ");
   if(separator >= 0)
      shortName += " / " + StringSubstr(signalName, separator + 3);
   StringReplace(shortName, "Etoile", "Étoile");
   return shortName;
}

// A2/A7 : libellé complet du signal dans les alertes et le panneau.
// « Inside bar » porte une direction, exprimée ici ; les autres patterns
// portent déjà leur sens.
string SignalDisplayName(const string patternName, const int direction)
{
   string label = patternName;
   if(IsInsideBarName(patternName))
      label = (direction > 0 ? "Inside bar haussier" : "Inside bar baissier")
              + StringSubstr(patternName, StringLen("Inside bar"));
   StringReplace(label, "haussiere", "haussière");
   StringReplace(label, "baissiere", "baissière");
   StringReplace(label, "Penetrante", "Pénétrante");
   StringReplace(label, "Etoile", "Étoile");
   return label;
}

// C12 : affichage d'un prix de stop ("n/d" si non calculable).
string PriceText(const double price)
{
   if(price == EMPTY_VALUE)
      return "n/d";
   return DoubleToString(price, _Digits);
}

string RiskText(const double risk)
{
   if(risk == EMPTY_VALUE)
      return "n/d";

   string currency = AccountInfoString(ACCOUNT_CURRENCY);
   string text = DoubleToString(risk, 2);
   return currency == "" ? text : text + " " + currency;
}

string TakeProfitText()
{
   double target = LatestTakeProfit1;
   if(target == EMPTY_VALUE
      || !MathIsValidNumber(target) || LatestStopPrice == EMPTY_VALUE
      || !MathIsValidNumber(LatestStopPrice)
      || LatestSignalDirection * (LatestEntry1Price - LatestStopPrice) <= 0
      || LatestSignalDirection * (target - LatestEntry1Price) <= 0)
      return "n/d";
   return DoubleToString(target, _Digits);
}

// Suivi théorique : les OHLC ne permettent pas de déterminer l'ordre intrabar.
// Cible unique : la première touche du TP clôt le suivi. Il n'existe donc pas
// d'état intermédiaire où le TP serait atteint et le signal encore actif.
// `exitPrice` rend le prix auquel l'issue s'est jouée, ou EMPTY_VALUE quand il
// n'est pas déterminable. Il sort PAR PARAMÈTRE et non par une variable
// globale : cette fonction est aussi appelée dans la boucle des signaux
// HISTORIQUES, qui écraserait la valeur du dernier signal sans que rien ne le
// signale. Chaque appelant reçoit donc la valeur de SON signal.
string SignalStatus(const int signalIndex, const int direction, const double entry,
                    const double stop, const double tp1,
                    const double &high[], const double &low[], const double &close[],
                    double &exitPrice)
{
   exitPrice = EMPTY_VALUE;
   if(signalIndex < 1) return "--";
   if(stop == EMPTY_VALUE || !MathIsValidNumber(stop)
      || !MathIsValidNumber(entry) || direction * (entry - stop) <= 0.0)
      return "n/d (STOP)";
   int maxSignalAgeBars = EffectiveMaxSignalAgeBars();
   // Bid OHLC and candle spread cannot reconstruct the intrabar Ask path : ni
   // le stop ni le TP d'une VENTE ne sont décidables à partir d'un graphique
   // Bid. L'EXPIRATION PAR AGE, elle, ne depend que d'un compte de bougies :
   // elle vaut pour les deux sens. Sans elle, une vente ne quittait jamais
   // « n/d (ASK) », statut que SignalCanBeTracked tient pour suivable :
   // InpMaxSignalAgeBars ne l'expirait donc jamais, aucune vente n'affichait
   // PERIME, et HasOppositeExit rebalayait à chaque bougie un intervalle qui
   // grandissait sans fin. Le seuil est celui de la boucle acheteuse, dont
   // l'age maximal atteint vaut signalIndex - 1.
   if(direction < 0)
   {
      if(maxSignalAgeBars > 0 && signalIndex - 1 > maxSignalAgeBars)
         return "PÉRIMÉ";
      return "n/d (ASK)";
   }
   bool hasTp1 = tp1 != EMPTY_VALUE && MathIsValidNumber(tp1)
                 && direction * (tp1 - entry) > 0.0;
   for(int bar = signalIndex - 1; bar >= 0; --bar)
   {
      int age = signalIndex - bar - (bar == 0 ? 1 : 0);
      if(maxSignalAgeBars > 0 && age > maxSignalAgeBars)
      {
         // CONVENTION : le prix d'expiration est la CLÔTURE DE LA BOUGIE OÙ LA
         // LIMITE D'ÂGE EST DÉPASSÉE. Une autre convention — la clôture de la
         // dernière bougie encore dans la limite — diffère d'une bougie et vaut
         // autant ; ce qui compte est qu'il y en ait UNE SEULE, fixée, sinon
         // les R mesurés ne sont pas comparables entre eux.
         if(bar >= 0 && bar < ArraySize(close))
            exitPrice = close[bar];
         return "PÉRIMÉ";
      }
      bool stopTouched = direction > 0 ? low[bar] <= stop : high[bar] >= stop;
      bool tp1Touched = hasTp1 && (direction > 0 ? high[bar] >= tp1 : low[bar] <= tp1);
      // exitPrice reste EMPTY_VALUE : l'ordre des deux touches n'est pas
      // décidable à partir des OHLC, donc le R réalisé non plus. Il est borné
      // par les colonnes `stop` et `tp` du journal, rien de plus.
      if(stopTouched && tp1Touched)
         return "ORDRE INTRABAR INCONNU";
      if(stopTouched)
      {
         exitPrice = stop;
         return "STOP TOUCHÉ";
      }
      if(tp1Touched)
      {
         exitPrice = tp1;
         return "TP1 ATTEINT (FINAL)";
      }
   }
   if(!hasTp1) return "ACTIF (TP n/d)";
   return "ACTIF";
}

bool SignalIsActive(const string status)
{
   return status == "ACTIF" || status == "ACTIF (TP n/d)";
}

bool SignalCanBeTracked(const string status)
{
   return SignalIsActive(status) || status == "n/d (ASK)";
}

// Mémoire de la dernière recherche de sortie contraire. Sans elle, cette
// fonction rebalayait A CHAQUE BOUGIE tout l'intervalle qui suit le signal
// affiche, et relancait pour chacune de ses bougies une recherche de figure
// complète - filtres d'entrée compris depuis la correction du chemin de
// sortie - alors que seules les bougies nouvellement closes peuvent changer le
// résultat, et qu'une sortie déjà trouvee ne disparaît pas. La clé est l'HEURE
// du signal, pas son indice, qui glisse d'un cran à chaque bougie.
datetime OppositeExitSignalTime = 0;
int OppositeExitSignalDirection = 0;
datetime OppositeExitScannedBar = 0;
bool OppositeExitFound = false;
// Clôture de la bougie de confirmation du signal contraire. Conservée AVEC le
// cache : une fois la sortie trouvée, la boucle ne tourne plus, et le prix
// serait perdu s'il n'était pas retenu ici.
double OppositeExitPrice = EMPTY_VALUE;

void ResetOppositeExitCache()
{
   OppositeExitSignalTime = 0;
   OppositeExitSignalDirection = 0;
   OppositeExitScannedBar = 0;
   OppositeExitFound = false;
   OppositeExitPrice = EMPTY_VALUE;
}

bool HasOppositeExit(const int signalIndex, const datetime signalTime,
                     const int direction, const int ratesTotal,
                     const datetime &time[], const double &open[], const double &high[],
                     const double &low[], const double &close[])
{
   if(signalTime != OppositeExitSignalTime || direction != OppositeExitSignalDirection)
   {
      OppositeExitSignalTime = signalTime;
      OppositeExitSignalDirection = direction;
      OppositeExitScannedBar = 0;
      OppositeExitFound = false;
      OppositeExitPrice = EMPTY_VALUE;
   }
   if(OppositeExitFound)
      return true;
   int oldestToScan = signalIndex - 1;
   if(OppositeExitScannedBar > 0)
   {
      // Reprendre juste après la bougie la plus récente déjà examinee. Une
      // bougie disparue de l'historique rend iBarShift négatif : on rebalaie
      // alors tout, ce qui est le choix prudent.
      int alreadyScanned = iBarShift(_Symbol, _Period, OppositeExitScannedBar, true);
      if(alreadyScanned >= 1 && alreadyScanned - 1 < oldestToScan)
         oldestToScan = alreadyScanned - 1;
   }
   for(int bar = oldestToScan; bar >= 1; --bar)
   {
      int exitDirection, patternIndex, patternLength;
      string patternName;
      double stop;
      if(FindConfirmedSignal(bar, ratesTotal, time, open, high, low, close,
                             false, false,
                             exitDirection, patternIndex, patternLength, patternName, stop)
         && exitDirection != direction)
      {
         OppositeExitFound = true;
         if(bar >= 0 && bar < ArraySize(close))
            OppositeExitPrice = close[bar];
         return true;
      }
   }
   // Rien trouvé : retenir jusqu'ou le balayage est alle, pour que la passe
   // suivante n'examine que les bougies closes depuis.
   if(ratesTotal > 1)
      OppositeExitScannedBar = time[1];
   return false;
}

string TableUppercaseText(string text)
{
   StringToUpper(text);
   return text;
}

int DisplayedSignalIndex(const int latestIndex, const int previousShift, const int scanLimit)
{
   if(latestIndex < 0 && previousShift > scanLimit)
      return previousShift;
   return latestIndex;
}

string TableCellText(const int row, const int column)
{
   if(row == 0)
      return column == 0 ? "SIGNAL" : "DERNIER";
   int field = TableFieldForRow(row);
   if(column == 0) return TableLabelCellText(field);
   if(field == 10) return SwCurrentTrend;
   if(field == 11) return SwVwapText();
   if(field == 13) return SwElderPowerText();
   if(field == 14) return SwForceIndexText();
   if(field == 15) return SwMarketStage;
   if(field == 9) return SwLatestDivergence;
   if(field == 12) return SwLatestFragility;
   if(field == 16) return SwInterpretation();
   if(LatestSignalTime == 0) return "--";
   if(field == 0) return TimeToString(LatestSignalTime, TIME_DATE | TIME_MINUTES);
   if(field == 1) return ShortPatternName(LatestSignalName);
   if(field == 2)
   {
      string side = LatestSignalDirection > 0 ? "Achat" : "Vente";
      string aligned = LatestSignalDirection > 0 ? "HAUSSIER" : "BAISSIER";
      return side + ((SwLatestDiv7 == aligned || SwLatestDiv14 == aligned)
                     ? " + DIVERGENCE RSI" : "");
   }
   if(field == 3) return PriceText(LatestEntry1Price);
   if(field == 4) return PriceText(LatestStopPrice);
   if(field == 5) return RiskText(LatestEntry1Risk);
   if(field == 6) return TakeProfitText();
   if(field == 7) return RiskText(LatestTakeProfitAmount);
   if(field == 8) return SwLatestRsi;
   return "";
}

// ---------------------------------------------------------------------------
// PANNEAU DE MARCHÉ. Panneau distinct de celui des signaux, dessiné JUSTE AU
// DESSUS de lui, même largeur et même bord gauche. Il ne décrit QUE la
// dernière bougie clôturée : aucune de ses rubriques ne dépend d'un signal, et
// il reste affiché quand il n'y en a aucun — cas où le panneau des signaux est
// retiré du graphique.
//
// Les deux panneaux partagent TableX/TableY, la position du panneau des
// SIGNAUX : celui du marché s'en déduit (MarketTableY), de sorte qu'un seul
// état est enregistré et que les deux se déplacent ensemble. Chacun porte sa
// propre poignée, sans quoi le bloc deviendrait immobile dès que le panneau
// des signaux disparaît.
// ---------------------------------------------------------------------------

int MarketTableRowCount()
{
   return MarketFieldCount + 1;
}

string MarketTableLabelText(const int row)
{
   switch(row)
   {
      case 1: return "STADE DU MARCHE";
      case 2: return "ORDRE EMA";
      case 3: return "PENTES EMA";
      case 4: return "FAISCEAU EMA";
      case 5: return "VWAP";
      case 6: return "ECART VWAP";
      case 7: return "EXTENSION EMA50";
      case 8: return "BOUGIE LUE";
   }
   return "";
}

// Toutes les valeurs décrivent la bougie de décalage 1, la dernière clôturée.
// La rubrique BOUGIE LUE en donne l'heure : c'est elle qui permet de voir que
// le panneau est à jour, là où celui des signaux fige l'instant du signal.
string MarketTableValueText(const int row)
{
   if(row == 1) return SwMarketStage;
   if(row == 2) return SwEmaOrder;
   if(row == 3) return SwCurrentTrend;
   if(row == 4) return SwEmaBeamText;
   if(row == 5) return SwVwapText();
   if(row == 6) return SwVwapGapText;
   if(row == 7) return SwExtensionText;
   if(row == 8)
   {
      datetime bar = iTime(_Symbol, _Period, 1);
      return bar > 0 ? TimeToString(bar, TIME_DATE | TIME_MINUTES) : "n/d";
   }
   return "";
}

string MarketTableCellText(const int row, const int column)
{
   if(row == 0)
      return column == 0 ? "MARCHÉ EN COURS" : "ACTUEL";
   return column == 0 ? MarketTableLabelText(row) : MarketTableValueText(row);
}

// Même largeur que le panneau des signaux : MeasureTableMetrics mesure les
// libellés et les valeurs des DEUX panneaux, et les deux colonnes sont
// partagées.
int MarketTableTotalWidth()
{
   return TableLabelColumnWidth + TableValueColumnWidth + 16;
}

int MarketTableTotalHeight()
{
   return TableTitleBarHeight + TableHeaderRowHeight
          + (MarketTableRowCount() - 1) * TableRowHeight + TableBottomMargin;
}

// Bord supérieur du panneau de marché : juste au-dessus de celui des signaux.
int MarketTableY()
{
   return TableY - MarketTableTotalHeight() - TableSectionGap;
}

int MarketTableColumnWidth(const int column)
{
   return column == 0 ? TableLabelColumnWidth : TableValueColumnWidth;
}

int MarketTableColumnLeftEdge(const int column)
{
   return TableX + 8 + (column == 1 ? TableLabelColumnWidth : 0);
}

int MarketTableRowTop(const int row)
{
   int top = MarketTableY() + TableTitleBarHeight;
   if(row == 0)
      return top;
   return top + TableHeaderRowHeight + (row - 1) * TableRowHeight;
}

// Seule la valeur du stade est colorée : c'est la seule rubrique qui porte un
// verdict, les autres décrivent des mesures. Comparaison exacte et non
// StringFind, pour ne pas colorer « ORDRE EMA » ni un texte qui contiendrait
// le mot par ailleurs.
color MarketTableValueColor(const int row, const color defaultColor)
{
   if(row != 1)
      return defaultColor;
   if(SwMarketStage == "HAUSSIER") return clrLimeGreen;
   if(SwMarketStage == "BAISSIER") return clrTomato;
   return defaultColor;
}

// P6 : suppression des objets d'une section. Bornes maximales volontaires
// (et non TableColumnCount, qui vaut 0 pour une section masquée).
void DeleteTableSectionObjects(const int section)
{
   for(int row = 0; row <= 21; ++row)
      for(int column = 0; column < TableMaxColumns; ++column)
      {
         string cellName = TableCellPrefix + IntegerToString(section) + "_"
            + IntegerToString(row) + "_" + IntegerToString(column);
         ObjectDelete(0, cellName + "_bg");
         ObjectDelete(0, cellName + "_text");
      }
}

// P6 : suppression de tout le panneau (cadre, poignée, titre, cellules).
void DeleteTableObjects()
{
   TableRenderCacheValid = false;
   TableObjectsPresent = false;
   for(int section = 0; section < TableMaxSections; ++section)
      DeleteTableSectionObjects(section);
   ObjectDelete(0, TablePanelName);
   ObjectDelete(0, TableHandleName);
   ObjectDelete(0, TableTitleName);
}

// B2 : mesure réelle du texte via TextGetSize. Sources : « TextGetSize -
// Object Functions - MQL5 Reference » (https://www.mql5.com/en/docs/objects/
// textgetsize, consultée le 2026-11-13) : « bool TextGetSize(const string
// text, uint &width, uint &height) » — « The function returns the line width
// and height at the current font settings » ; « TextSetFont - Object
// Functions - MQL5 Reference » (https://www.mql5.com/en/docs/objects/
// textsetfont, consultée le 2026-11-13) : « bool TextSetFont(const string
// name, int size, uint flags, int orientation=0) » — « Arial font with the
// size -120 (12 pt) is used by default », la taille négative étant exprimée
// en dixièmes de point. FW_BOLD et Arial Black assurent le rendu gras.
// La doc ne précise PAS si TextGetSize mesure dans les mêmes conditions
// qu'un OBJ_LABEL (rendu DPI, aliasing) : point NON VÉRIFIÉ. Estimation
// prudente gardée en repli si la mesure échoue.
void MeasureTableMetrics()
{
   if(!TextSetFont(TableFontName, -TableFontSizePoints * 10, FW_BOLD)) return;
   uint width = 0, height = 0;
   if(TextGetSize(TableUppercaseText("CONFIRMATION"), width, height) && height > 0)
      TableTextHeight = (int)height;
   int labelWidth = 0;
   for(int row = 1; row <= FieldCount; ++row)
      if(TextGetSize(TableUppercaseText(TableLabelCellText(TableFieldForRow(row))),
                     width, height)
         && (int)width > labelWidth)
         labelWidth = (int)width;
   int valueWidth = 0;
   for(int row = 0; row < TableSectionRowCount(); ++row)
      if(TextGetSize(TableUppercaseText(TableCellText(row, 1)), width, height)
         && (int)width > valueWidth)
         valueWidth = (int)width;
   // Les deux panneaux partagent leurs colonnes : sans cette boucle, une
   // rubrique propre au panneau de marché déborderait de sa cellule, et le
   // panneau de marché garderait les largeurs de repli quand aucun signal
   // n'existe, MeasureTableMetrics n'étant alors appelée que par lui.
   for(int marketRow = 0; marketRow < MarketTableRowCount(); ++marketRow)
   {
      if(TextGetSize(TableUppercaseText(MarketTableCellText(marketRow, 0)), width, height)
         && (int)width > labelWidth)
         labelWidth = (int)width;
      if(TextGetSize(TableUppercaseText(MarketTableCellText(marketRow, 1)), width, height)
         && (int)width > valueWidth)
         valueWidth = (int)width;
   }
   if(labelWidth > 0) TableLabelColumnWidth = labelWidth + 2 * TableTextPaddingX;
   if(valueWidth > 0) TableValueColumnWidth = valueWidth + 2 * TableTextPaddingX;
   TableHeaderRowHeight = TableTextHeight + 8;
   TableRowHeight = TableTextHeight + 6;
}

// F2 : décalage vertical COHÉRENT avec l'ancrage. Les cellules utilisent
// ANCHOR_LEFT (« Anchor point to the left in the center », source :
// « Methods of Object Binding - Objects Constants - MQL5 Reference »,
// https://www.mql5.com/en/docs/constants/objectconstants/enum_anchorpoint,
// consultée le 2026-11-13) : le point d'ancrage est au MILIEU GAUCHE du
// texte, donc le décalage vertical doit placer ce milieu au milieu de la
// cellule, soit LA MOITIÉ DE LA HAUTEUR DE CELLULE — et non
// (hauteur - texte)/2, qui n'est valable que pour un ancrage en haut à 
// gauche (ANCHOR_LEFT_UPPER). Avant F2, le milieu du texte tombait ~4 px
// sous le haut de la cellule : les traits de grille traversaient le haut
// des lettres et « SIGNAL »/« RÉCENT » débordaient au-dessus du bandeau.
int TableCellTextYOffset(const int row)
{
   if(row == 0)
      return TableHeaderRowHeight / 2;
   return TableRowHeight / 2;
}

void SetTableCell(const int section, const int row, const int column,
                  const string text,
                  const color backgroundColor, const color foregroundColor)
{
   string cellName = TableCellPrefix + IntegerToString(section) + "_"
      + IntegerToString(row) + "_" + IntegerToString(column);
   string textName = cellName + "_text";
   int leftEdge = TableColumnLeftEdge(section, column);
   int yPosition = TableRowTop(section, row);

   if(ObjectFind(0, textName) < 0)
      ObjectCreate(0, textName, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, textName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   // F2 : ANCHOR_LEFT = milieu gauche du texte (doc ENUM_ANCHOR_POINT). Le
   // décalage TableCellTextYOffset place ce milieu au centre vertical de la
   // cellule. Cohérent pour les lignes de données ET le bandeau.
   ObjectSetInteger(0, textName, OBJPROP_ANCHOR, ANCHOR_LEFT);
   ObjectSetInteger(0, textName, OBJPROP_XDISTANCE, leftEdge + TableTextPaddingX);
   ObjectSetInteger(0, textName, OBJPROP_YDISTANCE,
                    yPosition + TableCellTextYOffset(row));
   // G1 : parametres couleurs — backgroundColor = couleur de FOND de la
   // cellule (ou du bandeau pour la ligne 0) ; foregroundColor = couleur du
   // TEXTE (contraste), passee par l'appelant : ligne 0 ->
   // (couleur du bandeau, couleur de contraste), lignes de donnees ->
   // (fond de cellule, texte). L'ancienne surcharge
   // « if(row == 0) cellTextColor = backgroundColor; » peignait le titre
   // dans la couleur de son PROPRE bandeau : noir sur noir en theme clair.
   // Supprimee : la valeur par defaut (foregroundColor) est la couleur de
   // contraste correcte pour la ligne 0 comme pour les autres. Les regles
   // SENS et QUALITÉ ne changent pas.
   color cellTextColor = foregroundColor;
   if(column == 1 && row > 0 && TableFieldForRow(row) == 2)
   {
      if(LatestSignalTime != 0)
         cellTextColor = LatestSignalDirection > 0 ? clrLimeGreen : clrTomato;
   }
   ObjectSetInteger(0, textName, OBJPROP_COLOR, cellTextColor);
   ObjectSetInteger(0, textName, OBJPROP_FONTSIZE, TableFontSizePoints);
   ObjectSetInteger(0, textName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, textName, OBJPROP_HIDDEN, true);
   // G4 : ZORDER ne gere QUE la priorite des evenements souris (quel objet
   // reçoit clic et glisser-deposer), PAS l'ordre de dessin : le dessin suit
   // l'ordre de creation des objets. Source : « Priority of objects
   // (Z-Order) », MQL5 Book (https://www.mql5.com/en/book/applications/
   // objects/objects_z_order, consultee le 2026-11-13). La valeur 2 est
   // conservee pour la priorite d'interaction ; le texte apparait au-dessus
   // de son fond parce qu'il est cree APRES lui dans UpdateSignalTable,
   // pas grace au ZORDER.
   ObjectSetInteger(0, textName, OBJPROP_ZORDER, 2);
   ObjectSetString(0, textName, OBJPROP_FONT, TableFontName);
   ObjectSetString(0, textName, OBJPROP_TEXT, TableUppercaseText(text));
   if(column == 1 && TableFieldForRow(row) == 14)
      ObjectSetString(0, textName, OBJPROP_TOOLTIP, SwForceIndexTradePlanTooltip());
   else
      ObjectSetString(0, textName, OBJPROP_TOOLTIP, "");
}

string SwTableRenderSignature(const int chartWidth, const int chartHeight,
                              const color backgroundColor,
                              const color foregroundColor)
{
   string signature = IntegerToString(TableX) + ";" + IntegerToString(TableY) + ";"
                      + IntegerToString(chartWidth) + ";" + IntegerToString(chartHeight) + ";"
                      + IntegerToString((int)backgroundColor) + ";"
                      + IntegerToString((int)foregroundColor) + ";"
                      + IntegerToString(LatestSignalDirection) + ";"
                      + IntegerToString(LatestSignalTime) + ";"
                      + EnumToString((ENUM_TIMEFRAMES)_Period) + ";";
   int rows = TableSectionRowCount();
   for(int section = 0; section < TableSectionCount(); ++section)
      for(int row = 0; row < rows; ++row)
         for(int column = 0; column < TableColumnCount(section); ++column)
         {
            string value = TableCellText(row, column);
            signature += IntegerToString(StringLen(value)) + ":" + value + ";";
            if(column == 1 && TableFieldForRow(row) == 14)
            {
               string tooltip = SwForceIndexTradePlanTooltip();
               signature += IntegerToString(StringLen(tooltip)) + ":" + tooltip + ";";
            }
         }
   return signature;
}

// Borne HAUTE du panneau des signaux : le panneau de marché occupe la bande
// juste au-dessus et doit y tenir en entier.
int SwSignalTableMinY()
{
   return MarketTableTotalHeight() + TableSectionGap;
}

// Bornes de position du panneau des signaux, appliquées à l'identique au
// rendu, au glisser-déposer et au redimensionnement du graphique. Une seule
// fonction, sinon les trois jeux de bornes divergent : avant le panneau de
// marché ils se contentaient de TableY >= 0, ce qui laissait désormais le
// panneau de marché sortir par le haut. `margin` est la marge laissée en bas
// et à droite : 12 px au redimensionnement, 0 ailleurs, où la position vient
// déjà d'un panneau à l'écran.
void SwClampTablePosition(const int margin)
{
   long chartWidth = ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   long chartHeight = ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
   if(chartWidth > 0)
   {
      int maxX = (int)chartWidth - TableTotalWidth() - margin;
      if(maxX < 0) maxX = 0;
      if(TableX < 0) TableX = 0;
      if(TableX > maxX) TableX = maxX;
   }
   if(chartHeight > 0)
   {
      int maxY = (int)chartHeight - TableTotalHeight() - margin;
      if(maxY < 0) maxY = 0;
      int minY = SwSignalTableMinY();
      // Graphique trop court pour les deux panneaux : celui des signaux garde
      // la priorité, celui du marché déborde par le haut et MT5 l'écrête.
      if(minY > maxY) minY = maxY;
      if(TableY < minY) TableY = minY;
      if(TableY > maxY) TableY = maxY;
   }
}

void DeleteMarketTableObjects()
{
   for(int row = 0; row <= MarketFieldCount; ++row)
      for(int column = 0; column < 2; ++column)
      {
         string cellName = MarketTableCellPrefix + IntegerToString(row) + "_"
                           + IntegerToString(column);
         ObjectDelete(0, cellName + "_bg");
         ObjectDelete(0, cellName + "_text");
      }
   ObjectDelete(0, MarketTablePanelName);
   ObjectDelete(0, MarketTableHandleName);
   ObjectDelete(0, MarketTableTitleName);
   MarketTableObjectsPresent = false;
   MarketTableRenderCacheValid = false;
}

string SwMarketTableRenderSignature(const int chartWidth, const int chartHeight,
                                    const color backgroundColor,
                                    const color foregroundColor)
{
   string signature = IntegerToString(TableX) + ";" + IntegerToString(TableY) + ";"
                      + IntegerToString(chartWidth) + ";"
                      + IntegerToString(chartHeight) + ";"
                      + IntegerToString((int)backgroundColor) + ";"
                      + IntegerToString((int)foregroundColor) + ";"
                      + EnumToString((ENUM_TIMEFRAMES)_Period) + ";";
   for(int row = 0; row < MarketTableRowCount(); ++row)
      for(int column = 0; column < 2; ++column)
      {
         string value = MarketTableCellText(row, column);
         signature += IntegerToString(StringLen(value)) + ":" + value + ";";
      }
   return signature;
}

// Le panneau de marché est redessiné par le même chemin que celui des signaux :
// UpdateSignalTable l'appelle en PREMIER, avant son propre retrait quand aucun
// signal n'existe. Aucun appelant ne peut donc l'oublier, et le panneau reste
// à l'écran sans signal — ce qu'aucun appel ajouté aux sept sites d'appel de
// UpdateSignalTable n'aurait garanti durablement.
void UpdateMarketTable()
{
   if(!InpShowTable || InpInternalBufferOnly)
   {
      if(MarketTableObjectsPresent)
      {
         DeleteMarketTableObjects();
         ChartRedraw(0);
      }
      return;
   }
   long chartWidth = ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   long chartHeight = ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
   color backgroundColor = (color)ChartGetInteger(0, CHART_COLOR_BACKGROUND);
   color foregroundColor = (color)ChartGetInteger(0, CHART_COLOR_FOREGROUND);
   string renderSignature = SwMarketTableRenderSignature((int)chartWidth,
                                                         (int)chartHeight,
                                                         backgroundColor,
                                                         foregroundColor);
   if(MarketTableRenderCacheValid && renderSignature == MarketTableRenderCacheKey)
      return;
   MarketTableObjectsPresent = true;
   // Métriques et bornes sont appliquées ICI, avant le dessin de l'un ou
   // l'autre panneau : MarketTableY se déduit de TableY, et une position
   // corrigée après coup laisserait le panneau de marché décalé d'un rendu.
   MeasureTableMetrics();
   SwClampTablePosition(0);
   renderSignature = SwMarketTableRenderSignature((int)chartWidth, (int)chartHeight,
                                                  backgroundColor, foregroundColor);

   int panelTop = MarketTableY();
   int panelWidth = MarketTableTotalWidth();

   if(ObjectFind(0, MarketTablePanelName) < 0)
      ObjectCreate(0, MarketTablePanelName, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, MarketTablePanelName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, MarketTablePanelName, OBJPROP_XDISTANCE, TableX);
   ObjectSetInteger(0, MarketTablePanelName, OBJPROP_YDISTANCE, panelTop);
   ObjectSetInteger(0, MarketTablePanelName, OBJPROP_XSIZE, panelWidth);
   ObjectSetInteger(0, MarketTablePanelName, OBJPROP_YSIZE, MarketTableTotalHeight());
   ObjectSetInteger(0, MarketTablePanelName, OBJPROP_BGCOLOR, backgroundColor);
   ObjectSetInteger(0, MarketTablePanelName, OBJPROP_COLOR, foregroundColor);
   ObjectSetInteger(0, MarketTablePanelName, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, MarketTablePanelName, OBJPROP_BACK, false);
   ObjectSetInteger(0, MarketTablePanelName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, MarketTablePanelName, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, MarketTablePanelName, OBJPROP_ZORDER, 0);

   if(ObjectFind(0, MarketTableHandleName) < 0)
      ObjectCreate(0, MarketTableHandleName, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, MarketTableHandleName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, MarketTableHandleName, OBJPROP_XDISTANCE, TableX);
   ObjectSetInteger(0, MarketTableHandleName, OBJPROP_YDISTANCE, panelTop);
   ObjectSetInteger(0, MarketTableHandleName, OBJPROP_XSIZE, panelWidth);
   ObjectSetInteger(0, MarketTableHandleName, OBJPROP_YSIZE, TableTitleBarHeight);
   ObjectSetInteger(0, MarketTableHandleName, OBJPROP_BGCOLOR, backgroundColor);
   ObjectSetInteger(0, MarketTableHandleName, OBJPROP_COLOR, foregroundColor);
   ObjectSetInteger(0, MarketTableHandleName, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, MarketTableHandleName, OBJPROP_SELECTABLE, true);
   ObjectSetInteger(0, MarketTableHandleName, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, MarketTableHandleName, OBJPROP_ZORDER, 10);

   if(ObjectFind(0, MarketTableTitleName) < 0)
      ObjectCreate(0, MarketTableTitleName, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, MarketTableTitleName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, MarketTableTitleName, OBJPROP_ANCHOR, ANCHOR_CENTER);
   ObjectSetInteger(0, MarketTableTitleName, OBJPROP_XDISTANCE, TableX + panelWidth / 2);
   ObjectSetInteger(0, MarketTableTitleName, OBJPROP_YDISTANCE,
                    panelTop + TableTitleBarHeight / 2);
   ObjectSetInteger(0, MarketTableTitleName, OBJPROP_COLOR, foregroundColor);
   ObjectSetInteger(0, MarketTableTitleName, OBJPROP_FONTSIZE, TableFontSizePoints);
   ObjectSetInteger(0, MarketTableTitleName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, MarketTableTitleName, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, MarketTableTitleName, OBJPROP_ZORDER, 11);
   ObjectSetString(0, MarketTableTitleName, OBJPROP_FONT, TableFontName);
   string marketTimeframe = EnumToString((ENUM_TIMEFRAMES)_Period);
   StringReplace(marketTimeframe, "PERIOD_", "");
   ObjectSetString(0, MarketTableTitleName, OBJPROP_TEXT,
                   StringFormat("MARCHÉ EN COURS | %s", marketTimeframe));

   for(int row = 0; row < MarketTableRowCount(); ++row)
      for(int column = 0; column < 2; ++column)
      {
         string cellName = MarketTableCellPrefix + IntegerToString(row) + "_"
                           + IntegerToString(column);
         string backName = cellName + "_bg";
         string textName = cellName + "_text";
         int leftEdge = MarketTableColumnLeftEdge(column);
         int rowTop = MarketTableRowTop(row);
         int rowHeight = row == 0 ? TableHeaderRowHeight : TableRowHeight;

         if(ObjectFind(0, backName) < 0)
            ObjectCreate(0, backName, OBJ_RECTANGLE_LABEL, 0, 0, 0);
         ObjectSetInteger(0, backName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
         ObjectSetInteger(0, backName, OBJPROP_XDISTANCE, leftEdge);
         ObjectSetInteger(0, backName, OBJPROP_YDISTANCE, rowTop);
         ObjectSetInteger(0, backName, OBJPROP_XSIZE, MarketTableColumnWidth(column));
         ObjectSetInteger(0, backName, OBJPROP_YSIZE, rowHeight);
         ObjectSetInteger(0, backName, OBJPROP_BGCOLOR,
                          row == 0 ? foregroundColor : backgroundColor);
         ObjectSetInteger(0, backName, OBJPROP_COLOR, foregroundColor);
         ObjectSetInteger(0, backName, OBJPROP_BORDER_TYPE, BORDER_FLAT);
         ObjectSetInteger(0, backName, OBJPROP_BACK, false);
         ObjectSetInteger(0, backName, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, backName, OBJPROP_HIDDEN, true);
         ObjectSetInteger(0, backName, OBJPROP_ZORDER, 1);

         // Le texte est créé APRÈS son fond : l'ordre de dessin suit l'ordre de
         // création des objets, pas le ZORDER (voir la note G4 de SetTableCell).
         if(ObjectFind(0, textName) < 0)
            ObjectCreate(0, textName, OBJ_LABEL, 0, 0, 0);
         ObjectSetInteger(0, textName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
         ObjectSetInteger(0, textName, OBJPROP_ANCHOR, ANCHOR_LEFT);
         ObjectSetInteger(0, textName, OBJPROP_XDISTANCE, leftEdge + TableTextPaddingX);
         ObjectSetInteger(0, textName, OBJPROP_YDISTANCE, rowTop + rowHeight / 2);
         ObjectSetInteger(0, textName, OBJPROP_COLOR,
                          row == 0 ? backgroundColor
                                   : (column == 1
                                      ? MarketTableValueColor(row, foregroundColor)
                                      : foregroundColor));
         ObjectSetInteger(0, textName, OBJPROP_FONTSIZE, TableFontSizePoints);
         ObjectSetInteger(0, textName, OBJPROP_SELECTABLE, false);
         ObjectSetInteger(0, textName, OBJPROP_HIDDEN, true);
         ObjectSetInteger(0, textName, OBJPROP_ZORDER, 2);
         ObjectSetString(0, textName, OBJPROP_FONT, TableFontName);
         ObjectSetString(0, textName, OBJPROP_TEXT,
                         TableUppercaseText(MarketTableCellText(row, column)));
      }

   ChartRedraw(0);
   MarketTableRenderCacheKey = renderSignature;
   MarketTableRenderCacheValid = true;
}

void UpdateSignalTable()
{
   // EN PREMIER, et avant le retrait ci-dessous : le panneau de marché ne
   // dépend pas des signaux et reste affiché quand celui-ci disparaît.
   UpdateMarketTable();
   if(!InpShowTable || LatestSignalTime <= 0)
   {
      if(TableObjectsPresent)
      {
         DeleteTableObjects();
         ChartRedraw(0);
      }
      return;
   }
   long chartWidth = ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
   long chartHeight = ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
   color backgroundColor = (color)ChartGetInteger(0, CHART_COLOR_BACKGROUND);
   color foregroundColor = (color)ChartGetInteger(0, CHART_COLOR_FOREGROUND);
   string renderSignature = SwTableRenderSignature((int)chartWidth, (int)chartHeight,
                                                    backgroundColor, foregroundColor);
   if(TableRenderCacheValid && renderSignature == TableRenderCacheKey)
      return;
   TableObjectsPresent = true;
   MeasureTableMetrics();
   SwClampTablePosition(0);
   renderSignature = SwTableRenderSignature((int)chartWidth, (int)chartHeight,
                                            backgroundColor, foregroundColor);

   // P6/B4 : les sections d'une version antérieure sont nettoyées une seule
   // fois, au premier rendu ; le rendu courant n'en crée aucune.
   if(!TableLegacySectionsCleared)
   {
      for(int hidden = TableSectionCount(); hidden < TableMaxSections; ++hidden)
         DeleteTableSectionObjects(hidden);
      TableLegacySectionsCleared = true;
   }
   for(int section = 0; section < TableSectionCount(); ++section)
      for(int row = TableSectionRowCount(); row <= 21; ++row)
         for(int column = 0; column < TableMaxColumns; ++column)
         {
            string obsolete = TableCellPrefix + IntegerToString(section) + "_"
                              + IntegerToString(row) + "_" + IntegerToString(column);
            if(ObjectFind(0, obsolete + "_bg") >= 0)
               ObjectDelete(0, obsolete + "_bg");
            if(ObjectFind(0, obsolete + "_text") >= 0)
               ObjectDelete(0, obsolete + "_text");
         }

   if(ObjectFind(0, TablePanelName) < 0)
      ObjectCreate(0, TablePanelName, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, TablePanelName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, TablePanelName, OBJPROP_XDISTANCE, TableX);
   ObjectSetInteger(0, TablePanelName, OBJPROP_YDISTANCE, TableY);
   ObjectSetInteger(0, TablePanelName, OBJPROP_XSIZE, TableTotalWidth());
   ObjectSetInteger(0, TablePanelName, OBJPROP_YSIZE, TableTotalHeight());
   ObjectSetInteger(0, TablePanelName, OBJPROP_BGCOLOR, backgroundColor);
   ObjectSetInteger(0, TablePanelName, OBJPROP_COLOR, foregroundColor);
   ObjectSetInteger(0, TablePanelName, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, TablePanelName, OBJPROP_BACK, false);
   ObjectSetInteger(0, TablePanelName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, TablePanelName, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, TablePanelName, OBJPROP_ZORDER, 0);

   if(ObjectFind(0, TableHandleName) < 0)
      ObjectCreate(0, TableHandleName, OBJ_RECTANGLE_LABEL, 0, 0, 0);
   ObjectSetInteger(0, TableHandleName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, TableHandleName, OBJPROP_XDISTANCE, TableX);
   ObjectSetInteger(0, TableHandleName, OBJPROP_YDISTANCE, TableY);
   ObjectSetInteger(0, TableHandleName, OBJPROP_XSIZE, TableTotalWidth());
   ObjectSetInteger(0, TableHandleName, OBJPROP_YSIZE, TableTitleBarHeight);
   ObjectSetInteger(0, TableHandleName, OBJPROP_BGCOLOR, backgroundColor);
   ObjectSetInteger(0, TableHandleName, OBJPROP_COLOR, foregroundColor);
   ObjectSetInteger(0, TableHandleName, OBJPROP_BORDER_TYPE, BORDER_FLAT);
   ObjectSetInteger(0, TableHandleName, OBJPROP_SELECTABLE, true);
   ObjectSetInteger(0, TableHandleName, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, TableHandleName, OBJPROP_ZORDER, 10);

   if(ObjectFind(0, TableTitleName) < 0)
      ObjectCreate(0, TableTitleName, OBJ_LABEL, 0, 0, 0);
   ObjectSetInteger(0, TableTitleName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
   ObjectSetInteger(0, TableTitleName, OBJPROP_ANCHOR, ANCHOR_CENTER);
   ObjectSetInteger(0, TableTitleName, OBJPROP_XDISTANCE, TableX + TableTotalWidth() / 2);
   ObjectSetInteger(0, TableTitleName, OBJPROP_YDISTANCE,
                    TableY + TableTitleBarHeight / 2);
   ObjectSetInteger(0, TableTitleName, OBJPROP_COLOR, foregroundColor);
   ObjectSetInteger(0, TableTitleName, OBJPROP_FONTSIZE, TableFontSizePoints);
   ObjectSetInteger(0, TableTitleName, OBJPROP_SELECTABLE, false);
   ObjectSetInteger(0, TableTitleName, OBJPROP_HIDDEN, true);
   ObjectSetInteger(0, TableTitleName, OBJPROP_ZORDER, 11);
   ObjectSetString(0, TableTitleName, OBJPROP_FONT, TableFontName);
   string timeframe = EnumToString((ENUM_TIMEFRAMES)_Period);
   StringReplace(timeframe, "PERIOD_", "");
   ObjectSetString(0, TableTitleName, OBJPROP_TEXT,
                   StringFormat("SILENTWOLF | %s", timeframe));

   for(int section = 0; section < TableSectionCount(); ++section)
      for(int row = 0; row < TableSectionRowCount(); ++row)
         for(int column = 0; column < TableColumnCount(section); ++column)
         {
            string cellName = TableCellPrefix + IntegerToString(section) + "_"
               + IntegerToString(row) + "_" + IntegerToString(column) + "_bg";
            int leftEdge = TableColumnLeftEdge(section, column);
            int yPosition = TableRowTop(section, row);
            if(ObjectFind(0, cellName) < 0)
               ObjectCreate(0, cellName, OBJ_RECTANGLE_LABEL, 0, 0, 0);
            ObjectSetInteger(0, cellName, OBJPROP_CORNER, CORNER_LEFT_UPPER);
            ObjectSetInteger(0, cellName, OBJPROP_XDISTANCE, leftEdge);
            ObjectSetInteger(0, cellName, OBJPROP_YDISTANCE, yPosition);
            ObjectSetInteger(0, cellName, OBJPROP_XSIZE,
                             TableColumnWidth(section, column));
            ObjectSetInteger(0, cellName, OBJPROP_YSIZE,
                             row == 0 ? TableHeaderRowHeight : TableRowHeight);
            ObjectSetInteger(0, cellName, OBJPROP_BGCOLOR,
                             row == 0 ? foregroundColor : backgroundColor);
            ObjectSetInteger(0, cellName, OBJPROP_COLOR, foregroundColor);
            ObjectSetInteger(0, cellName, OBJPROP_BORDER_TYPE, BORDER_FLAT);
            ObjectSetInteger(0, cellName, OBJPROP_BACK, false);
            ObjectSetInteger(0, cellName, OBJPROP_SELECTABLE, false);
            ObjectSetInteger(0, cellName, OBJPROP_HIDDEN, true);
            ObjectSetInteger(0, cellName, OBJPROP_ZORDER, 1);
            SetTableCell(section, row, column,
                         TableCellText(row, column),
                         row == 0 ? foregroundColor : backgroundColor,
                         row == 0 ? backgroundColor : foregroundColor);
         }

   ChartRedraw(0);
   TableRenderCacheKey = renderSignature;
   TableRenderCacheValid = true;
}

// C9 : émission centralisée. Les canaux sont indépendants. Sources :
// « PlaySound - Common Functions - MQL5 Reference »
// (https://www.mql5.com/en/docs/common/playsound, consultée le 2026-11-12) :
// « The file must be located in terminal_directory\\Sounds or its
// sub-directory », « Only WAV files are played », retour « true - if the
// file is found, otherwise - false » ; la même page précise que PlaySound
// ne fonctionne pas dans le testeur de stratégies. « SendMail - Network
// Functions - MQL5 Reference »
// (https://www.mql5.com/en/docs/common/sendmail, consultée le 2026-11-12) :
// retour « true - if an email is put into the send queue », et « Sending
// can be prohibited in settings ». L'échec est donc rapporté.
void RaiseAlertWithoutPush(const string message)
{
   if(InpEnableAlertPopup)
      Alert(message);
   if(InpEnableSound && !PlaySound(InpSoundFile))
   {
      datetime now = TimeCurrent();
      if(LastSoundWarningTime == 0 || now - LastSoundWarningTime >= 60)
      {
         LastSoundWarningTime = now;
         Print("PlaySound a échoué pour \"", InpSoundFile,
               "\". Le fichier .wav doit se trouver dans <terminal>\\Sounds. Erreur: ",
               GetLastError());
      }
   }
   if(InpEnableEmail)
   {
      if(!TerminalInfoInteger(TERMINAL_EMAIL_ENABLED))
         Print("SendMail ignoré : l'email n'est pas activé dans le terminal.");
      else if(!SendMail("Pattern Fusion Pin Bar", message))
         Print("SendMail a échoué. Erreur: ", GetLastError());
   }
}

bool EnqueueMultiAlert(const string message);
void DrainMultiAlerts();

void RaiseAlert(const string message)
{
   EnqueueMultiAlert(message);
   DrainMultiAlerts();
}

#define SW_ALERT_PUSH_SPLIT
#include "../../Include/SilentWolf/SilentWolfMultiAlerts.mqh"
#include "../../Include/SilentWolf/SilentWolfEmaAlerts.mqh"
#include "../../Include/SilentWolf/SilentWolfJournal.mqh"

int OnInit()
{
   if(InpWickBodyRatio <= 0.0 || InpArrowOffsetRangeRatio < 0.0
      || InpStopBufferPoints < 0.0
      // InpAtrPeriod etait la SEULE periode sans borne haute. Une valeur
      // demesuree ne refusait rien : iATR renvoyait un handle valide dont
      // aucune bougie n'etait jamais calculee, donc le mode ATR du stop et le
      // filtre de taille attendaient des donnees pour toujours, en silence.
      || InpAtrPeriod < 1 || InpAtrPeriod > 10000 || InpAtrMultiplier < 0.0
      || InpMinRangeAtr < 0.0 || InpMaxSignalAgeBars < 0
      || InpMaxSignalAgeBarsM5 < 0 || InpMaxSignalAgeBarsM15 < 0
      || InpMaxSignalAgeBarsM30 < 0 || InpMaxSignalAgeBarsH1 < 0
      || InpRsiOversold < 0.0 || InpRsiOverbought > 100.0
      || InpRsiOversold >= InpRsiOverbought
      || InpMinWickRangeRatio < 0.0 || InpMinWickRangeRatio > 1.0
      || InpMaxOppositeWickRatio < 0.0 || InpMaxOppositeWickRatio > 1.0
      || InpHaramiCrossMaxBodyRatio < 0.0 || InpHaramiCrossMaxBodyRatio > 1.0
      // Les deux seuils du marubozu etaient les SEULS rapports de geometrie
      // sans borne, alors que tous les autres en ont une, et ils decident a
      // eux seuls de l'existence de la deuxieme forme de signal. Hors bornes,
      // ils ne refusaient rien : ils derivaient en silence.
      //   corps <= 0      : MathAbs(corps) < amplitude x negatif n'est jamais
      //                     vrai, le test de corps est toujours franchi ;
      //   corps > 1       : il ne peut jamais l'etre, aucun marubozu ne passe ;
      //   meche < 0       : upper <= negatif est toujours faux, idem ;
      //   meche > 1       : la borne de meche ne contraint plus rien.
      // Aucun message ne le signalait. Ces quatre cas sont desormais refuses
      // a l'initialisation, comme les autres rapports.
      || InpMarubozuBodyRatio <= 0.0 || InpMarubozuBodyRatio > 1.0
      || InpMarubozuWickRatio < 0.0 || InpMarubozuWickRatio > 1.0
      // A1 : validation des nouveaux inputs, même mécanisme que les autres.
      // La borne haute manquait : au-dela de 1 le rapport ne contraint plus
      // rien, puisque IsInsideBar exige déjà une inclusion stricte.
       || InpInsideBarMaxRatio <= 0.0 || InpInsideBarMaxRatio > 1.0)
      return INIT_PARAMETERS_INCORRECT;

   // Les deux réglages ZigZag n'étaient contrôlés QUE dans
   // BuildStructuralSwings, qui se borne à renvoyer false. Une combinaison
   // invalide - dégroupement >= profondeur est la plus facile à produire,
   // c'est le reglage qu'on augmente - ne faisait donc pas échouer
   // l'initialisation : la structure restait introuvable pour toujours, donc
   // AUCUN signal de forme 1, avec pour seule trace une ligne de journal par
   // minute. Tous les autres réglages de géométrie refusent l'initialisation ;
   // ceux-la le font désormais aussi. Le contrôle d'execution reste en place.
   if(InpZigZagDepth < 2 || InpZigZagBackstep < 0
      || InpZigZagBackstep >= InpZigZagDepth)
   {
      Print("Paramètres ZigZag invalides : profondeur=", InpZigZagDepth,
            ", dégroupement=", InpZigZagBackstep,
            " : profondeur >= 2 et dégroupement entre 0 et profondeur - 1.");
      return INIT_PARAMETERS_INCORRECT;
   }

   if(InpElderEmaPeriod < 1 || InpElderEmaPeriod > 10000)
   {
      Print("Période EMA Elder Ray invalide : ", InpElderEmaPeriod,
            " ; valeur attendue entre 1 et 10000.");
      return INIT_PARAMETERS_INCORRECT;
   }

   if(InpForceIndexShortPeriod < 1 || InpForceIndexShortPeriod > 1000
      || InpForceIndexTrendPeriod < 1 || InpForceIndexTrendPeriod > 1000)
   {
      Print("Périodes Force Index invalides : court=", InpForceIndexShortPeriod,
            ", tendance=", InpForceIndexTrendPeriod, ", lecteur interne=", InpInternalBufferOnly,
            " : valeurs attendues entre 1 et 1000.");
      return INIT_PARAMETERS_INCORRECT;
   }

   // Les réglages de sessions n'étaient bornés nulle part, alors qu'ils
   // entrent dans une arithmétique d'entiers et dans une boucle d'historique
   // relancée à chaque bougie M5 : une heure démesurée débordait le calcul
   // `(heure + décalage) * 3600` en int, et un nombre de jours démesuré
   // faisait lire l'historique M5 de centaines de journées toutes les cinq
   // secondes, au détriment du calcul des signaux. Les bornes ci-dessous
   // couvrent tous les fuseaux réels et tout affichage utile.
   if(BrokerGMTOffset < -12 || BrokerGMTOffset > 14
      || DaysToShow < 0 || DaysToShow > 30
      || AsiaStart < 0 || AsiaStart > 24 || AsiaEnd < 0 || AsiaEnd > 24
      || FrankfurtStart < 0 || FrankfurtStart > 24
      || FrankfurtEnd < 0 || FrankfurtEnd > 24
      || LondonStart < 0 || LondonStart > 24 || LondonEnd < 0 || LondonEnd > 24
      || NewYorkStart < 0 || NewYorkStart > 24 || NewYorkEnd < 0 || NewYorkEnd > 24)
   {
      Print("Réglages de sessions invalides : décalage GMT=", BrokerGMTOffset,
            ", jours=", DaysToShow,
            " : décalage entre -12 et 14, jours entre 0 et 30, heures entre 0 et 24.");
      return INIT_PARAMETERS_INCORRECT;
   }

   if(!InpInternalBufferOnly)
   {
      MeasureTableMetrics();
      long chartWidth = ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
      long chartHeight = ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
      TableX = (int)chartWidth - TableTotalWidth() - 12;
      if(TableX < 8)
         TableX = 8;
      TableY = (int)chartHeight - TableTotalHeight() - 12;
      if(TableY < 8)
         TableY = 8;
      double savedX, savedY;
      if(GlobalVariableCheck(TablePositionKey("x"))
         && GlobalVariableCheck(TablePositionKey("y")))
      {
         if(GlobalVariableGet(TablePositionKey("x"), savedX)
            && GlobalVariableGet(TablePositionKey("y"), savedY))
         {
            TableX = (int)MathMax(0, MathMin(savedX, MathMax(0, chartWidth - TableTotalWidth())));
            TableY = (int)MathMax(0, MathMin(savedY, MathMax(0, chartHeight - TableTotalHeight())));
            TablePositionCustomized = true;
         }
         else
            Print("Impossible de restaurer la position du panneau. Erreur: ", GetLastError());
      }
   }

   // C6 : l'ATR est aussi nécessaire au filtre de taille, pas seulement au stop.
   // Ces deux usages DÉCIDENT DE SIGNAUX : sans handle, l'indicateur ne doit pas
   // démarrer. Le panneau de marché en a besoin lui aussi, pour normaliser ses
   // écarts, mais ce n'est QU'UN AFFICHAGE : un handle manquant y vaut « n/d »,
   // pas un refus de démarrer. Les lecteurs internes (InpInternalBufferOnly)
   // n'affichent aucun panneau et ne créent donc aucun handle ATR de ce fait.
   bool atrCritical = InpStopBufferMode == STOP_BUFFER_ATR
                      || InpMinRangeAtr > 0.0;
   bool atrRequired = atrCritical || (InpShowTable && !InpInternalBufferOnly);
   if(atrRequired)
      AtrHandle = iATR(_Symbol, _Period, InpAtrPeriod);
   if(atrRequired && !atrCritical && AtrHandle == INVALID_HANDLE)
      Print("Handle ATR indisponible : les écarts du panneau de marché "
            "afficheront « n/d ». Erreur: ", GetLastError());
   if(atrCritical && AtrHandle == INVALID_HANDLE)
   {
      // Ce bloc n'est atteint que lorsque iATR a échoué : il n'y a aucun
      // handle à libérer ici.
      Print("Impossible de créer le handle ATR. Erreur: ", GetLastError());
      return INIT_FAILED;
   }

   SwInitHandles();
   if(InpEnablePush && MQLInfoInteger(MQL_TESTER))
      Print("Notifications push indisponibles dans le testeur MT5.");
   else if(InpEnablePush && !TerminalInfoInteger(TERMINAL_NOTIFICATIONS_ENABLED))
      Print("Notifications push désactivées dans MT5 : configurez l'onglet Notifications et le MetaQuotes ID.");

   if(!SetIndexBuffer(0, BullishBuffer, INDICATOR_DATA)
      || !SetIndexBuffer(1, BearishBuffer, INDICATOR_DATA)
      || !SetIndexBuffer(2, SignalReadyBuffer, INDICATOR_DATA)
      || !SetIndexBuffer(3, ForceExitBuffer, INDICATOR_DATA)
      || !SetIndexBuffer(4, ForceExitReadyBuffer, INDICATOR_DATA))
   {
      Print("SilentWolf : initialisation des buffers impossible : ", GetLastError());
      return INIT_FAILED;
   }
   ArraySetAsSeries(BullishBuffer, true);
   ArraySetAsSeries(BearishBuffer, true);
   ArraySetAsSeries(SignalReadyBuffer, true);
   ArraySetAsSeries(ForceExitBuffer, true);
   ArraySetAsSeries(ForceExitReadyBuffer, true);
   for(int plot = 2; plot < 5; ++plot)
   {
      ResetLastError();
      if(!PlotIndexSetInteger(plot, PLOT_SHOW_DATA, false))
      {
         PrintFormat("SilentWolf : masquage du plot d'alerte %d impossible : %d ; calcul maintenu.",
                     plot, GetLastError());
      }
   }
   PlotIndexSetDouble(0, PLOT_EMPTY_VALUE, EMPTY_VALUE);
   PlotIndexSetDouble(1, PLOT_EMPTY_VALUE, EMPTY_VALUE);
   IndicatorSetInteger(INDICATOR_DIGITS, _Digits);
   IndicatorSetString(INDICATOR_SHORTNAME, "silentwolfforex");
   if(InpInternalBufferOnly)
      return INIT_SUCCEEDED;
   // Deux bornes qui ne se suivent pas ne découpent rien : la classe de
   // fragilité serait arbitraire. On refuse plutôt que d'afficher un repère
   // faux, parce qu'une classe affichée est lue comme un jugement.
   if(!(InpFragilityHighAtr > 0.0) || !(InpFragilityLowAtr > InpFragilityHighAtr))
   {
      Print("SilentWolf : bornes de fragilité invalides. Il faut ",
            "0 < InpFragilityHighAtr < InpFragilityLowAtr.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(InpInternalVisualAlerts)
   {
      Print("SilentWolf : InpInternalVisualAlerts est réservé aux instances internes.");
      return INIT_PARAMETERS_INCORRECT;
   }
   if(!ConfigureMultiAlertTimeframes())
   {
      Print("SilentWolf : InpAlertTimeframes invalide (ex. M5,H1) ; toutes les unités standard sont activées.");
      if(!SelectAllMultiAlertTimeframes())
         return INIT_FAILED;
   }
   if(!InitMultiAlerts())
      return INIT_PARAMETERS_INCORRECT;
   // Un ancien tracé qu'on ne parvient pas à effacer est inerte : il ne peut
   // fausser aucun signal. Refuser l'initialisation pour autant privait le
   // graphique de TOUS ses signaux pour un objet résiduel. L'échec est
   // désormais nommé dans le journal et le chargement se poursuit.
   if(!SwDeleteLegacyOverlays(AutoLiquidityPrefix, "SilentWolfLiquidityForex_",
                              "SilentWolfSwingSweepForex_", "PatternFusionPinBarSweepForex_"))
      Print("SilentWolf : anciens tracés partiellement conservés ; suppression manuelle possible.");
   // L'outil de dessin « ligne haussière / baissière » a été retiré : ses
   // boutons et ses lignes, laissés par une version antérieure, sont effacés.
   if(!SwDeleteDrawingToolObjects())
      Print("SilentWolf : anciennes lignes de dessin partiellement conservées ; suppression manuelle possible.");
   if(!EventSetTimer(5))
   {
      Print("Impossible de démarrer le timer des sessions. Erreur: ", GetLastError());
      return INIT_FAILED;
   }
   DrawTradingSessions();
   MultiAlertProgressDirty = true;
   if(SaveMultiAlertsCheckpoint())
      MultiAlertProgressDirty = false;
   return INIT_SUCCEEDED;
}

int OnCalculate(const int rates_total, const int prev_calculated,
                const datetime &time[], const double &open[],
                const double &high[], const double &low[],
                const double &close[], const long &tick_volume[],
                const long &volume[], const int &spread[])
{
   if(rates_total < 5)
      return 0;
   ForceExitBuffer[0] = EMPTY_VALUE;
   ForceExitReadyBuffer[0] = 0.0;

   ArraySetAsSeries(time, true);
   ArraySetAsSeries(open, true);
   ArraySetAsSeries(high, true);
   ArraySetAsSeries(low, true);
   ArraySetAsSeries(close, true);
   // Indispensable : sans cela spread[] reste indexe en chronologique, 0 etant
   // la bougie la plus ancienne, et SwBarSpreadPoints lirait une autre bougie
   // que celle demandee. tick_volume[] et volume[] ne sont pas utilises ici.
   ArraySetAsSeries(spread, true);
   // Nouvelle passe : la borne d'historique exploitable doit etre rebalayee.
   SwUsableHistoryCachedRates = 0;
   if(!SwSupportsSignals())
   {
      if(prev_calculated == 0)
      {
         ArrayInitialize(BullishBuffer, EMPTY_VALUE);
         ArrayInitialize(BearishBuffer, EMPTY_VALUE);
         ArrayInitialize(SignalReadyBuffer, EMPTY_VALUE);
         ArrayInitialize(ForceExitBuffer, EMPTY_VALUE);
         ArrayInitialize(ForceExitReadyBuffer, EMPTY_VALUE);
      }
      int unsupportedBars = InpInternalBufferOnly && prev_calculated == 0 ? rates_total : 2;
      for(int bar = 0; bar < unsupportedBars; ++bar)
      {
         BullishBuffer[bar] = EMPTY_VALUE;
         BearishBuffer[bar] = EMPTY_VALUE;
         SignalReadyBuffer[bar] = 1.0;
         ForceExitBuffer[bar] = EMPTY_VALUE;
         ForceExitReadyBuffer[bar] = 1.0;
      }
      if(prev_calculated == 0 || LastBarTime != time[0])
      {
         LastBarTime = time[0];
         if(!InpInternalBufferOnly)
         {
            SwInfoForceContext = true;
            SwRefreshInfo();
            SwInfoForceContext = false;
         }
         if(InpShowTable && !InpInternalBufferOnly) UpdateSignalTable();
      }
      return rates_total;
   }

   bool firstCalculation = LastBarTime == 0;
   bool newBar = !firstCalculation && time[0] != LastBarTime;
   // Pas de cotation relu une fois par bougie, et non une fois par bougie
   // examinee : la valeur ne bouge qu'avec les spécifications du contrat.
   if(firstCalculation || newBar)
      SwRefreshTickSize();
   bool missedBars = false;
   // L'alerte reste armée si des données manquent.
   if(newBar)
   {
      int previousBarShift = iBarShift(_Symbol, _Period, LastBarTime, true);
      if(previousBarShift > 1)
      {
         missedBars = true;
         PrintFormat("SilentWolf : %d barres intermédiaires à rejouer par les lecteurs d'alertes.",
                     previousBarShift - 1);
      }
      PendingNewBarAlert = true;
      NextDataRetryMs = 0;
   }
   SwHandleDataRetry();
   bool fullRecalculation = prev_calculated == 0 || SignalsDirty || missedBars
                            || (newBar && !PositionStateInitialized);
   bool recalculateSignals = fullRecalculation || newBar || PendingNewBarAlert;
   if(!recalculateSignals && LatestSignalTime > 0)
   {
      int shift = iBarShift(_Symbol, _Period, LatestSignalTime, true);
      if(shift < 1)
         recalculateSignals = true;
      else if(!IndicatorDataPending && LatestSignalStatus != "SORTIE CONTRAIRE"
              && LatestSignalStatus != "n/d (HISTORIQUE)")
      {
         double refreshedExit = EMPTY_VALUE;
         string status = SignalStatus(shift, LatestSignalDirection, LatestEntry1Price,
                                      LatestStopPrice, LatestTakeProfit1, high, low,
                                      close, refreshedExit);
         // Assigné même quand le statut ne change pas : la valeur décrit
         // toujours le même signal, et l'oublier laisserait un prix périmé.
         LatestSignalExitPrice = refreshedExit;
         if(status != LatestSignalStatus)
         {
            LatestSignalStatus = status;
            if(!SignalCanBeTracked(status) && ActiveSignalTime == LatestSignalTime)
            {
               ActiveSignalDirection = 0;
               ActiveSignalTime = 0;
            }
            if(InpShowTable && !InpInternalBufferOnly) UpdateSignalTable();
         }
      }
   }
   if(!recalculateSignals)
      return rates_total;

   if(!BuildStructuralSwings(rates_total, time, high, low, close, fullRecalculation))
   {
      SignalsDirty = true;
      SignalReadyBuffer[1] = 0.0;
      return 0;
   }
   if(!BuildSessionVwap(rates_total, time, high, low, close, tick_volume, fullRecalculation))
   {
      SignalsDirty = true;
      SignalReadyBuffer[1] = 0.0;
      return 0;
   }
   // C-R1 : l'alerte d'ENTRÉE est armée UNIQUEMENT à l'ouverture d'une
   // nouvelle barre (newBar, ou premier calcul pour un chargement à chaud).
   // Les recalculs en cours de barre ne réarment pas ; ils peuvent seulement rattraper
   // une alerte armée non encore consommée (données manquantes à l'ouverture).
   if(newBar || firstCalculation)
      EntryAlertArmedBarTime = time[1];
   int oldestSignalIndex = rates_total - 2;
   int previousShift = LatestSignalTime > 0
                       ? iBarShift(_Symbol, _Period, LatestSignalTime, true) : -1;
   datetime previousTime = LatestSignalTime;
   int previousDirection = LatestSignalDirection;
   string previousName = LatestSignalName;
   int previousPatternLength = LatestPatternLength;
   int previousPatternOffset = LatestPatternOffset;
   double previousEntry = LatestEntry1Price;
   double previousRisk = LatestEntry1Risk;
   double previousStop = LatestStopPrice;
   double previousTakeProfit1 = LatestTakeProfit1;

   if(fullRecalculation)
   {
      ArrayInitialize(BullishBuffer, EMPTY_VALUE);
      ArrayInitialize(BearishBuffer, EMPTY_VALUE);
      ArrayInitialize(SignalReadyBuffer, EMPTY_VALUE);
      ArrayInitialize(ForceExitBuffer, EMPTY_VALUE);
      ArrayInitialize(ForceExitReadyBuffer, EMPTY_VALUE);
      ForceExitBuffer[0] = EMPTY_VALUE;
      ForceExitReadyBuffer[0] = 0.0;
   }
   else
   {
      // Effacer aussi la flèche précédente si elle est hors de la plage rescannée.
      // Elle se pose sur l'extrême de la FIGURE et non sur la bougie du signal :
      // toute la plage de la figure précédente est effacée, sinon une valeur
      // périmée subsistait dans le tampon à l'ancien emplacement.
      if(!InpInternalBufferOnly && previousShift >= 0 && previousShift < rates_total)
      {
         int previousFigureLength = previousPatternLength > 0 ? previousPatternLength : 1;
         int previousLast = MathMin(rates_total - 1,
                                    previousShift + previousPatternOffset
                                    + previousFigureLength - 1);
         for(int index = previousShift; index <= previousLast; ++index)
         {
            BullishBuffer[index] = EMPTY_VALUE;
            BearishBuffer[index] = EMPTY_VALUE;
         }
      }
      // Seul le dernier signal est publié ; le nouvel emplacement et sa
      // barre précédente suffisent en plus de previousShift ci-dessus.
      int clearUpperBound = MathMin(rates_total - 1, 1);
      for(int index = 0; index <= clearUpperBound; ++index)
      {
         BullishBuffer[index] = EMPTY_VALUE;
         BearishBuffer[index] = EMPTY_VALUE;
      }
   }
   // C8 : la barre est acquise, l'horodatage peut avancer.
   LastBarTime = time[0];
   // P3 (a) : au tout premier calcul, la barre de confirmation déjà fermée est
   // marquée comme déjà traitée, en ENTRÉE comme en SORTIE. Sans ce marquage,
   // les déclencheurs d'alerte émettraient une alerte pour un signal purement
   // historique au chargement de l'indicateur.
   if(firstCalculation)
   {
      LastEntryAlertBarTime = time[1];
      LastExitProcessedBarTime = time[1];
   }
   SignalsDirty = false;
   IndicatorDataPending = false;
   ContextDataPending = false;
   HistoricalSignalGapIndex = 0;
   LatestSignalTime = 0;
   LatestSignalStatus = "--";
   LatestSignalExitPrice = EMPTY_VALUE;
   LatestEntry1Price = 0.0;
   LatestEntry1Risk = EMPTY_VALUE;
   LatestSignalDirection = 0;
   LatestSignalName = "";
   LatestPatternLength = 0;
   LatestPatternOffset = 1;
   LatestStopPrice = EMPTY_VALUE;
   LatestTakeProfit1 = EMPTY_VALUE;
   LatestTakeProfitAmount = EMPTY_VALUE;
   int latestSignalIndex = -1;
   if(fullRecalculation)
   {
      // L'historique a pu être révisé : la mémoire de sortie contraire, qui
      // suppose un historique stable, est jetee.
      ResetOppositeExitCache();
      ArrayInitialize(RejectedByReason, 0);
      FoundPatternCount = 0;
      AcceptedSignalCount = 0;
      UnclassifiedRejectionCount = 0;
      if(!InpInternalBufferOnly)
      {
         LatestDelayedRelease = 0;
         LatestDelayedDirection = 0;
      }
   }
   bool currentBarEntrySignal = false;
   int currentBarEntryDirection = 0;
   string currentBarEntryName = "";
   datetime replayPreviousTime = fullRecalculation ? 0 : ReplayPreviousSignalTime;
   int replayPreviousDirection = fullRecalculation ? 0 : ReplayPreviousSignalDirection;
   bool replayPreviousKnown = fullRecalculation ? true : ReplayPreviousSignalKnown;
   bool trackedSignalFound = false;
   bool trackedSignalActive = false;
   bool unknownInitialStatus = false;
   datetime latestActiveTime = 0;
   int latestActiveDirection = 0;

   int searchOldestIndex = oldestSignalIndex;
   // Un calcul complet parcourt l'historique disponible.
   int scanOldestIndex = fullRecalculation ? searchOldestIndex : 1;
   if(InpInternalBufferOnly && fullRecalculation)
      for(int i = oldestSignalIndex; i > scanOldestIndex; --i)
         SwPublishReplayBar(i, time[i], 0, true,
                            replayPreviousTime, replayPreviousDirection, replayPreviousKnown);
   // Marqueur structurel tardif : seul le dernier événement valide est affiché.
   // Le balayage part donc de la bougie la plus récente et s'arrête au premier
   // résultat, au lieu d'évaluer chaque événement de structure de tout
   // l'historique pour n'en garder qu'un. Les instances internes d'alerte ne
   // publient pas ce marqueur.
   if(!InpInternalBufferOnly)
      for(int release = 1; release <= scanOldestIndex; ++release)
      {
         if(StructuralDirection[release] == 0)
            continue;
         int delayedDirection, delayedPatternIndex, delayedLength;
         string delayedName;
         if(!FindDelayedStructuralSignal(release, rates_total, time, open, high, low,
                                         close, delayedDirection, delayedPatternIndex,
                                         delayedLength, delayedName))
            continue;
         int delayedExtreme = StructuralExtremeIndex[release];
         LatestDelayedRelease = time[release - 1];
         LatestDelayedPattern = time[delayedPatternIndex];
         LatestDelayedExtremeTime = time[delayedExtreme];
         LatestDelayedPrice = delayedDirection > 0
                              ? low[delayedExtreme] - AdaptiveArrowOffset(high[delayedExtreme] - low[delayedExtreme])
                              : high[delayedExtreme] + AdaptiveArrowOffset(high[delayedExtreme] - low[delayedExtreme]);
         LatestDelayedDirection = delayedDirection;
         LatestDelayedName = delayedName;
         break;
      }
   for(int i = scanOldestIndex; i >= 1; --i)
   {
      int direction, patternIndex, patternLength;
      string patternName;
      double signalStopPrice = EMPTY_VALUE;
      // Recherche d'entrée avec tous les filtres de confirmation.
      // Les inside bars sont toujours admises en entrée.
      CandidateRejection = REJECT_NONE;
      CandidatePatternFound = false;
      ulong readFailuresBefore = SignalReadFailureSerial;
      bool accepted = FindConfirmedSignal(i, rates_total, time, open, high, low, close,
                                        true, true, direction, patternIndex,
                                        patternLength, patternName, signalStopPrice);
      if(InpInternalBufferOnly)
         SwPublishReplayBar(i, time[i], accepted ? direction : 0,
                            !IndicatorDataPending && SignalReadFailureSerial == readFailuresBefore,
                            replayPreviousTime, replayPreviousDirection, replayPreviousKnown);
      if(fullRecalculation && CandidatePatternFound)
      {
         ++FoundPatternCount;
         if(!accepted && CandidateRejection > REJECT_NONE && CandidateRejection <= REJECT_FORCE)
            ++RejectedByReason[(int)CandidateRejection];
         else if(!accepted)
            ++UnclassifiedRejectionCount;
      }
      if(!accepted)
         continue;

      if(fullRecalculation)
         ++AcceptedSignalCount;

      if(i == 1)
      {
         currentBarEntrySignal = true;
         currentBarEntryDirection = direction;
         currentBarEntryName = patternName;
      }

      // C3/C13 : le stop vient de FindConfirmedSignal, déjà calculé avant le
      // tracé de la flèche. Plus de second appel à CalculateStopPrice.
      double stopPrice = signalStopPrice;
      double entry1 = SignalEntryPrice(i, close);
      double entry1Risk = stopPrice == EMPTY_VALUE
                          ? EMPTY_VALUE
                          : EstimateLoss(entry1, stopPrice, direction,
                                         SwBarSpreadPoints(spread, i, rates_total));

      int maxAge = EffectiveMaxSignalAgeBars();
      bool trackCandidate = time[i] == ActiveSignalTime && direction == ActiveSignalDirection;
      bool initializeCandidate = !PositionStateInitialized
                                 && (maxAge <= 0 || i - 1 <= maxAge);
      if(trackCandidate || initializeCandidate)
      {
         double candidateTp1 = EMPTY_VALUE;
         bool targetsReady = ContextTargetsAtSignal(entry1, stopPrice, direction,
                                                    SwBarSpreadPoints(spread, i, rates_total),
                                                    candidateTp1);
         // Valeur jetable : ce signal n'est pas celui que le journal suit.
         double candidateExit = EMPTY_VALUE;
         string candidateStatus = targetsReady
                                  ? SignalStatus(i, direction, entry1, stopPrice,
                                                 candidateTp1, high, low, close,
                                                 candidateExit)
                                  : "n/d (HISTORIQUE)";
         if(trackCandidate)
         {
            trackedSignalFound = true;
            trackedSignalActive = SignalCanBeTracked(candidateStatus);
         }
         bool oppositeExit = false;
         if(initializeCandidate && SignalCanBeTracked(candidateStatus))
            oppositeExit = HasOppositeExit(i, time[i], direction, rates_total,
                                           time, open, high, low, close);
         bool unknownExit = HistoricalSignalGapIndex > 0 && HistoricalSignalGapIndex < i;
         bool unknownStatus = StringFind(candidateStatus, "n/d (") == 0
                              && candidateStatus != "n/d (ASK)";
         if(initializeCandidate && (unknownStatus || unknownExit))
            unknownInitialStatus = true;
         if(initializeCandidate && SignalCanBeTracked(candidateStatus)
            && !oppositeExit && !unknownExit)
         {
            latestActiveTime = time[i];
            latestActiveDirection = direction;
         }
      }

      latestSignalIndex = i;
      LatestSignalTime = time[i];
      LatestEntry1Price = entry1;
      LatestEntry1Risk = entry1Risk;
      LatestSignalDirection = direction;
      LatestSignalName = patternName;
      LatestPatternLength = patternLength;
      LatestPatternOffset = patternIndex - i;
      LatestStopPrice = stopPrice;
   }


   if(HistoricalSignalGapIndex > 0 && latestSignalIndex > HistoricalSignalGapIndex)
   {
      latestSignalIndex = -1;
      LatestSignalTime = 0;
      LatestSignalDirection = 0;
      LatestSignalName = "";
      LatestPatternLength = 0;
      LatestPatternOffset = 1;
      LatestEntry1Price = 0.0;
      LatestEntry1Risk = EMPTY_VALUE;
      LatestStopPrice = EMPTY_VALUE;
   }
   int initialMaxAge = EffectiveMaxSignalAgeBars();
   if(HistoricalSignalGapIndex > 0
      && (initialMaxAge <= 0 || HistoricalSignalGapIndex - 1 <= initialMaxAge))
      unknownInitialStatus = true;

    int displayedIndex = DisplayedSignalIndex(latestSignalIndex,
                                              (fullRecalculation && (!InpInternalBufferOnly || InpInternalVisualAlerts))
                                              || (HistoricalSignalGapIndex > 0 && previousShift > HistoricalSignalGapIndex)
                                              ? -1 : previousShift,
                                              scanOldestIndex);
   if(displayedIndex != latestSignalIndex)
   {
      latestSignalIndex = displayedIndex;
      LatestSignalTime = previousTime;
      LatestSignalDirection = previousDirection;
      LatestSignalName = previousName;
      LatestPatternLength = previousPatternLength;
      LatestPatternOffset = previousPatternOffset;
      LatestEntry1Price = previousEntry;
      LatestEntry1Risk = previousRisk;
      LatestStopPrice = previousStop;
      LatestTakeProfit1 = previousTakeProfit1;
   }
   if(latestSignalIndex >= 1)
   {
      bool targetsReady = ContextTargetsAtSignal(LatestEntry1Price, LatestStopPrice,
                                                LatestSignalDirection,
                                                SwBarSpreadPoints(spread, latestSignalIndex,
                                                                  rates_total),
                                                LatestTakeProfit1);
      LatestTakeProfitAmount = targetsReady && !InpInternalBufferOnly
                               ? EstimateProfit(LatestEntry1Price, LatestTakeProfit1,
                                                LatestSignalDirection)
                               : EMPTY_VALUE;
      LatestSignalExitPrice = EMPTY_VALUE;
      LatestSignalStatus = targetsReady
                           ? SignalStatus(latestSignalIndex, LatestSignalDirection,
                                          LatestEntry1Price, LatestStopPrice,
                                          LatestTakeProfit1, high, low, close,
                                          LatestSignalExitPrice)
                           : "n/d (HISTORIQUE)";
      if(SignalCanBeTracked(LatestSignalStatus))
      {
         if(HasOppositeExit(latestSignalIndex, LatestSignalTime, LatestSignalDirection, rates_total,
                            time, open, high, low, close))
         {
            LatestSignalStatus = "SORTIE CONTRAIRE";
            LatestSignalExitPrice = OppositeExitPrice;
         }
         else if(HistoricalSignalGapIndex > 0 && HistoricalSignalGapIndex < latestSignalIndex)
            LatestSignalStatus = "n/d (HISTORIQUE)";
      }
      if(previousShift > oldestSignalIndex && ActiveSignalTime == LatestSignalTime
         && ActiveSignalDirection == LatestSignalDirection)
      {
         trackedSignalFound = true;
         trackedSignalActive = SignalCanBeTracked(LatestSignalStatus);
      }
   }

   if(fullRecalculation)
      PrintFormat("SilentWolf : patterns=%d acceptes=%d non classes=%d swing=%d confirmation=%d stop=%d geometrie=%d donnees=%d range=%d convergence=%d",
                  FoundPatternCount, AcceptedSignalCount,
                  UnclassifiedRejectionCount, RejectedByReason[REJECT_SWING],
                  RejectedByReason[REJECT_CONFIRMATION],
                  RejectedByReason[REJECT_STOP], RejectedByReason[REJECT_GEOMETRY],
                  RejectedByReason[REJECT_DATA], RejectedByReason[REJECT_RANGE],
                  RejectedByReason[REJECT_FORCE]);

   if(!InpInternalBufferOnly)
   {
      SwInfoForceContext = fullRecalculation || newBar;
      SwRefreshInfo();
      SwInfoForceContext = false;
   }
   if(!IndicatorDataPending && ActiveSignalDirection != 0
      && (!trackedSignalFound || !trackedSignalActive))
   {
      ActiveSignalDirection = 0;
      ActiveSignalTime = 0;
   }

   if(HistoricalSignalGapIndex > 0
      && (initialMaxAge <= 0 || HistoricalSignalGapIndex - 1 <= initialMaxAge))
      unknownInitialStatus = true;
   if(!IndicatorDataPending && !PositionStateInitialized && !unknownInitialStatus)
   {
      ActiveSignalDirection = latestActiveDirection;
      ActiveSignalTime = latestActiveTime;
      PositionStateInitialized = true;
   }

   if(!InpInternalBufferOnly)
   {
      UpdatePatternArrow(latestSignalIndex, LatestPatternOffset, LatestPatternLength,
                         LatestSignalDirection, rates_total, time, high, low);
      UpdateDelayedStructuralMarker();
      UpdateSignalTable();
   }

   if(InpInternalBufferOnly)
   {
      ReplayPreviousSignalTime = replayPreviousTime;
      ReplayPreviousSignalDirection = replayPreviousDirection;
      ReplayPreviousSignalKnown = replayPreviousKnown;
      if(IndicatorDataPending)
      {
         SignalReadyBuffer[1] = 0.0;
         ForceExitReadyBuffer[1] = 0.0;
      }
   }

   // C8 : PendingNewBarAlert est consommé ici, après un recalcul complet.
   PendingNewBarAlert = false;
   int confirmationIndex = 1;

   // P3 (a) étendu à la SORTIE : l'évaluation de sortie n'est plus
   // conditionnée par PendingNewBarAlert mais par la barre de confirmation
   // déjà traitée. L'évaluation est idempotente.
   if(LastExitProcessedBarTime != time[confirmationIndex])
   {
      int direction, patternIndex, patternLength;
      string patternName;
      double alertStopPrice;

      // Les inside bars ne déclenchent pas de sortie interne.
      bool confirmedPattern = FindConfirmedSignal(confirmationIndex, rates_total,
                                                   time, open, high, low, close,
                                                   false, false,
                                                   direction, patternIndex,
                                                   patternLength, patternName,
                                                   alertStopPrice);
      if(!IndicatorDataPending && confirmedPattern && ActiveSignalDirection != 0
         && direction != ActiveSignalDirection)
      {
         LastExitProcessedBarTime = time[confirmationIndex];
         ActiveSignalDirection = 0;
         ActiveSignalTime = 0;
      }
   }

   // P3 (a) + C-R1 : l'alerte d'ENTRÉE est émise uniquement si la barre de
   // confirmation courante est ARMÉE. Le marquage EntryAlertArmedBarTime
   // n'est posé qu'à l'ouverture d'une barre ; les recalculs en cours de
   // barre ne peuvent donc que rattraper une alerte armée non consommée
   // (données manquantes à l'ouverture), jamais en émettre une nouvelle pour
   // la même barre fermée. Une fois la passe achevée avec des données
   // exploitables, le marqueur d'armement est consommé, ET
   // LastEntryAlertBarTime est posé : aucun doublon possible, ni par
   // recalcul complet ultérieur ni par relance.
   if(!IndicatorDataPending && currentBarEntrySignal
      && EntryAlertArmedBarTime == time[confirmationIndex]
      && LastEntryAlertBarTime != time[confirmationIndex])
   {
      LastEntryAlertBarTime = time[confirmationIndex];
      // P3 : l'entrée de cette barre est traitée, la question de la sortie
      // de la même barre est réglée.
      LastExitProcessedBarTime = time[confirmationIndex];
      EntryAlertArmedBarTime = 0;
      if(LatestSignalTime == time[confirmationIndex] && SignalCanBeTracked(LatestSignalStatus))
      {
         ActiveSignalDirection = LatestSignalDirection;
         ActiveSignalTime = LatestSignalTime;
      }
      else
      {
         ActiveSignalDirection = 0;
         ActiveSignalTime = 0;
      }
      if(!InpInternalBufferOnly)
      {
         int direction = currentBarEntryDirection;
         string patternLabel = SignalDisplayName(currentBarEntryName, direction);
         double rsi7 = EMPTY_VALUE, rsi14 = EMPTY_VALUE;
         SwRead(SwRsi7[0], confirmationIndex, rsi7);
         SwRead(SwRsi14[0], confirmationIndex, rsi14);
         string side = direction > 0 ? "achat" : "vente";
         string aligned = direction > 0 ? "HAUSSIER" : "BAISSIER";
         string rsiStatus = SwLatestDiv7 == "n/d" || SwLatestDiv14 == "n/d"
                            ? "divergence RSI indisponible"
                            : (SwLatestDiv7 == aligned || SwLatestDiv14 == aligned
                               ? "divergence RSI concordante"
                               : "sans divergence RSI concordante");
         MultiAlertChartEntryTime = time[confirmationIndex];
         MultiAlertChartEntryDirection = direction;
         MultiAlertChartEntryMessage = StringFormat("ENTRÉE %s : %s confirmé sur %s (%s), RSI7=%s RSI14=%s, %s",
                                                     side, patternLabel, _Symbol,
                                                     EnumToString((ENUM_TIMEFRAMES)_Period),
                                                     rsi7 == EMPTY_VALUE ? "n/d" : DoubleToString(rsi7, 1),
                                                     rsi14 == EMPTY_VALUE ? "n/d" : DoubleToString(rsi14, 1),
                                                     rsiStatus);
      }
   }

   // Le tampon caché est écrit LÀ OÙ LA FLÈCHE EST TRACÉE, par le même calcul :
   // il décrivait jusqu'ici la bougie de confirmation, pas la figure.
   if(latestSignalIndex >= 1 && !InpInternalBufferOnly)
   {
      int arrowIndex;
      double arrowPrice;
      if(SwPatternArrowAnchor(latestSignalIndex, LatestPatternOffset, LatestPatternLength,
                              LatestSignalDirection, rates_total, high, low,
                              arrowIndex, arrowPrice))
      {
         if(LatestSignalDirection > 0)
            BullishBuffer[arrowIndex] = arrowPrice;
         else
            BearishBuffer[arrowIndex] = arrowPrice;
      }
   }

   // C-R1 : consommation de l'armement quand la passe s'achève sans alerte
   // émise (pas de signal, ou signal déjà alerté). IndicatorDataPending est
   // faux quand toutes les données sont exploitables ; s'il reste vrai,
   // l'armement persiste et la prochaine relance pourra émettre
   // l'alerte en rattrapage.
   if(EntryAlertArmedBarTime == time[confirmationIndex] && !IndicatorDataPending)
      EntryAlertArmedBarTime = 0;

   if(IndicatorDataPending || ContextDataPending)
      NextDataRetryMs = GetTickCount64() + 5000;
   else
      NextDataRetryMs = 0;

   if(!InpInternalBufferOnly)
      SignalReadyBuffer[1] = IndicatorDataPending ? 0.0 : 1.0;
   return rates_total;
}

void OnChartEvent(const int id, const long &lparam,
                  const double &dparam, const string &sparam)
{
   if(id == CHARTEVENT_OBJECT_CREATE || id == CHARTEVENT_OBJECT_DELETE
      || id == CHARTEVENT_OBJECT_CHANGE || id == CHARTEVENT_OBJECT_DRAG)
   {
      if(sparam == TablePanelName || sparam == TableHandleName || sparam == TableTitleName
         || StringFind(sparam, TableCellPrefix) == 0)
         TableRenderCacheValid = false;
      if(sparam == MarketTablePanelName || sparam == MarketTableHandleName
         || sparam == MarketTableTitleName
         || StringFind(sparam, MarketTableCellPrefix) == 0)
         MarketTableRenderCacheValid = false;
   }
   // Les DEUX poignées écrivent la même position, celle du panneau des
   // signaux : celle du panneau de marché la déduit de son propre bord
   // supérieur. Sans cette seconde poignée le bloc serait immobile dès qu'il
   // n'y a aucun signal, seul cas où le panneau de marché est seul à l'écran.
   if(!InpInternalBufferOnly && id == CHARTEVENT_OBJECT_DRAG
      && (sparam == TableHandleName || sparam == MarketTableHandleName))
   {
      TableX = (int)ObjectGetInteger(0, sparam, OBJPROP_XDISTANCE);
      TableY = (int)ObjectGetInteger(0, sparam, OBJPROP_YDISTANCE);
      if(sparam == MarketTableHandleName)
         TableY += MarketTableTotalHeight() + TableSectionGap;

      SwClampTablePosition(0);

      ObjectSetInteger(0, sparam, OBJPROP_SELECTED, false);
      TablePositionCustomized = true;
      if(GlobalVariableSet(TablePositionKey("x"), TableX) == 0
         || GlobalVariableSet(TablePositionKey("y"), TableY) == 0)
         Print("Impossible d'enregistrer la position du panneau. Erreur: ", GetLastError());
      UpdateSignalTable();
      return;
   }
   if(!InpInternalBufferOnly && id == CHARTEVENT_CHART_CHANGE)
   {
      long chartWidth = ChartGetInteger(0, CHART_WIDTH_IN_PIXELS);
      long chartHeight = ChartGetInteger(0, CHART_HEIGHT_IN_PIXELS);
      int maxX = (int)chartWidth - TableTotalWidth() - 12;
      int maxY = (int)chartHeight - TableTotalHeight() - 12;
      if(maxX < 0) maxX = 0;
      if(maxY < 0) maxY = 0;
      if(!TablePositionCustomized)
      {
         TableX = maxX;
         TableY = maxY;
      }
      // Mêmes bornes que partout ailleurs, position par défaut comprise : le
      // coin bas-droit doit laisser la place du panneau de marché au-dessus.
      SwClampTablePosition(12);
      // B4 : le rendu réapplique l'auto-compaction (TableSectionCount lit
      // CHART_HEIGHT_IN_PIXELS à chaque appel).
      UpdateSignalTable();
      return;
   }

}

void OnDeinit(const int reason)
{
   EventKillTimer();
   SwJournalFlush();
   if(!InpInternalBufferOnly
      && (reason == REASON_CHARTCHANGE || MultiAlertProgressDirty)
      && SaveMultiAlertsCheckpoint())
      MultiAlertProgressDirty = false;
   if(!InpInternalBufferOnly && reason == REASON_CHARTCHANGE)
   {
      if(!MultiAlertProgressDirty)
         DrainMultiAlerts();
      if(ArraySize(MultiAlertStaging) > 0)
         Print("SilentWolf : push non persisté ; reprise après redémarrage par le curseur en attente.");
   }
   SwReleaseHandles();
   ReleaseMultiAlerts();
   if(InpInternalBufferOnly)
   {
      if(AtrHandle != INVALID_HANDLE)
         IndicatorRelease(AtrHandle);
      return;
   }
   ObjectsDeleteAll(0, SessionObjectPrefix);
   ObjectDelete(0, "SilentWolfPatternArrowForex");
   ObjectDelete(0, "SilentWolfDelayedStructureForex");
   if(AtrHandle != INVALID_HANDLE)
      IndicatorRelease(AtrHandle);

   // P6 : nettoyage par DeleteTableObjects, qui balaye les bornes maximales
   // et supprime aussi cadre, poignée et titre. Une boucle utilisant
   // TableColumnCount(section) vaudrait 0 pour une section masquée : avec
   // le panneau réduit à une section, les cellules de la section PRÉCÉDENT
   // auraient survécu au retrait de l'indicateur.
   DeleteTableObjects();
   DeleteMarketTableObjects();

   for(int row = 0; row < 3; ++row)
      for(int column = 0; column < 10; ++column)
      {
         string cellName = TableCellPrefix + IntegerToString(row) + "_"
            + IntegerToString(column);
         ObjectDelete(0, cellName + "_bg");
         ObjectDelete(0, cellName + "_text");

         string oldCellName = "PatternFusionPinBarCell" + IntegerToString(row)
            + "_" + IntegerToString(column);
         ObjectDelete(0, oldCellName + "_bg");
         ObjectDelete(0, oldCellName + "_text");
      }
   for(int row = 0; row < 3; ++row)
      for(int column = 0; column < 7; ++column)
      {
         string oldCellName = "PatternFusionPinBarCellV2" + IntegerToString(row)
            + "_" + IntegerToString(column);
         ObjectDelete(0, oldCellName + "_bg");
         ObjectDelete(0, oldCellName + "_text");
      }

   ObjectDelete(0, "PatternFusionPinBarTableBackground");
   ObjectDelete(0, "PatternFusionPinBarTableHeader");
   ObjectDelete(0, "PatternFusionPinBarTableLatest");
   ObjectDelete(0, "PatternFusionPinBarTablePrevious");
}

datetime LastSessionDrawBar = 0;
datetime NextSessionRetry = 0;

bool PruneTradingSessions()
{
   datetime now = TimeCurrent();
   datetime base = now - (now % 86400);
   bool ok = true;
   for(int i = ObjectsTotal(0, 0, -1) - 1; i >= 0; --i)
   {
      string name = ObjectName(0, i, 0, -1);
      int startHour;
      bool enabled;
      if(StringFind(name, SessionObjectPrefix + "Asie_") == 0)
      {
         startHour = AsiaStart;
         enabled = ShowAsia;
      }
      else if(StringFind(name, SessionObjectPrefix + "Francfort_") == 0)
      {
         startHour = FrankfurtStart;
         enabled = ShowFrankfurt;
      }
      else if(StringFind(name, SessionObjectPrefix + "Londres_") == 0)
      {
         startHour = LondonStart;
         enabled = ShowLondon;
      }
      else if(StringFind(name, SessionObjectPrefix + "New York_") == 0)
      {
         startHour = NewYorkStart;
         enabled = ShowNewYork;
      }
      else
         continue;
      long startTime = 0;
      if(!ObjectGetInteger(0, name, OBJPROP_TIME, 0, startTime))
      {
         Print("Lecture de la date de session impossible : ", name, " : ", GetLastError());
         ok = false;
         continue;
      }
      datetime oldest = base - (datetime)(DaysToShow - 1) * 86400
                        + (datetime)(startHour + BrokerGMTOffset) * 3600;
      if((!enabled || DaysToShow <= 0 || (datetime)startTime < oldest)
         && !ObjectDelete(0, name))
      {
         Print("Suppression de la session impossible : ", name, " : ", GetLastError());
         ok = false;
      }
   }
   return ok;
}

void OnTimer()
{
   UpdateMultiAlerts();
   SwUpdateEmaAlerts();
   // Limiter les lectures récurrentes aux sessions récentes entre deux bougies M5.
   datetime m5Bar = iTime(_Symbol, PERIOD_M5, 0);
   if(m5Bar > 0 && m5Bar != LastSessionDrawBar && TimeLocal() >= NextSessionRetry)
   {
      if(DrawTradingSessions())
      {
         LastSessionDrawBar = m5Bar;
         NextSessionRetry = 0;
      }
      else
         NextSessionRetry = TimeLocal() + 30;
   }
   else if(m5Bar > 0 && m5Bar == LastSessionDrawBar
           && TimeLocal() >= NextSessionRetry && !DrawTradingSessions(true))
   {
      LastSessionDrawBar = 0;
      NextSessionRetry = TimeLocal() + 30;
   }
   bool tpAmountChanged = false;
   if(InpShowTable && !InpInternalBufferOnly && LatestSignalTime > 0)
   {
      string previousAmountText = RiskText(LatestTakeProfitAmount);
      LatestTakeProfitAmount = EstimateProfit(LatestEntry1Price, LatestTakeProfit1,
                                              LatestSignalDirection);
      tpAmountChanged = previousAmountText != RiskText(LatestTakeProfitAmount);
   }
   bool infoChanged = SwRefreshInfo();
   if(InpShowTable && (infoChanged || tpAmountChanged)) UpdateSignalTable();
   // Apres SwRefreshInfo : le journal lit l'etat du signal tel qu'il vient
   // d'etre reevalue, jamais celui du passage precedent.
   SwJournalUpdate();
}

bool DrawTradingSessions(const bool currentOnly = false)
{
   int days = currentOnly ? MathMin(DaysToShow, 2) : DaysToShow;
   bool ok = currentOnly || PruneTradingSessions();
   // Borne de figement des séances, utilisée seulement entre deux bougies M5.
   // Ce chemin n'est emprunté que lorsque m5Bar == LastSessionDrawBar, c'est-à-dire
   // après un redessin COMPLET réussi pour la bougie M5 en cours : toute séance
   // terminée avant l'ouverture de cette bougie y a donc déjà été tracée avec ses
   // extrêmes définitifs (t2c valait t2), et plus rien ne peut les changer. Zero
   // désactive tout saut : le redessin complet mesure toujours tout.
   datetime finalizedBefore = 0;
   if(currentOnly)
   {
      datetime m5Bar = iTime(_Symbol, PERIOD_M5, 0);
      if(m5Bar > 0)
         finalizedBefore = m5Bar;
   }
   if(ShowAsia)
      ok = DrawTradingSession("Asie", AsiaStart, AsiaEnd, AsiaColor, days, finalizedBefore) && ok;
   if(ShowFrankfurt)
      ok = DrawTradingSession("Francfort", FrankfurtStart, FrankfurtEnd, FrankfurtColor, days, finalizedBefore) && ok;
   if(ShowLondon)
      ok = DrawTradingSession("Londres", LondonStart, LondonEnd, LondonColor, days, finalizedBefore) && ok;
   if(ShowNewYork)
      ok = DrawTradingSession("New York", NewYorkStart, NewYorkEnd, NewYorkColor, days, finalizedBefore) && ok;
   ChartRedraw();
   return ok;
}

bool DrawTradingSession(const string name, const int startH, const int endH,
                        const color sessionColor, const int days,
                        const datetime finalizedBefore)
{
   datetime now = TimeCurrent();
   datetime base = now - (now % 86400);
   bool ok = true;

   for(int d = 0; d < days; d++)
   {
      datetime day = base - (datetime)d * 86400;
      datetime t1 = day + (datetime)((startH + BrokerGMTOffset) * 3600);
      datetime t2 = day + (datetime)((endH + BrokerGMTOffset) * 3600);
      if(t2 <= t1)
         t2 += 86400;
      if(t1 > now)
         continue;

      MqlDateTime dt;
      if(!TimeToStruct(t1 - BrokerGMTOffset * 3600, dt))
      {
         Print("Date de session illisible pour ", name, " : ", GetLastError());
         ok = false;
         continue;
      }
      if(dt.day_of_week == 0 || dt.day_of_week == 6)
         continue;

      datetime t2c = (t2 > now) ? now : t2;
      string id = SessionObjectPrefix + name + "_" + TimeToString(t1, TIME_DATE);
      // Une séance déjà tracée et terminée avant l'ouverture de la bougie M5 en
      // cours est figée : relire son historique M5 et réécrire ses propriétés
      // toutes les cinq secondes ne changeait aucune valeur, et ce temps est
      // pris sur le calcul des signaux. L'étiquette est exigée elle aussi,
      // sinon une séance dont seul le rectangle existe ne serait jamais
      // complétée. Le redessin complet de chaque nouvelle bougie M5 remesure
      // de toute façon toutes les séances : une correction d'historique par le
      // courtier est reprise au plus tard à la bougie M5 suivante, au lieu de
      // l'être dans les cinq secondes.
      if(finalizedBefore > 0 && t2 <= finalizedBefore && ObjectFind(0, id) >= 0
         && (!ShowLabels || ObjectFind(0, id + "_lbl") >= 0))
         continue;
      double hi[], lo[];
      int n = CopyHigh(_Symbol, PERIOD_M5, t1, t2c, hi);
      if(n <= 0 || CopyLow(_Symbol, PERIOD_M5, t1, t2c, lo) != n)
      {
         Print("Historique M5 indisponible pour la session ", name, " : ", GetLastError());
         ok = false;
         continue;
      }

      double top = hi[ArrayMaximum(hi)];
      double bot = lo[ArrayMinimum(lo)];
      if(ObjectFind(0, id) < 0 && !ObjectCreate(0, id, OBJ_RECTANGLE, 0, t1, top, t2, bot))
      {
         Print("Impossible de créer le rectangle de session ", id, ": erreur ", GetLastError());
         ok = false;
         continue;
      }
      bool configured = true;
      configured = ObjectSetInteger(0, id, OBJPROP_TIME, 0, t1) && configured;
      configured = ObjectSetDouble(0, id, OBJPROP_PRICE, 0, top) && configured;
      configured = ObjectSetInteger(0, id, OBJPROP_TIME, 1, t2) && configured;
      configured = ObjectSetDouble(0, id, OBJPROP_PRICE, 1, bot) && configured;
      configured = ObjectSetInteger(0, id, OBJPROP_COLOR, sessionColor) && configured;
      configured = ObjectSetInteger(0, id, OBJPROP_FILL, FillRectangles) && configured;
      configured = ObjectSetInteger(0, id, OBJPROP_BACK, true) && configured;
      configured = ObjectSetInteger(0, id, OBJPROP_SELECTABLE, false) && configured;
      configured = ObjectSetString(0, id, OBJPROP_TOOLTIP, name) && configured;

      if(ShowLabels)
      {
         string labelId = id + "_lbl";
         if(ObjectFind(0, labelId) < 0 && !ObjectCreate(0, labelId, OBJ_TEXT, 0, t1, top))
         {
            Print("Impossible de créer l'étiquette de session ", labelId,
                  ": erreur ", GetLastError());
            ok = false;
            continue;
         }
         configured = ObjectSetInteger(0, labelId, OBJPROP_TIME, 0, t1) && configured;
         configured = ObjectSetDouble(0, labelId, OBJPROP_PRICE, 0, top) && configured;
         configured = ObjectSetString(0, labelId, OBJPROP_TEXT, name) && configured;
         configured = ObjectSetInteger(0, labelId, OBJPROP_COLOR, sessionColor) && configured;
         configured = ObjectSetInteger(0, labelId, OBJPROP_FONTSIZE, 8) && configured;
         configured = ObjectSetInteger(0, labelId, OBJPROP_ANCHOR, ANCHOR_LEFT_LOWER) && configured;
         configured = ObjectSetInteger(0, labelId, OBJPROP_SELECTABLE, false) && configured;
      }
      if(!configured)
      {
         Print("Mise à jour de la session impossible : ", id, " : ", GetLastError());
         ok = false;
      }
   }
   return ok;
}

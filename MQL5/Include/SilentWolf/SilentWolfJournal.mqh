#ifndef SILENT_WOLF_JOURNAL_MQH
#define SILENT_WOLF_JOURNAL_MQH

// ---------------------------------------------------------------------------
// JOURNALISATION SIGNAL - ÉCARTS - ISSUE
//
// But : permettre de MESURER si les écarts EMA/VWAP séparent les signaux qui
// atteignent leur TP de ceux qui touchent leur stop, AVANT d'en faire un
// filtre. Un filtre d'entrée non mesuré est le moyen le plus rapide de perdre
// silencieusement des signaux valides.
//
// Une ligne par signal, dans MQL5\Files\SilentWolf_journal_<SYMBOLE>_<UT>.csv.
// La ligne est écrite quand le sort du signal est arrêté, pour l'une de trois
// raisons (colonne `motif`) :
//   issue_finale : TP atteint, stop touché, ordre intrabar inconnu, périmé ou
//                  sortie contraire — l'issue ne changera plus ;
//   remplace     : un nouveau signal a pris sa place avant sa résolution.
//                  L'indicateur ne suit QUE le dernier signal : sans cette
//                  écriture, le précédent disparaîtrait sans laisser de trace ;
//   arret        : l'indicateur est retiré du graphique alors que le signal
//                  courait encore.
//
// LES ÉCARTS DÉCRIVENT LA BOUGIE DE CONFIRMATION DU SIGNAL, pas la dernière
// bougie close. Au chargement d'un graphique, le dernier signal peut avoir
// plusieurs bougies : mesurer la bougie courante décrirait un autre marché que
// celui dans lequel le signal a été pris.
//
// DEUX LIMITES À CONNAÎTRE AVANT D'EXPLOITER CES DONNÉES.
//  1. SignalStatus ne résout AUCUNE VENTE : les OHLC Bid ne permettent pas de
//     reconstituer le chemin Ask. Les ventes sortent en NON_RESOLU_ASK ou
//     PERIME, jamais en TP1_ATTEINT ni STOP_TOUCHE. Toute statistique d'issue
//     ne porte donc que sur les ACHATS, et rien ne garantit que les deux sens
//     se comportent de même.
//  2. INTRABAR_INCONNU signale une bougie qui a touché le stop ET le TP : les
//     OHLC ne disent pas dans quel ordre. Ces lignes ne sont ni des gains ni
//     des pertes et doivent être comptées à part, pas réparties au hasard.
//
// Format : séparateur « ; », point décimal « . », encodage ANSI. Les textes
// écrits sont volontairement sans accent et sans « ; » (voir SwJournalField),
// pour rester lisibles par n'importe quel tableur ou script.
// ---------------------------------------------------------------------------

bool SwJournalHasPending = false;
datetime SwJournalSignalTime = 0;
int SwJournalDirection = 0;
string SwJournalPatternName = "";
double SwJournalEntry = 0.0;
double SwJournalStop = 0.0;
double SwJournalTakeProfit = 0.0;
double SwJournalAtr = 0.0;
double SwJournalBeamAtr = 0.0;
double SwJournalExtensionAtr = 0.0;
double SwJournalVwapAtr = 0.0;
string SwJournalOrder = "";
string SwJournalSlopes = "";
string SwJournalStage = "";
string SwJournalDiv7 = "";
string SwJournalDiv14 = "";
// Une seule trace par session en cas d'échec d'écriture : un journal qui
// n'arrive pas à s'ouvrir le ferait sinon à chaque passage du minuteur.
bool SwJournalWriteFailed = false;

// Les libellés affichés changent (accents, formulation) ; les jetons du
// journal, non. Sans cette conversion, renommer une rubrique du panneau
// invaliderait silencieusement toutes les analyses déjà faites.
string SwJournalOutcomeToken(const string status)
{
   if(status == "TP1 ATTEINT (FINAL)")    return "TP1_ATTEINT";
   if(status == "STOP TOUCHÉ")            return "STOP_TOUCHE";
   if(status == "ORDRE INTRABAR INCONNU") return "INTRABAR_INCONNU";
   if(status == "PÉRIMÉ")                 return "PERIME";
   if(status == "SORTIE CONTRAIRE")       return "SORTIE_CONTRAIRE";
   if(status == "ACTIF" || status == "ACTIF (TP n/d)") return "ACTIF";
   if(status == "n/d (ASK)")              return "NON_RESOLU_ASK";
   if(status == "n/d (HISTORIQUE)")       return "HISTORIQUE";
   if(status == "n/d (STOP)")             return "STOP_INVALIDE";
   return "INDETERMINE";
}

// Une issue finale ne changera plus : la ligne peut être écrite. NON_RESOLU_ASK
// n'en est PAS une — une vente non résolue peut encore devenir PERIME.
bool SwJournalOutcomeIsFinal(const string token)
{
   return token == "TP1_ATTEINT" || token == "STOP_TOUCHE"
          || token == "INTRABAR_INCONNU" || token == "PERIME"
          || token == "SORTIE_CONTRAIRE";
}

// Un « ; » dans une valeur décalerait toutes les colonnes suivantes. Aucun
// libellé actuel n'en contient, mais le journal ne doit pas dépendre de cela.
string SwJournalField(string value)
{
   StringReplace(value, ";", ",");
   StringReplace(value, "\n", " ");
   StringReplace(value, "\r", " ");
   return value;
}

string SwJournalFileName()
{
   return StringFormat("SilentWolf_journal_%s_%s.csv", _Symbol, SwTimeframeName());
}

// Capture l'état du signal courant. Échoue tant que la bougie de confirmation
// n'est pas lisible ou que ses écarts ne le sont pas : l'appelant retentera au
// passage suivant plutôt que d'écrire une ligne incomplète.
bool SwJournalCapture()
{
   if(LatestSignalTime <= 0)
      return false;
   int shift = iBarShift(_Symbol, _Period, LatestSignalTime, true);
   if(shift < 1 || iTime(_Symbol, _Period, shift) != LatestSignalTime)
      return false;
   double beam, extension, vwapGap, atr;
   if(!SwGapsAt(shift, beam, extension, vwapGap, atr))
      return false;
   SwJournalSignalTime = LatestSignalTime;
   SwJournalDirection = LatestSignalDirection;
   SwJournalPatternName = LatestSignalName;
   SwJournalEntry = LatestEntry1Price;
   SwJournalStop = LatestStopPrice;
   SwJournalTakeProfit = LatestTakeProfit1;
   SwJournalAtr = atr;
   SwJournalBeamAtr = beam;
   SwJournalExtensionAtr = extension;
   SwJournalVwapAtr = vwapGap;
   SwJournalOrder = SwEmaOrderAt(shift);
   SwJournalSlopes = SwTrendAt(shift);
   // Le stade et les divergences sont ceux PUBLIÉS pour ce signal : ils
   // viennent de l'état courant du panneau, faute d'être recalculables sur une
   // bougie passée sans refaire tout le contexte.
   SwJournalStage = SwMarketStage;
   SwJournalDiv7 = SwLatestDiv7;
   SwJournalDiv14 = SwLatestDiv14;
   SwJournalHasPending = true;
   return true;
}

string SwJournalPrice(const double price)
{
   if(price == EMPTY_VALUE || !MathIsValidNumber(price))
      return "";
   return DoubleToString(price, _Digits);
}

bool SwJournalWrite(const string outcomeToken, const string motive)
{
   // SEULE vérification autoritaire de l'échec : elle est ici, au point
   // d'écriture, et non chez les appelants. Celle de SwJournalUpdate n'est
   // qu'une économie de lectures, et SwJournalFlush n'en a donc pas besoin.
   if(SwJournalWriteFailed)
      return false;
   string name = SwJournalFileName();
   int handle = FileOpen(name, FILE_READ | FILE_WRITE | FILE_CSV | FILE_ANSI, ';');
   if(handle == INVALID_HANDLE)
   {
      SwJournalWriteFailed = true;
      Print("SilentWolf : journal ", name, " impossible a ouvrir, journalisation ",
            "desactivee pour cette session. Erreur: ", GetLastError());
      return false;
   }
   if(!FileSeek(handle, 0, SEEK_END))
   {
      FileClose(handle);
      SwJournalWriteFailed = true;
      Print("SilentWolf : journal ", name, " impossible a positionner en fin de ",
            "fichier. Erreur: ", GetLastError());
      return false;
   }
   if(FileTell(handle) == 0)
      FileWrite(handle, "heure_signal", "symbole", "periode", "sens", "figure",
                "entree", "stop", "tp", "atr", "faisceau_ema_atr",
                "extension_ema50_atr", "ecart_vwap_atr", "ordre_ema", "pentes_ema",
                "stade_marche", "divergence_rsi7", "divergence_rsi14", "issue",
                "motif", "age_bougies", "heure_ecriture");
   int age = iBarShift(_Symbol, _Period, SwJournalSignalTime, true);
   FileWrite(handle,
             TimeToString(SwJournalSignalTime, TIME_DATE | TIME_MINUTES),
             SwJournalField(_Symbol),
             SwJournalField(SwTimeframeName()),
             SwJournalDirection > 0 ? "ACHAT" : "VENTE",
             SwJournalField(SwJournalPatternName),
             SwJournalPrice(SwJournalEntry),
             SwJournalPrice(SwJournalStop),
             SwJournalPrice(SwJournalTakeProfit),
             DoubleToString(SwJournalAtr, _Digits),
             DoubleToString(SwJournalBeamAtr, 4),
             DoubleToString(SwJournalExtensionAtr, 4),
             DoubleToString(SwJournalVwapAtr, 4),
             SwJournalField(SwJournalOrder),
             SwJournalField(SwJournalSlopes),
             SwJournalField(SwJournalStage),
             SwJournalField(SwJournalDiv7),
             SwJournalField(SwJournalDiv14),
             outcomeToken,
             motive,
             age >= 0 ? IntegerToString(age) : "",
             TimeToString(TimeCurrent(), TIME_DATE | TIME_MINUTES));
   FileClose(handle);
   return true;
}

// Appelée depuis le minuteur : elle n'observe que des variables déjà calculées
// et n'écrit que lorsque le sort d'un signal est arrêté.
void SwJournalUpdate()
{
   if(!InpJournalSignals || InpInternalBufferOnly || SwJournalWriteFailed)
      return;
   if(LatestSignalTime != SwJournalSignalTime)
   {
      if(SwJournalHasPending)
      {
         SwJournalWrite(SwJournalOutcomeToken(LatestSignalStatus), "remplace");
         SwJournalHasPending = false;
      }
      SwJournalSignalTime = LatestSignalTime;
      if(LatestSignalTime <= 0)
         return;
      if(!SwJournalCapture())
      {
         // Bougie de confirmation ou ecarts pas encore lisibles : on reessaie au
         // passage suivant, au lieu d'ecrire une ligne incomplete.
         SwJournalSignalTime = 0;
         return;
      }
   }
   if(!SwJournalHasPending)
      return;
   string token = SwJournalOutcomeToken(LatestSignalStatus);
   if(!SwJournalOutcomeIsFinal(token))
      return;
   SwJournalWrite(token, "issue_finale");
   SwJournalHasPending = false;
}

// Appelée au retrait de l'indicateur : un signal encore en cours part avec son
// dernier etat connu plutot que d'etre perdu.
void SwJournalFlush()
{
   if(!InpJournalSignals || InpInternalBufferOnly || !SwJournalHasPending)
      return;
   SwJournalWrite(SwJournalOutcomeToken(LatestSignalStatus), "arret");
   SwJournalHasPending = false;
}

#endif

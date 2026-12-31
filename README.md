# SILENT-WOLF

Indicateurs MetaTrader 5 de détection de figures de retournement, avec panneaux de confirmations et alertes.

## Indicateurs

- **silentwolfforex** — `MQL5\Indicators\Forex\silentwolfforex.mq5`. Inclut le tracé des sessions de marché (Asie, Francfort, Londres et New York).
- **silentwolfindices** — `MQL5\Indicators\SyntheticIndices\silentwolfindices.mq5`. N'inclut pas les sessions Forex.

Les indicateurs affichent des signaux et peuvent envoyer des alertes d'entrée et de sortie FI, mais ne passent pas d'ordres : c'est l'Expert Advisor **SilentWolfTrader** qui prend position à partir de leurs signaux (voir la section [Expert Advisor](#expert-advisor)). Les données nécessaires à la convergence doivent être disponibles : leur absence ne doit pas être confondue avec une absence de divergence RSI.

Lorsqu'un calcul attend des données, les indicateurs Forex et indices le retentent sans limite au prochain tick après un délai de cinq secondes ; une nouvelle bougie peut déclencher une tentative plus tôt.
Les sessions Forex anciennes ou désactivées sont retirées ; une lecture ou mise à jour incomplète est retentée après 30 secondes, y compris si une journée sans cotation ne peut pas être distinguée d'un historique indisponible.

Les zones de signal, leur outil de dessin et leur historique ne sont plus utilisés. Les rectangles dessinés par l'utilisateur ne sont pas supprimés. Les rectangles des sessions Forex et les outils de lignes sont conservés. Le contexte structurel LTF/HTF (structure de marché BOS/ChoCh) et le retracement 80/20 Smart Money Vision ont été retirés : leurs deux modules, leurs paramètres, la ligne correspondante de l'infobulle du Force Index et leurs tests n'existent plus. Leur nettoyage d'anciens objets graphiques a été retiré avec eux : `SwDeleteLegacyOverlays` ne supprime plus que les anciens tracés de liquidité, de swing et de période. Les objets `SWV_…_Zone`, `SWV_…_IDM`, `SWV_…_MarketShift` et `SilentWolfCurrentStructureRange…` laissés sur un graphique par une version antérieure ne sont donc plus effacés automatiquement et doivent être supprimés à la main si besoin.

Les lignes **STOP** et **TP** affichent chacune un prix repère au signal. Le TP est fixé à 2R : sa distance à l'entrée vaut **deux fois la distance de risque affichée dans RISQUE MIN**, puis le prix est arrondi au tick favorable. Les deux lignes reposent sur la même fonction `SwRiskDistance`, de sorte que **MONTANT TP MIN** vaut toujours exactement le double de **RISQUE MIN**, aux arrondis près. **L'indicateur lui-même ne place aucun ordre : ces deux lignes sont des prix repères et ne garantissent aucun résultat.** Ce sont en revanche les prix que l'indicateur publie sur ses buffers 6 et 7, et que l'Expert Advisor utilise comme stop et comme cible (voir [Expert Advisor](#expert-advisor)) : le stop tel quel, la cible selon `InpTargetMode`. La ligne **MONTANT TP MIN** estime le gain brut au volume minimum, en devise du compte ; elle exclut commission, swap et effets d'exécution.

## Expert Advisor

- **SilentWolfTrader** — `MQL5\Experts\SilentWolf\SilentWolfTrader.mq5`. Lit les signaux publiés par les indicateurs, calcule la taille de position et passe les ordres.

### Pourquoi un programme séparé

`OrderSend()`, `OrderCheck()`, `OrderCalcMargin()` et `OrderCalcProfit()` sont **interdits aux indicateurs**, et `SetIndexBuffer()`, `IndicatorSetDouble()` et les fonctions `PlotIndexSet…()` sont **interdites aux Expert Advisors** (source primaire : « Program Running », MQL5 Reference, section « Functions prohibited in Indicators and Expert Advisors », <https://www.mql5.com/en/docs/runtime/running>, consultée le 2026-12-31). Un indicateur ne peut donc pas passer d'ordre et un EA ne peut pas publier de buffer : les deux programmes sont nécessairement distincts, et l'EA lit les buffers de l'indicateur.

L'EA **ne recalcule aucun signal**. Toute la logique de détection reste dans les indicateurs, source unique. Il crée des instances lectrices (`InpInternalBufferOnly=true`), exactement comme les lecteurs d'alertes multi-TF, et lit leurs buffers.

### Buffers lus

Les indicateurs publient désormais neuf buffers de données, aucun n'étant tracé. Les cinq premiers sont inchangés ; les quatre suivants ont été ajoutés pour l'EA et sont écrits **sur la bougie de confirmation**, en mode lecteur uniquement :

| Buffer | Contenu |
|---|---|
| 0, 1 | signal d'achat / de vente |
| 2 | calcul du signal disponible |
| 3, 4 | sortie FI et sa disponibilité |
| 5 | prix d'entrée du signal |
| 6 | prix du stop |
| 7 | cible à 2R |
| 8 | sens, `+1` achat ou `-1` vente |

**Les quatre niveaux sont publiés ensemble ou pas du tout.** Un stop ou une cible incalculable laisse les quatre buffers vides plutôt que de livrer un signal que l'EA ne pourrait pas dimensionner ; la flèche et les alertes, elles, restent inchangées. Un EA qui lit un sens valide dispose donc toujours de l'entrée, du stop et de la cible correspondants. L'entrée et la cible proviennent des mêmes fonctions que le panneau, `SignalEntryPrice` et `ContextTargetPrice` : il n'y a pas de second calcul.

La liste des 43 paramètres transmis aux lecteurs internes n'a pas changé : **les fichiers de préréglages (`.set`) des indicateurs restent alignés.** Le nombre de buffers n'est pas un paramètre.

### Modes d'exécution

`InpTradeMode` vaut **SIMULATION** par défaut : l'EA journalise la décision complète — volume, entrée, stop, cible, montant risqué — et **n'envoie aucun ordre, ne modifie aucune position**. En **SEMI-AUTO**, chaque signal retenu apparaît dans le panneau avec un bouton `PRENDRE` et un bouton `IGNORER`. En **AUTOMATIQUE**, l'ordre part sans validation.

En SEMI-AUTO, un clic sur `PRENDRE` **reconstruit le plan au prix courant** et repasse tous les contrôles : le prix a bougé depuis la proposition, et réutiliser le volume affiché enverrait un ordre dont le risque n'est plus celui annoncé. La proposition expire comme le signal, selon `InpSignalMaxAgeSecond`.

### Prix d'entrée

Le prix d'entrée du signal est la **clôture d'une bougie déjà fermée** : il n'est plus disponible quand l'EA agit. L'entrée se fait donc **au marché**, et le volume est calculé sur la distance **réelle** entre le prix courant et le stop du signal, pour que le montant risqué reste celui demandé. Deux garde-fous :

- l'entrée est refusée si le prix a déjà traversé le stop du signal ;
- elle est refusée si le stop est devenu plus éloigné que `(1 + InpMaxEntryDriftR)` fois la distance du signal — 50 % d'élargissement maximum par défaut.

`InpTargetMode` choisit la cible : celle publiée par l'indicateur (2R depuis l'entrée du signal, donc moins de 2R depuis une entrée moins favorable), ou un recalcul à `InpTargetR` fois le risque **depuis le prix obtenu**, valeur par défaut, qui conserve le rapport.

**L'EA ne place aucun ordre en attente.** Entrer au prix exact du signal au moyen d'un ordre limite n'est pas implémenté.

### Taille de position

`InpRiskPercent` est risqué sur `InpRiskBase` (solde ou capital courant). Le volume vaut le montant risqué divisé par la perte d'un lot à la distance de stop réelle, elle-même égale à `distance / SYMBOL_TRADE_TICK_SIZE × SYMBOL_TRADE_TICK_VALUE_LOSS` — même forme que `EstimateLoss` dans les indicateurs.

Le volume est ensuite **arrondi vers le bas** au pas du courtier, puis borné par `SYMBOL_VOLUME_MAX` et `InpMaxLot`. **Un volume calculé inférieur à `SYMBOL_VOLUME_MIN` refuse la position et ne la remonte jamais au lot minimum**, ce qui risquerait plus que demandé ; le journal indique alors la perte par lot à ce stop. Le risque journalisé et cumulé est celui du volume arrondi, pas le montant théorique.

Sont également contrôlés avant l'envoi : `SYMBOL_TRADE_STOPS_LEVEL` pour le stop et la cible, `SYMBOL_VOLUME_LIMIT` pour le volume cumulé dans un sens, et la marge via `OrderCalcMargin`, plafonnée à `InpMaxMarginPercent` de la marge libre. Un niveau trop proche du prix fait **renoncer à la position** plutôt qu'écarter le stop, ce qui changerait le risque.

### Money management

Une entrée est refusée, du contrôle le plus grave au plus local :

1. **une position de l'EA sans stop** : la perte maximale n'étant pas calculable, le risque total ne l'est pas non plus, et toute nouvelle entrée est bloquée tant qu'il en reste une. Sont comptées ainsi les positions dont `POSITION_SL` vaut 0 et celles dont les propriétés de tick sont indisponibles — mais **pas** celles dont le stop est au point mort ou en profit : leur exposition est mesurée **signée**, elles ne risquent plus rien et comptent donc pour zéro dans le risque engagé, sans bloquer quoi que ce soit ;
2. perte réalisée du jour ≥ `InpMaxDailyLossPct` ;
3. perte réalisée de la semaine ≥ `InpMaxWeeklyLossPct` ;
4. pertes consécutives ≥ `InpMaxConsecLosses` ;
5. positions ouvertes ≥ `InpMaxOpenPositions` ;
6. positions sur le symbole ≥ `InpMaxPerSymbol` ;
7. risque engagé + risque de la nouvelle position > `InpMaxTotalRiskPct`.

Une limite à 0 est **désactivée**. Les pertes consécutives se comptent **par position** et non par deal : une sortie partielle produit plusieurs deals pour une seule position. Si l'historique des deals est illisible, l'entrée est refusée et signalée, sans valeur devinée.

Le solde de début de période est reconstitué en retirant le résultat réalisé du solde courant : le terminal ne conserve pas l'historique du solde. **Un dépôt ou un retrait en cours de période fausse ce calcul**, les opérations de solde ne portant pas le magic number de l'EA. La commission est comptée à la date de son deal : une position ouverte la veille et fermée le jour même impute sa commission d'ouverture à la veille.

### Gestion en cours de trade

Point mort à partir de `InpBreakEvenAtR`, stop suiveur à partir de `InpTrailingStartR` et à `InpTrailingDistanceR` de distance, sortie partielle à `InpPartialCloseAtR`, et fermeture sur l'alerte de sortie FI de l'indicateur si `InpUseForceIndexExit` est actif. **Le stop ne recule jamais** : seul un déplacement d'au moins un tick dans le sens du trade est appliqué, et le plus avancé du point mort et du stop suiveur l'emporte.

Le **stop d'origine** est indispensable pour mesurer R : dès que le point mort ou le stop suiveur l'a déplacé, la distance entrée-stop courante ne vaut plus R. Il est relu une fois dans l'historique de la position, sur le `DEAL_SL` de son deal d'entrée, ce qui survit à un redémarrage du terminal. **Une position dont le stop d'origine n'est pas lisible ne reçoit ni point mort, ni stop suiveur, ni sortie partielle**, et le journal le signale.

Une sortie partielle est abandonnée, et signalée, si le volume n'est pas divisible en laissant au moins `SYMBOL_VOLUME_MIN` de reste. `SYMBOL_TRADE_FREEZE_LEVEL` peut reporter un déplacement de stop : il est réessayé au passage suivant.

La **sortie FI ne ferme que les positions ouvertes par la source qui l'a émise** : une sortie sur M15 ne touche pas la position ouverte par la source H1, chaque unité de temps ayant sa propre logique de sortie. L'appartenance est lue dans le commentaire de la position (`SW H1`), posé à l'ouverture. Un courtier qui réécrit les commentaires fait perdre cette distinction : une position dont le commentaire ne commence pas par `SW` est alors fermée, au motif qu'ignorer une sortie est plus risqué que fermer tôt. La fermeture sur **signal contraire** (`InpCloseOnOpposite`), elle, n'est pas limitée à une source : on ne veut pas être acheteur et vendeur à la fois sur le même symbole.

Tous les prix envoyés au serveur — stop du signal, point mort, stop suiveur, cible — sont ramenés sur un multiple de `SYMBOL_TRADE_TICK_SIZE`, en **s'écartant** du prix de référence : un stop n'est donc jamais plus serré que celui sur lequel le volume a été calculé. `NormalizeDouble` sur `SYMBOL_DIGITS` ne suffirait pas, car sur beaucoup d'indices le pas de cotation n'égale pas `SYMBOL_POINT`. Le stop est aligné **avant** le calcul de la distance de risque, pour que le volume corresponde au stop réellement transmis.

### Multi-symboles et multi-unités de temps

**L'EA fonctionne sur le Forex comme sur les indices, avec une seule des deux variantes installée.** Les réglages par défaut visent le Forex (`InpForexSymbols = CHART`, `InpIndicesSymbols` vide) ; si la variante demandée ne peut pas être créée, l'EA **se replie sur l'autre** et le signale dans le journal. Ce repli n'est pas une supposition : les **42 positions de paramètres** transmises sont identiques dans les deux fichiers — la première divergence est en position 43, un simple intitulé de groupe — et la logique de signal l'est aussi. Les deux indicateurs ne diffèrent que par les préfixes de leurs objets graphiques et, côté Forex, par le dessin des sessions de marché, qui n'occupe aucun buffer. L'initialisation n'échoue donc que si **aucune** des deux variantes n'est compilée.

Cet invariant des 42 positions est verrouillé par `tests/risk.test.js`. `IndicatorCreate` associe ses paramètres **par position**, dans l'ordre de déclaration des `input`, intitulés de groupe compris : ajouter un `input` à une seule des deux variantes, dans ces 42 positions, décalerait silencieusement tous les réglages suivants — y compris pour les lecteurs d'alertes multi-TF existants. Le test échoue dans ce cas.

Un échec d'initialisation s'affiche **dans une fenêtre** et dans l'onglet **Experts**. L'onglet **Journal** ne contient que `initializing of SilentWolfTrader ... failed with code N`, sans la cause : `Print` n'écrit que dans le journal des Expert Advisors, qui est un fichier distinct (`MQL5\Logs\`) de celui du terminal (`Logs\`).

`InpForexSymbols` et `InpIndicesSymbols` acceptent `CHART`, une liste séparée par des virgules, ou rien ; `InpTimeframes` accepte `CHART` ou une liste. Chaque symbole est attribué à **une seule** variante d'indicateur : un symbole présent dans les deux listes empêche l'initialisation, car il créerait deux sources concurrentes sur le même couple. Un symbole inconnu du courtier ou une unité de temps invalide empêche également l'initialisation ; aucune valeur n'est devinée.

**Chaque couple symbole × unité de temps crée une instance complète de l'indicateur**, au même titre qu'un graphique. Le total est plafonné à 64, et surveiller beaucoup de couples ralentit sensiblement le terminal. La lecture a lieu toutes les `InpPollSeconds` secondes (5 par défaut) ; un minuteur d'une seconde complète `OnTick`, indispensable en multi-symboles puisque les ticks des autres symboles n'appellent pas `OnTick` du graphique.

À la **première lecture** de chaque source, la bougie déjà close sert de référence sans déclencher d'ordre — même principe que les indicateurs, qui n'alertent pas sur un signal purement historique au chargement. Un signal clos depuis plus de `InpSignalMaxAgeSecond` (900 s par défaut) est refusé : **sur les unités de temps longues, l'EA n'agit donc que dans les minutes qui suivent la clôture de la bougie**, ce qui est voulu — entrer dix heures après la clôture d'une bougie D1 n'est pas le même trade.

### Point d'attention sur les paramètres

L'EA redéclare les paramètres de signal des indicateurs et les transmet à ses instances lectrices. **Ils doivent correspondre à ceux de l'instance posée sur le graphique**, sinon l'EA et l'affichage ne voient pas les mêmes signaux ; l'ordre et les types de la liste sont verrouillés par `tests/risk.test.js`, mais leurs *valeurs* ne peuvent pas l'être. Les quatre canaux d'alerte et le panneau sont forcés à `false` dans les instances lectrices de l'EA, afin de ne pas dupliquer les notifications déjà émises par l'instance du graphique.

### Ce que l'EA ne garantit pas

- **Aucun de ces fichiers n'a été compilé dans MetaEditor ni essayé sur un terminal MT5** : les vérifications décrites plus bas sont des simulations hors terminal. Compilez et essayez sur un **compte démo** avant toute utilisation réelle.
- Une exécution partielle rend le risque réel **inférieur** au risque calculé ; elle est signalée dans le journal.
- Le glissement à l'exécution modifie le prix d'entrée, donc légèrement le risque réel, après que le volume a été fixé.
- Commission, swap et glissement ne sont pas inclus dans le montant risqué calculé.
- Le testeur de stratégie ne détecte pas automatiquement un indicateur chargé par `IndicatorCreate` : la propriété `#property tester_indicator` est nécessaire (« Program Properties », MQL5 Reference). Deux lignes sont présentes en commentaire dans le fichier ; **il n'a pas été possible de vérifier ici si MetaEditor accepte deux déclarations**, décommentez-en une seule.
- Le panneau et la validation SEMI-AUTO dépendent du graphique porteur ; fermer ce graphique arrête l'EA.

## Elder Ray et Force Index

La **LECTURE ELDER RAY** doit confirmer le sens du signal sur la bougie de confirmation. Avec l'EMA des clôtures (`InpElderEmaPeriod`, 13 par défaut), elle est `HAUSSIER` si l'EMA monte et que le Bears Power précédent est négatif puis remonte ; `BAISSIER` si l'EMA descend et que le Bulls Power précédent est positif puis baisse ; `INDECIS` sinon. Une lecture indécise ne valide pas de signal.

La ligne **LECTURE FI (MT5)** indique si chaque Force Index lissé est `HAUSSIER` (valeur positive), `BAISSIER` (valeur négative), `INDECIS` (valeur nulle) ou `AUCUN` (sans signal), au moment de la confirmation : périodes `InpForceIndexShortPeriod` (2) et `InpForceIndexTrendPeriod` (13). Les données manquantes restent `N/D`. Elle utilise `iForce` en `MODE_EMA` avec `VOLUME_TICK` ; il s’agit d’un volume de ticks, pas de contrats échangés. Cette lecture correspond à la convention de la [documentation MetaTrader 5 du Force Index](https://www.metatrader5.com/en/terminal/help/indicators/oscillators/fi).

Les deux **Force Index**, court et de tendance (2 et 13 par défaut), doivent être strictement positifs pour un achat ou strictement négatifs pour une vente, sur la bougie de confirmation. Zéro ne valide aucun signal. Les périodes restent configurables ; le calcul emploie le FI lissé EMA sur volume de ticks de l'unité de temps du signal. Cette règle s'applique aussi aux lecteurs multi-TF et aux signaux historiques.

Les deux périodes Force Index doivent être comprises entre 1 et 1000 ; une valeur invalide est signalée au démarrage et empêche l'initialisation.

Une **alerte de sortie FI** est émise lorsqu'un nouveau signal d'entrée confirmé est opposé au précédent, sur le même symbole et timeframe, et que le FI court était dans le sens du premier signal puis est dans celui du nouveau signal. Le FI de tendance doit être dans le sens de chaque entrée : pour sortir d'une vente, FI(13) et FI(2) étaient négatifs à la vente, puis le signal d'achat exige FI(13) positif et la sortie FI exige FI(2) positif ; conditions inverses pour sortir d'un achat. Les périodes configurées s'appliquent et zéro ne valide pas ces conditions. Un nouveau signal remplace le signal suivi, sans présumer qu'un ordre a été exécuté ; le dernier signal au démarrage sert de référence sans alerte historique. Les données FI manquantes retardent la sortie et sont retentées, même après l'ouverture d'une nouvelle bougie. Ce suivi est distinct du statut interne des signaux contraires et ne passe aucun ordre.

Le **VWAP de séance** est un filtre obligatoire : la clôture de la bougie de confirmation doit être strictement au-dessus du VWAP pour un achat, strictement en dessous pour une vente ; une clôture exactement sur le VWAP ne valide aucun signal. Il est calculé sur le prix typique `(H+L+C)/3` pondéré par le volume, cumulé depuis la première bougie de la séance d'ancrage et remis à zéro au début de chaque séance. L'ancrage se règle avec `InpVwapAnchor` : `AUTO` (valeur par défaut), `Jour`, `Semaine`, `Mois` ou `Année`. `AUTO` déduit l'horizon du trader de l'unité de temps du graphique, seul indice dont dispose l'indicateur : **jour** de M1 à H1 (scalping et intraday), **semaine** en H2 et H3 (swing court), **mois** de H6 à D1 (swing), **année** en W1 et MN1 (position) ; une période inconnue retombe sur l'ancrage journalier. Ce découpage n'est pas esthétique, il maintient partout un cumul exploitable : avec un ancrage journalier, H6 ne cumulerait que 4 bougies, H8 trois et H12 deux ; avec un ancrage mensuel, W1 n'en cumulerait que 4 et MN1 une seule. Le VWAP y vaudrait presque le prix typique de la bougie courante, sans plus rien filtrer. Avec les seuils retenus, le cumul va de 12 bougies (MN1, ancrage annuel) à 1440 (M1, ancrage journalier). L'ancrage hebdomadaire commence le dimanche, jour d'ouverture hebdomadaire du Forex. L'ancrage effectif est indiqué dans l'infobulle du Force Index, suivi de `(auto)` lorsqu'il a été déduit. Les trois valeurs manuelles forcent l'ancrage quelle que soit l'unité de temps. Comme le Force Index, il utilise `VOLUME_TICK` : il s'agit d'un nombre de ticks, pas de contrats échangés, et la valeur dépend donc du flux de ticks du courtier. Une séance encore sans aucun tick ne produit pas de VWAP : le signal est retenté, pas rejeté. Le VWAP n'est pas tracé sur le graphique et n'occupe aucun buffer ; il n'apparaît pas non plus dans le panneau. Avec le filtre EMA ci-dessous, c'est la tendance courante retenue : les deux doivent concorder avec le sens du signal, et la rubrique **STATUT** reflète cette combinaison.

Les EMA sont un **filtre obligatoire** à la clôture de la confirmation : pour un achat, EMA 50 > EMA 100 > EMA 200 et les trois montent ; pour une vente, EMA 50 < EMA 100 < EMA 200 et les trois descendent. Les pentes sont mesurées par rapport à la bougie précédente. Une égalité, une EMA plate ou des données indisponibles bloque le signal. Les divergences RSI 7 et 14 sont recherchées sur 104 bougies clôturées : une divergence concordante renforce le signal et est indiquée dans le panneau ; une absence de divergence est neutre. Une divergence opposée ou simultanément haussière et baissière bloque le signal. Des données indisponibles restent `N/D` et ne sont pas considérées comme une absence de divergence.

La rubrique **STATUT** compare le dernier signal aux mêmes filtres sur la dernière bougie clôturée, sans exiger une nouvelle figure : `EN TENDANCE` si les filtres concordent encore avec le signal, `TENDANCE INVERSE` s'ils concordent dans le sens opposé, et `NON CONVERGENT` dans les autres cas. Si les données nécessaires sont indisponibles, elle affiche `n/d` et réessaie. Le statut de tendance est informatif : il ne déclenche pas d'ordre et ne remplace pas le suivi interne du stop et du TP.

L'entrée de référence est le prix de clôture de la bougie de confirmation ; ce prix indicatif n'est pas un ordre. Le TP est fixé à 2R.

`InpIncludeSpreadInRisk` ajoute le spread courant à la distance de risque, et donc aussi à la distance du TP, qui en vaut le double. **Conséquence à connaître : le spread varie en permanence, donc avec cette option active le TP d'un signal déjà publié peut changer lors d'un recalcul complet, puisqu'il est alors recalculé avec le spread du moment.** Avec l'option désactivée, valeur par défaut, la distance ne dépend que du prix et le TP ne bouge jamais après publication. Un dernier écart résiduel peut subsister sur le rapport affiché : `RISQUE MIN` est estimé avec `SYMBOL_TRADE_TICK_VALUE_LOSS` et `MONTANT TP MIN` avec `SYMBOL_TRADE_TICK_VALUE_PROFIT` ; ces deux valeurs du courtier sont généralement égales, mais rien ne le garantit. Les deux montants étant par ailleurs arrondis au centime, leur quotient exact peut s'écarter de 2 de quelques millièmes. **MONTANT TP MIN** et **RISQUE MIN** sont des estimations au volume minimum, hors commission et swap ; ils ne constituent pas une taille personnalisée : c'est l'Expert Advisor qui calcule un volume depuis le capital et le risque par position. L'indicateur ne déplace pas le stop et ne gère aucune position.

## Alertes

Les alertes surveillent par défaut les 21 unités de temps standard MT5, pour le symbole du graphique. `InpAlertTimeframes` accepte `ALL` (valeur par défaut) ou une liste séparée par des virgules, par exemple `M5,H1` ; les noms sont insensibles à la casse et peuvent aussi inclure le préfixe `PERIOD_`. Une valeur invalide est signalée dans le journal et réactive toutes les unités. Ce filtre ne change ni le calcul ni l'affichage du signal sur le timeframe du graphique : il limite seulement les lecteurs d'alertes multi-TF. Les états persistés gardent un emplacement pour chacune des 21 périodes ; les périodes désactivées ne créent pas de lecteur et leur curseur est avancé pour éviter l'envoi différé d'alertes anciennes si elles sont réactivées. Les contrôles ont lieu toutes les cinq secondes, par lots d'au plus 32 bougies. Les entrées sont traitées dans leur ordre et les sorties FI dans le leur. Une sortie illisible reste en attente sans bloquer les entrées : elle peut donc être envoyée après une entrée plus récente ; l'heure de clôture permet de les replacer dans l'ordre. Les alertes dont la clôture remonte à 15 minutes ou plus sont ignorées selon l'heure du serveur, afin d'éviter une rafale de signaux périmés après interruption ; leur progression reste enregistrée. Si le courtier a retiré une bougie en attente, l'indicateur signale le trou puis reprend à la première bougie disponible : les signaux de la période manquante ne sont pas reconstructibles. Une file saturée ou des données indisponibles peuvent retarder une alerte. Les lecteurs supplémentaires consomment des ressources et plusieurs graphiques surveillant les mêmes unités peuvent produire des doublons.

Une alerte EMA distincte surveille le symbole et l'unité de temps du graphique, indépendamment des signaux et de `InpAlertTimeframes`. À chaque bougie clôturée, elle avertit lorsque les trois EMA s'alignent à neuf — alignées (ordre **et** pentes) sur la bougie close et non alignées sur la précédente — **et** que cette même bougie forme un marubozu de même sens **et** que les filtres d'entrée (VWAP, Force Index, Elder Ray, divergence RSI) concordent sur cette bougie, avec exactement les seuils `InpMarubozuBodyRatio` et `InpMarubozuWickRatio` des signaux : la géométrie est partagée, pas dupliquée. Un simple changement de pente ne déclenche plus rien ; ni des EMA alignées seules, ni un marubozu seul, ni un marubozu sur un alignement déjà en place ne suffisent. C'est exactement la condition de la forme 2 des signaux. La première lecture initialise la référence sans alerte ; les canaux d'alerte configurés sont réutilisés. En cas de données indisponibles ou de file saturée, la lecture ou l'envoi est retenté. Cette surveillance ne rejoue pas les bougies intermédiaires manquées et sa référence n'est pas persistée après redémarrage ; une alerte retardée peut arriver après un changement plus récent.

Les paramètres Force Index et de rejeu interne précèdent les réglages visuels dans la liste des paramètres afin de respecter la limite de 64 paramètres de création des lecteurs MT5. Les lecteurs reçoivent directement les valeurs de l'instance graphique et utilisent son chemin sous `MQL5\Indicators`, sans dépendre de la liste de paramètres renvoyée par `IndicatorParameters`. L'intitulé de groupe Force Index occupe également une position dans les paramètres transmis aux lecteurs. Les deux seuils du marubozu, les trois paramètres ZigZag et l'ancrage du VWAP ont été insérés dans la liste, et `InpStructureBreakMode` en a été retiré avec le module de structure de marché : les positions des paramètres suivants sont décalées et les lecteurs internes transmettent désormais 43 paramètres au lieu de 38. **Les fichiers de préréglages (`.set`) enregistrés avant cette version ne sont plus alignés et doivent être refaits.** Après mise à jour, vérifiez les paramètres des instances existantes et des fichiers de préréglages avant utilisation.

Les erreurs de lecture des alertes sont signalées par unité de temps et type d'alerte. Les lecteurs internes calculent les mêmes EMA, Elder Ray, FI et divergences RSI que le graphique. Les curseurs sont enregistrés par génération alternée, avec une identité de version indépendante des anciennes zones : les anciens curseurs ne sont pas repris après cette modification. Si une bougie, l'historique ou la sauvegarde est indisponible, la reprise est bloquée et signalée, sans inventer de résultat.

Les alertes push utilisent une file persistante commune, limitée à 64 messages et protégée entre les graphiques d’un même terminal. Le curseur d'une alerte n'avance qu'après son enregistrement durable dans cette file ; si le stockage est indisponible, le signal reste en attente et sera réessayé depuis le checkpoint. Les échecs temporaires et les indisponibilités de notifications sont retentés. Les push expirent après 15 minutes pour éviter l'envoi de signaux devenus obsolètes. **Après mise à jour, les messages déjà présents dans cette file commune peuvent encore concerner l'ancienne logique.** Une réservation est enregistrée avant l’envoi pour éviter un doublon après interruption ; un arrêt à cet instant peut perdre le push. La réception n’est jamais garantie. Si le stockage `SilentWolfMultiAlerts.*` manque ou est illisible, la reprise est bloquée et signalée dans le journal ; sauvegardez-le avant toute réinitialisation, qui peut supprimer des alertes en attente et l’historique de limitation.

## Signal

Les signaux sont calculés sur les 21 unités de temps standard MT5, sans exception : ce sont les règles d'entrée qui décident, pas la période. Seule une valeur hors de cette liste est refusée, `PERIOD_CURRENT` comprise. L'ancrage annuel du VWAP couvre les unités les plus longues : W1 cumule environ 52 bougies et MN1 douze, le filtre reste donc entier partout. Surveiller les 21 unités crée en revanche 21 lecteurs internes au lieu de 17. Le panneau est masqué lorsqu'aucun signal confirmé n'est disponible. Chaque indicateur affiche au maximum une flèche et un panneau pour le dernier signal confirmé sur le symbole et l'unité de temps du graphique. Il reste affiché jusqu'au prochain signal, même s'il n'est plus actif. Le suivi du signal reste interne et ne confirme pas l'exécution d'un ordre ni le résultat d'une position réelle. Le TP est calculé à 2R exactement sur le prix brut : distance TP-entrée = 2 × distance entrée-stop. Il est arrondi au tick dans le sens favorable, ce qui peut légèrement dépasser 2R si le prix exact n'est pas aligné sur un tick. Le statut du signal suit cette cible unique ; les OHLC ne permettent pas de déterminer l'ordre intrabar si stop et TP sont touchés sur la même bougie. **MONTANT TP MIN** est le gain brut estimé pour le volume minimum, d'après la valeur de tick favorable du courtier ; le calcul est actualisé toutes les cinq secondes et peut dépendre du taux de conversion fourni par le courtier. Commission, swap, spread d'exécution et glissement ne sont pas inclus. Si les propriétés de volume ou de tick sont indisponibles, le panneau affiche `n/d`.


Sur chaque TF autorisé, les sommets et creux sont détectés par l'algorithme **ZigZag** de MetaQuotes, porté dans l'indicateur : l'extrême de la fenêtre fixe des `InpZigZagDepth` dernières bougies (12 par défaut) est le candidat, `InpZigZagDeviation` (5 points) conditionne le dégroupement, et `InpZigZagBackstep` efface les extrêmes voisins de même type moins marqués ; sommets et creux alternent ensuite strictement. `InpZigZagDepth` et `InpZigZagDeviation` reprennent les valeurs de l'indicateur ZigZag livré avec MetaTrader ; **`InpZigZagBackstep` vaut 0 ici, au lieu de 3**, pour une publication immédiate (voir ci-dessous). La référence utilisée pour le portage est un miroir GitHub de `ZigZag.mq4` portant l'en-tête « Copyright 2006-2014, MetaQuotes Software Corp. » : c'est une **source secondaire**, mql5.com et metatrader5.com n'étant pas accessibles depuis l'environnement de développement, et l'équivalence avec le `ZigZag.mq5` livré par MetaQuotes n'a pas pu être vérifiée.

`InpZigZagDeviation` ne borne pas l'amplitude d'une jambe, contrairement à ce que son nom suggère : dans l'algorithme d'origine il ne décide que du déclenchement du dégroupement, une bougie dont l'extrême n'est pas celui de la fenêtre étant écartée de toute façon. Mesuré sur la série de contrôle de 120 bougies des tests, le faire varier de 0 à 4 000 points ne change aucune libération.

ZigZag repeint : sa dernière jambe glisse tant que l'extrême opposé n'est pas confirmé, et le dégroupement peut effacer un extrême jusqu'à `InpZigZagBackstep` bougies après l'avoir posé. Les deux mécanismes sont neutralisés ici : un extrême n'est publié qu'à la confirmation de l'extrême opposé, et rien n'est publié sur les `InpZigZagBackstep` dernières bougies closes, qui ne sont pas encore figées. **Par défaut `InpZigZagBackstep` vaut 0 : la publication est immédiate, sans retard et sans dégroupement, et un sommet ou un creux publié ne change plus jamais.** Le porter à N active le dégroupement des extrêmes voisins et retarde toute publication de N bougies closes, le temps que les extrêmes candidats soient figés : c'est le seul réglage qui introduit un décalage.

Un signal exige que l'extrême publié appartienne au pattern de une à deux bougies, et une confirmation directionnelle sur la bougie immédiatement suivante. Si la structure est publiée pendant le pattern ou sur cette bougie suivante, le signal normal paraît à la clôture de la confirmation du pattern ; la flèche marque l'extrême et le panneau reste associé à la confirmation. Si la structure se publie ensuite, le dernier signal tardif valide apparaît seulement après publication : sa flèche bleue marque l'extrême structurel du pattern avec le même décalage que la flèche normale, et son infobulle indique le nom et l'heure du pattern ainsi que l'heure réelle de confirmation structurelle. Cette marque est uniquement informative, sans signal ni alerte d'entrée. La politique d'entrée et d'invalidation tardives n'étant pas définie, elle ne suppose pas que le signal est encore négociable. Le marqueur coexiste avec le dernier signal normal ; sa reconstruction est limitée à la période observée par cette instance. Le calcul est causal : un extrême ne dépend que de sa propre bougie et des précédentes. Les OHLC ne révèlent pas l'ordre intrabougie. Un redémarrage avec un historique différent, ou la correction de bougies historiques par le courtier, peut changer la reconstitution ; l'immutabilité entre historiques différents n'est pas garantie.

La structure est reconstruite en un seul passage sur tout l'historique disponible : la fenêtre `InpZigZagDepth` et le dégroupement ne sont pas des accumulations, il n'y a donc plus de reprise incrémentale ni de cache comparant chaque bougie fermée. La série déjà calculée est réutilisée tant que le nombre de bougies, l'heure de la dernière bougie close et la taille du point sont inchangés ; tout recalcul complet la reconstruit.

**L'indicateur produit deux formes de signaux distinctes.**

**Forme 1 — pin bar sur un sommet ou un creux.** Les retournements sont testés par étapes : pin bar simple, pattern reconnu à deux bougies, fusion libre de deux bougies, puis continuations reconnues à deux bougies. Chacune exige que l'extrême du swing ZigZag appartienne aux bougies du pattern, et une bougie de confirmation la suit. Chaque fusion, y compris une inside bar, doit former une pin bar dont la mèche directionnelle dépasse strictement 50 % du range complet. Un Harami Cross a priorité sur une inside bar lorsque leurs définitions se chevauchent. Les continuations reconnues à deux bougies restent possibles avec leurs filtres structurels ; celles de trois bougies ou plus ne déclenchent plus de signal.

**Forme 2 — marubozu sur un alignement neuf des EMA.** Essayée en dernier, uniquement si la forme 1 n'a produit aucun signal valide, elle **n'exige aucun sommet ni creux structurel** : c'est la seule forme qui ignore la structure ZigZag. Le marubozu d'une seule bougie est la seule géométrie dispensée de la mèche dominante ; son corps doit représenter au moins `InpMarubozuBodyRatio` (0,80 par défaut) de l'amplitude, chacune de ses deux mèches au plus `InpMarubozuWickRatio` (0,10) — seuils complémentaires et paramétrables, conventions de lecture et non définition normative — et aller dans le sens du signal. Il doit en outre coïncider avec un alignement **neuf** des 3 EMA : alignées (ordre et pentes) sur la bougie du marubozu et **non alignées** sur la précédente. Un alignement déjà en place ne redonne donc pas de signal à chaque marubozu. **Tous les filtres d'entrée — VWAP, Force Index, Elder Ray et divergence RSI — doivent déjà concorder sur la bougie du marubozu elle-même**, et pas seulement sur la confirmation : pour un achat, clôture au-dessus du VWAP, les deux périodes du Force Index positives, Bulls/Bears Power haussier et divergence RSI absente ou haussière, conditions inverses à la vente. Comme pour la forme 1, la bougie suivante confirme et repasse les mêmes filtres. Cette forme n'est jamais utilisée pour détecter une sortie, et placée en dernier elle ne prend la place d'aucun pattern existant.

Les deux formes passent par les mêmes filtres d'entrée à la bougie de confirmation : VWAP, EMA, Elder Ray, Force Index et divergence RSI. La forme 2 les exige en plus sur la bougie du marubozu, ce qui en fait la forme la plus restrictive des deux malgré l'absence d'exigence structurelle.

Les retournements incluent les creux et sommets en pinces (extrêmes à un tick près, couleurs opposées), le Marteau et le Pendu (mèche basse), le Marteau inversé et l'Étoile filante (mèche haute), ainsi que les dojis dragon et pierre tombale. Le Doji dragon exige un corps et une mèche haute d'au plus un tick, avec une mèche basse supérieure à 50 % du range. Les retournements restent soumis aux filtres de swing et de confirmation ; une pince doit former une pin bar après fusion. Pour tout retournement simple ou fusionné, la mèche basse pour un achat ou haute pour une vente doit représenter strictement plus de 50 % de l'amplitude totale. La fusion utilise l'ouverture de la première bougie, la clôture de la dernière et les extrêmes du groupe. Un corps nul est accepté : pour mesurer la dominance de la mèche, son corps est remplacé par un tick (ou un point si le tick n'est pas disponible). La mèche doit aussi dépasser strictement `InpWickBodyRatio` fois ce corps et respecter les autres critères géométriques.

Le décalage des flèches est automatique : `InpArrowOffsetRangeRatio` vaut 0,10 par défaut et multiplie le range de la bougie d'extrême ; le décalage est toujours d'au moins un tick. Cette règle s'applique aux flèches normales, aux marqueurs structurels tardifs et aux buffers.

Sur un graphique Bid, le stop acheteur reste sous le creux du pattern. Le stop vendeur est placé au-dessus du sommet Bid, du buffer choisi et du spread historique en points de la bougie de confirmation, car sa clôture est déclenchée au prix Ask. Le contrôle de stop sur cette confirmation utilise la même approximation du spread. Si ce spread est indisponible, le calcul du stop vendeur attend les données ; le spread à l'extrême réel et le spread futur peuvent être différents. Le suivi interne utilise les OHLC disponibles, pas l'historique intrabar Ask. `InpIncludeSpreadInRisk`, s'il est activé, ajoute toujours le spread courant à l'estimation affichée du risque, séparément de cet ajustement du stop.

À l'initialisation, les signaux sont rejoués chronologiquement sur l'historique disponible. Sur une nouvelle bougie normale, l'indicateur traite la dernière bougie clôturée ; après un trou de données, il revient au rejeu complet.


## Tendance

**TENDANCE EMA** affiche la pente des EMA 50, 100 et 200 sur les deux dernières bougies clôturées ; elle ne décrit pas leur ordre relatif. Le filtre du signal vérifie à la fois cet ordre et les pentes à sa propre bougie de confirmation, et non à la bougie actuelle.

**VWAP** affiche le côté de la dernière clôture par rapport au VWAP et l'ancrage utilisé, par exemple `HAUSSIER (jour)` ou `BAISSIER (semaine (auto))`. `NEUTRE` signale une clôture exactement sur le VWAP, qui ne valide aucun sens. `n/d` signale un VWAP indisponible, par exemple une séance encore sans aucun tick. Comme **TENDANCE EMA** et **LECTURE ELDER RAY**, c'est une rubrique de contexte : elle décrit la dernière bougie clôturée, alors que le filtre du signal s'applique à la bougie de confirmation de ce signal. Les deux peuvent donc différer.

Aucun filtre n'est facultatif et aucun paramètre ne permet d'en désactiver un : **VWAP, Force Index, EMA, Elder Ray et divergence RSI doivent tous concorder avec le sens du signal, sinon aucun signal n'est émis.** Le premier filtre en désaccord arrête la chaîne.

Les rectangles de sessions Forex utilisent l'historique M5, y compris sur les graphiques d'unités supérieures ; ils nécessitent que cet historique soit disponible.
Les sessions récentes sont actualisées toutes les cinq secondes ; les sessions plus anciennes sont actualisées à chaque nouvelle bougie M5. Les handles RSI et EMA indisponibles sont retentés au plus une fois toutes les cinq secondes.

Les anciennes rubriques Actions et Taux de réussite ainsi que le suivi statistique associé ont été retirés. Les fichiers statistiques déjà présents dans le dossier de données MT5 ne sont pas supprimés.

## Installation

1. Dans MetaTrader 5, choisissez **Fichier > Ouvrir le dossier des données**.
2. Copiez le fichier `.mq5` correspondant à votre marché dans `MQL5\Indicators\Forex` ou `MQL5\Indicators\SyntheticIndices`.
3. Copiez le dossier `MQL5\Include\SilentWolf` du dépôt dans `MQL5\Include\SilentWolf` du dossier de données MT5. Les fichiers `.mqh` doivent rester dans ce dossier `Include\SilentWolf`, au même niveau que le dossier `Indicators` ; ne les placez pas sous `MQL5\Indicators\<nom du dossier>\Include`.
4. Ouvrez le fichier `.mq5` dans MetaEditor et compilez-le.
5. Dans le Navigateur de MT5, actualisez **Indicateurs** puis ajoutez l'indicateur au graphique.
6. Pour l'Expert Advisor, copiez `MQL5\Experts\SilentWolf\SilentWolfTrader.mq5` dans `MQL5\Experts\SilentWolf` du dossier de données, compilez-le, puis actualisez **Conseillers Experts** dans le Navigateur et posez-le sur un graphique. Les deux modules `SilentWolfRisk.mqh` et `SilentWolfMoneyManager.mqh` doivent se trouver dans le même dossier `MQL5\Include\SilentWolf` que les autres `.mqh`. Les indicateurs doivent être compilés **avant** l'EA, qui charge leurs fichiers `.ex5`.
7. L'EA démarre en mode **SIMULATION** : il ne passe aucun ordre. Vérifiez son journal, puis passez en SEMI-AUTO ou AUTOMATIQUE **sur un compte démo** avant d'envisager le réel. En AUTOMATIQUE, le trading algorithmique doit être autorisé dans le terminal, pour cet EA et par le compte ; l'EA le signale au démarrage si ce n'est pas le cas.

Les notifications push sont activées par défaut pour les nouvelles instances (`InpEnablePush=true`) ; vérifiez aussi ce paramètre sur les instances déjà installées. Sur le téléphone, installez MT5 et trouvez votre **MetaQuotes ID** dans les paramètres Messages. Sur MT5 ordinateur, ouvrez **Outils > Options > Notifications**, activez les notifications, renseignez cet ID et utilisez le bouton **Test**. Le terminal doit rester connecté et l'indicateur chargé ; les anciens signaux ne déclenchent pas de notification au chargement. Les erreurs d'envoi et une configuration désactivée sont signalées dans le journal Experts. Les notifications ne fonctionnent pas dans le testeur de stratégie MT5. Un succès d'envoi depuis le terminal ne garantit pas la réception sur le téléphone.

Configurez aussi, pour le Forex, le décalage GMT du serveur du broker dans les paramètres de l'indicateur. Testez les signaux sur un compte démo avant toute utilisation en conditions réelles.

## Vérification

Avec Node.js, `node --test tests\*.test.js` vérifie les cas de signal, de sélection de pattern, d'alerte et de structure, ainsi que les calculs de risque et de money management de l'Expert Advisor (`tests/risk.test.js`). Ce dernier verrouille aussi le contrat entre l'EA et les indicateurs : numéros des neuf buffers, ordre et types des 43 paramètres transmis aux lecteurs, valeurs des énumérations relayées, interdiction des fonctions de trading dans les indicateurs et des fonctions d'indicateur dans l'EA, et mode SIMULATION par défaut. Ces simulations ne remplacent ni la compilation dans MetaEditor ni des tests en direct sur MT5.

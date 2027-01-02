const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const test = require("node:test");

// Le panneau de MARCHÉ est un second panneau, dessiné juste au-dessus de celui
// des signaux. Il ne décrit que la dernière bougie close et reste affiché quand
// il n'y a aucun signal, cas où le panneau des signaux est retiré du graphique.
// Ce qui est éprouvé ici, c'est la GÉOMÉTRIE du couple : les deux panneaux
// doivent former un bloc, sans chevauchement ni trou, et tenir à l'écran.

function extract(source, name) {
  const start = source.search(new RegExp(`\\b(?:bool|string|int|double|void|color) ${name}\\(`));
  assert(start >= 0, name);
  const open = source.indexOf("{", start);
  let end = open + 1, depth = 1;
  for (; depth && end < source.length; end++) {
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
  }
  assert.equal(depth, 0, name);
  return source.slice(start, end);
}

function translate(code) {
  return code
    .replace(/\b(?:string|bool|int|double|long|void|color)\s+(\w+)\(([^)]*)\)/,
      (_, name, args) => "function " + name + "(" +
        args.replace(/\bconst\s+/g, "")
          .replace(/\b(?:int|double|long|string|datetime|color)\s*&?\s*/g, "") + ")")
    .replace(/\b(?:bool|string|int|double|long|datetime|color)\s+/g, "let ")
    .replace(/\((?:int|double|long|color)\)/g, "");
}

const NAMES = [
  "TableColumnCount", "TableSectionCount", "TableSectionRowCount", "TableColumnWidth",
  "TableGroupWidth", "TableTotalWidth", "TableSectionHeight", "TableTotalHeight",
  "MarketTableRowCount", "MarketTableLabelText", "MarketTableValueText",
  "MarketTableCellText", "MarketTableTotalWidth", "MarketTableTotalHeight",
  "MarketTableY", "MarketTableColumnWidth", "MarketTableColumnLeftEdge",
  "MarketTableRowTop", "MarketTableValueColor", "SwSignalTableMinY",
  "SwClampTablePosition",
];

// Valeurs de repli des métriques, celles que MeasureTableMetrics remplace une
// fois les textes mesurés. Les tests raisonnent dessus : elles sont exactes et
// reproductibles, là où TextGetSize dépend de la police installée.
function panelContext(path) {
  const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
  const c = {
    FieldCount: 15, MarketFieldCount: 8,
    TableMaxColumns: 2, TableMaxSections: 2,
    TableTextPaddingX: 6, TableBottomMargin: 8, TableSectionGap: 8,
    TableTitleBarHeight: 28, TableTextHeight: 12,
    TableHeaderRowHeight: 20, TableRowHeight: 18,
    TableLabelColumnWidth: 96, TableValueColumnWidth: 140,
    TableX: 0, TableY: 400,
    InpAutoCompactTable: false,
    chartWidth: 1200, chartHeight: 800,
    SwMarketStage: "HAUSSIER", SwEmaOrder: "HAUSSIER (50>100>200)",
    SwEmaBeamText: "+1.85 ATR", SwVwapGapText: "-0.18 ATR",
    SwExtensionText: "+0.42 ATR",
    SwCurrentTrend: "50: HAUSSIER - 100: HAUSSIER - 200: HAUSSIER",
    SwVwapText: () => "HAUSSIER (jour)",
    _Symbol: "EURUSD", _Period: 5, TIME_DATE: 1, TIME_MINUTES: 2,
    closedBar: 1700000000,
    iTime: (_s, _p, shift) => (shift === 1 ? c.closedBar : c.closedBar + 300),
    TimeToString: (time, flags) => `${time}:${flags}`,
    clrLimeGreen: 0x32CD32, clrTomato: 0xFF6347,
    CHART_WIDTH_IN_PIXELS: 1, CHART_HEIGHT_IN_PIXELS: 2,
    ChartGetInteger: (_chart, property) =>
      (property === 1 ? c.chartWidth : c.chartHeight),
    MathMax: Math.max, MathMin: Math.min,
  };
  vm.createContext(c);
  for (const name of NAMES)
    vm.runInContext(translate(extract(source, name)), c);
  return c;
}

for (const path of [
  "MQL5/Indicators/Forex/silentwolfforex.mq5",
  "MQL5/Indicators/SyntheticIndices/silentwolfindices.mq5",
]) {
  test(`${path}: the market panel sits directly above the signal panel`, () => {
    const c = panelContext(path);

    // MÊME BLOC : même bord gauche, même largeur. Les deux panneaux partagent
    // leurs colonnes, donc leur largeur ne peut pas diverger.
    assert.equal(c.MarketTableTotalWidth(), c.TableTotalWidth(),
      "les deux panneaux ont la même largeur");
    assert.equal(c.MarketTableColumnLeftEdge(0), c.TableX + 8);
    assert.equal(c.MarketTableColumnLeftEdge(1), c.TableX + 8 + c.TableLabelColumnWidth);
    assert.equal(c.MarketTableColumnLeftEdge(1) + c.MarketTableColumnWidth(1),
      c.TableX + c.MarketTableTotalWidth() - 8,
      "la colonne des valeurs laisse la même marge à droite que le cadre");

    // AU-DESSUS, sans chevauchement ni trou : le bas du panneau de marché est
    // exactement à TableSectionGap du haut de celui des signaux.
    const marketBottom = c.MarketTableY() + c.MarketTableTotalHeight();
    assert.equal(marketBottom, c.TableY - c.TableSectionGap,
      "le panneau de marché s'arrête juste au-dessus de celui des signaux");
    assert(c.MarketTableY() < c.TableY, "il est bien au-dessus, jamais dessous");

    // La hauteur annoncée contient exactement l'en-tête, les cinq lignes et la
    // marge basse : une ligne ajoutée sans toucher à la hauteur déborderait du
    // cadre, et le cadre chevaucherait le panneau des signaux.
    assert.equal(c.MarketTableRowTop(0), c.MarketTableY() + c.TableTitleBarHeight,
      "l'en-tête suit le bandeau de titre");
    assert.equal(c.MarketTableRowTop(1),
      c.MarketTableRowTop(0) + c.TableHeaderRowHeight);
    for (let row = 2; row < c.MarketTableRowCount(); ++row)
      assert.equal(c.MarketTableRowTop(row),
        c.MarketTableRowTop(row - 1) + c.TableRowHeight, `ligne ${row} empilée`);
    assert.equal(
      c.MarketTableRowTop(c.MarketTableRowCount() - 1) + c.TableRowHeight
        + c.TableBottomMargin,
      marketBottom, "la dernière ligne et sa marge remplissent le cadre");
  });

  test(`${path}: the market panel reads the closed bar, never a signal`, () => {
    const c = panelContext(path);
    assert.equal(c.MarketTableRowCount(), 9, "un en-tête et huit rubriques");
    assert.equal(c.MarketTableCellText(0, 0), "MARCHÉ EN COURS");
    assert.equal(c.MarketTableCellText(0, 1), "ACTUEL");
    // Chaque écart suit immédiatement la rubrique qu'il chiffre : le faisceau
    // après les pentes, l'écart VWAP après le VWAP.
    assert.deepEqual(
      Array.from({ length: 8 }, (_, i) => c.MarketTableCellText(i + 1, 0)),
      ["STADE DU MARCHE", "ORDRE EMA", "PENTES EMA", "FAISCEAU EMA", "VWAP",
        "ECART VWAP", "EXTENSION EMA50", "BOUGIE LUE"]);
    assert.deepEqual(
      Array.from({ length: 8 }, (_, i) => c.MarketTableCellText(i + 1, 1)),
      ["HAUSSIER", "HAUSSIER (50>100>200)",
        "50: HAUSSIER - 100: HAUSSIER - 200: HAUSSIER", "+1.85 ATR",
        "HAUSSIER (jour)", "-0.18 ATR", "+0.42 ATR", `${c.closedBar}:3`]);
    assert.equal(c.MarketTableCellText(9, 0), "", "au-delà, aucune rubrique");
    assert.equal(c.MarketTableCellText(9, 1), "");

    // BOUGIE LUE est la rubrique qui prouve que le panneau est à jour : elle
    // donne l'heure de la bougie CLOSE (décalage 1), pas celle en formation ni
    // celle d'un signal.
    c.closedBar = 0;
    assert.equal(c.MarketTableCellText(8, 1), "n/d",
      "sans bougie close, l'heure n'est pas inventée");

    // Aucune rubrique ne lit l'état du dernier signal.
    const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
    const values = extract(source, "MarketTableValueText").replace(/\/\/[^\n]*/g, "");
    assert.doesNotMatch(values, /Latest|Signal/,
      "le panneau de marché ne lit rien du dernier signal");
  });

  test(`${path}: only the market stage is colorized`, () => {
    const c = panelContext(path);
    const neutral = 0x111111;
    c.SwMarketStage = "HAUSSIER";
    assert.equal(c.MarketTableValueColor(1, neutral), c.clrLimeGreen);
    c.SwMarketStage = "BAISSIER";
    assert.equal(c.MarketTableValueColor(1, neutral), c.clrTomato);
    c.SwMarketStage = "CONSOLIDATION (RANGE)";
    assert.equal(c.MarketTableValueColor(1, neutral), neutral,
      "un range n'est ni vert ni rouge");
    c.SwMarketStage = "n/d";
    assert.equal(c.MarketTableValueColor(1, neutral), neutral);
    // Comparaison EXACTE : « HAUSSIER (50>100>200) » est la valeur d'ORDRE EMA,
    // pas un stade. Un StringFind colorerait les deux.
    c.SwMarketStage = "HAUSSIER (50>100>200)";
    assert.equal(c.MarketTableValueColor(1, neutral), neutral,
      "seul le stade exact est coloré");
    c.SwMarketStage = "HAUSSIER";
    for (const row of [0, 2, 3, 4, 5])
      assert.equal(c.MarketTableValueColor(row, neutral), neutral,
        `la ligne ${row} décrit une mesure, pas un verdict`);
  });

  test(`${path}: clamping keeps both panels on the chart`, () => {
    const c = panelContext(path);
    const marketHeight = c.MarketTableTotalHeight();
    assert.equal(c.SwSignalTableMinY(), marketHeight + c.TableSectionGap);

    // Collé en haut : le panneau des signaux descend juste assez pour que celui
    // du marché tienne au-dessus. Avant le panneau de marché, la borne basse
    // était zéro et le panneau de marché serait sorti par le haut.
    c.TableY = 0;
    c.SwClampTablePosition(0);
    assert.equal(c.TableY, c.SwSignalTableMinY());
    assert.equal(c.MarketTableY(), 0, "le panneau de marché affleure le haut");

    // Collé en bas : la marge demandée est respectée.
    c.TableY = 100000;
    c.SwClampTablePosition(12);
    assert.equal(c.TableY, c.chartHeight - c.TableTotalHeight() - 12);
    assert.equal(c.TableY + c.TableTotalHeight(), c.chartHeight - 12);

    // Bord droit, même logique.
    c.TableX = 100000;
    c.SwClampTablePosition(0);
    assert.equal(c.TableX, c.chartWidth - c.TableTotalWidth());
    c.TableX = -50;
    c.SwClampTablePosition(0);
    assert.equal(c.TableX, 0);

    // Graphique trop court pour les deux : le panneau des signaux garde la
    // priorité et reste à l'écran. C'est une dégradation assumée, pas un
    // dépassement : MT5 écrête simplement le panneau de marché en haut.
    c.chartHeight = 200;
    c.TableY = 400;
    c.SwClampTablePosition(0);
    assert.equal(c.TableY, 0, "le panneau des signaux reste visible");
    assert(c.MarketTableY() < 0, "celui du marché est écrêté, pas le bon sens inverse");

    // Taille de graphique inconnue : la position n'est pas touchée.
    c.chartWidth = 0;
    c.chartHeight = 0;
    c.TableX = 37;
    c.TableY = 41;
    c.SwClampTablePosition(0);
    assert.equal(c.TableX, 37);
    assert.equal(c.TableY, 41);
  });

  test(`${path}: fragility is the tightest mandatory margin, in ATR`, () => {
    const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
    const c = {
      INVALID_HANDLE: -1, EMPTY_VALUE: Number.MAX_VALUE,
      _Symbol: "EURUSD", _Period: 240,
      MathIsValidNumber: Number.isFinite,
      DoubleToString: (value, digits) => value.toFixed(digits),
      SwEma: [10, 11, 12], SwElderEma: 13, AtrHandle: 20,
      InpFragilityHighAtr: 0.02, InpFragilityLowAtr: 0.10,
      // Valeurs de base : toutes les marges largement positives, sauf celle
      // qu'on resserre dans chaque cas. ATR = 0,01.
      atr: 0.01, vwap: 1.1500, vwapClose: 1.2500,
      // ema[i] et sa valeur a la bougie precedente.
      ema: [[1.3000, 1.2900], [1.2000, 1.1900], [1.1000, 1.0900]],
      elder: [1.2000, 1.1900],
      // CopyHigh/CopyLow : ordre chronologique, [0] = bougie precedente,
      // [1] = bougie de confirmation.
      high: [1.2600, 1.2700], low: [1.1000, 1.1500],
      copies: 2,
      SwSessionVwapAt: () => c.vwap,
      SwSessionVwapCloseAt: () => c.vwapClose,
      CopyHigh: (sym, per, shift, count, out) => {
        if(c.copies !== 2) return c.copies;
        out[0] = c.high[0]; out[1] = c.high[1];
        return 2;
      },
      CopyLow: (sym, per, shift, count, out) => {
        if(c.copies !== 2) return c.copies;
        out[0] = c.low[0]; out[1] = c.low[1];
        return 2;
      },
      read: (handle, shift) => (handle === c.AtrHandle ? c.atr : null),
      read2: handle => {
        if(handle === c.SwElderEma) return c.elder;
        const i = c.SwEma.indexOf(handle);
        return i < 0 ? null : c.ema[i];
      },
    };
    vm.createContext(c);
    vm.runInContext(
      extract(source, "SwFragilityLevel")
        .replace(/string SwFragilityLevel\([\s\S]*?\)\n\{/,
          "function SwFragilityLevel(marginAtr)\n{"),
      c);
    vm.runInContext(
      extract(source, "SwFragilityText")
        .replace(/string SwFragilityText\([\s\S]*?\)\n\{/,
          "function SwFragilityText(marginAtr, tightest)\n{"),
      c);
    vm.runInContext(
      extract(source, "SwSignalFragility")
        // Seules les deux sorties par reference sont pre-declarees : tout le
        // reste est declare par le code lui-meme, que la regle generique
        // convertit en `let`.
        .replace(/bool SwSignalFragility\([\s\S]*?\)\n\{/,
          "function SwSignalFragility(shift, direction)\n{\n"
          + "   let marginAtr, tightest;")
        .replace("SwRead(AtrHandle, shift, atr)", "((atr = read(AtrHandle, shift)) !== null)")
        .replace("double ema[3], previousEma[3];", "const ema = [], previousEma = [];")
        .replace("!SwRead2(SwEma[i], shift, ema[i], previousEma[i])",
          "(([ema[i], previousEma[i]] = read2(SwEma[i]) || [null, null]), ema[i] === null)")
        .replace("double elder, previousElder, high[2], low[2];",
          "let elder, previousElder; const high = [], low = [];")
        .replace("!SwRead2(SwElderEma, shift, elder, previousElder)",
          "(([elder, previousElder] = read2(SwElderEma) || [null, null]), elder === null)")
        .replace("double margins[9];", "const margins = [];")
        .replace("string names[9];", "const names = [];")
        .replace(/return false;/g, "return null;")
        .replace("   return true;\n}", "   return { marginAtr, tightest };\n}")
        .replace(/\bconst (?:int|double) /g, "const ")
        .replace(/\b(?:bool|double|int|datetime|string)\s+/g, "let "),
      c);

    // ACHAT. Les neuf marges, en ATR (ATR = 0,01) :
    //   VWAP (1,25-1,15)=10 | ORDRE 50/100 (1,30-1,20)=10
    //   ORDRE 100/200 (1,20-1,10)=10 | PENTE 50 (1,30-1,29)=1
    //   PENTE 100 = 1 | PENTE 200 = 1 | PENTE ELDER (1,20-1,19)=1
    //   EXCES ELDER -(1,10-1,19)=9 | REPLI ELDER ((1,15-1,20)-(1,10-1,19))=4
    let r = c.SwSignalFragility(1, 1);
    assert.equal(Number(r.marginAtr.toFixed(6)), 1, "la plus petite marge");
    assert.equal(r.tightest, "PENTE 50", "et la PREMIERE qui l'atteint est nommee");

    // Resserrer le VWAP le fait passer devant : c'est le cas qui interesse.
    c.vwapClose = 1.1502;
    r = c.SwSignalFragility(1, 1);
    assert.equal(Number(r.marginAtr.toFixed(6)), 0.02);
    assert.equal(r.tightest, "VWAP");
    assert.equal(c.SwFragilityText(r.marginAtr, r.tightest), "ELEVEE (+0.02 ATR, VWAP)");

    // Normalisation : doubler l'ATR divise la marge par deux.
    c.atr = 0.02;
    assert.equal(Number(c.SwSignalFragility(1, 1).marginAtr.toFixed(6)), 0.01);
    c.atr = 0.01;

    // Une condition qui NE passe PAS donne une marge negative : la rubrique ne
    // la masque pas, elle la montre signee.
    c.vwapClose = 1.1400;
    r = c.SwSignalFragility(1, 1);
    assert.equal(Number(r.marginAtr.toFixed(6)), -1);
    assert.equal(r.tightest, "VWAP");
    assert.equal(c.SwFragilityText(r.marginAtr, r.tightest), "ELEVEE (-1.00 ATR, VWAP)",
      "une condition qui ne tient plus est le cas le plus fragile qui soit");
    c.vwapClose = 1.2500;

    // VENTE : les marges sont signees par le SENS, pas par la direction du
    // prix. Le meme marche, lu a la vente, donne des marges opposees.
    r = c.SwSignalFragility(1, -1);
    assert.equal(Number(r.marginAtr.toFixed(6)), -10,
      "a la vente, les memes ecarts deviennent des marges negatives");
    // Et le signe doit venir du SENS, marge par marge. Une cloture portee a
    // 1,35 rend la marge VWAP uniquement minimale a la vente (-20) : sans le
    // facteur `direction`, elle vaudrait +20 et une autre marge prendrait sa
    // place. Sans ce cas, l'egalite a -10 ci-dessus masquait l'erreur.
    c.vwapClose = 1.3500;
    r = c.SwSignalFragility(1, -1);
    assert.equal(Number(r.marginAtr.toFixed(6)), -20);
    assert.equal(r.tightest, "VWAP", "la marge VWAP est bien signee par le sens");
    assert.equal(Number(c.SwSignalFragility(1, 1).marginAtr.toFixed(6)), 1,
      "et le meme marche, lu a l'achat, garde sa plus petite marge");
    c.vwapClose = 1.2500;

    // Refus : bougie formante, sens invalide, et chaque donnee manquante.
    assert.equal(c.SwSignalFragility(0, 1), null, "le decalage 0 n'est pas une bougie close");
    assert.equal(c.SwSignalFragility(1, 0), null, "un sens nul n'a pas de marge");
    assert.equal(c.SwSignalFragility(1, 2), null);
    const broken = [
      ["ATR indisponible", () => { c.atr = null; }],
      ["ATR nul", () => { c.atr = 0; }],
      ["ATR negatif", () => { c.atr = -0.01; }],
      ["VWAP indisponible", () => { c.vwap = c.EMPTY_VALUE; }],
      ["cloture VWAP indisponible", () => { c.vwapClose = Number.NaN; }],
      ["EMA illisible", () => { c.ema = [[1.3, 1.29], null, [1.1, 1.09]]; }],
      ["EMA Elder illisible", () => { c.elder = null; }],
      ["hauts incomplets", () => { c.copies = 1; }],
      ["haut non numerique", () => { c.high = [1.26, Number.NaN]; }],
      ["bas non numerique", () => { c.low = [Number.NaN, 1.15]; }],
    ];
    for (const [label, breakIt] of broken) {
      const saved = { atr: c.atr, vwap: c.vwap, vwapClose: c.vwapClose,
        ema: c.ema, elder: c.elder, high: c.high, low: c.low, copies: c.copies };
      breakIt();
      assert.equal(c.SwSignalFragility(1, 1), null, `${label} : aucune marge inventee`);
      Object.assign(c, saved);
    }

    // AUCUN QUALIFICATIF : les seuils ne sont pas mesures, donc la rubrique ne
    // juge pas. Elle rend un nombre et le nom d'une condition.
    assert.match(c.SwFragilityText(0.50, "VWAP"), /^FAIBLE \(\+0\.50 ATR, VWAP\)$/,
      "la classe ne masque jamais le nombre ni la condition");

    // Le Force Index et les divergences RSI n'y figurent pas : le premier est
    // en prix x volume, les secondes sont categorielles. Le code le dit.
    const body = extract(source, "SwSignalFragility");
    assert.doesNotMatch(body.replace(/\/\/[^\n]*/g, ""), /SwForceIndex|SwRsi7|SwRsi14/,
      "aucun filtre non normalisable en ATR n'entre dans la marge");
  });

  test(`${path}: the verdict states only what the panel can establish`, () => {
    const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
    const c = {
      EMPTY_VALUE: Number.MAX_VALUE, MathIsValidNumber: Number.isFinite,
      InpFragilityHighAtr: 0.02, InpFragilityLowAtr: 0.10,
      LatestSignalTime: 100, LatestSignalDirection: 1,
      LatestSignalStatus: "ACTIF", SwMarketStage: "HAUSSIER",
      SwLatestFragilityMargin: 5.0,
      // Les memes fonctions que le journal : une seule liste d'issues finales.
      SwJournalOutcomeToken: status => status,
      SwJournalOutcomeIsFinal: status => ["TP1 ATTEINT (FINAL)", "STOP TOUCH\u00c9",
        "P\u00c9RIM\u00c9", "SORTIE CONTRAIRE", "ORDRE INTRABAR INCONNU"].includes(status),
    };
    vm.createContext(c);
    for (const name of ["SwFragilityLevel", "SwInterpretation"])
      vm.runInContext(
        extract(source, name)
          .replace(new RegExp(`string ${name}\\([\\s\\S]*?\\)\\n\\{`),
            `function ${name}(marginAtr)\n{`)
          .replace(/\b(?:bool|string|double|int)\s+/g, "let "),
        c);

    // FORT exige DEUX confirmations independantes : le regime du marche va
    // dans le sens du signal ET les conditions de prix tiennent avec marge.
    assert.equal(c.SwInterpretation(), "ACHAT FORT");
    c.LatestSignalDirection = -1;
    c.SwMarketStage = "BAISSIER";
    assert.equal(c.SwInterpretation(), "BAISSE FORT");

    // Il en manque une : FAIBLE. Ce n'est pas un avertissement, c'est
    // l'absence de la double confirmation.
    c.SwLatestFragilityMargin = 0.05;            // MOYENNE
    assert.equal(c.SwInterpretation(), "BAISSE FAIBLE");
    c.SwLatestFragilityMargin = 0.001;           // ELEVEE
    assert.equal(c.SwInterpretation(), "BAISSE FAIBLE");
    c.SwLatestFragilityMargin = c.EMPTY_VALUE;   // indisponible
    assert.equal(c.SwInterpretation(), "BAISSE FAIBLE",
      "une fragilite inconnue ne vaut jamais une confirmation");
    c.SwLatestFragilityMargin = 5.0;

    // Un stade neutre ou inconnu ne CONTREDIT pas : il plafonne a FAIBLE.
    for (const stage of ["CONSOLIDATION (RANGE)", "n/d"]) {
      c.SwMarketStage = stage;
      assert.equal(c.SwInterpretation(), "BAISSE FAIBLE", `stade ${stage}`);
    }

    // S'ABSTENIR, cas 1 : le regime s'est retourne CONTRE le signal.
    c.SwMarketStage = "HAUSSIER";
    assert.equal(c.SwInterpretation(), "S'ABSTENIR");
    c.LatestSignalDirection = 1;
    c.SwMarketStage = "BAISSIER";
    assert.equal(c.SwInterpretation(), "S'ABSTENIR");
    c.SwMarketStage = "HAUSSIER";

    // S'ABSTENIR, cas 2 : l'issue est close. La liste vient du journal.
    for (const status of ["TP1 ATTEINT (FINAL)", "STOP TOUCH\u00c9", "P\u00c9RIM\u00c9",
                          "SORTIE CONTRAIRE", "ORDRE INTRABAR INCONNU"]) {
      c.LatestSignalStatus = status;
      assert.equal(c.SwInterpretation(), "S'ABSTENIR", `issue ${status}`);
    }

    // Une issue NON resolue n'est pas une issue close. Sans cela, les VENTES
    // n'auraient jamais de verdict : sur des donnees Bid, leur statut reste
    // « n/d (ASK) » jusqu'a peremption.
    for (const status of ["ACTIF", "ACTIF (TP n/d)", "n/d (ASK)", "n/d (HISTORIQUE)"]) {
      c.LatestSignalStatus = status;
      assert.equal(c.SwInterpretation(), "ACHAT FORT", `statut ${status}`);
    }

    // S'ABSTENIR, cas 3 : il n'y a pas de signal du tout.
    c.LatestSignalStatus = "ACTIF";
    c.LatestSignalTime = 0;
    assert.equal(c.SwInterpretation(), "S'ABSTENIR");
    c.LatestSignalTime = 100;
    c.LatestSignalDirection = 0;
    assert.equal(c.SwInterpretation(), "S'ABSTENIR", "un sens nul ne se lit pas");
    c.LatestSignalDirection = 1;

    // Le verdict suit les bornes de lecture sans attendre un nouveau signal :
    // c'est pour cela qu'il relit la MARGE et non le texte affiche.
    assert.equal(c.SwInterpretation(), "ACHAT FORT");
    c.InpFragilityLowAtr = 10.0;
    assert.equal(c.SwInterpretation(), "ACHAT FAIBLE",
      "deplacer la borne deplace le verdict, immediatement");
    c.InpFragilityLowAtr = 0.10;

    // Aucun vocabulaire de probabilite : le verdict n'en estime aucune.
    const body = extract(source, "SwInterpretation").replace(/\/\/[^\n]*/g, "");
    assert.doesNotMatch(body, /probab|chance|esperance|taux|%/i);
    // Et les cinq libelles, exactement ceux demandes.
    const labels = body.match(/"[^"]*"/g).filter(t => /ACHAT|BAISSE|ABSTENIR|FORT|FAIBLE/.test(t));
    assert.deepEqual([...new Set(labels)].sort(),
      // Les cinq libelles, plus la comparaison interne a la classe FAIBLE.
      ['"ACHAT"', '"BAISSE"', '" FAIBLE"', '" FORT"', '"S\'ABSTENIR"',
       '"FAIBLE"'].sort());
  });

  test(`${path}: the fragility scale is inverted, and is a reading scale`, () => {
    const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
    const c = { InpFragilityHighAtr: 0.02, InpFragilityLowAtr: 0.10,
      DoubleToString: (value, digits) => value.toFixed(digits) };
    vm.createContext(c);
    for (const name of ["SwFragilityLevel", "SwFragilityText"])
      vm.runInContext(
        extract(source, name).replace(
          new RegExp(`string ${name}\\([\\s\\S]*?\\)\\n\\{`),
          `function ${name}(marginAtr, tightest)\n{`),
        c);

    // L'INVERSION est le point a ne pas rater : une PETITE marge veut dire une
    // GRANDE fragilite. Le signal qui ne tient qu'a un tick est le fragile.
    assert.equal(c.SwFragilityLevel(0.001), "ELEVEE");
    assert.equal(c.SwFragilityLevel(5.0), "FAIBLE");

    // Bornes exactes : InpFragilityHighAtr appartient deja a MOYENNE, et
    // InpFragilityLowAtr deja a FAIBLE.
    assert.equal(c.SwFragilityLevel(0.0199), "ELEVEE");
    assert.equal(c.SwFragilityLevel(0.02), "MOYENNE");
    assert.equal(c.SwFragilityLevel(0.0999), "MOYENNE");
    assert.equal(c.SwFragilityLevel(0.10), "FAIBLE");

    // Une marge negative : la condition ne tient plus du tout.
    assert.equal(c.SwFragilityLevel(-3.0), "ELEVEE");

    // Les bornes sont des PARAMETRES de lecture, pas des constantes : les
    // deplacer deplace les classes. C'est ce qui permettra de les remplacer
    // par des seuils mesures sur le journal.
    c.InpFragilityHighAtr = 1.0;
    c.InpFragilityLowAtr = 2.0;
    assert.equal(c.SwFragilityLevel(0.5), "ELEVEE",
      "la meme marge change de classe quand les bornes changent");
    assert.equal(c.SwFragilityLevel(1.5), "MOYENNE");
    assert.equal(c.SwFragilityLevel(2.5), "FAIBLE");

    // Le code ne contient AUCUNE borne en dur : elle serait invisible et
    // incalibrable.
    const body = extract(source, "SwFragilityLevel").replace(/\/\/[^\n]*/g, "");
    assert.doesNotMatch(body, /[0-9]\.[0-9]/,
      "les bornes viennent des entrees, jamais du corps de la fonction");

    // Une configuration ou les bornes ne se suivent pas est REFUSEE au
    // chargement : une classe arbitraire serait lue comme un jugement.
    const init = extract(source, "OnInit");
    assert.match(init, /InpFragilityLowAtr > InpFragilityHighAtr/);
    assert.match(init, /InpFragilityHighAtr > 0\.0/);
  });

  test(`${path}: gaps are normalised by the ATR of the same candle`, () => {
    const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
    const c = {
      INVALID_HANDLE: -1, EMPTY_VALUE: Number.MAX_VALUE,
      MathIsValidNumber: Number.isFinite,
      DoubleToString: (value, digits) => value.toFixed(digits),
      SwEma: [10, 11, 12], AtrHandle: 20,
      // read(handle, shift) : null = lecture impossible, comme SwRead qui rend
      // false sans écrire la valeur.
      values: { 10: 1.2000, 12: 1.1000, 20: 0.0100 },
      vwap: 1.1500, vwapClose: 1.2500,
      read: (handle, shift) => (shift >= 1 && c.values[handle] !== undefined
        ? c.values[handle] : null),
      SwSessionVwapAt: () => c.vwap,
      SwSessionVwapCloseAt: () => c.vwapClose,
    };
    vm.createContext(c);
    vm.runInContext(
      extract(source, "SwGapText")
        .replace(/string SwGapText\([\s\S]*?\)\n\{/, "function SwGapText(gapAtr)\n{"),
      c);
    vm.runInContext(
      extract(source, "SwGapsAt")
        .replace(/bool SwGapsAt\([\s\S]*?\)\n\{/,
          "function SwGapsAt(shift)\n{\n   let beamAtr, extensionAtr, vwapAtr, atr;")
        .replace("SwRead(SwEma[0], shift, fast)", "((fast = read(SwEma[0], shift)) !== null)")
        .replace("SwRead(SwEma[2], shift, slow)", "((slow = read(SwEma[2], shift)) !== null)")
        .replace("SwRead(AtrHandle, shift, atr)", "((atr = read(AtrHandle, shift)) !== null)")
        .replace(/return false;/g, "return null;")
        .replace(/return MathIsValidNumber\(beamAtr\)[\s\S]*?MathIsValidNumber\(vwapAtr\);/,
          "return (MathIsValidNumber(beamAtr) && MathIsValidNumber(extensionAtr)"
          + " && MathIsValidNumber(vwapAtr))\n"
          + "      ? { beamAtr, extensionAtr, vwapAtr, atr } : null;")
        .replace(/\b(?:bool|double|int|datetime)\s+/g, "let "),
      c);

    // EMA50 = 1.2000, EMA200 = 1.1000, clôture = 1.2500, VWAP = 1.1500,
    // ATR = 0.0100. Les trois écarts sont donc 10, 5 et 10 ATR.
    const round = o => ({
      beamAtr: Number(o.beamAtr.toFixed(6)),
      extensionAtr: Number(o.extensionAtr.toFixed(6)),
      vwapAtr: Number(o.vwapAtr.toFixed(6)),
      atr: o.atr,
    });
    assert.deepEqual(round(c.SwGapsAt(1)),
      { beamAtr: 10, extensionAtr: 5, vwapAtr: 10, atr: 0.01 });

    // C'est bien une NORMALISATION : doubler l'ATR divise les trois par deux.
    c.values[20] = 0.0200;
    assert.deepEqual(round(c.SwGapsAt(1)),
      { beamAtr: 5, extensionAtr: 2.5, vwapAtr: 5, atr: 0.02 });
    c.values[20] = 0.0100;

    // Signes : EMA50 sous EMA200, clôture sous le VWAP et sous l'EMA50.
    c.values[10] = 1.0500;
    c.vwapClose = 1.0000;
    const negative = round(c.SwGapsAt(1));
    assert(negative.beamAtr < 0 && negative.extensionAtr < 0 && negative.vwapAtr < 0,
      "un faisceau inversé et une clôture sous les deux références sont négatifs");
    c.values[10] = 1.2000;
    c.vwapClose = 1.2500;

    // La bougie en formation n'est jamais mesurée : elle n'est pas close.
    assert.equal(c.SwGapsAt(0), null, "le décalage 0 est refusé");
    assert.equal(c.SwGapsAt(-1), null, "un décalage négatif est refusé");

    // Chaque donnée manquante rend null : jamais un écart estimé.
    for (const [label, mutate, restore] of [
      ["EMA 50", () => delete c.values[10], () => { c.values[10] = 1.2; }],
      ["EMA 200", () => delete c.values[12], () => { c.values[12] = 1.1; }],
      ["ATR", () => delete c.values[20], () => { c.values[20] = 0.01; }],
      ["handle ATR", () => { c.AtrHandle = c.INVALID_HANDLE; },
        () => { c.AtrHandle = 20; }],
      ["ATR nul", () => { c.values[20] = 0; }, () => { c.values[20] = 0.01; }],
      ["ATR négatif", () => { c.values[20] = -1; }, () => { c.values[20] = 0.01; }],
      ["VWAP", () => { c.vwap = c.EMPTY_VALUE; }, () => { c.vwap = 1.15; }],
      ["clôture", () => { c.vwapClose = c.EMPTY_VALUE; }, () => { c.vwapClose = 1.25; }],
      ["VWAP non fini", () => { c.vwap = Number.NaN; }, () => { c.vwap = 1.15; }],
    ]) {
      mutate();
      assert.equal(c.SwGapsAt(1), null, `${label} manquant : aucun écart publié`);
      restore();
    }
    assert(c.SwGapsAt(1) !== null, "les données rétablies redonnent un écart");

    // Mise en forme : signe explicite au-dessus de zéro, deux décimales, et
    // aucun qualificatif — les seuils ne sont pas mesurés.
    assert.equal(c.SwGapText(1.8532), "+1.85 ATR");
    assert.equal(c.SwGapText(-0.4249), "-0.42 ATR");
    assert.equal(c.SwGapText(0), "0.00 ATR", "zéro ne porte pas de signe");
    assert.equal(c.SwGapText(10), "+10.00 ATR");
    const gapText = extract(source, "SwGapText").replace(/\/\/[^\n]*/g, "");
    assert.doesNotMatch(gapText, /ETROIT|LARGE|FAIBLE|FORT|ETENDU/i,
      "aucun qualificatif : les seuils ne sont pas mesurés sur ces instruments");
  });

  test(`${path}: both handles write the same stored position`, () => {
    const source = fs.readFileSync(path, "utf8").replace(/\r\n/g, "\n");
    // Une seule branche de glisser-déposer pour les deux poignées : la poignée
    // du panneau de marché reporte sa hauteur pour retrouver TableY. Sans
    // seconde poignée, le bloc serait immobile dès qu'il n'y a aucun signal.
    assert.match(source,
      /sparam == TableHandleName \|\| sparam == MarketTableHandleName/,
      "les deux poignées déplacent le bloc");
    assert.match(source,
      /if\(sparam == MarketTableHandleName\)\n\s*TableY \+= MarketTableTotalHeight\(\) \+ TableSectionGap;/,
      "la poignée du marché convertit son bord supérieur en position de signal");
    assert.match(source, /ObjectSetInteger\(0, sparam, OBJPROP_SELECTED, false\);/,
      "la poignée réellement tirée est désélectionnée");
    // Les trois jeux de bornes passent par la même fonction : c'est elle qui
    // garantit la place du panneau de marché.
    assert.equal((source.match(/SwClampTablePosition\(/g) || []).length, 5,
      "une définition et quatre appels : les deux rendus, le glisser-déposer,"
      + " le redimensionnement");
    assert.match(source, /DeleteMarketTableObjects\(\);/);
    assert.doesNotMatch(extract(source, "MarketTableY").replace(/\/\/[^\n]*/g, ""),
      /Latest/, "la position du panneau de marché ne dépend pas d'un signal");
  });
}

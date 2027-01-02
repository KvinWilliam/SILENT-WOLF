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
    FieldCount: 15, MarketFieldCount: 5,
    TableMaxColumns: 2, TableMaxSections: 2,
    TableTextPaddingX: 6, TableBottomMargin: 8, TableSectionGap: 8,
    TableTitleBarHeight: 28, TableTextHeight: 12,
    TableHeaderRowHeight: 20, TableRowHeight: 18,
    TableLabelColumnWidth: 96, TableValueColumnWidth: 140,
    TableX: 0, TableY: 400,
    InpAutoCompactTable: false,
    chartWidth: 1200, chartHeight: 800,
    SwMarketStage: "HAUSSIER", SwEmaOrder: "HAUSSIER (50>100>200)",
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
    assert.equal(c.MarketTableRowCount(), 6, "un en-tête et cinq rubriques");
    assert.equal(c.MarketTableCellText(0, 0), "MARCHE");
    assert.equal(c.MarketTableCellText(0, 1), "ACTUEL");
    assert.deepEqual(
      Array.from({ length: 5 }, (_, i) => c.MarketTableCellText(i + 1, 0)),
      ["STADE DU MARCHE", "ORDRE EMA", "PENTES EMA", "VWAP", "BOUGIE LUE"]);
    assert.deepEqual(
      Array.from({ length: 5 }, (_, i) => c.MarketTableCellText(i + 1, 1)),
      ["HAUSSIER", "HAUSSIER (50>100>200)",
        "50: HAUSSIER - 100: HAUSSIER - 200: HAUSSIER", "HAUSSIER (jour)",
        `${c.closedBar}:3`]);
    assert.equal(c.MarketTableCellText(6, 0), "", "au-delà, aucune rubrique");
    assert.equal(c.MarketTableCellText(6, 1), "");

    // BOUGIE LUE est la rubrique qui prouve que le panneau est à jour : elle
    // donne l'heure de la bougie CLOSE (décalage 1), pas celle en formation ni
    // celle d'un signal.
    c.closedBar = 0;
    assert.equal(c.MarketTableCellText(5, 1), "n/d",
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

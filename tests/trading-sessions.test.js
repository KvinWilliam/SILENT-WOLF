// Vérifie le tracé des sessions Forex de silentwolfforex, et en particulier
// qu'une séance déjà figée n'est plus remesurée toutes les cinq secondes.
// Comme les autres suites, ceci simule le code MQL5 en JavaScript : la
// compilation dans MetaEditor et un essai sur MT5 restent nécessaires.
const fs = require("node:fs");
const vm = require("node:vm");
const assert = require("node:assert/strict");
const test = require("node:test");

function extract(source, name) {
  const start = source.search(new RegExp(`\\b(?:bool|void|int) ${name}\\(`));
  assert(start >= 0, name);
  const open = source.indexOf("{", start);
  let depth = 1, end = open + 1;
  while (depth) {
    if (source[end] === "{") depth++;
    if (source[end] === "}") depth--;
    end++;
  }
  return source.slice(start, end);
}

const PATH = "MQL5/Indicators/Forex/silentwolfforex.mq5";
const source = fs.readFileSync(PATH, "utf8").replace(/\r\n/g, "\n");

const DAY = 86400;

// Contexte neuf : un faux graphique où chaque objet est un dictionnaire de
// propriétés, et des compteurs de lectures d'historique.
function makeContext(options = {}) {
  const code = extract(source, "DrawTradingSession")
    .replace(/bool DrawTradingSession\([\s\S]*?\)\n\{/,
      "function DrawTradingSession(name, startH, endH, sessionColor, days, finalizedBefore)\n{")
    .replace("double hi[], lo[];", "let hi = [], lo = [];")
    .replace("MqlDateTime dt;", "let dt = {};")
    // Les transtypages MQL5 n'ont pas d'équivalent en JS.
    .replace(/\((?:datetime|double|int|long)\)/g, "")
    .replace(/\b(?:datetime|double|bool|int|string)\s+/g, "let ");

  const ctx = {
    _Symbol: "EURUSD", PERIOD_M5: 5,
    SessionObjectPrefix: "SilentWolfSession_",
    BrokerGMTOffset: 0,
    ShowLabels: options.showLabels !== false,
    FillRectangles: true,
    OBJ_RECTANGLE: 1, OBJ_TEXT: 2,
    OBJPROP_TIME: 10, OBJPROP_PRICE: 11, OBJPROP_COLOR: 12, OBJPROP_FILL: 13,
    OBJPROP_BACK: 14, OBJPROP_SELECTABLE: 15, OBJPROP_TOOLTIP: 16,
    OBJPROP_TEXT: 17, OBJPROP_FONTSIZE: 18, OBJPROP_ANCHOR: 19,
    ANCHOR_LEFT_LOWER: 3, TIME_DATE: 1,
    now: options.now,
    objects: {},
    copies: [],
    prints: [],
    TimeCurrent: () => ctx.now,
    GetLastError: () => 0,
    Print: (...args) => ctx.prints.push(args.join("")),
    TimeToString: value => String(Math.trunc(value / DAY)),
    TimeToStruct: (value, parts) => {
      const d = new Date(value * 1000);
      parts.day_of_week = d.getUTCDay();
      return true;
    },
    ArrayMaximum: a => a.indexOf(Math.max(...a)),
    ArrayMinimum: a => a.indexOf(Math.min(...a)),
    // L'historique M5 est la seule lecture coûteuse de la fonction : chaque
    // appel est enregistré, c'est lui que le saut doit supprimer.
    CopyHigh: (symbol, period, from, to, dest) => {
      ctx.copies.push(["high", from, to]);
      dest.length = 0;
      dest.push(...(ctx.highs || [1.2, 1.3]));
      return dest.length;
    },
    CopyLow: (symbol, period, from, to, dest) => {
      ctx.copies.push(["low", from, to]);
      dest.length = 0;
      dest.push(...(ctx.lows || [1.0, 1.1]));
      return dest.length;
    },
    ObjectFind: (chart, name) => (name in ctx.objects ? 0 : -1),
    ObjectCreate: (chart, name) => { ctx.objects[name] = {}; return true; },
    ObjectSetInteger: (chart, name, prop, a, b) => {
      ctx.objects[name][`${prop}_${b === undefined ? 0 : a}`] = b === undefined ? a : b;
      return true;
    },
    ObjectSetDouble: (chart, name, prop, a, b) => {
      ctx.objects[name][`${prop}_${b === undefined ? 0 : a}`] = b === undefined ? a : b;
      return true;
    },
    ObjectSetString: (chart, name, prop, value) => {
      ctx.objects[name][`${prop}`] = value;
      return true;
    },
  };
  vm.createContext(ctx);
  vm.runInContext(code, ctx);
  return ctx;
}

// Lundi 5 janvier 1970, 00:00 UTC : jour 4 de l'époque Unix, jour_de_semaine 1.
const MONDAY = 4 * DAY;

test(`${PATH}: a full redraw measures every day of the session`, () => {
  // Mardi 10:00 : la séance 0h-9h d'aujourd'hui est terminée, celle d'hier aussi.
  const ctx = makeContext({ now: MONDAY + DAY + 10 * 3600 });
  assert.equal(ctx.DrawTradingSession("Asie", 0, 9, 0, 2, 0), true);
  assert.equal(ctx.copies.length, 4, "deux jours x (CopyHigh + CopyLow)");
  assert.equal(Object.keys(ctx.objects).length, 4, "un rectangle et une étiquette par jour");
});

test(`${PATH}: a finished, already drawn session is not measured again`, () => {
  const now = MONDAY + DAY + 10 * 3600;
  const ctx = makeContext({ now });
  // Premier passage : redessin complet, finalizedBefore = 0.
  ctx.DrawTradingSession("Asie", 0, 9, 0, 2, 0);
  const drawn = Object.keys(ctx.objects).length;
  ctx.copies = [];

  // Passage suivant dans la même bougie M5, ouverte à 10:00 : les deux séances
  // se sont terminées à 9:00, donc avant l'ouverture de cette bougie.
  const m5Bar = MONDAY + DAY + 10 * 3600;
  assert.equal(ctx.DrawTradingSession("Asie", 0, 9, 0, 2, m5Bar), true);
  assert.deepEqual(ctx.copies, [], "aucune lecture d'historique M5");
  assert.equal(Object.keys(ctx.objects).length, drawn, "aucun objet créé ni supprimé");
});

test(`${PATH}: a session still running is always measured`, () => {
  // Mardi 5:00, séance 0h-9h en cours : ses extrêmes peuvent encore changer.
  const now = MONDAY + DAY + 5 * 3600;
  const ctx = makeContext({ now });
  ctx.DrawTradingSession("Asie", 0, 9, 0, 1, 0);
  ctx.copies = [];
  assert.equal(ctx.DrawTradingSession("Asie", 0, 9, 0, 1, now), true);
  assert.equal(ctx.copies.length, 2,
    "une séance non terminée est remesurée, même entre deux bougies M5");
});

test(`${PATH}: a finished session whose objects are missing is still drawn`, () => {
  const now = MONDAY + DAY + 10 * 3600;

  // Rectangle absent : la séance doit être tracée malgré finalizedBefore.
  const missing = makeContext({ now });
  assert.equal(missing.DrawTradingSession("Asie", 0, 9, 0, 1, now), true);
  assert.equal(missing.copies.length, 2, "rien n'est sauté tant que l'objet n'existe pas");

  // Rectangle présent mais étiquette absente : à compléter, donc pas de saut.
  const halfDrawn = makeContext({ now });
  halfDrawn.DrawTradingSession("Asie", 0, 9, 0, 1, 0);
  const label = Object.keys(halfDrawn.objects).find(n => n.endsWith("_lbl"));
  assert(label, "le premier passage a bien créé une étiquette");
  delete halfDrawn.objects[label];
  halfDrawn.copies = [];
  assert.equal(halfDrawn.DrawTradingSession("Asie", 0, 9, 0, 1, now), true);
  assert.equal(halfDrawn.copies.length, 2, "une séance incomplète est reprise");

  // Sans étiquette demandée, le rectangle seul suffit à figer la séance.
  const noLabels = makeContext({ now, showLabels: false });
  noLabels.DrawTradingSession("Asie", 0, 9, 0, 1, 0);
  noLabels.copies = [];
  assert.equal(noLabels.DrawTradingSession("Asie", 0, 9, 0, 1, now), true);
  assert.deepEqual(noLabels.copies, [], "InpShowLabels faux : le rectangle suffit");
});

test(`${PATH}: the finalization bound comes from the current M5 bar`, () => {
  const sessions = extract(source, "DrawTradingSessions");
  // Le saut n'est armé que sur le chemin « entre deux bougies M5 », et la
  // borne est l'ouverture de la bougie M5 en cours, pas l'heure courante :
  // ce chemin n'est emprunté qu'après un redessin complet réussi pour cette
  // bougie, qui a donc mesuré la séance terminée avec ses extrêmes définitifs.
  assert.match(sessions, /datetime finalizedBefore = 0;\n\s*if\(currentOnly\)/);
  assert.match(sessions, /datetime m5Bar = iTime\(_Symbol, PERIOD_M5, 0\);\n\s*if\(m5Bar > 0\)\n\s*finalizedBefore = m5Bar;/);
  assert.equal((sessions.match(/finalizedBefore\) && ok;/g) || []).length, 4,
    "les quatre séances reçoivent la borne");

  const one = extract(source, "DrawTradingSession");
  assert.match(one,
    /if\(finalizedBefore > 0 && t2 <= finalizedBefore && ObjectFind\(0, id\) >= 0\n\s*&& \(!ShowLabels \|\| ObjectFind\(0, id \+ "_lbl"\) >= 0\)\)\n\s*continue;/);
  // Le saut précède les deux lectures d'historique, sinon il ne gagne rien.
  assert(one.indexOf("finalizedBefore > 0 && t2 <= finalizedBefore") < one.indexOf("CopyHigh("),
    "le saut est évalué avant CopyHigh");

  // Le minuteur n'emprunte ce chemin que lorsque la bougie M5 en cours a déjà
  // reçu un redessin complet réussi.
  assert.match(source,
    /else if\(m5Bar > 0 && m5Bar == LastSessionDrawBar\n\s*&& TimeLocal\(\) >= NextSessionRetry && !DrawTradingSessions\(true\)\)/);
});

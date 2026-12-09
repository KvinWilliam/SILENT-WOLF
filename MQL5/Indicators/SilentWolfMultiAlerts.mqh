// The visual indicator owns these readers; internal readers never start monitors.
struct MultiAlertState
{
   ENUM_TIMEFRAMES timeframe;
   int handle;
   datetime observedBar;
   datetime pendingBar;
};

MultiAlertState MultiAlertStates[];
MqlParam MultiAlertParameters[];
datetime MultiAlertWarningTime = 0;
// Interface optionnelle : définir SW_ALERT_PUSH_SPLIT avant l'inclusion et fournir
// void RaiseAlertWithoutPush(const string message) (popup/son/email, sans SendNotification).
// Ce fichier envoie alors lui-même le push et le retente en cas d'échec, sans rediffuser
// les autres canaux. Sans cette macro, RaiseAlert est appelé une fois (pas de reprise).
// Les autres canaux ne sont jamais rejoués par la file persistante.
#ifdef SW_ALERT_PUSH_SPLIT
struct MultiAlertPush
{
   string message;
   int attempts;
   datetime created;
   datetime next;
};

MultiAlertPush MultiAlertQueue[];
MultiAlertPush MultiAlertStaging[];
datetime MultiAlertSentTimes[];
long MultiAlertGeneration = 0;
long MultiAlertObservedGeneration = 0;
bool MultiAlertStorageObserved = false;
const int MULTI_ALERT_QUEUE_MAX = 64;
const int MULTI_ALERT_MAX_PER_MINUTE = 8;
const int MULTI_ALERT_MAX_ATTEMPTS = 8;
const int MULTI_ALERT_MAX_AGE_SECONDS = 900;
const string MULTI_ALERT_LOCK = "SilentWolfMultiAlerts.lock";
const string MULTI_ALERT_FILE0 = "SilentWolfMultiAlerts.0";
const string MULTI_ALERT_FILE1 = "SilentWolfMultiAlerts.1";
#else
struct MultiAlertItem
{
   string message;
   bool channelsDone;
   int attempts;
   ulong nextTick;
   ulong createdTick;
};

MultiAlertItem MultiAlertQueue[];
ulong MultiAlertSentTicks[];
const int MULTI_ALERT_QUEUE_MAX = 64;
const int MULTI_ALERT_MAX_PER_MINUTE = 8;
const ulong MULTI_ALERT_MIN_GAP_MS = 1000;
const int MULTI_ALERT_MAX_ATTEMPTS = 8;
const ulong MULTI_ALERT_MAX_AGE_MS = 900000;
#endif
void MultiAlertWarning(const string message)
{
   datetime now = TimeLocal();
   if(MultiAlertWarningTime == 0 || now - MultiAlertWarningTime >= 60)
   {
      Print("SilentWolf alertes multi-TF : ", message, " Erreur: ", GetLastError());
      MultiAlertWarningTime = now;
   }
}

#ifdef SW_ALERT_PUSH_SPLIT
// Le verrou du fichier est limité au répertoire de données de ce terminal.
int MultiAlertLock()
{
   ResetLastError();
   return FileOpen(MULTI_ALERT_LOCK, FILE_BIN | FILE_READ | FILE_WRITE);
}

uint MultiAlertChecksum(const string text)
{
   ulong hash = 1;
   for(int i = 0; i < StringLen(text); ++i)
      hash = (hash * 131 + StringGetCharacter(text, i)) % 2147483647;
   return (uint)hash;
}

string MultiAlertEncode(const string text)
{
   string result = "";
   for(int i = 0; i < StringLen(text); ++i)
      result += StringFormat("%04X", StringGetCharacter(text, i));
   return result;
}

bool MultiAlertNumber(const string value, long &number)
{
   if(value == "" || StringLen(value) > 18)
      return false;
   for(int i = 0; i < StringLen(value); ++i)
      if(StringGetCharacter(value, i) < '0' || StringGetCharacter(value, i) > '9')
         return false;
   number = StringToInteger(value);
   return number >= 0 && IntegerToString(number) == value;
}

bool MultiAlertDecode(const string text, string &result)
{
   result = "";
   if(StringLen(text) == 0 || StringLen(text) > 1020 || StringLen(text) % 4 != 0)
      return false;
   for(int i = 0; i < StringLen(text); i += 4)
   {
      int value = 0;
      for(int j = 0; j < 4; ++j)
      {
         int c = StringGetCharacter(text, i + j);
         if(c >= '0' && c <= '9') value = value * 16 + c - '0';
         else if(c >= 'A' && c <= 'F') value = value * 16 + c - 'A' + 10;
         else return false;
      }
      if(value == 0)
         return false;
      result += ShortToString((ushort)value);
   }
   return true;
}

string MultiAlertSnapshot(const long generation)
{
   string text = "SW1|" + IntegerToString(generation) + "|" + IntegerToString(ArraySize(MultiAlertSentTimes));
   for(int i = 0; i < ArraySize(MultiAlertSentTimes); ++i)
      text += "|" + IntegerToString((long)MultiAlertSentTimes[i]);
   text += "|" + IntegerToString(ArraySize(MultiAlertQueue));
   for(int i = 0; i < ArraySize(MultiAlertQueue); ++i)
      text += "|" + IntegerToString(MultiAlertQueue[i].attempts)
              + "|" + IntegerToString((long)MultiAlertQueue[i].created)
              + "|" + IntegerToString((long)MultiAlertQueue[i].next)
              + "|" + MultiAlertEncode(MultiAlertQueue[i].message);
   return text + "|" + IntegerToString((long)MultiAlertChecksum(text));
}

bool MultiAlertParse(const string text, long &generation)
{
   int last = -1;
   for(int i = StringLen(text) - 1; i >= 0; --i)
      if(StringGetCharacter(text, i) == '|') { last = i; break; }
   if(last < 0)
      return false;
   string payload = StringSubstr(text, 0, last);
   long checksum;
   if(!MultiAlertNumber(StringSubstr(text, last + 1), checksum)
      || checksum != (long)MultiAlertChecksum(payload))
      return false;
   string fields[];
   int count = StringSplit(payload, '|', fields);
   int pos = 0;
   long n;
   if(count < 4 || fields[pos++] != "SW1" || !MultiAlertNumber(fields[pos++], generation)
      || generation <= 0 || !MultiAlertNumber(fields[pos++], n)
      || n > MULTI_ALERT_MAX_PER_MINUTE || pos + (int)n >= count)
      return false;
   if(ArrayResize(MultiAlertSentTimes, (int)n) != (int)n)
      return false;
   for(int i = 0; i < (int)n; ++i)
   {
      long value;
      if(!MultiAlertNumber(fields[pos++], value) || value <= 0)
         return false;
      MultiAlertSentTimes[i] = (datetime)value;
   }
   if(!MultiAlertNumber(fields[pos++], n) || n > MULTI_ALERT_QUEUE_MAX
      || count - pos != (int)n * 4 || ArrayResize(MultiAlertQueue, (int)n) != (int)n)
      return false;
   for(int i = 0; i < (int)n; ++i)
   {
      long attempts, created, next;
      if(!MultiAlertNumber(fields[pos++], attempts) || attempts >= MULTI_ALERT_MAX_ATTEMPTS
         || !MultiAlertNumber(fields[pos++], created) || created <= 0
         || !MultiAlertNumber(fields[pos++], next) || next <= 0
         || !MultiAlertDecode(fields[pos++], MultiAlertQueue[i].message))
         return false;
      MultiAlertQueue[i].attempts = (int)attempts;
      MultiAlertQueue[i].created = (datetime)created;
      MultiAlertQueue[i].next = (datetime)next;
   }
   return true;
}

bool MultiAlertRead(const string path, string &text)
{
   int file = FileOpen(path, FILE_READ | FILE_BIN | FILE_ANSI);
   if(file == INVALID_HANDLE)
      return false;
   long size = (long)FileSize(file);
   if(size <= 0 || size > 100000)
   {
      FileClose(file);
      return false;
   }
   text = FileReadString(file, (int)size);
   FileClose(file);
   return StringLen(text) == size;
}

bool MultiAlertFileState(const string path, bool &exists)
{
   ResetLastError();
   exists = FileIsExist(path);
   if(exists)
      return true;
   return GetLastError() == 5019;
}

bool MultiAlertSave();

// Une copie absente ou illisible bloque la file : revenir à une ancienne
// copie pourrait répéter un envoi déjà réservé avant une interruption.
bool MultiAlertLoad()
{
   bool exists0 = false, exists1 = false;
   if(!MultiAlertFileState(MULTI_ALERT_FILE0, exists0)
      || !MultiAlertFileState(MULTI_ALERT_FILE1, exists1))
   {
      MultiAlertWarning("accès au stockage push impossible ; reprise bloquée.");
      return false;
   }
   if(!exists0 && !exists1)
   {
      if(MultiAlertStorageObserved)
      {
         MultiAlertWarning("stockage push disparu ; reprise bloquée.");
         return false;
      }
      ArrayResize(MultiAlertQueue, 0);
      ArrayResize(MultiAlertSentTimes, 0);
      MultiAlertGeneration = 0;
      if(!MultiAlertSave() || !MultiAlertSave())
      {
         MultiAlertWarning("initialisation du stockage push impossible ; reprise bloquée.");
         return false;
      }
      return true;
   }
   if(!exists0 || !exists1)
   {
      MultiAlertWarning("une copie du stockage push manque ; reprise bloquée.");
      return false;
   }
   string a = "", b = "";
   long ga = 0, gb = 0, ignored = 0;
   if(!MultiAlertRead(MULTI_ALERT_FILE0, a) || !MultiAlertParse(a, ga)
      || !MultiAlertRead(MULTI_ALERT_FILE1, b) || !MultiAlertParse(b, gb)
      || ga % 2 != 0 || gb % 2 != 1
      || (ga != gb + 1 && gb != ga + 1)
      || (MultiAlertStorageObserved && (ga > gb ? ga : gb) < MultiAlertObservedGeneration))
   {
      MultiAlertWarning("stockage push illisible ; reprise bloquée pour éviter un renvoi.");
      return false;
   }
   MultiAlertGeneration = ga > gb ? ga : gb;
   if(!MultiAlertParse(ga > gb ? a : b, ignored))
      return false;
   MultiAlertStorageObserved = true;
   MultiAlertObservedGeneration = MultiAlertGeneration;
   return true;
}

bool MultiAlertSave()
{
   if(MultiAlertGeneration >= 999999999999999999)
      return false;
   long generation = MultiAlertGeneration + 1;
   string path = generation % 2 == 0 ? MULTI_ALERT_FILE0 : MULTI_ALERT_FILE1;
   string text = MultiAlertSnapshot(generation);
   ResetLastError();
   int file = FileOpen(path, FILE_WRITE | FILE_BIN | FILE_ANSI);
   if(file == INVALID_HANDLE)
      return false;
   uint written = FileWriteString(file, text, StringLen(text));
   FileFlush(file);
   int error = GetLastError();
   FileClose(file);
   string verified = "";
   if(written != (uint)StringLen(text) || error != 0
      || !MultiAlertRead(path, verified) || verified != text)
      return false;
   MultiAlertGeneration = generation;
   MultiAlertStorageObserved = true;
   MultiAlertObservedGeneration = generation;
   return true;
}

void EnqueueMultiAlert(const string message)
{
   RaiseAlertWithoutPush(message);
   if(!InpEnablePush)
      return;
   if(MQLInfoInteger(MQL_TESTER))
   {
      Print("Notification impossible : SendNotification ne fonctionne pas dans le testeur MT5.");
      return;
   }
   datetime now = TimeLocal();
   if(now <= 0 || message == "")
   {
      Print("SilentWolf alertes multi-TF : push invalide, abandonné : ", message);
      return;
   }
   int n = ArraySize(MultiAlertStaging);
   if(n >= MULTI_ALERT_QUEUE_MAX || ArrayResize(MultiAlertStaging, n + 1) != n + 1)
   {
      Print("SilentWolf alertes multi-TF : file locale saturée, push perdu : ", message);
      return;
   }
   MultiAlertStaging[n].message = StringSubstr(message, 0, 255);
   MultiAlertStaging[n].attempts = 0;
   MultiAlertStaging[n].created = now;
   MultiAlertStaging[n].next = MultiAlertStaging[n].created;
}

void DrainMultiAlerts()
{
   if(MQLInfoInteger(MQL_TESTER))
      return;
   int lock = MultiAlertLock();
   if(lock == INVALID_HANDLE)
   {
      if(ArraySize(MultiAlertStaging) > 0)
         MultiAlertWarning("verrou push indisponible ; alertes en attente en mémoire.");
      return;
   }
   if(!MultiAlertLoad())
   {
      FileClose(lock);
      return;
   }
   datetime now = TimeLocal();
   int staged = ArraySize(MultiAlertStaging);
   if(staged > 0)
   {
      int n = ArraySize(MultiAlertQueue);
      int accepted = MathMin(staged, MULTI_ALERT_QUEUE_MAX - n);
      if(accepted > 0 && ArrayResize(MultiAlertQueue, n + accepted) == n + accepted)
      {
         for(int i = 0; i < accepted; ++i)
            MultiAlertQueue[n + i] = MultiAlertStaging[i];
         bool saved = MultiAlertSave();
         for(int i = accepted; i < staged; ++i)
            MultiAlertStaging[i - accepted] = MultiAlertStaging[i];
         ArrayResize(MultiAlertStaging, staged - accepted);
         if(!saved)
         {
            MultiAlertWarning("écriture push incertaine ; alertes locales abandonnées pour éviter un doublon.");
            FileClose(lock);
            return;
         }
      }
      if(ArraySize(MultiAlertStaging) > 0)
         MultiAlertWarning("file push pleine ou mémoire insuffisante ; attente en mémoire.");
   }
   int kept = 0;
   for(int i = 0; i < ArraySize(MultiAlertSentTimes); ++i)
      if(now < MultiAlertSentTimes[i] || now - MultiAlertSentTimes[i] < 60)
         MultiAlertSentTimes[kept++] = MultiAlertSentTimes[i];
   ArrayResize(MultiAlertSentTimes, kept);
   if(now <= 0 || kept >= MULTI_ALERT_MAX_PER_MINUTE
      || (kept > 0 && now <= MultiAlertSentTimes[kept - 1]))
   {
      FileClose(lock);
      return;
   }
   int index = -1;
   for(int i = 0; i < ArraySize(MultiAlertQueue); ++i)
      if(MultiAlertQueue[i].next <= now) { index = i; break; }
   if(index < 0)
   {
      FileClose(lock);
      return;
   }
   MultiAlertPush item = MultiAlertQueue[index];
   int n = ArraySize(MultiAlertQueue);
   for(int i = index + 1; i < n; ++i)
      MultiAlertQueue[i - 1] = MultiAlertQueue[i];
   ArrayResize(MultiAlertQueue, n - 1);
   bool available = TerminalInfoInteger(TERMINAL_NOTIFICATIONS_ENABLED) != 0;
   bool expired = now >= item.created && now - item.created >= MULTI_ALERT_MAX_AGE_SECONDS;
   if(available && !expired)
   {
      if(ArrayResize(MultiAlertSentTimes, kept + 1) != kept + 1)
      {
         FileClose(lock);
         return;
      }
      MultiAlertSentTimes[kept] = now;
   }
   // La réservation durable précède l'appel externe : après crash, l'issue
   // inconnue est abandonnée plutôt que réémise automatiquement.
   if(!MultiAlertSave())
   {
      MultiAlertWarning("réservation push impossible ; aucun envoi.");
      FileClose(lock);
      return;
   }
   if(!available || expired)
   {
      Print("SilentWolf alertes multi-TF : push abandonné (indisponible ou expiré) : ", item.message);
      FileClose(lock);
      return;
   }
   ResetLastError();
   bool sent = SendNotification(item.message);
   int error = sent ? 0 : GetLastError();
   if(!sent)
   {
      ++item.attempts;
      if(error != 4516 && error != 4517 && item.attempts < MULTI_ALERT_MAX_ATTEMPTS)
      {
         int delay = error == 4518 ? 15 : 5 * (1 << MathMin(item.attempts - 1, 4));
         item.next = now + delay;
         n = ArraySize(MultiAlertQueue);
         if(ArrayResize(MultiAlertQueue, n + 1) == n + 1)
         {
            MultiAlertQueue[n] = item;
            if(MultiAlertSave())
               Print("SilentWolf alertes multi-TF : push échoué, reprise dans ", delay, " s : ", item.message);
            else
               MultiAlertWarning("reprogrammation push impossible ; issue abandonnée.");
         }
         else
            Print("SilentWolf alertes multi-TF : mémoire insuffisante, push abandonné : ", item.message);
      }
      else
         Print("SilentWolf alertes multi-TF : push abandonné, erreur ", error, " : ", item.message);
   }
   FileClose(lock);
}
#else
void EnqueueMultiAlert(const string message)
{
   int n = ArraySize(MultiAlertQueue);
   if(n >= MULTI_ALERT_QUEUE_MAX)
   {
      Print("SilentWolf alertes multi-TF : file saturée, alerte abandonnée : ", MultiAlertQueue[0].message);
      for(int i = 1; i < n; ++i)
         MultiAlertQueue[i - 1] = MultiAlertQueue[i];
      --n;
   }
   else if(ArrayResize(MultiAlertQueue, n + 1) != n + 1)
   {
      Print("SilentWolf alertes multi-TF : mémoire insuffisante, alerte perdue : ", message);
      return;
   }
   ulong now = GetTickCount64();
   MultiAlertQueue[n].message = message;
   MultiAlertQueue[n].channelsDone = false;
   MultiAlertQueue[n].attempts = 0;
   MultiAlertQueue[n].nextTick = now;
   MultiAlertQueue[n].createdTick = now;
}

void RemoveMultiAlert(const int index)
{
   int n = ArraySize(MultiAlertQueue);
   for(int i = index + 1; i < n; ++i)
      MultiAlertQueue[i - 1] = MultiAlertQueue[i];
   ArrayResize(MultiAlertQueue, n - 1);
}

// Une alerte à la fois, espacée ; le push échoué est reprogrammé avec un délai croissant.
void DrainMultiAlerts()
{
   if(ArraySize(MultiAlertQueue) == 0)
      return;
   ulong now = GetTickCount64();
   int kept = 0;
   for(int i = 0; i < ArraySize(MultiAlertSentTicks); ++i)
      if(now - MultiAlertSentTicks[i] < 60000)
         MultiAlertSentTicks[kept++] = MultiAlertSentTicks[i];
   ArrayResize(MultiAlertSentTicks, kept);
   if(kept >= MULTI_ALERT_MAX_PER_MINUTE
      || (kept > 0 && now - MultiAlertSentTicks[kept - 1] < MULTI_ALERT_MIN_GAP_MS))
      return;
   int index = -1;
   for(int i = 0; i < ArraySize(MultiAlertQueue); ++i)
      if(MultiAlertQueue[i].nextTick <= now)
      {
         index = i;
         break;
      }
   if(index < 0)
      return;
   string message = MultiAlertQueue[index].message;
#ifdef SW_ALERT_PUSH_SPLIT
   if(!MultiAlertQueue[index].channelsDone)
   {
      MultiAlertQueue[index].channelsDone = true;
      RaiseAlertWithoutPush(message);
   }
   if(!InpEnablePush)
   {
      RemoveMultiAlert(index);
      return;
   }
   if(MQLInfoInteger(MQL_TESTER) || !TerminalInfoInteger(TERMINAL_NOTIFICATIONS_ENABLED))
   {
      Print("SilentWolf alertes multi-TF : push ignoré (notifications indisponibles) : ", message);
      RemoveMultiAlert(index);
      return;
   }
   ResetLastError();
   bool sent = SendNotification(StringSubstr(message, 0, 255));
   int error = sent ? 0 : GetLastError();
   if(ArrayResize(MultiAlertSentTicks, kept + 1) == kept + 1)
      MultiAlertSentTicks[kept] = now;
   if(sent)
   {
      RemoveMultiAlert(index);
      return;
   }
   int attempts = ++MultiAlertQueue[index].attempts;
   bool permanent = error == 4516 || error == 4517;
   if(permanent || attempts >= MULTI_ALERT_MAX_ATTEMPTS
      || now - MultiAlertQueue[index].createdTick >= MULTI_ALERT_MAX_AGE_MS)
   {
      Print("SilentWolf alertes multi-TF : push abandonné après ", attempts,
            " tentative(s), erreur ", error, " : ", message);
      RemoveMultiAlert(index);
      return;
   }
   ulong delay = error == 4518 ? 15000 : 5000 * ((ulong)1 << MathMin(attempts - 1, 4));
   MultiAlertQueue[index].nextTick = now + delay;
   Print("SilentWolf alertes multi-TF : push échoué (erreur ", error, "), nouvelle tentative ",
         attempts, "/", MULTI_ALERT_MAX_ATTEMPTS, " dans ", delay / 1000, " s.");
#else
   if(ArrayResize(MultiAlertSentTicks, kept + 1) == kept + 1)
      MultiAlertSentTicks[kept] = now;
   RemoveMultiAlert(index);
   RaiseAlert(message);
#endif
}
#endif
bool InitMultiAlerts()
{
   ENUM_TIMEFRAMES supported[] = {
      PERIOD_M1, PERIOD_M2, PERIOD_M3, PERIOD_M4, PERIOD_M5, PERIOD_M6,
      PERIOD_M10, PERIOD_M12, PERIOD_M15, PERIOD_M20, PERIOD_M30, PERIOD_H1,
      PERIOD_H2, PERIOD_H3, PERIOD_H4, PERIOD_H6, PERIOD_H8, PERIOD_H12,
      PERIOD_D1, PERIOD_W1, PERIOD_MN1
   };
   string configured = InpAlertTimeframes;
   StringReplace(configured, ";", ",");
   StringReplace(configured, "/", ",");
   if(configured == "")
      return true;
   string names[];
   int count = StringSplit(configured, ',', names);
   for(int i = 0; i < count; ++i)
   {
      StringTrimLeft(names[i]);
      StringTrimRight(names[i]);
      StringToUpper(names[i]);
      ENUM_TIMEFRAMES period = PERIOD_CURRENT;
      for(int j = 0; j < ArraySize(supported); ++j)
         if(names[i] == StringSubstr(EnumToString(supported[j]), 7))
            period = supported[j];
      if(period == PERIOD_CURRENT)
      {
         Print("SilentWolf : unité de temps d'alerte invalide : ", names[i]);
         return false;
      }
      if(period == _Period)
         continue;
      bool duplicate = false;
      for(int j = 0; j < ArraySize(MultiAlertStates); ++j)
         if(MultiAlertStates[j].timeframe == period)
            duplicate = true;
      if(duplicate)
         continue;
      int n = ArraySize(MultiAlertStates);
      if(ArrayResize(MultiAlertStates, n + 1) != n + 1)
      {
         Print("SilentWolf : mémoire insuffisante pour les alertes multi-TF.");
         return false;
      }
      MultiAlertStates[n].timeframe = period;
      MultiAlertStates[n].handle = INVALID_HANDLE;
      MultiAlertStates[n].observedBar = 0;
      MultiAlertStates[n].pendingBar = 0;
   }
   return true;
}

void ReleaseMultiAlerts()
{
   for(int i = 0; i < ArraySize(MultiAlertStates); ++i)
   {
      if(MultiAlertStates[i].handle != INVALID_HANDLE)
         IndicatorRelease(MultiAlertStates[i].handle);
      MultiAlertStates[i].handle = INVALID_HANDLE;
   }
}

bool PrepareMultiAlertParameters()
{
   if(ArraySize(MultiAlertParameters) > 0)
      return true;
   string ownName = MQLInfoString(MQL_PROGRAM_NAME);
   int found = 0;
   for(int i = 0; i < ChartIndicatorsTotal(0, 0); ++i)
      if(ChartIndicatorName(0, 0, i) == ownName)
         ++found;
   if(found != 1)
   {
      MultiAlertWarning("un seul indicateur du même type doit être attaché au graphique.");
      return false;
   }
   int visual = ChartIndicatorGet(0, 0, ownName);
   if(visual == INVALID_HANDLE)
   {
      MultiAlertWarning("lecture des paramètres de l'indicateur impossible.");
      return false;
   }
   ENUM_INDICATOR kind = IND_CUSTOM;
   MqlParam parameters[];
   int count = IndicatorParameters(visual, kind, parameters);
   IndicatorRelease(visual);
   if(kind != IND_CUSTOM || count < 46 || ArraySize(parameters) < count
      || parameters[0].type != TYPE_STRING || parameters[1].type != TYPE_BOOL
      || parameters[2].type != TYPE_LONG || parameters[38].type != TYPE_STRING
      || parameters[39].type != TYPE_BOOL || parameters[40].type != TYPE_BOOL
      || parameters[41].type != TYPE_INT || parameters[42].type != TYPE_INT
      || parameters[43].type != TYPE_INT || parameters[count - 2].type != TYPE_INT
      || parameters[count - 1].type != TYPE_INT || parameters[1].integer_value != 0)
   {
      MultiAlertWarning("paramètres incompatibles ; recompilez l'indicateur.");
      return false;
   }
   string path = parameters[0].string_value;
   StringReplace(path, "/", "\\");
   string lower = path;
   StringToLower(lower);
   if(StringFind(lower, "indicators\\") == 0)
      path = StringSubstr(path, StringLen("indicators\\"));
   parameters[0].string_value = path;
   parameters[1].integer_value = 1;
   parameters[2].integer_value = ChartID();
   parameters[39].integer_value = 1;
   if(ArrayResize(MultiAlertParameters, count) != count)
   {
      ArrayResize(MultiAlertParameters, 0);
      MultiAlertWarning("copie des paramètres impossible.");
      return false;
   }
   for(int i = 0; i < count; ++i)
      MultiAlertParameters[i] = parameters[i];
   return true;
}

void UpdateMultiAlerts()
{
   if(MQLInfoInteger(MQL_TESTER))
      return;
   DrainMultiAlerts();
   if(ArraySize(MultiAlertStates) == 0)
      return;
   for(int i = 0; i < ArraySize(MultiAlertStates); ++i)
   {
      ENUM_TIMEFRAMES period = MultiAlertStates[i].timeframe;
      datetime current = iTime(_Symbol, period, 0);
      if(current <= 0)
      {
         MultiAlertWarning("historique indisponible sur " + EnumToString(period) + ".");
         continue;
      }
      if(MultiAlertStates[i].observedBar == 0)
         MultiAlertStates[i].observedBar = current;
      else if(current != MultiAlertStates[i].observedBar)
      {
         if(MultiAlertStates[i].pendingBar != 0)
            MultiAlertWarning("bougie non évaluée sur " + EnumToString(period) + ".");
         int shift = iBarShift(_Symbol, period, MultiAlertStates[i].observedBar, true);
         if(shift > 1 || shift < 0)
            MultiAlertWarning("des bougies intermédiaires ne sont pas alertées sur " + EnumToString(period) + ".");
         MultiAlertStates[i].observedBar = current;
         MultiAlertStates[i].pendingBar = current;
      }
      if(MultiAlertStates[i].handle == INVALID_HANDLE)
      {
         if(!PrepareMultiAlertParameters())
            continue;
         ResetLastError();
         MultiAlertStates[i].handle = IndicatorCreate(_Symbol, period, IND_CUSTOM,
                                                       ArraySize(MultiAlertParameters), MultiAlertParameters);
         if(MultiAlertStates[i].handle == INVALID_HANDLE)
         {
            MultiAlertWarning("création impossible sur " + EnumToString(period) + ".");
            continue;
         }
      }
      double ready[1], buy[1], sell[1];
      int handle = MultiAlertStates[i].handle;
      if(CopyBuffer(handle, 7, 1, 1, ready) != 1 || ready[0] != 1.0
         || CopyBuffer(handle, 0, 1, 1, buy) != 1
         || CopyBuffer(handle, 1, 1, 1, sell) != 1)
      {
         if(MultiAlertStates[i].pendingBar != 0)
            MultiAlertWarning("calcul en attente sur " + EnumToString(period) + ".");
         continue;
      }
      if(MultiAlertStates[i].pendingBar == 0 || iTime(_Symbol, period, 0) != current)
         continue;
      if((buy[0] != EMPTY_VALUE && !MathIsValidNumber(buy[0]))
         || (sell[0] != EMPTY_VALUE && !MathIsValidNumber(sell[0])))
      {
         MultiAlertWarning("buffer invalide sur " + EnumToString(period) + ".");
         continue;
      }
      bool isBuy = buy[0] != EMPTY_VALUE;
      bool isSell = sell[0] != EMPTY_VALUE;
      if(isBuy && isSell)
      {
         MultiAlertWarning("signaux contradictoires sur " + EnumToString(period) + ".");
         continue;
      }
      MultiAlertStates[i].pendingBar = 0;
      if(isBuy || isSell)
      {
         EnqueueMultiAlert(StringFormat("ENTRÉE %s : signal confirmé sur %s (%s)",
                                      isBuy ? "achat" : "vente", _Symbol, EnumToString(period)));
         DrainMultiAlerts();
      }
   }
   DrainMultiAlerts();
}

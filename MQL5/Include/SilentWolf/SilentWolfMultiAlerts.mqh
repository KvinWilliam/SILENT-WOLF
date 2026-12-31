// The visual indicator owns these readers; internal readers never start monitors.
ENUM_TIMEFRAMES SupportedMultiAlertTimeframes[] = {
   PERIOD_M1, PERIOD_M2, PERIOD_M3, PERIOD_M4, PERIOD_M5, PERIOD_M6,
   PERIOD_M10, PERIOD_M12, PERIOD_M15, PERIOD_M20, PERIOD_M30, PERIOD_H1,
   PERIOD_H2, PERIOD_H3, PERIOD_H4, PERIOD_H6, PERIOD_H8, PERIOD_H12,
   PERIOD_D1, PERIOD_W1, PERIOD_MN1
};
ENUM_TIMEFRAMES SelectedMultiAlertTimeframes[];

struct MultiAlertState
{
   ENUM_TIMEFRAMES timeframe;
   int handle;
   datetime observedBar;
   datetime pendingBar;
   datetime pendingExitBar;
   datetime lastEntryAlertBar;
   datetime lastExitAlertBar;
   datetime readerWarningTime;
   datetime exitWarningTime;
};

MultiAlertState MultiAlertStates[];
MqlParam MultiAlertParameters[];
datetime MultiAlertWarningTime = 0;
bool MultiAlertProgressDirty = false;
datetime MultiAlertChartEntryTime = 0;
int MultiAlertChartEntryDirection = 0;
string MultiAlertChartEntryMessage = "";
// Interface optionnelle : définir SW_ALERT_PUSH_SPLIT avant l'inclusion et fournir
// void RaiseAlertWithoutPush(const string message) (popup/son/email, sans SendNotification).
// Ce fichier envoie alors lui-même le push et le retente en cas d'échec, sans rediffuser
// les autres canaux. Sans cette macro, RaiseAlert est appelé une fois (pas de reprise)
// et doit alors émettre lui-même l'alerte : un RaiseAlert qui remet le message en file
// (EnqueueMultiAlert + DrainMultiAlerts) boucle sans jamais le délivrer. Les deux
// indicateurs SilentWolf définissent toujours SW_ALERT_PUSH_SPLIT.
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
   ulong nextTick;
};

MultiAlertItem MultiAlertQueue[];
ulong MultiAlertSentTicks[];
const int MULTI_ALERT_QUEUE_MAX = 64;
const int MULTI_ALERT_MAX_PER_MINUTE = 8;
const ulong MULTI_ALERT_MIN_GAP_MS = 1000;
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

void MultiAlertReaderWarning(const int index, const bool exitRead, const string stage, const int error)
{
   datetime now = TimeLocal();
   datetime last = exitRead ? MultiAlertStates[index].exitWarningTime
                            : MultiAlertStates[index].readerWarningTime;
   if(last == 0 || now - last >= 60)
   {
      Print("SilentWolf alertes multi-TF : ", EnumToString(MultiAlertStates[index].timeframe),
            " : ", stage, ", barres calculées=", BarsCalculated(MultiAlertStates[index].handle),
            ", erreur=", error, ".");
      if(exitRead)
         MultiAlertStates[index].exitWarningTime = now;
      else
         MultiAlertStates[index].readerWarningTime = now;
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

bool PersistStagedMultiAlert(const int stagingIndex)
{
   int lock = MultiAlertLock();
   if(lock == INVALID_HANDLE)
   {
      MultiAlertWarning("verrou push indisponible ; alerte conservée en attente.");
      return false;
   }
   if(!MultiAlertLoad())
   {
      FileClose(lock);
      return false;
   }
   for(int i = 0; i < ArraySize(MultiAlertQueue); ++i)
      if(MultiAlertQueue[i].message == MultiAlertStaging[stagingIndex].message)
      {
         FileClose(lock);
         return true;
      }
   int n = ArraySize(MultiAlertQueue);
   if(n >= MULTI_ALERT_QUEUE_MAX || ArrayResize(MultiAlertQueue, n + 1) != n + 1)
   {
      MultiAlertWarning("file push pleine ou mémoire insuffisante ; alerte en attente.");
      FileClose(lock);
      return false;
   }
   MultiAlertQueue[n] = MultiAlertStaging[stagingIndex];
   if(!MultiAlertSave())
   {
      MultiAlertWarning("écriture push incertaine ; alerte conservée en mémoire pour reprise.");
      FileClose(lock);
      return false;
   }
   FileClose(lock);
   return true;
}

bool EnqueueMultiAlert(const string message)
{
   if(!InpEnablePush)
   {
      RaiseAlertWithoutPush(message);
      return true;
   }
   if(MQLInfoInteger(MQL_TESTER))
   {
      Print("Notification impossible : SendNotification ne fonctionne pas dans le testeur MT5.");
      RaiseAlertWithoutPush(message);
      return true;
   }
   datetime now = TimeLocal();
   if(now <= 0 || message == "")
   {
      Print("SilentWolf alertes multi-TF : push invalide, en attente : ", message);
      return false;
   }
   int stagingIndex = -1;
   for(int i = 0; i < ArraySize(MultiAlertStaging); ++i)
      if(MultiAlertStaging[i].message == StringSubstr(message, 0, 255))
      {
         stagingIndex = i;
         break;
      }
   if(stagingIndex < 0)
   {
      stagingIndex = ArraySize(MultiAlertStaging);
      if(stagingIndex >= MULTI_ALERT_QUEUE_MAX
         || ArrayResize(MultiAlertStaging, stagingIndex + 1) != stagingIndex + 1)
      {
         Print("SilentWolf alertes multi-TF : file locale saturée, alerte en attente : ", message);
         return false;
      }
      MultiAlertStaging[stagingIndex].message = StringSubstr(message, 0, 255);
      MultiAlertStaging[stagingIndex].attempts = 0;
      MultiAlertStaging[stagingIndex].created = now;
      MultiAlertStaging[stagingIndex].next = now;
   }
   if(!PersistStagedMultiAlert(stagingIndex))
      return false;
   int n = ArraySize(MultiAlertStaging);
   for(int i = stagingIndex + 1; i < n; ++i)
      MultiAlertStaging[i - 1] = MultiAlertStaging[i];
   ArrayResize(MultiAlertStaging, n - 1);
   RaiseAlertWithoutPush(message);
   return true;
}

// Le préfixe testé doit être CELUI QUE LE MESSAGE PORTE. « EMA : » ne
// correspondait à aucun message : SwReadEmaAlertSignal produit
// « EMA alignées + marubozu : … ». Les alertes EMA échappaient donc au filtre
// de péremption, et une alerte restée quinze minutes dans la file - terminal
// fermé, verrou indisponible - était tout de même envoyée, pour une bougie
// close depuis longtemps.
bool MultiAlertOldQueuedMessage(const string message, const datetime serverNow)
{
   if(serverNow <= 0 || (StringFind(message, "ENTRÉE ") != 0 && StringFind(message, "SORTIE ") != 0
                         && StringFind(message, "EMA alignées") != 0))
      return false;
   string marker = ", clôture ";
   int position = StringFind(message, marker);
   if(position < 0)
      return false;
   string stamp = StringSubstr(message, position + StringLen(marker));
   if(StringLen(stamp) != 16)
      return false;
   datetime closed = StringToTime(stamp);
   return closed > 0 && TimeToString(closed, TIME_DATE | TIME_MINUTES) == stamp
          && closed <= serverNow - 900;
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
   bool expired = (now >= item.created && now - item.created >= MULTI_ALERT_MAX_AGE_SECONDS)
                  || MultiAlertOldQueuedMessage(item.message, TimeTradeServer());
   if(!expired && !available)
   {
      FileClose(lock);
      MultiAlertWarning("notifications désactivées ; push conservé en attente.");
      return;
   }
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
      Print("SilentWolf alertes multi-TF : push expiré après ",
            MULTI_ALERT_MAX_AGE_SECONDS, " s : ", item.message);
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
bool EnqueueMultiAlert(const string message)
{
   int n = ArraySize(MultiAlertQueue);
   if(n >= MULTI_ALERT_QUEUE_MAX)
   {
      Print("SilentWolf alertes multi-TF : file saturée, alerte en attente : ", message);
      return false;
   }
   else if(ArrayResize(MultiAlertQueue, n + 1) != n + 1)
   {
      Print("SilentWolf alertes multi-TF : mémoire insuffisante, alerte perdue : ", message);
      return false;
   }
   MultiAlertQueue[n].message = message;
   MultiAlertQueue[n].nextTick = GetTickCount64();
   return true;
}

void RemoveMultiAlert(const int index)
{
   int n = ArraySize(MultiAlertQueue);
   for(int i = index + 1; i < n; ++i)
      MultiAlertQueue[i - 1] = MultiAlertQueue[i];
   ArrayResize(MultiAlertQueue, n - 1);
}

// Repli sans SW_ALERT_PUSH_SPLIT : une alerte à la fois, espacée, remise à
// RaiseAlert une seule fois (pas de reprise ni de file persistante).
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
   if(ArrayResize(MultiAlertSentTicks, kept + 1) == kept + 1)
      MultiAlertSentTicks[kept] = now;
   RemoveMultiAlert(index);
   RaiseAlert(message);
}
#endif
string MultiAlertResumeKey(const ENUM_TIMEFRAMES period, const string field)
{
   string identity = AccountInfoString(ACCOUNT_SERVER)
                     + ":" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))
                     + ":" + _Symbol + ":convergence-v1"
                     + ":" + MQLInfoString(MQL_PROGRAM_NAME);
   return StringFormat("SWMA.%u.%d.%s", SwIdentityHash(identity), (int)period, field);
}

string MultiAlertResumePeriodKey(const ENUM_TIMEFRAMES period, const string field)
{
   string identity = AccountInfoString(ACCOUNT_SERVER)
                     + ":" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))
                     + ":" + _Symbol + ":convergence-v1"
                     + ":" + MQLInfoString(MQL_PROGRAM_NAME)
                     + ":" + IntegerToString(_Period);
   return StringFormat("SWMA.%u.%d.%s", SwIdentityHash(identity), (int)period, field);
}

string MultiAlertResumeLegacyKey(const ENUM_TIMEFRAMES period, const string field)
{
   string identity = AccountInfoString(ACCOUNT_SERVER)
                     + ":" + IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN))
                     + ":" + _Symbol + ":convergence-v1"
                     + ":" + MQLInfoString(MQL_PROGRAM_NAME);
   return StringFormat("SWMA.%I64d.%u.%d.%s", ChartID(), SwIdentityHash(identity),
                       (int)period, field);
}

bool MultiAlertRestoreSentMarkers();

// Clé du magasin COMMUN des marqueurs d'envoi, distincte de celle du
// checkpoint : sans un nom propre, la reprise d'un graphique dont les curseurs
// n'existent pas encore aurait pris ce marqueur pour le sien et cherché sous la
// clé partagée des champs qui ne s'y trouvent pas.
//
// Le préfixe est « ack » et non « sent » : l'ancien checkpoint partagé nommait
// déjà deux de ses cinq champs « sententry » et « sentexit », si bien qu'un
// préfixe « sent » aurait désigné EXACTEMENT les mêmes variables globales que
// lui. Les deux magasins choisissent leur copie avec des marqueurs différents ;
// ils se seraient écrit l'un sur l'autre pendant toute la migration.
string MultiAlertSentKey(const ENUM_TIMEFRAMES period, const string field)
{
   return MultiAlertResumeKey(period, "ack" + field);
}

bool MultiAlertValidCursor(const double value)
{
   return MathIsValidNumber(value) && value >= 0 && value <= 32503680000.0
          && MathFloor(value) == value;
}

// Choisit la copie à écrire - l'inverse de celle que le marqueur désigne - et
// rend le suffixe de la copie ACTIVE, pour la relire avant de fusionner.
bool MultiAlertCheckpointSlot(const string marker, int &writeSlot, string &activeSuffix)
{
   writeSlot = 0;
   activeSuffix = "";
   if(!GlobalVariableCheck(marker))
      return true;
   double activeSlot;
   if(!GlobalVariableGet(marker, activeSlot) || !MathIsValidNumber(activeSlot)
      || (activeSlot != 0.0 && activeSlot != 1.0))
   {
      Print("SilentWolf : marqueur de checkpoint invalide : ", GetLastError());
      return false;
   }
   writeSlot = activeSlot == 0.0 ? 1 : 0;
   activeSuffix = IntegerToString((int)activeSlot);
   return true;
}

// LE CHECKPOINT APPARTIENT AU GRAPHIQUE, LES MARQUEURS D'ENVOI SONT COMMUNS.
//
// Les cinq valeurs étaient écrites sous une clé volontairement indépendante du
// graphique, pour qu'une bougie déjà alertée le reste après un redémarrage.
// Mais chaque instance y écrivait SES valeurs par-dessus celles de l'autre :
// avec deux graphiques du même symbole, la reprise repartait de l'état d'un
// graphique arbitraire, et celui dont le curseur était le moins avancé perdait
// ses bougies en attente - des alertes simplement jamais émises, sans aucune
// trace.
//
// Un curseur décrit la progression d'UNE instance, et il n'est pas fusionnable
// par valeur : la même instance se relit elle-même à chaque sauvegarde, si bien
// que prendre « la plus ancienne » ressusciterait indéfiniment son état
// précédent. Les curseurs passent donc sous la clé qui porte _Period, stable
// d'un redémarrage à l'autre au contraire d'un identifiant de graphique. Deux
// graphiques du MÊME symbole ET de la MÊME unité de temps les partagent encore :
// c'est le seul cas restant, et il n'est pas pire qu'avant.
//
// Les marqueurs d'envoi, eux, ne font que croître : le maximum est à la fois
// commun à tous les graphiques et compatible avec une réécriture par la même
// instance. Ils restent donc partagés, dans un magasin à part, et la fusion les
// reporte dans l'état en mémoire - ce qui étouffe aussi le doublon entre deux
// graphiques ouverts en même temps, pas seulement après un redémarrage.
bool SaveMultiAlertsCheckpoint()
{
   if(ArraySize(MultiAlertStates) == 0)
      return true;
   string marker = MultiAlertResumePeriodKey(PERIOD_CURRENT, "checkpoint");
   int slot = 0;
   string unusedActive = "";
   if(!MultiAlertCheckpointSlot(marker, slot, unusedActive))
      return false;
   string sentMarker = MultiAlertResumeKey(PERIOD_CURRENT, "sentcheckpoint");
   int sentSlot = 0;
   string sentActive = "";
   if(!MultiAlertCheckpointSlot(sentMarker, sentSlot, sentActive))
      return false;
   string sentSuffix = IntegerToString(sentSlot);
   // Fusion des marqueurs d'envoi avant l'écriture du checkpoint, pour que les
   // deux décrivent le même état.
   string sentFields[] = {"entry", "exit"};
   for(int i = 0; i < ArraySize(MultiAlertStates); ++i)
   {
      double sent[2];
      sent[0] = (double)MultiAlertStates[i].lastEntryAlertBar;
      sent[1] = (double)MultiAlertStates[i].lastExitAlertBar;
      for(int j = 0; j < 2; ++j)
      {
         double stored;
         if(sentActive != ""
            && GlobalVariableGet(MultiAlertSentKey(MultiAlertStates[i].timeframe,
                                                   sentFields[j] + sentActive), stored)
            && MultiAlertValidCursor(stored) && stored > sent[j])
            sent[j] = stored;
         if(GlobalVariableSet(MultiAlertSentKey(MultiAlertStates[i].timeframe,
                                                sentFields[j] + sentSuffix), sent[j]) == 0)
         {
            Print("SilentWolf : sauvegarde des alertes impossible : ", GetLastError());
            return false;
         }
      }
      MultiAlertStates[i].lastEntryAlertBar = (datetime)sent[0];
      MultiAlertStates[i].lastExitAlertBar = (datetime)sent[1];
   }
   if(GlobalVariableSet(sentMarker, (double)sentSlot) == 0)
   {
      Print("SilentWolf : validation de la sauvegarde des alertes impossible : ", GetLastError());
      return false;
   }
   string fields[] = {"observed", "entry", "exit", "sententry", "sentexit"};
   string suffix = IntegerToString(slot);
   for(int i = 0; i < ArraySize(MultiAlertStates); ++i)
   {
      double values[5];
      values[0] = (double)MultiAlertStates[i].observedBar;
      values[1] = (double)MultiAlertStates[i].pendingBar;
      values[2] = (double)MultiAlertStates[i].pendingExitBar;
      values[3] = (double)MultiAlertStates[i].lastEntryAlertBar;
      values[4] = (double)MultiAlertStates[i].lastExitAlertBar;
      for(int j = 0; j < 5; ++j)
         if(GlobalVariableSet(MultiAlertResumePeriodKey(MultiAlertStates[i].timeframe,
                                                        fields[j] + suffix),
                              values[j]) == 0)
         {
            Print("SilentWolf : sauvegarde des alertes impossible : ", GetLastError());
            return false;
         }
   }
   if(GlobalVariableSet(marker, (double)slot) == 0)
   {
      Print("SilentWolf : validation de la sauvegarde des alertes impossible : ", GetLastError());
      return false;
   }
   GlobalVariablesFlush();
   string legacyMarker = MultiAlertResumeKey(PERIOD_CURRENT, "saved");
   if(GlobalVariableCheck(legacyMarker))
      GlobalVariableDel(legacyMarker);
   legacyMarker = MultiAlertResumePeriodKey(PERIOD_CURRENT, "saved");
   if(GlobalVariableCheck(legacyMarker))
      GlobalVariableDel(legacyMarker);
   legacyMarker = MultiAlertResumeLegacyKey(PERIOD_CURRENT, "saved");
   if(GlobalVariableCheck(legacyMarker))
      GlobalVariableDel(legacyMarker);
   legacyMarker = MultiAlertResumeLegacyKey(PERIOD_CURRENT, "checkpoint");
   if(GlobalVariableCheck(legacyMarker))
      GlobalVariableDel(legacyMarker);
   return true;
}

bool RestoreMultiAlertsCheckpoint()
{
   // La clé par graphique d'abord ; la clé partagée et la clé historique
   // ensuite, pour qu'une installation existante reprenne ses curseurs au lieu
   // de repartir de zéro. Le marqueur partagé « checkpoint » n'est plus écrit,
   // il n'est plus que lu, le temps de la migration.
   string marker = MultiAlertResumePeriodKey(PERIOD_CURRENT, "checkpoint");
   string suffix = "";
   bool useLegacyKey = false;
   bool useSharedKey = false;
   bool hasCheckpoint = GlobalVariableCheck(marker);
   if(!hasCheckpoint)
   {
      marker = MultiAlertResumeKey(PERIOD_CURRENT, "checkpoint");
      hasCheckpoint = GlobalVariableCheck(marker);
      useSharedKey = hasCheckpoint;
   }
   if(!hasCheckpoint)
   {
      marker = MultiAlertResumeLegacyKey(PERIOD_CURRENT, "checkpoint");
      hasCheckpoint = GlobalVariableCheck(marker);
      useLegacyKey = hasCheckpoint;
   }
   if(hasCheckpoint)
   {
      double activeSlot;
      if(!GlobalVariableGet(marker, activeSlot) || !MathIsValidNumber(activeSlot)
         || (activeSlot != 0.0 && activeSlot != 1.0))
      {
         Print("SilentWolf : lecture du checkpoint des alertes impossible : ", GetLastError());
         return false;
      }
      suffix = IntegerToString((int)activeSlot);
   }
   else
   {
      marker = MultiAlertResumePeriodKey(PERIOD_CURRENT, "saved");
      if(!GlobalVariableCheck(marker))
      {
         marker = MultiAlertResumeKey(PERIOD_CURRENT, "saved");
         useSharedKey = GlobalVariableCheck(marker);
      }
      if(!GlobalVariableCheck(marker))
      {
         marker = MultiAlertResumeLegacyKey(PERIOD_CURRENT, "saved");
         if(!GlobalVariableCheck(marker))
            return MultiAlertRestoreSentMarkers();
         useLegacyKey = true;
         useSharedKey = false;
      }
      double saved;
      if(!GlobalVariableGet(marker, saved) || !MathIsValidNumber(saved) || saved <= 0)
      {
         Print("SilentWolf : lecture de la sauvegarde des alertes impossible : ", GetLastError());
         return false;
      }
   }
   string fields[] = {"observed", "entry", "exit", "sententry", "sentexit"};
   for(int i = 0; i < ArraySize(MultiAlertStates); ++i)
   {
      double values[5];
      for(int j = 0; j < 5; ++j)
      {
         string stateKey = useLegacyKey
                           ? MultiAlertResumeLegacyKey(MultiAlertStates[i].timeframe,
                                                       fields[j] + suffix)
                           : useSharedKey
                           ? MultiAlertResumeKey(MultiAlertStates[i].timeframe,
                                                 fields[j] + suffix)
                           : MultiAlertResumePeriodKey(MultiAlertStates[i].timeframe,
                                                       fields[j] + suffix);
         if(!GlobalVariableGet(stateKey, values[j]) || !MultiAlertValidCursor(values[j]))
         {
            Print("SilentWolf : checkpoint incomplet ou invalide : ", GetLastError());
            return false;
         }
      }
      MultiAlertStates[i].observedBar = (datetime)values[0];
      MultiAlertStates[i].pendingBar = (datetime)values[1];
      MultiAlertStates[i].pendingExitBar = (datetime)values[2];
      MultiAlertStates[i].lastEntryAlertBar = (datetime)values[3];
      MultiAlertStates[i].lastExitAlertBar = (datetime)values[4];
   }
   return MultiAlertRestoreSentMarkers();
}

// Relève les marqueurs d'envoi depuis le magasin COMMUN : une bougie alertée
// par un autre graphique du même symbole ne doit pas l'être à nouveau. Ne fait
// que monter, jamais descendre : un marqueur absent ou plus ancien ne retire
// rien à ce que ce graphique sait déjà.
bool MultiAlertRestoreSentMarkers()
{
   string marker = MultiAlertResumeKey(PERIOD_CURRENT, "sentcheckpoint");
   if(!GlobalVariableCheck(marker))
      return true;
   double activeSlot;
   if(!GlobalVariableGet(marker, activeSlot) || !MathIsValidNumber(activeSlot)
      || (activeSlot != 0.0 && activeSlot != 1.0))
   {
      Print("SilentWolf : lecture des marqueurs d'envoi impossible : ", GetLastError());
      return false;
   }
   string suffix = IntegerToString((int)activeSlot);
   string sentFields[] = {"entry", "exit"};
   for(int i = 0; i < ArraySize(MultiAlertStates); ++i)
   {
      double stored[2];
      for(int j = 0; j < 2; ++j)
         if(!GlobalVariableGet(MultiAlertSentKey(MultiAlertStates[i].timeframe,
                                                 sentFields[j] + suffix), stored[j])
            || !MultiAlertValidCursor(stored[j]))
         {
            Print("SilentWolf : marqueurs d'envoi incomplets ou invalides : ", GetLastError());
            return false;
         }
      if((datetime)stored[0] > MultiAlertStates[i].lastEntryAlertBar)
         MultiAlertStates[i].lastEntryAlertBar = (datetime)stored[0];
      if((datetime)stored[1] > MultiAlertStates[i].lastExitAlertBar)
         MultiAlertStates[i].lastExitAlertBar = (datetime)stored[1];
   }
   return true;
}

bool SelectAllMultiAlertTimeframes()
{
   int count = ArraySize(SupportedMultiAlertTimeframes);
   if(count <= 0 || ArrayResize(SelectedMultiAlertTimeframes, count) != count)
      return false;
   for(int i = 0; i < count; ++i)
      SelectedMultiAlertTimeframes[i] = SupportedMultiAlertTimeframes[i];
   return true;
}

bool ConfigureMultiAlertTimeframes()
{
   ArrayResize(SelectedMultiAlertTimeframes, 0);
   string configured = InpAlertTimeframes;
   StringToUpper(configured);
   StringReplace(configured, " ", "");
   if(configured == "" || configured == "ALL")
      return SelectAllMultiAlertTimeframes();

   string names[];
   int count = StringSplit(configured, StringGetCharacter(",", 0), names);
   if(count <= 0)
      return false;
   for(int i = 0; i < count; ++i)
   {
      StringTrimLeft(names[i]);
      StringTrimRight(names[i]);
      if(names[i] == "" || names[i] == "ALL")
      {
         ArrayResize(SelectedMultiAlertTimeframes, 0);
         return false;
      }
      if(StringSubstr(names[i], 0, 7) == "PERIOD_")
         names[i] = StringSubstr(names[i], 7);
      bool found = false;
      for(int j = 0; j < ArraySize(SupportedMultiAlertTimeframes); ++j)
      {
         string supportedName = EnumToString(SupportedMultiAlertTimeframes[j]);
         if(StringSubstr(supportedName, 7) != names[i])
            continue;
         found = true;
         bool duplicate = false;
         for(int k = 0; k < ArraySize(SelectedMultiAlertTimeframes); ++k)
            if(SelectedMultiAlertTimeframes[k] == SupportedMultiAlertTimeframes[j])
            {
               duplicate = true;
               break;
            }
         if(!duplicate)
         {
            int selectedCount = ArraySize(SelectedMultiAlertTimeframes);
            if(ArrayResize(SelectedMultiAlertTimeframes, selectedCount + 1) != selectedCount + 1)
            {
               ArrayResize(SelectedMultiAlertTimeframes, 0);
               return false;
            }
            SelectedMultiAlertTimeframes[selectedCount] = SupportedMultiAlertTimeframes[j];
         }
         break;
      }
      if(!found)
      {
         ArrayResize(SelectedMultiAlertTimeframes, 0);
         return false;
      }
   }
   return ArraySize(SelectedMultiAlertTimeframes) > 0;
}

bool IsMultiAlertTimeframeSelected(const ENUM_TIMEFRAMES timeframe)
{
   if(!SwSupportsSignalTimeframe(timeframe))
      return false;
   for(int i = 0; i < ArraySize(SelectedMultiAlertTimeframes); ++i)
      if(SelectedMultiAlertTimeframes[i] == timeframe)
         return true;
   return false;
}

bool InitMultiAlerts()
{
   for(int i = 0; i < ArraySize(SupportedMultiAlertTimeframes); ++i)
   {
      ENUM_TIMEFRAMES period = SupportedMultiAlertTimeframes[i];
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
      MultiAlertStates[n].pendingExitBar = 0;
      MultiAlertStates[n].lastEntryAlertBar = 0;
      MultiAlertStates[n].lastExitAlertBar = 0;
      MultiAlertStates[n].readerWarningTime = 0;
      MultiAlertStates[n].exitWarningTime = 0;
   }
   if(!RestoreMultiAlertsCheckpoint())
      return false;
   for(int i = 0; i < ArraySize(MultiAlertStates); ++i)
   {
      if(IsMultiAlertTimeframeSelected(MultiAlertStates[i].timeframe))
         continue;
      bool changed = MultiAlertStates[i].pendingBar != 0
                     || MultiAlertStates[i].pendingExitBar != 0;
      MultiAlertStates[i].pendingBar = 0;
      MultiAlertStates[i].pendingExitBar = 0;
      datetime current = iTime(_Symbol, MultiAlertStates[i].timeframe, 0);
      if(current != MultiAlertStates[i].observedBar)
      {
         MultiAlertStates[i].observedBar = current;
         changed = true;
      }
      MultiAlertProgressDirty = MultiAlertProgressDirty || changed;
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
   string path = MQLInfoString(MQL_PROGRAM_PATH);
   StringReplace(path, "/", "\\");
   string lower = path;
   StringToLower(lower);
   string root = "\\mql5\\indicators\\";
   int position = StringFind(lower, root);
   if(position < 0)
   {
      MultiAlertWarning("chemin de l'indicateur hors de MQL5\\Indicators ; lecteurs indisponibles.");
      return false;
   }
   path = StringSubstr(path, position + StringLen(root));
   if(path == "" || ArrayResize(MultiAlertParameters, 43) != 43)
   {
      ArrayResize(MultiAlertParameters, 0);
      MultiAlertWarning("copie des paramètres impossible.");
      return false;
   }
   int index = 0;
#define SW_READER_INT(value, datatype) MultiAlertParameters[index].type = datatype; MultiAlertParameters[index++].integer_value = (long)(value);
#define SW_READER_DOUBLE(value) MultiAlertParameters[index].type = TYPE_DOUBLE; MultiAlertParameters[index++].double_value = value;
#define SW_READER_STRING(value) MultiAlertParameters[index].type = TYPE_STRING; MultiAlertParameters[index++].string_value = value;
   SW_READER_STRING(path)
   SW_READER_INT(true, TYPE_BOOL)
   SW_READER_DOUBLE(InpWickBodyRatio)
   SW_READER_DOUBLE(InpArrowOffsetRangeRatio)
   SW_READER_INT(InpStopBufferMode, TYPE_INT)
   SW_READER_DOUBLE(InpStopBufferPoints)
   SW_READER_INT(InpAtrPeriod, TYPE_INT)
   SW_READER_DOUBLE(InpAtrMultiplier)
   SW_READER_DOUBLE(InpRsiOversold)
   SW_READER_DOUBLE(InpRsiOverbought)
   SW_READER_DOUBLE(InpMinWickRangeRatio)
   SW_READER_DOUBLE(InpMaxOppositeWickRatio)
   SW_READER_INT(InpEnableSound, TYPE_BOOL)
   SW_READER_STRING(InpSoundFile)
   SW_READER_INT(InpEnablePush, TYPE_BOOL)
   SW_READER_INT(InpEnableAlertPopup, TYPE_BOOL)
   SW_READER_INT(InpEnableEmail, TYPE_BOOL)
   SW_READER_DOUBLE(InpHaramiCrossMaxBodyRatio)
   SW_READER_DOUBLE(InpMarubozuBodyRatio)
   SW_READER_DOUBLE(InpMarubozuWickRatio)
   SW_READER_INT(InpZigZagDepth, TYPE_INT)
   SW_READER_INT(InpZigZagDeviation, TYPE_INT)
   SW_READER_INT(InpZigZagBackstep, TYPE_INT)
   SW_READER_INT(InpVwapAnchor, TYPE_INT)
   SW_READER_INT(InpRejectIfStopTouched, TYPE_BOOL)
   SW_READER_INT(InpRequireCloseBeyondPattern, TYPE_BOOL)
   SW_READER_DOUBLE(InpMinRangeAtr)
   SW_READER_INT(InpMaxSignalAgeBars, TYPE_INT)
   SW_READER_INT(InpMaxSignalAgeBarsM5, TYPE_INT)
   SW_READER_INT(InpMaxSignalAgeBarsM15, TYPE_INT)
   SW_READER_INT(InpMaxSignalAgeBarsM30, TYPE_INT)
   SW_READER_INT(InpMaxSignalAgeBarsH1, TYPE_INT)
   SW_READER_INT(InpIncludeSpreadInRisk, TYPE_BOOL)
   SW_READER_INT(InpShowTable, TYPE_BOOL)
   SW_READER_DOUBLE(InpInsideBarMaxRatio)
   SW_READER_INT(InpAutoCompactTable, TYPE_BOOL)
   SW_READER_STRING(InpAlertTimeframes)
   SW_READER_INT(true, TYPE_BOOL)
   SW_READER_INT(InpElderEmaPeriod, TYPE_INT)
   SW_READER_STRING("")
   SW_READER_INT(InpForceIndexShortPeriod, TYPE_INT)
   SW_READER_INT(InpForceIndexTrendPeriod, TYPE_INT)
   SW_READER_INT(InpInternalReplayFrom, TYPE_DATETIME)
#undef SW_READER_INT
#undef SW_READER_DOUBLE
#undef SW_READER_STRING
   return true;
}

bool ProcessMultiAlertCursor(const int index, const bool exitRead, const datetime current)
{
   ENUM_TIMEFRAMES period = MultiAlertStates[index].timeframe;
   int handle = MultiAlertStates[index].handle;
   datetime pending = exitRead ? MultiAlertStates[index].pendingExitBar
                               : MultiAlertStates[index].pendingBar;
   if(pending == 0)
      return false;
   int shift = iBarShift(_Symbol, period, pending, true);
   if(shift < 0)
   {
      if(SeriesInfoInteger(_Symbol, period, SERIES_SYNCHRONIZED) == 0)
      {
         MultiAlertWarning("historique non synchronisé sur " + EnumToString(period)
                           + " ; bougie conservée en attente.");
         return false;
      }
      int bars = Bars(_Symbol, period);
      datetime replacement = 0;
      int nearest = iBarShift(_Symbol, period, pending, false);
      if(nearest >= 0)
      {
         datetime nearestTime = iTime(_Symbol, period, nearest);
         if(nearestTime > pending)
            replacement = nearestTime;
         else if(nearest > 0)
            replacement = iTime(_Symbol, period, nearest - 1);
      }
      if(replacement <= pending && bars > 0)
         replacement = iTime(_Symbol, period, bars - 1);
      if(replacement > pending)
      {
         if(exitRead)
            MultiAlertStates[index].pendingExitBar = replacement;
         else
            MultiAlertStates[index].pendingBar = replacement;
         MultiAlertProgressDirty = true;
         MultiAlertWarning("bougie " + TimeToString(pending, TIME_DATE | TIME_MINUTES)
                           + " absente sur " + EnumToString(period)
                           + " ; reprise à " + TimeToString(replacement, TIME_DATE | TIME_MINUTES)
                           + " (signaux du trou non reconstructibles).");
         return true;
      }
      MultiAlertWarning("bougie en attente introuvable sur " + EnumToString(period)
                        + " ; historique insuffisant pour reprendre.");
      return false;
   }
   if(shift == 0)
      return false;
   datetime next = iTime(_Symbol, period, shift - 1);
   if(next <= pending || next > current)
   {
      MultiAlertWarning("chronologie des bougies indisponible sur " + EnumToString(period) + ".");
      return false;
   }
   datetime serverNow = TimeTradeServer();
   if(serverNow <= 0)
   {
      MultiAlertWarning("heure serveur indisponible ; alertes conservées en attente.");
      return false;
   }
   if(next <= serverNow - 900)
   {
      if(SeriesInfoInteger(_Symbol, period, SERIES_SYNCHRONIZED) == 0)
      {
         MultiAlertWarning("historique non synchronisé sur " + EnumToString(period)
                           + " ; reprise des alertes en attente.");
         return false;
      }
      int recentShift = iBarShift(_Symbol, period, serverNow - 900, false);
      if(recentShift < 0 || recentShift >= shift)
      {
         MultiAlertWarning("recherche des alertes récentes impossible sur " + EnumToString(period) + ".");
         return false;
      }
      datetime recent = recentShift == 0 ? 0 : iTime(_Symbol, period, recentShift);
      if(recentShift > 0 && (recent <= pending || recent >= current))
      {
         MultiAlertWarning("chronologie des alertes récentes invalide sur " + EnumToString(period) + ".");
         return false;
      }
      if(exitRead)
         MultiAlertStates[index].pendingExitBar = recent;
      else
         MultiAlertStates[index].pendingBar = recent;
      MultiAlertProgressDirty = true;
      MultiAlertWarning("alertes de plus de 15 minutes ignorées sur " + EnumToString(period) + ".");
      return true;
   }
   double ready[1], first[1], second[1];
   string stage = "";
   int error = 0;
   ResetLastError();
   if(CopyBuffer(handle, exitRead ? 4 : 2, shift, 1, ready) != 1)
   {
      stage = exitRead ? "lecture buffer de disponibilité sortie FI" : "lecture buffer de disponibilité";
      error = GetLastError();
   }
   else if(ready[0] != 1.0)
      stage = exitRead ? "calcul de sortie FI en attente" : "calcul du signal en attente";
   else
   {
      ResetLastError();
      if(CopyBuffer(handle, exitRead ? 3 : 0, shift, 1, first) != 1)
      {
         stage = exitRead ? "lecture buffer de sortie FI" : "lecture buffer achat";
         error = GetLastError();
      }
      else if(!exitRead)
      {
         ResetLastError();
         if(CopyBuffer(handle, 1, shift, 1, second) != 1)
         {
            stage = "lecture buffer vente";
            error = GetLastError();
         }
      }
   }
   if(stage != "")
   {
      MultiAlertReaderWarning(index, exitRead, stage, error);
      return false;
   }
   if(iTime(_Symbol, period, 0) != current || iTime(_Symbol, period, shift) != pending)
      return false;
   if(exitRead)
   {
      if(first[0] != EMPTY_VALUE && first[0] != 1.0 && first[0] != -1.0)
      {
         MultiAlertWarning("buffer de sortie FI invalide sur " + EnumToString(period) + ".");
         return false;
      }
      if(first[0] != EMPTY_VALUE && MultiAlertStates[index].lastExitAlertBar != pending)
      {
         if(!EnqueueMultiAlert(StringFormat("SORTIE %s : signal contraire avec FI confirmé sur %s (%s), clôture %s",
                                            first[0] > 0 ? "achat" : "vente", _Symbol,
                                            EnumToString(period), TimeToString(next, TIME_DATE | TIME_MINUTES))))
            return false;
         MultiAlertStates[index].lastExitAlertBar = pending;
      }
      MultiAlertStates[index].pendingExitBar = shift == 1 ? 0 : next;
   }
   else
   {
      if((first[0] != EMPTY_VALUE && !MathIsValidNumber(first[0]))
         || (second[0] != EMPTY_VALUE && !MathIsValidNumber(second[0]))
         || (first[0] != EMPTY_VALUE && second[0] != EMPTY_VALUE))
      {
         MultiAlertWarning("buffers d'entrée invalides ou contradictoires sur " + EnumToString(period) + ".");
         return false;
      }
      if((first[0] != EMPTY_VALUE || second[0] != EMPTY_VALUE)
         && MultiAlertStates[index].lastEntryAlertBar != pending)
      {
         string message = StringFormat("ENTRÉE %s : signal confirmé sur %s (%s), clôture %s",
                                       first[0] != EMPTY_VALUE ? "achat" : "vente", _Symbol,
                                       EnumToString(period), TimeToString(next, TIME_DATE | TIME_MINUTES));
         if(period == _Period && pending == MultiAlertChartEntryTime
            && MultiAlertChartEntryDirection == (first[0] != EMPTY_VALUE ? 1 : -1)
            && MultiAlertChartEntryMessage != "")
         {
            string suffix = ", clôture " + TimeToString(next, TIME_DATE | TIME_MINUTES);
            message = StringSubstr(MultiAlertChartEntryMessage, 0, 255 - StringLen(suffix))
                      + suffix;
         }
         if(!EnqueueMultiAlert(message))
            return false;
         MultiAlertStates[index].lastEntryAlertBar = pending;
      }
      MultiAlertStates[index].pendingBar = shift == 1 ? 0 : next;
   }
   MultiAlertProgressDirty = true;
   return true;
}

void UpdateMultiAlerts()
{
   if(MQLInfoInteger(MQL_TESTER))
      return;
   if(ArraySize(MultiAlertStates) == 0)
      return;
   for(int i = 0; i < ArraySize(MultiAlertStates); ++i)
   {
      ENUM_TIMEFRAMES period = MultiAlertStates[i].timeframe;
      if(!IsMultiAlertTimeframeSelected(period))
         continue;
      datetime current = iTime(_Symbol, period, 0);
      if(current <= 0)
      {
         MultiAlertWarning("historique indisponible sur " + EnumToString(period) + ".");
         continue;
      }
      if(MultiAlertStates[i].observedBar == 0)
      {
         MultiAlertStates[i].observedBar = current;
         MultiAlertProgressDirty = true;
      }
      else if(current != MultiAlertStates[i].observedBar)
      {
         if(current < MultiAlertStates[i].observedBar)
         {
            MultiAlertWarning("chronologie inversée sur " + EnumToString(period) + ".");
            continue;
         }
         if(MultiAlertStates[i].pendingBar == 0)
            MultiAlertStates[i].pendingBar = MultiAlertStates[i].observedBar;
         if(MultiAlertStates[i].pendingExitBar == 0)
            MultiAlertStates[i].pendingExitBar = MultiAlertStates[i].observedBar;
         MultiAlertStates[i].observedBar = current;
         MultiAlertProgressDirty = true;
      }
      if(MultiAlertStates[i].handle == INVALID_HANDLE)
      {
         if(!PrepareMultiAlertParameters())
            continue;
         datetime replayFrom = MultiAlertStates[i].observedBar;
         if(MultiAlertStates[i].pendingBar > 0 && MultiAlertStates[i].pendingBar < replayFrom)
            replayFrom = MultiAlertStates[i].pendingBar;
         if(MultiAlertStates[i].pendingExitBar > 0 && MultiAlertStates[i].pendingExitBar < replayFrom)
            replayFrom = MultiAlertStates[i].pendingExitBar;
         MultiAlertParameters[ArraySize(MultiAlertParameters) - 1].integer_value = replayFrom;
         ResetLastError();
         MultiAlertStates[i].handle = IndicatorCreate(_Symbol, period, IND_CUSTOM,
                                                       ArraySize(MultiAlertParameters), MultiAlertParameters);
         if(MultiAlertStates[i].handle == INVALID_HANDLE)
         {
            MultiAlertWarning("création impossible sur " + EnumToString(period) + ".");
            continue;
         }
         double warmup[1];
         CopyBuffer(MultiAlertStates[i].handle, 2, 1, 1, warmup);
      }
      int processedBars = 0;
      datetime lastProcessedBar = 0;
      bool exitBlocked = false;
      for(int processed = 0; processed < 64; ++processed)
      {
         datetime entry = MultiAlertStates[i].pendingBar;
         datetime exit = MultiAlertStates[i].pendingExitBar;
         if(entry == 0 && (exit == 0 || exitBlocked))
            break;
         bool exitFirst = !exitBlocked && exit > 0 && (entry == 0 || exit <= entry);
         datetime nextBar = exitFirst ? exit : entry;
         if(nextBar != lastProcessedBar)
         {
            if(processedBars >= 32)
               break;
            ++processedBars;
            lastProcessedBar = nextBar;
         }
         if(!ProcessMultiAlertCursor(i, exitFirst, current))
         {
            if(!exitFirst)
               break;
            exitBlocked = true;
         }
      }
   }
   bool checkpointed = !MultiAlertProgressDirty;
   if(MultiAlertProgressDirty && SaveMultiAlertsCheckpoint())
   {
      MultiAlertProgressDirty = false;
      checkpointed = true;
   }
   if(checkpointed)
      DrainMultiAlerts();
}

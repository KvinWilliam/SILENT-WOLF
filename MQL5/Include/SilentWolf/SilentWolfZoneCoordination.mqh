uint SwZoneCoordinationHash(const string value)
{
   uint hash = 2166136261;
   for(int i = 0; i < StringLen(value); ++i)
      hash = (hash ^ (uint)StringGetCharacter(value, i)) * 16777619;
   return hash;
}

string SwZoneCoordinationPath(const string symbol, const string key)
{
   string identity = IntegerToString(AccountInfoInteger(ACCOUNT_LOGIN)) + "_"
                     + IntegerToString((int)SwZoneCoordinationHash(AccountInfoString(ACCOUNT_SERVER))) + "_"
                     + IntegerToString((int)SwZoneCoordinationHash(symbol));
   return "SilentWolf\\ZoneHistory\\" + identity + "_"
          + IntegerToString((int)SwZoneCoordinationHash(key)) + ".v1.bin";
}

int SwAcquireZoneWriter(const string path)
{
   ResetLastError();
   int handle = FileOpen(path + ".writer", FILE_READ | FILE_WRITE | FILE_BIN | FILE_COMMON);
   if(handle == INVALID_HANDLE)
      Print("SilentWolf : source de zones déjà active ou verrou inaccessible : ", GetLastError());
   return handle;
}

bool SwZoneHistoryUnblocked(const string path)
{
   string name;
   ResetLastError();
   long search = FileFindFirst(path + ".pending.*", name, FILE_COMMON);
   if(search != INVALID_HANDLE)
   {
      FileFindClose(search);
      return false;
   }
   int error = GetLastError();
   if(error != 0 && error != 5019 && error != 5004)
   {
      Print("SilentWolf : vérification des événements de zone impossible : ", error);
      return false;
   }
   return true;
}

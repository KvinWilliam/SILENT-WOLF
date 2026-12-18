#ifndef SILENT_WOLF_LEGACY_CLEANUP_MQH
#define SILENT_WOLF_LEGACY_CLEANUP_MQH

bool SwIsLegacySMVName(const string name, const string prefix)
{
   if(StringFind(name, prefix) != 0)
      return false;
   string suffix = StringSubstr(name, StringLen(prefix));
   if(StringLen(suffix) < 10 || StringSubstr(suffix, 8, 1) != "_")
      return false;
   for(int i = 0; i < 8; ++i)
   {
      ushort ch = StringGetCharacter(suffix, i);
      if((ch < '0' || ch > '9') && (ch < 'A' || ch > 'F'))
         return false;
   }
   string kind = StringSubstr(suffix, 9);
   return kind == "Zone" || kind == "IDM" || kind == "MarketShift";
}

bool SwDeleteLegacyOverlays(const string autoPrefix, const string equalPrefix,
                            const string swingPrefix, const string periodPrefix)
{
   string smvPrefix = "SWV_" + StringFormat("%I64d", ChartID()) + "_"
                      + MQLInfoString(MQL_PROGRAM_NAME) + "_";
   int total = ObjectsTotal(0, 0, -1);
   if(total < 0)
   {
      Print("SilentWolf : impossible de lire les anciens objets. Erreur: ", GetLastError());
      return false;
   }
   bool ok = true;
   for(int i = total - 1; i >= 0; --i)
   {
      string name = ObjectName(0, i, 0, -1);
      if(name == "")
      {
         Print("SilentWolf : impossible de lire le nom d'un objet. Erreur: ", GetLastError());
         ok = false;
         continue;
      }
      if(StringFind(name, InpBullishZonePrefix) == 0
         || StringFind(name, InpBearishZonePrefix) == 0)
         continue;
      bool autoLine = StringFind(name, autoPrefix) == 0;
      bool equalLine = StringFind(name, equalPrefix) == 0;
      bool swingMarker = StringFind(name, swingPrefix) == 0;
      bool periodLine = StringFind(name, periodPrefix) == 0;
      bool smvObject = SwIsLegacySMVName(name, smvPrefix);
      bool oldRange = name == "SilentWolfCurrentStructureRangeForex"
                      || name == "SilentWolfCurrentStructureRangeIndices";
      if(!autoLine && !equalLine && !swingMarker && !periodLine && !smvObject && !oldRange)
         continue;
      long type, hidden, selectable;
      if(!ObjectGetInteger(0, name, OBJPROP_TYPE, 0, type)
         || !ObjectGetInteger(0, name, OBJPROP_HIDDEN, 0, hidden)
         || !ObjectGetInteger(0, name, OBJPROP_SELECTABLE, 0, selectable))
      {
         Print("SilentWolf : impossible de vérifier l'ancien objet ", name, ". Erreur: ", GetLastError());
         ok = false;
         continue;
      }
      if(hidden != 1 || selectable != 0)
         continue;
      bool expectedType = ((autoLine || equalLine) && type == OBJ_TREND)
                          || (swingMarker && type == OBJ_ARROW)
                          || (periodLine && type == OBJ_HLINE)
                          || (oldRange && type == OBJ_RECTANGLE)
                          || (smvObject && (type == OBJ_TREND || type == OBJ_RECTANGLE));
      if(expectedType && !ObjectDelete(0, name))
      {
         Print("SilentWolf : impossible de supprimer l'ancien objet ", name, ". Erreur: ", GetLastError());
         ok = false;
      }
   }
   return ok;
}

#endif

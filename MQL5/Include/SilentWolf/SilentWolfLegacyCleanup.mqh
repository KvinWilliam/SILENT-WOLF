#ifndef SILENT_WOLF_LEGACY_CLEANUP_MQH
#define SILENT_WOLF_LEGACY_CLEANUP_MQH

bool SwDeleteLegacyOverlays(const string autoPrefix, const string equalPrefix,
                            const string swingPrefix, const string periodPrefix)
{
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
      bool autoLine = StringFind(name, autoPrefix) == 0;
      bool equalLine = StringFind(name, equalPrefix) == 0;
      bool swingMarker = StringFind(name, swingPrefix) == 0;
      bool periodLine = StringFind(name, periodPrefix) == 0;
      if(!autoLine && !equalLine && !swingMarker && !periodLine)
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
                          || (periodLine && type == OBJ_HLINE);
      if(expectedType && !ObjectDelete(0, name))
      {
         Print("SilentWolf : impossible de supprimer l'ancien objet ", name, ". Erreur: ", GetLastError());
         ok = false;
      }
   }
   return ok;
}

#endif

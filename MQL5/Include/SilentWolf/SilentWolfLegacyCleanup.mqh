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

// Outil de dessin « ligne haussière / baissière » : retiré de l'indicateur.
// Ses deux boutons, ceux de deux outils supprimés avant lui, et les lignes
// qu'il avait posées sont effacés au chargement. Les préfixes et le type
// OBJ_TREND sont exactement ceux que cet outil produisait : aucune autre
// ligne du graphique ne correspond, et un objet renommé ou d'un autre type
// n'est pas touché. La fonction renvoie faux dès qu'une suppression ou une
// lecture échoue, sans interrompre le balayage.
bool SwDeleteDrawingToolObjects()
{
   string bullPrefix = "Ligne_Haussi" + ShortToString(232) + "re_";
   string bearPrefix = "Ligne_Baissi" + ShortToString(232) + "re_";
   string shapePrefix = "MT5_DRAWING_TOOLS_SHAPE_";
   bool ok = true;
   for(int i = 1; i <= 4; ++i)
   {
      string button = "MT5_DRAWING_TOOLS_BUTTON_" + IntegerToString(i);
      if(ObjectFind(0, button) >= 0 && !ObjectDelete(0, button))
      {
         Print("SilentWolf : impossible de supprimer l'ancien bouton ", button,
               ". Erreur: ", GetLastError());
         ok = false;
      }
   }
   int total = ObjectsTotal(0, 0, -1);
   if(total < 0)
   {
      Print("SilentWolf : impossible de lire les anciennes lignes de dessin. Erreur: ",
            GetLastError());
      return false;
   }
   for(int i = total - 1; i >= 0; --i)
   {
      string name = ObjectName(0, i, 0, -1);
      if(name == "")
      {
         Print("SilentWolf : impossible de lire le nom d'un objet. Erreur: ", GetLastError());
         ok = false;
         continue;
      }
      if(StringFind(name, bullPrefix) != 0 && StringFind(name, bearPrefix) != 0
         && StringFind(name, shapePrefix) != 0)
         continue;
      long type;
      if(!ObjectGetInteger(0, name, OBJPROP_TYPE, 0, type))
      {
         Print("SilentWolf : impossible de vérifier l'ancienne ligne ", name,
               ". Erreur: ", GetLastError());
         ok = false;
         continue;
      }
      if(type != OBJ_TREND)
         continue;
      if(!ObjectDelete(0, name))
      {
         Print("SilentWolf : impossible de supprimer l'ancienne ligne ", name,
               ". Erreur: ", GetLastError());
         ok = false;
      }
   }
   return ok;
}

#endif

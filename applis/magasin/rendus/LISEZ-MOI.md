# Store : rendus

Rendus sans écran par `tests/test-ecran.c` (dépôt Flatpak local fabriqué par le test, catalogue et icône d’essai, langue française), à 360 points et à 600 points (suffixe `-600`), refaits par `bash applis/magasin/rendus/refaire.sh`. Le Store est dans la construction commune depuis la vague 2 (`appli.mk`, `INSTALLER := non`).

| Rendu | Ce qu'il montre |
|---|---|
| `magasin-catalogue` | les applis du filtre, ce qui convient au téléphone d'abord |
| `magasin-detail` | une appli : tailles avant l'accord, « faite pour un écran de téléphone », licence, description ; cercle « installer » |
| `magasin-installee` | la même installée : « lancer », « désinstaller » |
| `magasin-progression` | la bande de progression (étape 1 sur 2, 40 %) et « annuler » |
| `magasin-installees` | l'onglet des applis installées |
| `magasin-recherche` | « aut » trouve « Autre » |
| `magasin-retirer` | désinstaller, ou désinstaller données comprises |
| `magasin-indisponible` | le Store sur un système sans Flatpak |

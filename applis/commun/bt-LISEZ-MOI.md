# zbt : le client Bluetooth de ztOS (`bt.c`, `bt.h`)

Écrit par le shell 16 de la 0.6 (2026-12-14). Étude : [etude-06-bluetooth.md](../../docs/etudes/etude-06-bluetooth.md), section 6. Remplace `bluetoothctl` lancé par l'interface et le script `ztos-bt-state`.

## Ce que c'est

Un fichier C sur sd-bus (libsystemd, déjà liée par `ztnotifyd`). Aucune bibliothèque nouvelle, aucun programme lancé, aucune interrogation périodique : tout vient des signaux de bluetoothd. Aucun appel ne démarre bluetoothd (c'est `zbt-b1lte` qui le met en service).

## Brancher sur la boucle de ZrnMetroCore

```c
static void bt_pret(int fd, void *data) { zbt_traiter(data); /* puis réarmer le délai */ }

struct zbt *z = zbt_ouvrir(&rappels, moi, ZBT_AGENT);   /* Paramètres */
struct zbt *z = zbt_ouvrir(&rappels, moi, 0);           /* shell : état seul */
zmc_watch_fd(zbt_fd(z), bt_pret, z);
```

- `zbt_delai_ms()` donne l'échéance suivante (réponse attendue, attente des services) : appeler `zbt_traiter()` au plus tard à ce moment. Sans minuterie, l'attente des services (8 s au plus) ne finit qu'au prochain message de bluetoothd.
- Les rappels ne partent que de `zbt_traiter()`, jamais d'une demande.
- Lien : `-lsystemd`.

## Ce que la page des Paramètres y gagne (lignes 3.1 à 3.3)

| Besoin | Fonction |
|---|---|
| Liste sans plafond, connectés et appairés d'abord | `zbt_liste(z, t, max, filtre)` |
| Appareils sans nom masqués, sauf appairés ou connectés ; leur nombre pour l'interrupteur | filtre `ZBT_L_SANS_NOM`, `zbt_sans_nom()` |
| Appairage aux trois issues distinctes | `zbt_appairer()` ; rappel `issue` avec `ZBT_OP_APPAIRER`, puis `ZBT_OP_CONNECTER` |
| Oublier un appareil, appairé ou non, issue réelle | `zbt_oublier()` ; « oublié » seulement sur `ZBT_OK` |
| Code à comparer ou à saisir | rappel `demande`, réponse par `zbt_repondre()` |
| Type en clair | `a->type`, clé `zbt_type_cle()` |
| Fabricant | `zbt_fabricant(a, nom, taille, &sur)` ; `sur` faux : le nom vient des données annoncées, à dire sur la page |
| Ce que l'appareil sait faire | `a->services` (`ZBT_S_*`) |
| Visible deux minutes (question Q10) | `zbt_visible(z, 120)` |

## Ce que le shell y gagne

`zbt_etat()` : service, adaptateur, allumé, recherche, nombre de connectés, nom et batterie du premier. Le rappel `etat` dit quand relire. `zbt_alimenter()` pour la tuile. `ztos-bt-state` (2 à 4 programmes toutes les 2 s) n'a plus de raison d'être.

Agent : un seul des deux clients doit prendre `ZBT_AGENT_DEFAUT` (répondre aux appairages demandés par les autres appareils). Recommandé : le shell, qui tourne toujours, quand il saura afficher une demande ; d'ici là, les Paramètres avec `ZBT_AGENT`.

## Clés de texte à traduire (six langues, fichiers du shell 5)

Types : `bt_type_inconnu`, `bt_type_telephone`, `bt_type_ordinateur`, `bt_type_tablette`, `bt_type_casque`, `bt_type_ecouteurs`, `bt_type_enceinte`, `bt_type_clavier`, `bt_type_souris`, `bt_type_manette`, `bt_type_montre`, `bt_type_capteur`, `bt_type_television`, `bt_type_voiture`, `bt_type_imprimante`, `bt_type_autre`.

Issues : `bt_issue_ok`, `bt_issue_service` (Bluetooth indisponible), `bt_issue_occupe`, `bt_issue_pas_pret` (Bluetooth éteint), `bt_issue_deja`, `bt_issue_inconnu`, `bt_issue_auth_annulee`, `bt_issue_auth_refusee`, `bt_issue_auth_echec` (code faux), `bt_issue_auth_delai`, `bt_issue_injoignable` (éteint ou trop loin), `bt_issue_profil` (rien à connecter), `bt_issue_non_connecte`, `bt_issue_delai`, `bt_issue_autre`.

## Banc

`scripts/test-applis-bt.sh` (WSL, natif, 3 s) : faux bluetoothd sur un bus privé, 176 vérifications. `bt-test --voir 10` : lecture seule sur le vrai bus (adresses masquées), pour un relevé sur le téléphone.

## Limites connues

- Un seul adaptateur (le premier vu).
- Le son des appels vers un casque (HFP) passe par PipeWire et le son ; zbt ne fait que relier le profil (voir « Appels dans un casque »).
- Jamais essayé contre un vrai bluetoothd : voir les demandes au shell 1 dans `docs/versions/06-s16-pret.md`.

## Appels dans un casque (HFP, lot 6)

- `a->services & ZBT_S_MAINS_LIBRES` : l'appareil sait les appels ; `ZBT_S_HFP` (mains libres, 0x111e) ou `ZBT_S_HSP` (micro-casque, 0x1108) précisent son côté. Un autre téléphone (0x111f, 0x1112) n'a que `ZBT_S_MAINS_LIBRES`.
- `zbt_connecter_appels(z, chemin)` : relie le seul profil des appels (`ConnectProfile`, HFP d'abord, HSP sinon), pour un casque relié en musique seulement. `ZBT_E_PROFIL` tout de suite si l'appareil n'a ni l'un ni l'autre ; `ZBT_E_PROFIL` aussi si le téléphone n'offre pas encore le profil (rôle `hfp_ag` de PipeWire absent : bluetoothd répond `NotAvailable`). Issue dans le rappel, opération `ZBT_OP_APPELS`.
- `zbt_deconnecter_appels(z, chemin)` : l'inverse (`DisconnectProfile`), la musique reste. Opération `ZBT_OP_APPELS_FIN`.
- Le choix « appel dans le casque ou dans le téléphone » pendant un appel n'est pas ici : c'est le son (shell 14) et le démon d'appel (shell 15). Voir `docs/versions/06-s16-hfp.md`.

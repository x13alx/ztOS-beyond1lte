# Le Store de ztOS

Le Store installe des applis Flatpak pour vous seul (installation par utilisateur, dans vos données). Il n'a besoin d'aucun mot de passe et ne touche pas au système.

## Le principe

**Le Store filtre par défaut, il n'enferme pas.** (Décision de x13alx, 2026-12-14.)

- Par défaut, il ne montre que les applis **essayées sur le téléphone par ztOS**. C'est la liste du système, dans l'image, en lecture seule : `/usr/share/ztos/magasin/flathub.filtre`.
- Vous restez libre d'en ajouter d'autres, ou d'ajouter un autre dépôt, **sans attendre une nouvelle version de ztOS**. Ce que vous ajoutez vit dans vos données. Le Store le marque « ajoutée par vous, pas encore essayée par ztOS », pour que vous sachiez ce qui sort du chemin essayé.
- Cette liberté vaut pour le système en général : ztOS choisit des réglages par défaut prudents, mais ne vous interdit pas d'en sortir.
- Une règle ne bouge jamais : **les signatures restent vérifiées**. Un dépôt s'ajoute par son fichier `.flatpakrepo`, qui porte sa clé. Une adresse nue, sans clé, est refusée.

## Depuis le Terminal

| Commande | Ce qu'elle fait |
|---|---|
| `ztstore liste` | Ce qui est permis, et par qui : la liste du système, vos ajouts, vos dépôts, et le filtre donné à Flatpak. |
| `ztstore autoriser ID` | Ajoute une appli de Flathub à votre liste (exemple : `ztstore autoriser org.localsend.localsend_app`). Touchez ensuite « actualiser » dans le Store. |
| `ztstore retirer ID` | La retire de votre liste. Une appli déjà installée le reste : désinstallez-la dans le Store si vous le voulez. |
| `ztstore depot ajouter NOM ADRESSE` | Ajoute un dépôt Flatpak à vous. `ADRESSE` est un fichier `.flatpakrepo`, en `https://…` ou par son chemin complet. Toutes ses applis apparaissent dans le Store, marquées « ajoutée par vous ». |
| `ztstore depot retirer NOM` | Retire ce dépôt. Flatpak refuse tant que des applis installées en viennent : désinstallez-les d'abord. Le dépôt du système (`flathub`) ne se retire pas. |

Où c'est rangé (vos données) :

- `~/.config/ztos/magasin/autorisees` : vos applis, une par ligne ;
- `~/.config/ztos/magasin/depots` : vos dépôts, « NOM ADRESSE » par ligne ;
- `~/.local/share/ztos/magasin/flathub.filtre` : le filtre que le Store recompose et donne à Flatpak (la liste du système, puis vos ajouts). Ne le modifiez pas à la main : il est réécrit.

Un identifiant d'appli s'écrit comme sur Flathub : au moins trois parties séparées par des points, sans espace ni joker (`org.localsend.localsend_app`). Il se trouve dans l'adresse de la page de l'appli sur flathub.org.

## Pour les développeurs

- Modèle sans écran : `zm-catalogue.[ch]` (filtre, catalogue AppStream, recherche), `zm-travaux.[ch]` (libflatpak, un fil de travail), `zm-liste.[ch]` (vos listes, filtre recomposé).
- Écran : `magasin.[ch]`, `ecran.c`. Commandes : `commande.c`.
- Essais :
  - `bash scripts/banc-natif.sh applis magasin check-magasin` (le `Makefile` commun) ;
  - `bash applis/magasin/tests/lance.sh` (le modèle, ASan et UBSan) ;
  - `bash applis/magasin/tests/test-image.sh` (le fragment d'image) ;
  - `bash applis/magasin/rendus/refaire.sh` (les rendus).

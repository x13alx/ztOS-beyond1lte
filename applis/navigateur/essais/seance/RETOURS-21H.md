# Relevé sur le téléphone : retours de x13alx de 21 h (0.6, shell 26)

Pour le shell 1 (le téléphone est à lui). x13alx a essayé le Navigateur sur l'image b (Wi-Fi, google.fr et un portail de connexion) : clavier absent, touchers en retard ou mal adressés, défilement saccadé, mise en page trop espacée, et rien en 4G. Les cinq points sont corrigés dans `applis/navigateur/vueweb-wpe.c` (deuxième forme) et essayés au banc ; ce qui suit ne se voit que sur le téléphone.

Rien à installer à part : il suffit d'une image construite avec la branche `06-s26-navigateur` (le Navigateur y est, `paquets.d/s26-navigateur.txt`). Aucune écriture matérielle, aucune partition.

## Ce qui a changé (pour lire les relevés)

| Point | Avant | Maintenant |
|---|---|---|
| 1. clavier | aucun contexte de saisie : WebKit ne disait jamais qu'un champ avait le focus | contexte de saisie à nous (`ZtSaisie`) : focus, curseur et genre du champ (texte, chiffres, téléphone) → `zmc_keyboard_kind`, `zmc_keyboard(true)`, `zmc_osk_box` (fenêtre soulevée au-dessus du champ) ; le texte revient par `committed`, retour arrière et entrée en touches |
| 2. touchers | la pompe GLib interrogeait le contexte sans le prendre : un réveil pouvait manquer, et un toucher n'était traité qu'au suivant | contexte pris (`g_main_context_acquire`) ; 25 tours rapprochés (4 ms) après chaque entrée |
| 3. défilement | une capture de la page entière à chaque image (WebKit la redessinait pour la capture) | plate-forme WPE à nous : les tampons DMA-BUF de WebKit importés une fois dans le GPU de ZrnMetroCore et dessinés depuis `.overlay`, sans copie ; acquittés dès l'arrivée ; repli en copie si l'import échoue |
| 4. mise en page | échelle de rendu plafonnée à 2, polices de WebKit par défaut | échelle réelle du panneau (`zmc.scale`) ; Noto Sans 16, minimum 9, Noto Serif, Noto Sans Mono 13 |
| 5. 4G | barre qui tourne sans fin | rien en 20 s jusqu'à la réponse du serveur : chargement arrêté, page d'erreur de l'appli, « réessayer » |

## Marche à suivre

1. **Session de x13alx, un terminal** (foot), compte de la session, pas root :
   ```sh
   pkill -x ztnavigateur
   ZT_NAV_MESURES=1 ztnavigateur 2> /tmp/nav-mesures.txt &
   ```
   Les lignes `ztnavigateur : mesure : …` vont dans ce fichier : images par seconde (et voie prise : `GPU` ou `copiées`), toutes les 2 s pendant un mouvement ; délai d'un toucher au champ.
2. **x13alx, en Wi-Fi** :

   | Étape | x13alx fait | Attendu |
   |---|---|---|
   | a | google.fr, touche le champ de recherche | le clavier de lettres s'ouvre aussitôt, le champ reste visible au-dessus |
   | b | tape « ztos », puis entrée | le texte paraît dans le champ ; la recherche part |
   | c | défile la page de résultats, puis le bandeau de confidentialité, vite et lentement | fluide ; dans le fichier : environ 60 images/s, voie `GPU` |
   | d | le portail de connexion : touche « identifiant », tape, puis touche « mot de passe », tape | chaque toucher prend son champ du premier coup ; aucun champ pris en retard au toucher suivant |
   | e | regarde la mise en page du portail | espacement et police comme dans un navigateur de téléphone |
   | f | une page avec un champ de téléphone ou de nombre, s'il en connaît une | le pavé numérique |
   | g | touche hors des champs | le clavier se range |
3. **x13alx, en 4G (Wi-Fi coupé)** : ouvre une adresse.

   | Cas | Attendu |
   |---|---|
   | la 4G charge (shell 15 corrigé) | la page |
   | la 4G ne répond pas | au plus 20 s après, « Cette page n'a pas répondu », l'hôte, et « réessayer » ; plus de barre qui tourne |
   | pas de réseau du tout | « Cette page est injoignable » tout de suite |

4. **Relevés** : copier `/tmp/nav-mesures.txt` vers `releves/06-s26-retours-21h/` (hors dépôt), avec ce que x13alx a vu à chaque étape.

## Ce que chaque résultat décide

| Résultat | Lecture | Suite |
|---|---|---|
| `images/s` près de 60, voie `GPU` | point 3 réglé | rien |
| voie `copiées` seulement | l'import DMA-BUF échoue (format ou modificateur refusé par le pilote) : on est en repli | `journal` de ztmetro et `eglinfo` (étude, 2.13) ; dire au shell 26 le format (`fourcc`) des tampons |
| voie `GPU` mais moins de 40 images/s | WebKit rend lentement (rendu GL du processus web) | relever `top` pendant le défilement : `WPEWebProcess` au-dessus de 100 % ? |
| `champ pris … ms` au-dessus de 150 ms | le toucher attend encore quelque chose | les lignes du fichier, au shell 26 |
| pas de ligne `champ pris` au toucher d'un champ | WebKit ne donne pas le focus au contexte de saisie | idem, avec le site |
| clavier ouvert mais texte absent du champ | `committed` refusé par la page | idem |
| page d'erreur au bout de 20 s en 4G | point 5 réglé ; la cause du réseau reste au shell 15 | rien côté navigateur |

## Déjà vérifié au poste (2026-12-14)

- `scripts/navigateur-wpe-arm64.sh` : la couche contre le vrai WPE WebKit 2.54.4 en arm64 (qemu, rendu logiciel), servie par une boucle refaite comme celle du cœur (descripteurs en lecture et une minuterie, rien d'autre) : **56 sur 56**, dont :
  - quatre champs (texte, mot de passe, `tel`, `number`) : chacun pris du premier toucher, clavier demandé avec le bon genre (lettres, téléphone, chiffres), bas du curseur dans le champ, texte tapé reçu par la page, retour arrière, clavier rendu au toucher hors des champs ;
  - page muette arrêtée au délai réglé (15,1 s pour 15 s), erreur « délai », plus de barre ; adresse injoignable : erreur « réseau » tout de suite ; certificat refusé : erreur « certificat » ;
  - défilement de la page lourde : 14 images/s **sous qemu en rendu logiciel** (aucun tampon DMA-BUF au banc : la voie GPU ne se mesure que sur le téléphone, c'est l'objet de cette marche).
- Banc natif (moteur factice) : `check-navigateur` 178 OK ; pages d'erreur rendues (`rendus/navigateur-erreur-*.png`) ; clavier demandé par un champ de page et rendu, jamais pris à la barre d'adresse.
- Non vérifiable au poste : la voie GPU (import DMA-BUF par le pilote du Mali-G76), le délai réel d'un toucher, google.fr et le portail.

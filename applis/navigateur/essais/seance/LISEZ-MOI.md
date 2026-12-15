# Séance du navigateur sur le téléphone (0.6, shell 26, suite 1, item 3)

Pour le shell 1 (le téléphone est à lui). But : voir ztnavigateur, avec le vrai moteur WPE WebKit, tourner sur le S10, et relever ce qu'il coûte en **mémoire** et en **température**. Elle suit l'essai de faisabilité ([../faisabilite/LISEZ-MOI.md](../faisabilite/LISEZ-MOI.md), demande 1), dont elle reprend le lot et le script : on peut passer les deux dans la même séance.

## Ce que la séance fait, et ne fait pas

- Rien n'est installé ni gardé : le lot (24 paquets de WPE et `ztnavigateur`) est posé dans un tmpfs à lui, `/run/essai-wpe`, et superposé à `/usr` dans un espace de montage privé, comme l'essai de faisabilité. L'appli tourne sous le compte de la session ; ses données (base, cookies, cache) vont dans le tmpfs, jamais dans le domicile.
- Aucune écriture matérielle (règle 11), aucune partition (règles 2 et 12). Les relevés sont des lectures de `/proc` et `/sys`.
- L'appli est dans sa **première forme** : le moteur rend sur l'écran sans tête de WPE et chaque image est copiée (étude, 3.1). Le coût mesuré ici est donc un **plafond** : la forme définitive (plate-forme WPE à nous, tampons remis au GPU sans copie) ne peut que coûter moins. C'est ce que la séance doit chiffrer.
- Le réseau : la page lourde vient d'un serveur local (`127.0.0.1`) ; les cinq onglets de la consigne vont sur des sites du réseau, choisis par x13alx (Wi-Fi).

## Fichiers

| Fichier | Rôle |
|---|---|
| `scripts/navigateur-wpe-appli-arm64.sh` | construit `ztnavigateur` avec la couche WPE, en arm64 (racine du shell 3) : `~/src/s26-essai-wpe/ztnavigateur-wpe` |
| `applis/navigateur/essais/faisabilite/prepare-lot-wpe.sh` | le lot ; il y range `ztnavigateur` s'il est construit |
| `applis/navigateur/essais/faisabilite/essai-wpe.sh` | `pose`, **`seance`**, `defaire` (et l'essai de faisabilité) |
| `applis/navigateur/essais/wpe/serveur-essai.py` | le serveur local de la page lourde (dans le lot) |

## Marche à suivre

1. **Poste, WSL** (4 min environ) :
   ```sh
   bash scripts/navigateur-wpe-arm64.sh            # la couche contre le vrai moteur : 35 OK attendus
   bash scripts/navigateur-wpe-appli-arm64.sh      # ztnavigateur avec WPE
   bash applis/navigateur/essais/faisabilite/prepare-lot-wpe.sh
   ```
   Attendu : « ztnavigateur (WPE) ajouté au lot », `LIAISON : bonne`, l'archive `~/src/s26-essai-wpe/essai-wpe.tar.zst` (60 Mio) et son `.sha256`.
2. **Transfert** vers `/tmp` du téléphone : `essai-wpe.tar.zst`, `essai-wpe.tar.zst.sha256`, `essai-wpe.sh`.
3. **Téléphone**, root, écran allumé et déverrouillé, batterie au-dessus de 50 %, câble débranché (la charge chauffe et fausse la température), téléphone posé à plat, 10 min au repos avant :
   ```sh
   bash /tmp/essai-wpe.sh prerequis
   bash /tmp/essai-wpe.sh pose /tmp/essai-wpe.tar.zst
   bash /tmp/essai-wpe.sh seance 600
   ```
   La séance dure 10 min. Le navigateur s'ouvre sur la page lourde. x13alx suit les consignes affichées :

   | Temps | x13alx fait |
   |---|---|
   | 0 à 1 min | rien : la page lourde, à l'écran, au repos |
   | 1 à 3 min | la faire défiler de haut en bas, plusieurs fois, vite et lentement |
   | 3 à 5 min | ouvrir cinq onglets (menu « … », nouvel onglet) sur des sites du réseau, puis revenir à chacun par la page des onglets |
   | 5 à 7 min | revenir à l'accueil de ztMETRO (le navigateur en arrière-plan), ne rien toucher |
   | 7 à 10 min | éteindre l'écran |

4. **Résultats** : `bilan.txt` donne, pour chaque mesure, la valeur au début et la plus haute ; le détail est dans `/run/essai-wpe-resultat/seance/mesures.csv` (une ligne toutes les 10 s) et `journal.txt` (sortie du navigateur). Copier `/run/essai-wpe-resultat/` vers `releves/06-s26-seance/` (hors dépôt), puis :
   ```sh
   bash /tmp/essai-wpe.sh defaire tout
   ```
   et retirer les trois fichiers de `/tmp`.

## Ce qui est relevé (toutes les 10 s)

| Colonne | Source | Pour quoi |
|---|---|---|
| une par zone thermique | `/sys/class/thermal/thermal_zone*/temp` (°C ; le nom de la zone dans l'en-tête) | la chauffe des cœurs, du GPU, de l'AP |
| `sonde_batterie` | `/run/zsonde/batterie` (shell 1, garde de température), si elle existe | la batterie |
| `mem_dispo_mo` | `MemAvailable` | la mémoire laissée au reste |
| `pss_mo` | somme des `Pss` (`smaps_rollup`) du navigateur et des processus de WPE | la mémoire propre du navigateur |
| `gpu_mo` | somme des lignes `drm-total-*` / `drm-resident-*` de leurs `fdinfo` | la mémoire du GPU (risque principal de l'étude, 2.13) |
| `cpu_s` | `utime + stime` de ces processus | le temps processeur, donc l'énergie |

## Ce que chaque résultat décide

| Résultat | Lecture | Suite |
|---|---|---|
| le navigateur s'ouvre, la page lourde paraît et défile | le moteur et notre couche marchent sur le téléphone | passer `appli.mk` à la couche WPE, `wpewebkit` dans l'image (demande au shell 1, fichier « prêt ») |
| `pss_mo` au plus sous 600 Mo, `gpu_mo` sous 300 Mo | marge large sur 8 Go | garder trois onglets vivants |
| `pss_mo` au-delà de 1 Go, ou `mem_dispo_mo` sous 1 Go | trop lourd | deux onglets vivants ; mesurer la forme sans copie avant tout |
| une zone au-delà de 60 °C pendant le défilement | la copie d'images chauffe | la plate-forme sans copie passe en tête (lot N1) |
| `cpu_s` qui monte encore entre 5 et 10 min (arrière-plan, écran éteint) | quelque chose tourne au repos | à corriger avant l'image (étude, 3.10 : rien ne doit tourner) |
| le navigateur se ferme seul (`NOTE … s'est fermé`) | plantage | `journal.txt` ; à rejouer au banc arm64 |

## Déjà vérifié au poste (2026-12-14)

- `scripts/navigateur-wpe-arm64.sh` : la couche WPE contre le vrai WPE WebKit 2.54.4 en arm64 (qemu) : **35 sur 35** (pages, images, historique, état de session, recherche dans la page, vue privée, lien `tel:` touché donné à Téléphone et lien sans geste refusé, téléchargement complet puis coupé net, certificat refusé, page lourde, vingt onglets dont trois vivants, réglages à chaud).
- `ztnavigateur` avec WPE se construit en arm64 sans avertissement ; le lot passe l'essai de liaison (163 fichiers ELF, `ztnavigateur` compris, aucune bibliothèque introuvable).
- `applis/navigateur/essais/faisabilite/test-essai-wpe.sh` : la séance à vide contre un faux navigateur (consignes, relevés, données dans le tmpfs, tout arrêté à la fin) : 47 sur 47.

# Modem

État : **partiel** (0.5.3.3, 14 décembre 2026). Le modem démarre, lit la carte SIM, prend son code PIN (demandé au déverrouillage) et s'inscrit au réseau 4G. **Données mobiles 4G (IPv4)**, **SMS envoyés et reçus** et **appels entrants et sortants** marchent, avec l'historique des appels et l'IMEI par `*#06#`. **Pas encore de son pendant l'appel** ; pas de VoLTE (les appels passent sans) ; pas d'IPv6.

## Le matériel

Le S10 n'a qu'un modem : le **Shannon S5000AP intégré** au SoC (appelé CP). Il communique avec le processeur principal par mémoire partagée et par une mailbox ; son micrologiciel est dans la partition `radio`. Le S10 5G a le même CP, plus un modem 5G S5100 en PCIe, que le S10 n'a pas.

## La voie retenue

1. **Le module du noyau** : celui du S10 5G (`zrn-modem.ko`, qui reprend le pilote Samsung `modem_v1`, `mcu_ipc`, `shm_ipc` avec la séquence d'allumage du CP), **sans toute la partie S5100** (PCIe, GPIO, SPI). Depuis le noyau 0.5.3, il porte aussi le chemin des paquets de données (pktproc), sans lequel les données mobiles ne passaient pas.
2. **Notre démon `zmodemd`**, à la place de `cbd` et de la RIL de Samsung : il démarre le CP, lui parle en messages IPC de Samsung, tient la SIM, l'inscription, les données (`rmnet0`, adresse, route, DNS de l'opérateur), les SMS et les appels.
3. **Les applis Téléphone et Messages de ztMETRO**, branchées sur `zmodemd`.

## Pistes en cours

- **Son des appels** : la voix passe par le DSP audio (ABOX) ; la séance de réglage est préparée (0.5.3.4), avec le micro.
- **VoLTE** : enregistrement IMS chez l'opérateur, puis appels et SMS par la 4G (0.6).
- **IPv6** sur les données mobiles (0.6).
- **SIM posée ou retirée téléphone allumé** (0.6).

## Points d'attention

- **Identité du téléphone** : EFS et `cpefs` (IMEI, calibration) ne sont **jamais** écrits ; aucun identifiant n'entre dans le dépôt ni dans les journaux. L'IMEI de `*#06#` est lu sur le modem et seulement affiché.
- **Numéros et textes** : jamais écrits dans les journaux.
- **Appels d'urgence** : pas encore de commande dédiée ; un numéro d'urgence part aujourd'hui comme un appel ordinaire.
- Chaque nouvelle écriture vers le modem ou le matériel passe d'abord en simulation.

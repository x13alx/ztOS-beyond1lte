# Son

État : **sortie fonctionnelle** depuis la 0.4 : les deux haut-parleurs jouent ensemble (stéréo). **Défaut connu en 0.5.1** : l'écouteur sonne plus fort que le haut-parleur du bas. **Micro partiel** en 0.5.1 : le pilote est actif dans l'image et le micro a été essayé en séance (+24 dB), mais aucune source n'apparaît dans PipeWire.

## Le matériel

| Pièce | Rôle |
|---|---|
| **ABOX** | DSP audio du SoC : deux cœurs Cortex-A32, micrologiciel Samsung « Calliope », routage interne (RDMA → SPUS → SIFS → UAIF) |
| 2 × **CS35L40** (Cirrus) | amplis : `0x40` haut-parleur du bas, `0x41` écouteur, sur le bus `hsi2c_38` |
| **CS47L93** (Cirrus, famille Madera) | codec : micros, prise jack, sur `spi_2` |
| UAIF1 | lien ABOX → amplis |
| UAIF0 | lien codec → ABOX (micros) |

Le noyau mainline n'a aucun pilote pour l'ABOX, ni les horloges et broches des blocs PERIC concernés.

## La solution

Le pilote **`snd-zrn-abox-b1lte`** (`kernel/beyond1lte/son/`) est un module unique, hors arbre, adapté de celui du S10 5G (`snd-zrn-abox-bx`, omonullos-beyondx). Il :

- démarre le DSP ABOX avec le micrologiciel lu dans la partition `vendor` du téléphone (jamais distribué) ;
- pilote les deux amplis **avec la protection des haut-parleurs de Cirrus** active, et les valeurs de calibration propres au téléphone ;
- impose un **plafond de volume** (`vol_max`) et refuse de jouer si la protection ne tourne pas.

Côté système :

- `zson-b1lte` charge le pilote au démarrage, derrière un garde-fou anti-boucle. Un noyau différent de celui de l'image ne bloque plus rien : le son est simplement absent pour ce démarrage ;
- deux sorties, choisies dans le bandeau de lecture de ztMETRO : **« Haut-parleurs »**, les deux ensemble en stéréo (canal gauche à l'écouteur, droit au haut-parleur du bas, comme la sortie « dual-speaker » d'Android), et **« Écouteur »**, l'écouteur seul.

## Pas encore

- Équilibre des deux haut-parleurs (l'écouteur est aujourd'hui plus fort que celui du bas).
- Micro dans PipeWire (écart de la 0.5.1, à corriger).
- Prise jack.
- Bascule automatique vers l'écouteur à l'approche de l'oreille (capteur de proximité).
- Son des appels (dépend du modem).

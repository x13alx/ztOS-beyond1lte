#!/bin/bash
# tests-rapides : les modes rapides des essais de ztMETRO et de zbatt-pub,
# lancés ensemble (en parallèle), avec un seul bilan. Écrit pour ztOS
# beyond1lte, 2026-11-26 (règle 13 de CLAUDE.md : pendant le travail,
# seulement les modes rapides ; la série complète une fois par lot).
#
#   scripts/tests-rapides.sh
#
# Sans root, sans compilation et sans la racine arm64 :
#   test-ztmetro-patches.sh --no-render  correctifs appliqués, contrôles du texte
#   test-ztlang-fr.sh --no-render        table française, clés par programme
#   test-zbatt-pub.sh --sans-rendu       zbatt-pub en simulation
#   test-dtmf-ztos-sounds.sh             tonalités du pavé fabriquées (0057), gcc
#                                        du PC (ajouté le 2026-12-06, interface-051)
#   test-accents-clavier.sh              lettres accentuées du clavier (0063),
#                                        gcc et libxkbcommon du PC (ajouté le
#                                        2026-12-06, interface-053)
#   test-modem-b1lte.sh                 correctifs du modem, rild-lite contre
#                                        une fausse RIL (gcc du PC, pas de qemu ;
#                                        ajouté le 2026-12-04, branche modem-code)
#   test-ztrecorder-b1lte.sh --rapide    l'Enregistreur (0047) : correctifs,
#                                        texte, tuile, installation (ajouté le
#                                        2026-12-06, branche enregistreur-05)
#   test-son-appel-b1lte.sh              le chemin d appel du pilote du son (call_mode=1, simulation), natif
#   test-micro-b1lte.sh                  la section du codec du pilote du son,
#                                        par le gcc du PC, contre un CS47L93
#                                        émulé (ajouté le 2026-12-06, micro-05)
#   test-correctif-hub.sh                extraction du correctif du hub, hors
#                                        dépôt (2026-12-06, branche capteurs-05)
#   test-hub-b1lte.sh                    pilote du hub : correctif sur B0, dry et
#                                        gnss=0 par défaut, table contre le DT
#   test-flash-b1lte.sh                  pilote du flash (K3) : dry, simulation
#                                        contre un faux S2MPB02
#   test-s2mpb02-alims-b1lte.sh          alimentations de l'ultra grand-angle (0.6) :
#                                        régulateurs du S2MPB02, dry, simulation
#   test-zcam-s5k-b1lte.sh               capteur S5K3P9 (0.6) : dry, DT, générateur
#                                        des tables, objet sur 7.3.7
#   test-zcam-csis-b1lte.sh              récepteur CSIS1 (0.6) : dry, DT, modèles, objet
#   test-seance-cam.sh                   partie « cam » de la séance 052g : faux
#                                        devmem, domaine éteint jamais lu
#   test-camera-k1.sh                    lectures de K1 contre un faux devmem
#                                        (2026-12-06, branche camera-05)
#   test-gph-verrou-b1lte.sh             verrou de gph0 entre le son et le
#                                        pinctrl : texte, valeurs, simulation,
#                                        concurrence (2026-12-07, verrou-gph0-051)
#   test-zrepos-zrtc-b1lte.sh            lanceurs du repos et de la RTC, leurs
#                                        unités, controle_repos et controle_rtc
#                                        (2026-12-07, integration-051)
#   test-cam-avant-b1lte.sh              séquence d'alimentation de la caméra
#                                        avant (K4) contre un faux S2MPB02
#   test-cam-boot-b1lte.sh               option CAM=1 de build-boot : choix,
#                                        DTB par cpp et dtc, fautes, Kconfig
#                                        rejoué sur une copie (rien de compilé)
#   test-camera-seance-b1lte.sh          camera.sh (séance de la suite de K4)
#                                        contre un faux téléphone (camera-051)
#   test-zrecovery-b1lte.sh           zrecovery (recovery de ztOS) en variante
#                                        « image » : textes des six langues,
#                                        scénario, écrans (gcc du PC ; 2026-12-11)
#   test-zbt-b1lte.sh                    zbt-b1lte (Bluetooth) en simulation et
#                                        controle_bt (2026-12-06, bluetooth-05)
#   test-modem-sim-b1lte.sh              module du modem : sources assemblées,
#                                        simulation, overlay (sans compilation ;
#                                        ajouté le 2026-12-06, branche modem-05)
#   test-zmodem-b1lte.sh                 zmodem-b1lte à vide : faux /sys,
#                                        sauvegarde de system (1er Mio), images
#                                        du 2026-11-26, sans EFS (modem-05)
#   test-seance-b1lte.sh                 BOOT d'essai unique (docs/seances/boot-unique-051.md) :
#                                        fichiers de séance, ESSAI051, DT complet
#   test-repos-b1lte.sh                  état de repos C2 : séquences de zrepos-seq.h
#                                        contre les tables de Samsung (gcc du PC),
#                                        option REPOS, repos.sh (2026-12-06,
#                                        branche repos-051)
#   test-modem-seance-b1lte.sh           modem.sh de la séance à vide : faux
#                                        devmem et zmodem-b1lte (modem-05)
#   test-revision-b1lte.sh               revision.sh et carte.sh à vide : faux
#                                        devmem, fausse RIL (modem-052)
#   test-micro-m6-b1lte.sh               micro-m6.sh de la séance 5 à vide :
#                                        doublures de rmmod, zson, PipeWire
#                                        (micro-052)
#   test-micro-codec-b1lte.sh            micro.sh face au codec.on de l'image
#                                        0.5.2 (gardé) et sur la 0.5.1
#   test-interrompu-b1lte.sh             aucun script de séance interrompu ne
#                                        dit CONFORME (Ctrl+C, sortie avant)
#   test-ssh-b1lte.sh                    ssh-on et ssh-off à vide (0.5.2)
#   test-zseance-b1lte.sh                la séance automatique à vide (0.5.1)
#   test-zmodemd-b1lte.sh                zmodemd contre un faux modem : démarrage,
#                                        carte, inscription, signal, reprises, NV,
#                                        aucune identité (2026-12-12, 052-modem)
#   test-appel-sonnerie.sh               sonnerie et vibreur d'un appel entrant par
#                                        ztphone (0120, 2026-12-13, 053-appel)
#   test-appel-imei.sh                   *#06# et état du modem dans Téléphone,
#                                        lus dans l'état de zmodemd (0121)
#   test-parties-052-micro.sh            parties « micro » de la séance groupée
#                                        de la 0.5.2 (micro-gain, micro-veille), à
#                                        vide (2026-12-12, 052-micro-modem-seances)
#   test-parties-052-modem.sh            partie « modem » (T1 à T11, zmodemd)
#                                        contre un faux modem (même branche)
#   test-etat-charge-zbatt.sh            l'état de charge de zbatt quand la jauge
#                                        du noyau dit « Unknown » (0113, E17)
#   test-zbatt-adc-b1lte.sh              lecture de l'ADC de zbatt et verrou
#                                        /run/adc.lock (2026-12-12, 052-reveils)
#   test-console-serie-b1lte.sh          console série éteinte par défaut :
#                                        ztos-console-serie et l'interrupteur
#                                        de 0114 (2026-12-12)
#   test-verdict-052.sh                  contrôles de l'installation de la 0.5.2
#                                        (installation-052.md, 2026-12-12)
#   test-controles-couche-b1lte.sh       les contrôles de layer.sh, CHAQUE FOIS QUE
#                                        layer.sh CHANGE (décision de x13alx du
#                                        2026-12-13 : oublié de la 0.5.2.3 à la
#                                        0.5.3) ; l'empreinte de layer.sh au dernier
#                                        passage réussi est gardée dans
#                                        $OUT/controles-couche.layer.sha256 ;
#                                        inchangé depuis : sauté, et dit
# La sortie complète de chacun va dans releves/tests-rapides/<essai>.log
# (ignoré par Git). Ici : ses lignes KO et AV, sa dernière ligne, son code et sa
# durée, puis le total. Code de sortie : 0 seulement si tous réussissent.
#
# Variables : OUT (défaut releves/tests-rapides du dépôt) ; BX, ROOTFS, TMPDIR
# passent aux essais.
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
OUT=${OUT:-$SRC/releves/tests-rapides}
die() { echo "tests-rapides: $*" >&2; exit 1; }
[ "$(id -u)" != 0 ] || die "à lancer SANS root"
# ztOS 0.6 (lot O0, 2026-12-14) : --lot NOM ne lance que les essais du
# fragment scripts/tests-rapides.d/NOM.liste (le travail d'un shell sur son
# lot) ; sans option, tout : la liste ci-dessous, puis tous les fragments.
LOT=
case $# in
0) ;;
2) [ "$1" = --lot ] && [[ $2 =~ ^[a-z0-9]+(-[a-z0-9]+)*$ ]] || die "usage : scripts/tests-rapides.sh [--lot NOM]"
	LOT=$2
	[ -f "$SRC/scripts/tests-rapides.d/$LOT.liste" ] || die "pas de fragment scripts/tests-rapides.d/$LOT.liste" ;;
*) die "usage : scripts/tests-rapides.sh [--lot NOM]" ;;
esac

# nom|script|option
ESSAIS=(
	"ztmetro-patches|test-ztmetro-patches.sh|--no-render"
	"ztlang-fr|test-ztlang-fr.sh|--no-render"
	"zbatt-pub|test-zbatt-pub.sh|--sans-rendu"
	"dtmf|test-dtmf-ztos-sounds.sh|"
	"accents|test-accents-clavier.sh|"
	"zseance|test-zseance-b1lte.sh|"
	"modem|test-modem-b1lte.sh|"
	"ztrecorder|test-ztrecorder-b1lte.sh|--rapide"
	"micro|test-micro-b1lte.sh|"
	"son-appel|test-son-appel-b1lte.sh|"
	"correctif-hub|test-correctif-hub.sh|"
	"hub|test-hub-b1lte.sh|"
	"flash|test-flash-b1lte.sh|"
	"s2mpb02-alims|test-s2mpb02-alims-b1lte.sh|"
	"zcam-s5k|test-zcam-s5k-b1lte.sh|"
	"seance-cam|test-seance-cam.sh|"
	"zcam-csis|test-zcam-csis-b1lte.sh|"
	"tables-cam|test-tables-cam-b1lte.sh|"
	"rotation|test-rotation-b1lte.sh|"
	"essai-capteurs|test-essai-capteurs-b1lte.sh|"
	"camera-k1|test-camera-k1.sh|"
	"cam-avant|test-cam-avant-b1lte.sh|"
	"cam-boot|test-cam-boot-b1lte.sh|"
	"camera-seance|test-camera-seance-b1lte.sh|"
	"bluetooth|test-zbt-b1lte.sh|"
	"modem-sim|test-modem-sim-b1lte.sh|"
	"zmodem|test-zmodem-b1lte.sh|"
	"repos|test-repos-b1lte.sh|"
	"seance|test-seance-b1lte.sh|"
	"modem-seance|test-modem-seance-b1lte.sh|"
	"revision|test-revision-b1lte.sh|"
	"son-releve|test-son-releve-b1lte.sh|"
	"son-mesure|test-son-mesure-b1lte.sh|"
	"micro-m6|test-micro-m6-b1lte.sh|"
	"micro-codec|test-micro-codec-b1lte.sh|"
	"interrompu|test-interrompu-b1lte.sh|"
	"ssh|test-ssh-b1lte.sh|"
	"zmodemd|test-zmodemd-b1lte.sh|"
	"appel-sonnerie|test-appel-sonnerie.sh|"
	"appel-imei|test-appel-imei.sh|"
	"parties-micro|test-parties-052-micro.sh|"
	"parties-modem|test-parties-052-modem.sh|"
	"etat-charge|test-etat-charge-zbatt.sh|"
	"zbatt-adc|test-zbatt-adc-b1lte.sh|"
	"console-serie|test-console-serie-b1lte.sh|"
	"gph-verrou|test-gph-verrou-b1lte.sh|"
	"repos-rtc|test-zrepos-zrtc-b1lte.sh|"
	"zrecovery|test-zrecovery-b1lte.sh|"
	"pre-root-sysdata|test-pre-root-sysdata-b1lte.sh|"
	"mkrecovery|test-mkrecovery-b1lte.sh|"
	"verdict-052|test-verdict-052.sh|"
	"fragments|test-fragments-b1lte.sh|"
)
# ztOS 0.6 (lot O0) : les fragments des lots, scripts/tests-rapides.d/<lot>.liste,
# mêmes lignes « nom|script|option » (docs/versions/06-shells/fragments.md).
# Refus d'une ligne mal formée, d'un script hors de scripts/ ou d'un nom pris.
[ -z "$LOT" ] || ESSAIS=()
for f in "$SRC"/scripts/tests-rapides.d/${LOT:-*}.liste; do
	[ -e "$f" ] || continue
	while IFS= read -r l || [ -n "$l" ]; do
		l=${l%$'\r'}
		case $l in "" | "#"*) continue ;; esac
		[[ $l =~ ^[a-z0-9]+(-[a-z0-9]+)*\|[A-Za-z0-9._-]+\.sh\|(--[a-z0-9-]+)?$ ]] || die "${f##*/} : ligne refusée : « $l »"
		for e in "${ESSAIS[@]}"; do
			[ "${e%%|*}" != "${l%%|*}" ] || die "${f##*/} : le nom « ${l%%|*} » est déjà pris"
		done
		ESSAIS+=("$l")
	done < "$f"
done
[ "${#ESSAIS[@]}" -gt 0 ] || die "aucun essai dans le fragment $LOT"
mkdir -p "$OUT"
# test-controles-couche-b1lte : chaque fois que layer.sh change (en-tête)
# 0.6 : layer.sh ET ses fragments (couche.d/), et fragments-b1lte.sh
COUCHE_SHA=$(cat "$SRC/devices/samsung-beyond1lte/layer.sh" "$SRC/scripts/fragments-b1lte.sh" "$SRC"/devices/samsung-beyond1lte/couche.d/*.sh 2>/dev/null | sha256sum | cut -d' ' -f1)
COUCHE_REF=$OUT/controles-couche.layer.sha256
if [ -n "$LOT" ]; then
	:	# --lot : les essais du lot seulement
elif [ "$(cat "$COUCHE_REF" 2>/dev/null)" = "$COUCHE_SHA" ]; then
	echo "== controles-couche : layer.sh inchangé depuis son dernier passage réussi ($(cut -c1-16 "$COUCHE_REF")), sauté"
else
	ESSAIS+=("controles-couche|test-controles-couche-b1lte.sh|")
fi
T=$(mktemp -d "${TMPDIR:-/tmp}/zt-rapides.XXXXXX")
trap 'rm -rf --one-file-system "${T:?}"' EXIT

debut=$SECONDS
for e in "${ESSAIS[@]}"; do
	IFS='|' read -r n s o <<<"$e"
	[ -f "$SRC/scripts/$s" ] || die "$s absent"
	# chaque essai écrit son code et sa durée dans $T/<nom>.rc
	(
		d=$SECONDS rc=0
		bash "$SRC/scripts/$s" ${o:+"$o"} > "$OUT/$n.log" 2>&1 || rc=$?
		echo "$rc $((SECONDS - d))" > "$T/$n.rc"
	) &
done
wait

tok=0 tko=0 tav=0 echec=0
for e in "${ESSAIS[@]}"; do
	IFS='|' read -r n s o <<<"$e"
	rc=? duree=?
	[ ! -s "$T/$n.rc" ] || read -r rc duree < "$T/$n.rc"
	echo "== $n ($s $o) : code $rc, $duree s"
	grep -E '^(KO|AV) ' "$OUT/$n.log" | sed 's/^/    /' || true
	der=$(tail -n 1 "$OUT/$n.log" 2>/dev/null || true)
	echo "    $der"
	if [[ $der =~ ^==\ ([0-9]+)\ OK,\ ([0-9]+)\ KO(,\ ([0-9]+)\ AV)? ]]; then
		tok=$((tok + BASH_REMATCH[1])) tko=$((tko + BASH_REMATCH[2])) tav=$((tav + ${BASH_REMATCH[4]:-0}))
	else
		echo "    (pas de bilan : essai interrompu ; voir $OUT/$n.log)"
		echec=1
	fi
	[ "$rc" = 0 ] || echec=1
	# controles-couche réussi : l'empreinte de layer.sh est gardée
	if [ "$n" = controles-couche ] && [ "$rc" = 0 ] && [[ $der =~ ^==\ [0-9]+\ OK,\ 0\ KO ]]; then
		echo "$COUCHE_SHA" > "$COUCHE_REF"
	fi
done
echo "== total : $tok OK, $tko KO, $tav AV en $((SECONDS - debut)) s ; journaux : $OUT"
if [ "$echec" = 0 ] && [ "$tko" = 0 ]; then echo "== TOUT OK"; else echo "== ÉCHEC"; exit 1; fi

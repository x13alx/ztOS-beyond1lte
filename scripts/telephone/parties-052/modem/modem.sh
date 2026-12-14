#!/bin/bash
# modem.sh : partie MODEM de la séance groupée de la 0.5.2 (forme B), par
# notre démon zmodemd TEL QU'IL EST DANS L'IMAGE. Écrit pour ztOS beyond1lte
# par x13alx, avec Claude (Anthropic), 2026-12-12, branche
# 052-micro-modem-seances. Plan : versions/052-modem.md, section 5 (essais T1
# à T11) ; reference/34, section 5, étapes 1 et 2. Marche à suivre :
# docs/seances/parties-052-micro-modem.md.
#
#   sudo bash modem/modem.sh prepare              T2, T1, T3  (1 min)
#   sudo bash modem/modem.sh sim                  T4          (1 min ; puis REDÉMARRAGE)
#   sudo bash modem/modem.sh reel demarrer-modem  T5 à T8     (3 à 5 min)
#   sudo bash modem/modem.sh reprise              T9, zmodemd relancé (3 min au plus)
#   sudo bash modem/modem.sh tiroir               T9, tiroir retiré et remis (5 min au plus)
#   sudo bash modem/modem.sh mesures [MINUTES]    T10, écran éteint (60 min par défaut)
#   sudo bash modem/modem.sh arret                zmodemd arrêté (avant le redémarrage final)
#   sudo bash modem/modem.sh reel demarrer-modem 0xae accord-0xae
#        T11 : SEULEMENT si T5 a échoué au même endroit que la séance 2, après
#        un redémarrage, et avec l'accord exprès de x13alx pour 0xae.
#
# Pièces de l'image (cb3faef, décision de x13alx du 2026-12-12) : le démon
# /usr/local/lib/zmodemd/zmodemd.py, le lanceur /usr/local/sbin/zmodemd-b1lte
# et l'unité zmodemd-b1lte@.service (arrêtée par défaut), le module
# /usr/lib/modules/<uname -r>/extra/zrn-modem-b1lte.ko. La séance ne livre
# aucune copie de ces pièces : elle lance l'unité (systemctl start
# zmodemd-b1lte@sim | @reel), comme le fera le système. Seule exception,
# T11 : le module est chargé ici avec sys_rev=0xae (le lanceur fixe 0xaa),
# puis l'unité @reel le trouve chargé en réel et lance le démon.
#
# Accords de x13alx (2026-12-12) : démarrage du modem par zmodemd (écritures du
# module pendant les ioctl de démarrage, valeurs de la séance 2) ; SIM
# déplacée depuis son téléphone principal pour la séance, puis remise. EFS
# n'est JAMAIS écrit (règle 4) : radio, efs, sec_efs, cpefs doivent être en
# lecture seule (verrou de zufs au démarrage de la forme B), sinon ARRET (rien
# n'est mis en lecture seule ni en écriture ici) ; EFS est monté en lecture
# seule par zmodemd copie-nv seulement ; empreinte comparée avant et après
# (jamais affichée). Aucune partition de démarrage nommée (règle 2) ; aucun
# chemin /dev/block/sdXN en dur (règle 12). Jamais de rmmod.
#
# Ce qui est écrit :
#   prepare : /var/lib/zmodem/nv (copie d'origine de NV depuis EFS, copie de
#             travail), dans les données ;
#   sim     : rien sur le matériel (module en simulation, sim=1) ;
#   reel    : registres du modem PAR LE MODULE (règle 11 ; valeurs de la
#             séance 2) ; copie de travail de NV par le CP ; état dans /run.
# Aucune identité : zmodemd ne demande ni IMSI ni IMEI et ne garde de la
# carte que MCC+MNC ; tout ce qui sort passe en plus par masque.sed.
#
# Retour en arrière : « modem.sh arret » (unité arrêtée, état « arrete »),
# puis REDÉMARRAGE (CP arrêté, module retiré), puis la SIM remise dans le
# téléphone principal. Un ARRET ou une interruption arrête l'unité d'elle-même.
# /var/lib/zmodem est gardé (lieu prévu de la copie de NV, 052-modem.md 2.4).
#
# Variables d'ESSAI en plus de commun-parties.sh : PARTIES_ZMODEMD (la
# commande de zmodemd pour verifie, copie-nv, mesures ; le faux modem dans
# les essais), PARTIES_UNAME_R, PARTIES_DELAI_* (attentes, en pas de
# PARTIES_PAS), PARTIES_POIGNEE_MIN (4).
. "$(dirname "$0")/../commun-parties.sh"
CMD=${1:-}
REV=
case $CMD in
prepare|sim|reprise|tiroir|arret) sortie_vers "modem-$CMD" ;;
mesures) sortie_vers modem-mesures ;;
reel)
	[ "${2:-}" = demarrer-modem ] || { echo "usage : modem.sh reel demarrer-modem [0xae accord-0xae]" >&2; exit 2; }
	case ${3:-}:${4:-} in
	:) sortie_vers modem-reel ;;
	0xae:accord-0xae) REV=0xae; sortie_vers modem-reel-0xae ;;
	*) echo "usage : modem.sh reel demarrer-modem [0xae accord-0xae]" >&2; exit 2 ;;
	esac ;;
*) echo "usage : modem.sh prepare | sim | reel demarrer-modem | reprise | tiroir | mesures [MINUTES] | arret" >&2; exit 2 ;;
esac

J=$R/run/zseance-modem
mkdir -p "$J" && chmod 0700 "$J" || arret "$J impossible à créer"
ETAT=$R/var/lib/zmodem
RUNZ=$R/run/zmodemd
STATUS=$R/run/ztoscorenetworking/status
MODP=$R/sys/module/zrn_modem_b1lte/parameters
KREL=${PARTIES_UNAME_R:-$(uname -r)}
KO=$R/usr/lib/modules/$KREL/extra/zrn-modem-b1lte.ko
DEMON=$R/usr/local/lib/zmodemd/zmodemd.py
read -ra ZMD <<<"${PARTIES_ZMODEMD:-python3 -I $DEMON}"
CHEMINS=(--etat "$ETAT" --run "$RUNZ" --status "$STATUS")
TAILLE_EFS=20971520 TAILLE_NV=1048576
RIVAUX="cbd rild-lite zcell zsms zprops ztoscorenetworkingd secril_config_svc"
D_EN_LIGNE=${PARTIES_DELAI_EN_LIGNE:-60}
D_CARTE=${PARTIES_DELAI_CARTE:-60}
D_INSCRIT=${PARTIES_DELAI_INSCRIT:-150}
D_SIGNAL=${PARTIES_DELAI_SIGNAL:-60}
D_SIM=${PARTIES_DELAI_SIM:-60}
POIGNEE_MIN=${PARTIES_POIGNEE_MIN:-4}
VRAI_MOUNT=$(vrai mount) VRAI_UMOUNT=$(vrai umount)
export VRAI_MOUNT VRAI_UMOUNT

# --- l'unité de l'image ---
MODE=	# sim ou reel : l'unité de ce lancement
unite_active() {	# le mode de l'unité active (sim, reel), ou rien
	local m
	for m in sim reel; do systemctl is-active --quiet "zmodemd-b1lte@$m" 2>/dev/null && { echo "$m"; return; }; done
}
tourne() { [ -n "$(unite_active)" ]; }
DEPUIS=0	# instant du dernier démarrage de l'unité (secondes)
# le journal de l'unité depuis DEPUIS : « EPOCH message », sans nom de machine
zlog_t() {
	local m=${MODE:-$(unite_active)}
	[ -n "$m" ] || return 0
	journalctl -u "zmodemd-b1lte@$m" -b --no-pager -o short-unix 2>/dev/null |
		sed -nE 's/^([0-9]+)(\.[0-9]+)? [^ ]+ [^ ]+: (.*)$/\1 \3/p' | awk -v d="$DEPUIS" '$1 >= d'
}
zlog() { zlog_t | cut -d' ' -f2-; }
dans_log() { zlog | grep -q -- "$1"; }
demarre_unite() {	# demarre_unite sim|reel
	MODE=$1
	DEPUIS=$(date +%s)
	echo "$MODE $DEPUIS" > "$J/unite"
	systemctl start "zmodemd-b1lte@$MODE" || { montre_log 20; arret "systemctl start zmodemd-b1lte@$MODE refusé"; }
	ok "unité zmodemd-b1lte@$MODE démarrée (journal : journalctl -u zmodemd-b1lte@$MODE)"
}
arrete_unite() {
	local m; m=$(unite_active)
	[ -n "$m" ] || return 0
	systemctl stop "zmodemd-b1lte@$m" && ! tourne && { echo "unité zmodemd-b1lte@$m arrêtée"; return 0; }
	echo "unité zmodemd-b1lte@$m : arrêt refusé"
	return 1
}
GARDER=0	# 1 : l'unité reste en marche à la fin (reel conforme, pour T9 et T10)
retour() { [ "$GARDER" = 1 ] && [ "$ARRETS" = 0 ] && [ -z "$SIGNAL" ] && [ "$FINI" = 1 ] && return 0; arrete_unite; return 0; }
RETOUR_ARRIERE=retour
# relancement : l'unité en marche et l'instant de son démarrage (pour le journal)
if [ -r "$J/unite" ]; then read -r m d < "$J/unite"; [ "$(unite_active)" = "$m" ] && MODE=$m DEPUIS=$d; fi

statut() { sed -n "s/^$1=//p" "$STATUS" 2>/dev/null | head -n 1; }
inscrit() { case $(statut registered) in home|roaming) return 0 ;; esac; return 1; }
en_ligne() { [ "$(statut modem)" = "en ligne" ]; }
mesures_lues() {	# force l'écriture (SIGUSR1 au démon), puis lit <run>/mesures
	local m; m=$(unite_active)
	[ -n "$m" ] && systemctl kill --signal=USR1 "zmodemd-b1lte@$m" 2>/dev/null
	sleep "$PAS"
	cat "$RUNZ/mesures" 2>/dev/null
}
mesure() { sed -n "s/^$2=//p" <<<"$1" | head -n 1; }
montre_log() {	# montre_log N : les N dernières lignes du journal de l'unité
	dit "-- journal de zmodemd-b1lte@${MODE:-?} ($1 dernières lignes)"
	zlog | tail -n "$1" | sed 's/^/   /'
}

# --- partitions (règle 12 : par PARTNAME, une seule, taille vérifiée) ---
partition() {	# partition NOM TAILLE -> le bloc (sdaN), ou rien
	local b n=0 x=
	for b in "$R"/sys/class/block/*; do
		grep -qx "PARTNAME=$1" "$b/uevent" 2>/dev/null || continue
		n=$((n + 1)); x=${b##*/}
	done
	[ "$n" = 1 ] || { echo "partition $1 : $n trouvée(s)" >&2; return 1; }
	[ "$(( $(un "$R/sys/class/block/$x/size") * 512 ))" = "$2" ] || { echo "partition $1 ($x) : taille inattendue" >&2; return 1; }
	echo "$x"
}
verrous() {	# les quatre partitions du modem en lecture seule (zufs) ; rien n'est changé ici
	local l nom taille b
	for l in "radio 52428800" "efs 20971520" "sec_efs 20971520" "cpefs 6291456"; do
		read -r nom taille <<<"$l"
		b=$(partition "$nom" "$taille") || arret "$nom introuvable par son nom ou de mauvaise taille"
		[ "$(un "$R/sys/class/block/$b/ro")" = 1 ] || arret "$nom ($b) n'est pas en lecture seule : le verrou de zufs manque ; rien n'est fait"
		eval "BLOC_$nom=$b"
	done
	ok "radio, efs, sec_efs, cpefs : trouvées par leur nom, tailles justes, en lecture seule"
}
rivaux() {
	local n x=
	for n in $RIVAUX; do pgrep -x "$n" > /dev/null 2>&1 && x="$x $n"; done
	[ -z "$x" ] || arret "le modem est déjà tenu par :$x"
	tourne && arret "zmodemd-b1lte@$(unite_active) est déjà en marche : « modem.sh arret » d'abord"
	ok "aucun autre programme sur le modem, unité arrêtée"
}
module_absent() { [ ! -e "$R/sys/module/zrn_modem_b1lte" ]; }
module_image() {	# le module de l'image, construit pour ce noyau
	[ -r "$KO" ] || arret "module de l'image absent ($KO) : BOOT sans MODEM=1 ?"
	local v; v=$(modinfo -F vermagic "$KO" 2>/dev/null | cut -d' ' -f1)
	[ "$v" = "$KREL" ] || arret "module de l'image construit pour « $v », noyau « $KREL »"
	ok "module de l'image : vermagic $v, $(sha256sum "$KO" | cut -c1-16)"
}
pieces_image() {
	[ -r "$DEMON" ] || [ -n "${PARTIES_ZMODEMD:-}" ] || arret "zmodemd absent de l'image ($DEMON)"
	vrai zmodemd-b1lte > /dev/null || arret "lanceur zmodemd-b1lte absent de l'image"
	dit "zmodemd de l'image : $(cd "${DEMON%/*}" 2>/dev/null && sha256sum zmodemd.py zmodem_ipc.py zmodem_boot.py zmodem_nv.py zmodem_sms.py 2>/dev/null | awk '{ printf "%s %s ; ", substr($1, 1, 12), $2 }')"
	dit "état du lanceur :"
	zmodemd-b1lte etat 2>&1 | sed 's/^/   /'
}
nv_prete() { "${ZMD[@]}" verifie "${CHEMINS[@]}" 2>&1 | grep -q "copie de travail controlee ($TAILLE_NV octets)"; }

dit "modem.sh $*"
contexte

# ============================ prepare : T2, T1, T3 ============================
if [ "$CMD" = prepare ]; then
	rivaux
	pieces_image
	# T2 : /var/lib/zmodem sans copie (USERDATA recréé le 2026-12-12) ; un
	# relancement trouve la copie d'une préparation précédente : admise ;
	# rfs/ (fichiers du CP) et la marque du lanceur ne comptent pas
	DEJA=0
	l=$(cd "$ETAT" 2>/dev/null && find . -mindepth 1 -type f -printf '%P %s\n' | sort)
	connu=$(grep -vE '^rfs/' <<<"$l" | sed -E 's/^(nv\/[a-z_]+\.bin\.md5) [0-9]+$/\1/')
	orig=$(printf '%s\n' "nv/origine.bin $TAILLE_NV" nv/origine.bin.md5 | sort)
	tout=$(printf '%s\n' "nv/nv_data.bin $TAILLE_NV" nv/nv_data.bin.md5 "nv/origine.bin $TAILLE_NV" nv/origine.bin.md5 | sort)
	if [ -z "$l" ]; then
		ok "T2 : $ETAT absent ou vide (aucun fichier)"
	elif [ "$connu" = "$tout" ] || [ "$connu" = "$orig" ]; then
		DEJA=1
		ok "T2 : $ETAT contient déjà la copie de NV d'une préparation précédente (relancement)"
	else
		dit "T2 : $ETAT n'est pas vide (nom, taille) :"
		sed 's/^/   /' <<<"$l"
		arret "T2 : contenu inattendu dans $ETAT ; rien n'est effacé, x13alx décide"
	fi
	verrous
	# T1 : TOC, sans copie de NV (dossier vide dans /run : rien dans /var)
	V=$J/t1-vide; rm -rf "${V:?}"; mkdir -p "$V"
	t1=$("${ZMD[@]}" verifie --etat "$V" --run "$J/t1-run" --status "$J/t1-status" 2>&1)
	sed 's/^/   /' <<<"$t1"
	grep -q "radio : TOC lue, NV de $TAILLE_NV octets" <<<"$t1" || arret "T1 : TOC de radio pas lue, ou NV pas de $TAILLE_NV octets"
	grep -q "pas de copie d origine de NV" <<<"$t1" && ok "T1 : TOC lue sur radio, NV de $TAILLE_NV octets, « pas de copie d'origine » (attendu)" ||
		arret "T1 : « pas de copie d'origine » attendu dans le dossier vide"
	# T3 : copie d'origine depuis EFS (verrouillé), empreinte avant et après
	if [ "$DEJA" = 1 ]; then
		dit "T3 : copie d'origine déjà faite ; seulement vérifiée"
	else
		export PARTIES_EFS=$R/dev/$BLOC_efs
		e0=$(sha256sum < "$PARTIES_EFS" | cut -c1-64)
		t3=$("${ZMD[@]}" copie-nv "${CHEMINS[@]}" 2>&1)
		sed 's/^/   /' <<<"$t3"
		e1=$(sha256sum < "$PARTIES_EFS" | cut -c1-64)
		[ -n "$e0" ] && [ "$e0" = "$e1" ] && ok "EFS identique avant et après (empreinte comparée, pas affichée)" || arret "EFS : empreinte changée ou illisible"
		grep -q "copie d origine faite depuis EFS ($TAILLE_NV octets), relue" <<<"$t3" || arret "T3 : copie d'origine pas faite"
		ok "T3 : copie d'origine de NV faite depuis EFS ($TAILLE_NV octets), relue"
	fi
	grep -q " $RUNZ/efs \| /run/zmodemd/efs " "$R/proc/self/mounts" 2>/dev/null && arret "EFS encore monté"
	ok "EFS pas monté"
	[ "$(un "$R/sys/class/block/$BLOC_efs/ro")" = 1 ] && ok "efs toujours en lecture seule" || arret "efs n'est plus en lecture seule"
	v=$("${ZMD[@]}" verifie "${CHEMINS[@]}" 2>&1)
	sed 's/^/   /' <<<"$v"
	grep -q "copie de travail controlee ($TAILLE_NV octets)" <<<"$v" || arret "zmodemd verifie ne passe pas"
	ok "zmodemd verifie : copie de travail contrôlée"
	ls -ln "$ETAT/nv" | awk 'NR > 1 { print "   " $1, $5, $9 }'
	resume "T2 $( [ "$DEJA" = 1 ] && echo 'déjà préparé' || echo vide) ; T1 TOC lue, NV $TAILLE_NV octets ; T3 copie d'origine $( [ "$DEJA" = 1 ] && echo 'déjà faite' || echo 'faite'), EFS inchangé, verifie OK"
	FINI=1
	exit 0
fi

# ================================ arret ================================
if [ "$CMD" = arret ]; then
	if tourne; then r=$(arrete_unite) && ok "$r" || arret "$r"; else dit "aucune unité zmodemd-b1lte en marche"; fi
	if [ "$(statut modem)" = arrete ] || [ ! -e "$STATUS" ]; then ok "état publié : modem=$(statut modem)"
	else ecart "état publié : modem=$(statut modem), « arrete » attendu"; fi
	montre_log 15
	dit "Suite : REDÉMARRER le téléphone (CP arrêté, module retiré), puis remettre la SIM dans le téléphone principal."
	resume "zmodemd arrêté ; redémarrage, puis SIM remise"
	FINI=1
	exit 0
fi

# ================================ sim : T4 ================================
if [ "$CMD" = sim ]; then
	rivaux
	module_absent || arret "module du modem déjà chargé (sim=$(un "$MODP/sim")) : redémarre d'abord (jamais de rmmod)"
	pieces_image
	module_image
	verrous
	nv_prete || arret "copie de NV pas prête : « modem.sh prepare » d'abord"
	ok "copie de NV prête"
	demarre_unite sim
	# deux échecs de la poignée de main, puis arrêt (sans attendre la panne,
	# six échecs, 6 min : prouvée à vide par test-zmodemd)
	deux_echecs() { [ "$(zlog | grep -c 'demarrage en echec')" -ge 2 ]; }
	attend "$D_SIM" deux_echecs || { montre_log 30; arret "T4 : pas deux échecs de démarrage en $D_SIM s"; }
	montre_log 30
	[ "$(un "$MODP/sim")" = Y ] && ok "T4 : module chargé en simulation (sim=Y)" || arret "T4 : module pas en simulation (sim=$(un "$MODP/sim"))"
	t_m=$(zlog_t | grep -m1 'demarrage : marche' | cut -d' ' -f1)
	t_e=$(zlog_t | grep -m1 'demarrage en echec' | cut -d' ' -f1)
	zlog | grep -m1 'demarrage en echec' | grep -q 'poignee de main : pas de reponse' &&
		ok "T4 : échec à la poignée de main (le CP simulé ne répond pas)" || ecart "T4 : premier échec ailleurs qu'à la poignée de main"
	if [ -n "$t_m" ] && [ -n "$t_e" ] && [ "$((t_e - t_m))" -ge "$POIGNEE_MIN" ]; then ok "T4 : la poignée de main attend $((t_e - t_m)) s (poll ne rend pas la main tout de suite)"
	else ecart "T4 : échec $((${t_e:-0} - ${t_m:-0})) s après « marche » ($POIGNEE_MIN s au moins attendues) : poll rend la main tout de suite ?"; fi
	dans_log 'nouveau demarrage du modem dans' && ok "T4 : reprises planifiées" || ecart "T4 : aucune reprise planifiée"
	n=$(noyau "$DEPUIS" | grep -c 'zrn-modem: sim #')
	[ "$n" -ge 1 ] && ok "T4 : $n écritures simulées au journal du noyau (rien écrit sur le matériel)" || ecart "T4 : aucune écriture simulée au journal du noyau"
	[ "$(noyau "$DEPUIS" | grep -c 'zrn-modem: hw: ')" = 0 ] && ok "T4 : aucune écriture réelle (« hw: »)" || arret "T4 : écriture RÉELLE au journal du noyau en simulation"
	m=$(mesures_lues)
	r=$(arrete_unite) && ok "$r" || ecart "$r"
	resume "T4 échecs $(zlog | grep -c 'demarrage en echec'), poignée $((${t_e:-0} - ${t_m:-0})) s, $n écritures simulées, 0 réelle ; démarrages $(mesure "$m" demarrages_modem) ; REDÉMARRER avant « reel »"
	dit "Suite : REDÉMARRER le téléphone (le module en simulation ne s'enlève pas), SIM dans le tiroir, puis « modem.sh reel demarrer-modem »."
	FINI=1
	exit 0
fi

# ============================ reel : T5 à T8 (T11) ============================
if [ "$CMD" = reel ]; then
	rivaux
	module_absent || arret "module du modem déjà chargé : redémarre d'abord (après « sim », toujours)"
	pieces_image
	module_image
	verrous
	nv_prete || arret "copie de NV pas prête : « modem.sh prepare » d'abord"
	ok "copie de NV prête"
	dit "La SIM déplacée doit être dans le tiroir (accord de x13alx) ; le CP la lit à son démarrage."
	T_MOD=$(date +%s)
	if [ "$REV" = 0xae ]; then
		# T11 : le lanceur fixe 0xaa ; le module est chargé ici avec 0xae, puis
		# l'unité @reel le trouve chargé en réel (sim=N) et lance le démon
		"$(vrai insmod)" "$KO" sim=0 sys_rev=0xae || arret "insmod (sys_rev=0xae) refusé"
		[ "$(un "$MODP/sim")" = N ] && [ "$(un "$MODP/sys_rev")" = 174 ] || arret "module relu sim=$(un "$MODP/sim") sys_rev=$(un "$MODP/sys_rev"), sim=N sys_rev=174 attendus"
		ok "T11 : module chargé en réel avec sys_rev=0xae (accord exprès de x13alx)"
	fi
	GARDER=1
	demarre_unite reel
	# Type=simple : systemctl rend la main avant que le lanceur ait chargé le module
	module_vu() { [ -n "$(un "$MODP/sim")" ]; }
	attend 30 module_vu || { montre_log 20; arret "module pas chargé par l'unité en 30 s"; }
	[ "$(un "$MODP/sim")" = N ] && ok "module en réel (sim=N, sys_rev=$(un "$MODP/sys_rev"))" || arret "module pas en réel (sim=$(un "$MODP/sim"))"
	# T5 : démarrage du CP
	if ! attend "$D_EN_LIGNE" en_ligne; then
		montre_log 40
		dit "-- noyau (zrn-modem, mif:), 40 dernières lignes"
		noyau "$T_MOD" | grep -E 'zrn-modem|mif: ' | tail -n 40 | sed 's/^/   /'
		dans_log 'poignee de main' && [ -z "$REV" ] && dit "Si l'échec est au même endroit que la séance 2 sans cbd : T11 (0xae) possible, accord exprès de x13alx, après un redémarrage."
		arret "T5 : modem pas en ligne en $D_EN_LIGNE s"
	fi
	pm=$(zlog | sed -n 's/.*demarrage : poignee de main \(0x[0-9a-f]*\) -> \(0x[0-9a-f]*\).*/\1->\2/p' | tr '\n' ' ' | sed 's/ $//')
	ok "T5 : modem en ligne ; poignée de main $pm"
	case $pm in *"0x900d->0xa00d"*"0x9f00->0xaf00"*) ok "T5 : réponses 0xa00d et 0xaf00" ;; *) ecart "T5 : poignée de main « $pm », 0xa00d puis 0xaf00 attendus" ;; esac
	sleep "$PAS"
	m=$(mesures_lues)
	[ "$(mesure "$m" demandes_fichiers)" -ge 1 ] 2>/dev/null && ok "T5 : demandes de fichiers servies : $(mesure "$m" demandes_fichiers) (NV lue par le CP)" ||
		ecart "T5 : aucune demande de fichier servie"
	dit "T5 : $(noyau "$T_MOD" | grep -c 'zrn-modem: hw: ') écritures matérielles rares au journal du noyau (« hw: », par le module)"
	# T6 : ouverture et carte
	carte_lue() { dans_log 'carte : '; }
	attend "$D_CARTE" carte_lue || { montre_log 40; arret "T6 : aucun état de la carte en $D_CARTE s"; }
	reseau_carte() { dans_log 'carte : reseau'; }
	attend 20 reseau_carte || true
	sim=$(statut sim)
	ok "T6 : carte « $sim » ($(zlog | grep -m1 'carte : ' | sed 's/^zmodemd: //'))"
	[ "$sim" = ready ] || { montre_log 30; arret "T6 : carte « $sim » ; aucun code n'est envoyé dans ce lot"; }
	plmn=$(zlog | sed -n 's/.*carte : reseau \([0-9]\{5,6\}\)$/\1/p' | tail -n 1)
	if [ -n "$plmn" ]; then ok "T6 : MCC+MNC de la carte $plmn ; lectures 05:05 appariées par aseq (réponse reçue par la bonne demande)"
	else ecart "T6 : MCC+MNC pas lu (lectures 05:05 sans réponse appariée ?)"; fi
	v=$(zlog | sed -n 's/.*version du modem : //p' | tail -n 1)
	[ -n "$v" ] && dit "T6 : version du modem : $v"
	# T7 : inscription (le CP seul, puis les APN d'attache toutes les 30 s)
	attend "$D_INSCRIT" inscrit || true
	zlog | grep -E 'inscription |apn d attache|reseau servant' | sed 's/^zmodemd: /   /'
	act=$(zlog | sed -n 's/.*inscription donnees : \(home\|roaming\) \(.*\)$/\2/p' | tail -n 1)
	apn=$(zlog | sed -n 's/.*apn d attache \([^ :]*\) : .*/\1/p' | tail -n 1)
	if inscrit; then
		ok "T7 : inscrit ($(statut registered), $(statut tech)) ; données : ${act:-?} ; apn d'attache : ${apn:-aucun (le CP seul)}"
		[ "$(statut tech)" = 4G ] || ecart "T7 : tech « $(statut tech) », 4G attendue (noter l'act : ${act:-?})"
	else
		cause=$(zlog | grep -E 'inscription .*cause' | tail -n 2 | sed 's/^zmodemd: //' | tr '\n' ';')
		ecart "T7 : pas inscrit en $D_INSCRIT s ($(statut registered)) ; ${cause:-aucune cause relevée}"
	fi
	# T8 : signal
	dbm=
	if inscrit; then
		barres() { [ "$(statut bars)" -ge 1 ] 2>/dev/null; }
		attend "$D_SIGNAL" barres || true
		h=$(zlog | sed -n 's/.*DISP 07:06 [A-Z0-9]* \([0-9a-f]*\)$/\1/p' | tail -n 1)
		if [ ${#h} -ge 10 ]; then
			rssi=$((16#${h:0:2})) rsrp=$((16#${h:8:2}))
			[ "$rsrp" -ge 44 ] && [ "$rsrp" -le 140 ] && dbm="RSRP -$rsrp dBm"
			[ "$rssi" -gt 0 ] && [ "$rssi" -lt 255 ] && dbm="${dbm:+$dbm, }RSSI -$rssi dBm"
		fi
		[ "$(statut bars)" -ge 1 ] 2>/dev/null && ok "T8 : $(statut bars) barre(s) publiée(s) ; ${dbm:-dBm pas relevés}" || ecart "T8 : 0 barre en $D_SIGNAL s ; ${dbm:-dBm pas relevés}"
		dit ">>> x13alx : note les barres affichées par ztMETRO (en haut de l'écran) et compare : $(statut bars) publiée(s). <<<"
	fi
	m=$(mesures_lues)
	dit "-- mesures de zmodemd"
	sed 's/^/   /' <<<"$m"
	tech=$(statut tech); [ "$act" = "$tech" ] && act=
	resume "T5 en ligne ($pm) ; T6 carte $sim, réseau ${plmn:-?} ; T7 $(statut registered)${tech:+ $tech}${act:+ (données $act)}, apn ${apn:-aucun} ; T8 $(statut bars) barre(s)${dbm:+ ($dbm)} ; zmodemd laissé en marche"
	dit "zmodemd reste en marche pour T9 et T10. Fin de la partie modem : « modem.sh arret », puis redémarrage."
	FINI=1
	exit 0
fi

# ============================ reprise, tiroir : T9 ============================
if [ "$CMD" = reprise ] || [ "$CMD" = tiroir ]; then
	[ "$(unite_active)" = reel ] || arret "zmodemd-b1lte@reel n'est pas en marche : « reel » d'abord"
	MODE=reel
	inscrit || arret "pas inscrit au départ ($(statut registered)) : T9 n'a pas de sens"
	GARDER=1
	if [ "$CMD" = reprise ]; then
		r=$(arrete_unite) && ok "$r" || arret "$r"
		[ "$(statut modem)" = arrete ] && ok "état publié : modem=arrete" || ecart "état publié : modem=$(statut modem) après l'arrêt"
		demarre_unite reel
	else
		DEPUIS=$(date +%s)
		dit ""
		dit ">>> RETIRE le tiroir de la carte, attends 5 s, puis REMETS-le (la même carte). <<<"
		vu() { dans_log 'tiroir de la carte : nouveau demarrage\|carte retiree apres avoir ete prete'; }
		attend 180 vu || arret "T9 : ni tiroir ni carte retirée vus en 180 s"
		ok "T9 : $(zlog | grep -E 'tiroir de la carte|carte retiree' | tail -n 1 | sed 's/^zmodemd: //')"
	fi
	redemarre() { dans_log 'modem en ligne'; }
	attend "$D_EN_LIGNE" redemarre || { montre_log 30; arret "T9 : modem pas de nouveau en ligne"; }
	ok "T9 : CP redémarré, de nouveau en ligne"
	sleep "$PAS"
	attend "$D_INSCRIT" inscrit || { montre_log 30; ecart "T9 : pas de nouveau inscrit en $D_INSCRIT s ($(statut registered))"; }
	inscrit && ok "T9 : de nouveau inscrit ($(statut registered), $(statut tech), $(statut bars) barre(s))"
	resume "T9 $CMD : CP redémarré, $(statut registered) $(statut tech)"
	FINI=1
	exit 0
fi

# ================================ mesures : T10 ================================
MIN=${2:-60}
case $MIN in ''|*[!0-9]*) arret "durée en minutes attendue" ;; esac
[ "$(unite_active)" = reel ] || arret "zmodemd-b1lte@reel n'est pas en marche : « reel » d'abord"
MODE=reel
GARDER=1
m0=$(mesures_lues)
dit "-- mesures au départ"; sed 's/^/   /' <<<"$m0"
dit ""
dit ">>> ÉTEINS L'ÉCRAN (appui court), puis ne touche plus au téléphone pendant $MIN min (câble débranché si possible). <<<"
ecran_eteint() { [ "$(ecran)" = 0 ]; }
attend 300 ecran_eteint || arret "écran pas vu éteint en 300 s"
dit "écran éteint à $(date '+%T') ; fin vers $(date -d "+$MIN min" '+%H:%M')"
trap '' HUP
allume=0 t=0
while [ "$t" -lt $((MIN * 60)) ]; do
	sleep 1; t=$((t + 1))
	[ "$(ecran)" = 0 ] || allume=$((allume + 1))
done
m1=$(mesures_lues)
dit "-- mesures à la fin"; sed 's/^/   /' <<<"$m1"
duree=$(( $(mesure "$m1" duree_s) - $(mesure "$m0" duree_s) ))
[ "$duree" -gt 0 ] || duree=1
ecartm() { echo $(( $(mesure "$m1" "$1") - $(mesure "$m0" "$1") )); }
for k in reveils reveils_modem reveils_fichiers reveils_minuterie messages_recus ecritures_nv processeur_ms demarrages_modem; do
	dit "$(printf '%-20s %8s -> %8s : +%s, soit %s par heure' "$k" "$(mesure "$m0" $k)" "$(mesure "$m1" $k)" "$(ecartm $k)" "$(( $(ecartm $k) * 3600 / duree ))")"
done
dit "mémoire : $(mesure "$m1" memoire_kio) Kio (max $(mesure "$m1" memoire_max_kio) Kio)"
[ "$allume" = 0 ] && ok "écran resté éteint" || ecart "écran vu allumé $allume fois sur $t s"
inscrit && ok "toujours inscrit ($(statut registered), $(statut tech))" || ecart "plus inscrit à la fin ($(statut registered))"
[ "$(ecartm demarrages_modem)" = 0 ] && ok "aucun redémarrage du CP" || ecart "CP redémarré pendant la mesure"
resume "T10 $MIN min : réveils +$(ecartm reveils) (modem +$(ecartm reveils_modem), minuterie +$(ecartm reveils_minuterie)), processeur +$(ecartm processeur_ms) ms, mémoire $(mesure "$m1" memoire_kio) Kio, écritures NV +$(ecartm ecritures_nv)"
FINI=1
exit 0

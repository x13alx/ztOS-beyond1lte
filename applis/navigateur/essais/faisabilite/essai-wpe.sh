#!/bin/bash
# essai-wpe.sh : essai de faisabilité de WPE WebKit sur le téléphone
# (ztOS 0.6, shell 26, Navigateur, lot 1). Passé par le shell 1.
#
# Question posée : le moteur du paquet wpewebkit démarre-t-il sous notre
# noyau, notre GPU et notre shell (isolation des processus web, rendu,
# fenêtre Wayland, tactile) ? Rien du navigateur n'est écrit avant la réponse.
#
# Essai réversible : rien n'est installé, rien n'est écrit dans le système,
# dans le domicile ni dans une partition. Le lot (prepare-lot-wpe.sh) est posé
# dans un tmpfs à lui, /run/essai-wpe ; son /usr est superposé à celui du
# système (overlayfs, lecture seule) dans un espace de montage PRIVÉ, que
# seuls les processus de l'essai voient et qui disparaît avec eux. Le reste
# du système ne voit rien changer. Aucune écriture matérielle (règle 11).
#
#   essai-wpe.sh prerequis               relevés seulement, rien posé
#   essai-wpe.sh pose LOT.tar.zst        monte le tmpfs, y extrait le lot
#   essai-wpe.sh liens                   bibliothèques trouvées, version
#   essai-wpe.sh sans-tete [SECONDES]    moteur sans fenêtre (défaut 30 s)
#   essai-wpe.sh ecran [SECONDES]        fenêtre dans ztMETRO (défaut 60 s)
#   essai-wpe.sh seance [SECONDES]       ztnavigateur (construit avec WPE, dans
#                                        le lot) ; températures, mémoire, GPU,
#                                        processeur relevés toutes les 10 s
#                                        (défaut 600 s ; seance/LISEZ-MOI.md)
#   essai-wpe.sh defaire [tout]          arrête, démonte ; « tout » efface
#                                        aussi les résultats
#   essai-wpe.sh tout LOT.tar.zst        tout dans l'ordre, puis defaire
#
# À lancer en root (sudo, ou root sur la console série). Les programmes de
# l'essai tournent sous le compte de la session graphique, jamais en root.
# Résultats : /run/essai-wpe-resultat/ (tmpfs, perdu au redémarrage) ;
# bilan.txt en donne le résumé, une ligne par point : BON, MANQUE ou NOTE.
#
# Variables : ZT_UTILISATEUR (compte de la session, si la détection échoue),
# ZT_TLS=ADRESSE (facultatif : la page fait une requête HTTPS vers cette
# adresse pour éprouver TLS ; sans elle, aucun trafic ne sort du téléphone),
# ZT_OPTIONS (options de plus pour MiniBrowser, par exemple --fullscreen).
set -u

D="${ZT_ESSAI_D:-/run/essai-wpe}"
RES="${ZT_ESSAI_RES:-/run/essai-wpe-resultat}"
PORT="${ZT_ESSAI_PORT:-8726}"
# USR : le dossier superposé. Toujours /usr sur le téléphone ; les essais à vide
# du poste en donnent un autre (WSL verrouille des montages sous son /usr).
USR="${ZT_ESSAI_USR:-/usr}"
MB="$USR/lib/wpe-webkit-2.0/MiniBrowser"
MB_LOT=racine/usr/lib/wpe-webkit-2.0/MiniBrowser
TAILLE_TMPFS=420m
MEM_MIN_KO=1048576

die() { echo "essai-wpe : $*" >&2; exit 1; }
note() { echo "$1" | tee -a "$RES/bilan.txt"; }
bon() { note "BON    $*"; }
manque() { note "MANQUE $*"; ECHECS=$((ECHECS + 1)); }
info() { note "NOTE   $*"; }
ECHECS=0
MOI="$(readlink -f "$0")"

[ "$(id -u)" = 0 ] || die "à lancer en root (sudo)"
mkdir -p "$RES" || die "impossible de créer $RES"

# --- le compte et la session graphique ---
SNOM="" SUID_="" SGID_="" SHOME="" SWAY="" RT=""
session() {
	local s
	if [ -n "${ZT_UTILISATEUR:-}" ]; then
		SNOM="$ZT_UTILISATEUR"
	else
		for s in /run/user/*/wayland-*; do
			case "$s" in *.lock) continue ;; esac
			[ -S "$s" ] || continue
			SNOM="$(stat -c %U "$s")"; SWAY="$(basename "$s")"
			break
		done
	fi
	[ -n "$SNOM" ] || return 1
	SUID_="$(id -u "$SNOM")" || return 1
	SGID_="$(id -g "$SNOM")"
	SHOME="$(getent passwd "$SNOM" | cut -d: -f6)"
	RT="${ZT_ESSAI_RUNTIME:-/run/user/$SUID_}"
	if [ -z "$SWAY" ]; then
		for s in "$RT"/wayland-*; do
			case "$s" in *.lock) continue ;; esac
			[ -S "$s" ] && { SWAY="$(basename "$s")"; break; }
		done
	fi
	return 0
}

# une commande sous le compte de la session, avec un environnement propre ;
# données, cache et réglages vont dans le tmpfs, jamais dans le domicile
compte() {
	local chute=()
	[ "$SUID_" = 0 ] || chute=(setpriv --reuid "$SUID_" --regid "$SGID_" --init-groups --)
	"${chute[@]}" env -i \
		HOME="$SHOME" USER="$SNOM" LOGNAME="$SNOM" SHELL=/bin/bash \
		PATH=/usr/local/bin:/usr/bin LANG="${LANG:-C.UTF-8}" \
		XDG_RUNTIME_DIR="$RT" \
		DBUS_SESSION_BUS_ADDRESS="unix:path=$RT/bus" \
		XDG_DATA_HOME="$D/profil/donnees" XDG_CACHE_HOME="$D/profil/cache" \
		XDG_CONFIG_HOME="$D/profil/reglages" ZT_ESSAI_WPE="$D" \
		"$@"
}

# une commande dans l'espace de montage privé où /usr = lot + système
prive() {
	unshare --mount --propagation private -- /bin/sh -c '
		mount -t overlay essai-wpe -o ro,lowerdir="$0:$1" "$1" || exit 97
		shift
		exec "$@"' "$1" "$USR" "${@:2}"
}
dans() { prive "$D/racine/usr" "$@"; }

pose_faite() { mountpoint -q "$D" && [ -x "$D/$MB_LOT" ]; }

# les processus de l'essai : ceux qui portent notre variable d'environnement
nos_processus() {
	local p
	for p in /proc/[0-9]*; do
		tr '\0' '\n' <"$p/environ" 2>/dev/null | grep -qx "ZT_ESSAI_WPE=$D" && echo "${p#/proc/}"
	done
}

# --- prerequis : lecture seule ---
prerequis() {
	local o v
	note "=== prérequis ($(date '+%F %T'), noyau $(uname -r))"
	for o in unshare setpriv mountpoint tar zstd sha256sum python3 timeout getent; do
		command -v "$o" >/dev/null && continue
		manque "outil absent : $o"
	done
	command -v grim >/dev/null && info "grim présent (capture d'écran)" || info "grim absent : pas de capture d'écran"
	if session; then
		bon "session : compte $SNOM, Wayland ${SWAY:-absent}"
		[ -n "$SWAY" ] || manque "aucune prise Wayland dans $RT : l'étape « ecran » ne peut pas passer"
	else
		manque "session graphique introuvable (ZT_UTILISATEUR=compte pour la nommer)"
	fi
	grep -qw overlay /proc/filesystems && bon "overlayfs dans le noyau" || manque "overlayfs absent de /proc/filesystems"
	v="$(cat /proc/sys/user/max_user_namespaces 2>/dev/null || echo 0)"
	[ "$v" -gt 0 ] && bon "espaces de noms d'utilisateur permis (max $v)" || manque "max_user_namespaces = $v : l'isolation de WebKit ne peut pas démarrer"
	grep -q '^Seccomp:' /proc/self/status && bon "seccomp dans le noyau" || manque "seccomp absent"
	if [ -n "$SUID_" ]; then
		if compte unshare --user --map-root-user true 2>"$RES/prerequis-userns.txt"; then
			bon "le compte $SNOM crée un espace de noms d'utilisateur"
		else
			manque "le compte $SNOM ne peut pas créer d'espace de noms d'utilisateur ($(head -1 "$RES/prerequis-userns.txt"))"
		fi
		if command -v bwrap >/dev/null; then
			if compte bwrap --ro-bind / / --unshare-all --die-with-parent true 2>"$RES/prerequis-bwrap.txt"; then
				bon "bubblewrap isole un processus sous le compte $SNOM ($(bwrap --version))"
			else
				manque "bubblewrap échoue sous le compte $SNOM ($(head -1 "$RES/prerequis-bwrap.txt"))"
			fi
		else
			manque "bwrap absent du système"
		fi
		info "groupes du compte : $(id -nG "$SNOM" | tr ' ' ',')"
	fi
	# le mécanisme lui-même, à vide : un dossier vide superposé à /usr
	v="$(mktemp -d "$(dirname "$D")/essai-wpe-vide.XXXXXX")" || v=""
	if [ -n "$v" ]; then
		if prive "$v" test -d "$USR/lib" 2>"$RES/prerequis-overlay.txt"; then
			bon "superposition de /usr dans un espace de montage privé"
		else
			manque "superposition de /usr refusée ($(head -1 "$RES/prerequis-overlay.txt"))"
		fi
		rmdir "$v"
	fi
	grep -q " $D " /proc/self/mountinfo && info "un tmpfs est déjà monté sur $D"
	info "/usr : $(findmnt -no SOURCE,FSTYPE,OPTIONS -T "$USR" 2>/dev/null | head -1)"
	v="$(findmnt -rno TARGET -R "$USR" 2>/dev/null | tail -n +2 | tr "\n" " ")"
	[ -z "$v" ] || info "montages sous $USR, absents de l'espace privé de l'essai : $v"
	info "/run : $(df -m /run | awk 'NR==2 {print $4 " Mio libres sur " $2}')"
	v="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)"
	[ "$v" -ge "$MEM_MIN_KO" ] && bon "mémoire disponible : $((v / 1024)) Mio" || manque "mémoire disponible : $((v / 1024)) Mio, moins de $((MEM_MIN_KO / 1024)) Mio"
	info "mémoire d'échange : $(awk '/^SwapTotal:/ {t=$2} /^SwapFree:/ {f=$2} END {print int(f/1024) " Mio libres sur " int(t/1024)}' /proc/meminfo)"
	{
		echo "--- /dev/dri"; ls -l /dev/dri 2>&1
		echo "--- cartes"; for o in /sys/class/drm/card[0-9]; do echo "$o $(grep DRIVER "$o/device/uevent" 2>/dev/null)"; done
		echo "--- modes"; cat /sys/class/drm/card*-*/modes 2>/dev/null | sort -u
		echo "--- paquets"; pacman -Q mesa libdrm wayland glib2 icu bubblewrap libseccomp gstreamer 2>&1
		echo "--- meminfo"; grep -E 'MemTotal|MemAvailable|SwapTotal|SwapFree|CmaTotal|CmaFree|Shmem:' /proc/meminfo
		echo "--- pression"; cat /proc/pressure/memory 2>&1
	} >"$RES/prerequis-releves.txt" 2>&1
	info "relevés : $RES/prerequis-releves.txt"
}

# --- pose ---
pose() {
	local lot="$1" v
	[ -f "$lot" ] || die "lot absent : $lot"
	[ -f "$lot.sha256" ] || die "empreinte absente : $lot.sha256 (à transférer avec le lot)"
	session || die "session graphique introuvable (ZT_UTILISATEUR=compte)"
	mountpoint -q "$D" && die "$D est déjà monté : « defaire » d'abord"
	note "=== pose ($(date '+%F %T'))"
	if [ "$(sha256sum "$lot" | cut -d' ' -f1)" = "$(cut -d' ' -f1 "$lot.sha256")" ]; then
		bon "empreinte du lot : $(cut -c1-16 "$lot.sha256")…"
	else
		manque "empreinte du lot fausse : rien n'est posé"; return 1
	fi
	v="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)"
	[ "$v" -ge "$MEM_MIN_KO" ] || { manque "mémoire disponible insuffisante ($((v / 1024)) Mio) : rien n'est posé"; return 1; }
	ls -A "$SHOME/.local/share" "$SHOME/.cache" "$SHOME/.config" >"$RES/domicile-avant.txt" 2>&1
	mkdir -p "$D" || return 1
	mount -t tmpfs -o "size=$TAILLE_TMPFS,mode=0755,nosuid,nodev" essai-wpe "$D" || { manque "tmpfs refusé sur $D"; rmdir "$D"; return 1; }
	if ! zstd -dc "$lot" | tar -C "$D" -xf -; then
		manque "extraction du lot manquée"; defaire; return 1
	fi
	mkdir -p "$D/profil/donnees" "$D/profil/cache" "$D/profil/reglages"
	chown -R "$SUID_:$SGID_" "$D/profil"
	if pose_faite; then
		bon "lot posé dans $D ($(du -sm "$D" | cut -f1) Mio en mémoire) : $(head -2 "$D/VERSION" | tail -1)"
	else
		manque "lot incomplet : $MB absent"; return 1
	fi
}

# --- liens : dans l'espace privé, tout se résout-il ? ---
liens() {
	local f sortie n=0
	pose_faite || die "lot non posé"
	session || die "session graphique introuvable"
	note "=== liens ($(date '+%F %T'))"
	: >"$RES/liens.txt"
	for f in "$MB" "$USR/lib/wpe-webkit-2.0/WPEWebProcess" "$USR/lib/wpe-webkit-2.0/WPENetworkProcess" \
		"$USR/lib/wpe-webkit-2.0/WPEGPUProcess" "$USR/lib/libWPEWebKit-2.0.so.1" \
		"$USR/lib/wpe-webkit-2.0/injected-bundle/libWPEInjectedBundle.so" "$USR/lib/gio/modules/libgiognutls.so"; do
		sortie="$(dans "$USR/lib/ld-linux-aarch64.so.1" --list "$f" 2>&1)"
		echo "### $f" >>"$RES/liens.txt"; echo "$sortie" >>"$RES/liens.txt"
		if echo "$sortie" | grep -q 'not found'; then
			n=$((n + 1))
			manque "$f : $(echo "$sortie" | grep -c 'not found') bibliothèque(s) introuvable(s) ($(echo "$sortie" | awk '/not found/ {printf "%s ", $1}'))"
		fi
	done
	[ "$n" = 0 ] && bon "toutes les bibliothèques des programmes de WPE sont trouvées"
	sortie="$(dans "$MB" --version 2>&1 | head -1)"
	case "$sortie" in "WPE WebKit "*) bon "MiniBrowser répond : $sortie" ;; *) manque "MiniBrowser --version : $sortie" ;; esac
	# le système, hors de l'espace privé, ne doit rien voir
	[ -e "$MB" ] && manque "$MB visible hors de l'espace privé" || bon "hors de l'espace privé, /usr est inchangé"
}

# --- relevé des processus du moteur pendant qu'il tourne ---
processus() {
	local p
	{
		echo "--- $(date '+%T') processus de l'essai"
		ps -o pid,ppid,user,rss,nlwp,pcpu,etimes,args -p "$(nos_processus | tr '\n' ',' | sed 's/,$//')" 2>&1
		echo "--- mémoire propre (Pss) et mémoire du GPU par processus"
		for p in $(nos_processus); do
			echo "$p $(cat "/proc/$p/comm" 2>/dev/null) $(grep -E '^(Pss|Pss_Anon|SwapPss):' "/proc/$p/smaps_rollup" 2>/dev/null | tr -s ' \n' ' ')"
			grep -h '^drm-' "/proc/$p"/fdinfo/* 2>/dev/null | sort -u | sed 's/^/    /'
		done
		echo "--- isolation"
		ps -eo pid,ppid,args | grep -E '[b]wrap|[x]dg-dbus-proxy' || echo "aucun bwrap ni xdg-dbus-proxy en cours"
		grep -E 'MemAvailable' /proc/meminfo
	} >>"$1" 2>&1
}

# lance le serveur local ; écrit SERVEUR
SERVEUR=""
serveur() {
	rm -f "$1/serveur.pret"
	compte python3 "$D/page/serveur.py" "$PORT" "$1" >"$1/serveur.txt" 2>&1 &
	SERVEUR=$!
	local i
	for i in 1 2 3 4 5 6 7 8 9 10; do [ -s "$1/serveur.pret" ] && return 0; sleep 0.5; done
	manque "le serveur local n'a pas démarré sur le port $PORT ($(head -1 "$1/serveur.txt"))"
	return 1
}

# une passe de MiniBrowser : passe NOM SECONDES [variable=valeur]... -- options
passe() {
	local nom="$1" duree="$2" r="$RES/$1" adresse variables=() avant apres
	shift 2
	while [ "$1" != "--" ]; do variables+=("$1"); shift; done
	shift
	rm -rf "${r:?}"; mkdir -p "$r"; chown "$SUID_:$SGID_" "$r"
	serveur "$r" || return 1
	adresse="http://127.0.0.1:$PORT/essai.html?mode=$nom"
	[ -z "${ZT_TLS:-}" ] || adresse="$adresse&tls=$ZT_TLS"
	avant="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)"
	lance_moteur "$r" "$duree" "$adresse" "${variables[@]}" -- "$@" &
	local moteur=$!
	sleep "${ZT_ESSAI_ATTENTE:-12}"
	processus "$r/processus.txt"
	if [ "$nom" = ecran ] && command -v grim >/dev/null; then
		compte env WAYLAND_DISPLAY="$SWAY" grim "$r/capture.png" 2>"$r/grim.txt" && info "capture d'écran : $r/capture.png" || info "capture d'écran manquée ($(head -1 "$r/grim.txt"))"
	fi
	wait "$moteur"; local code=$?
	processus "$r/processus-fin.txt"
	kill "$SERVEUR" 2>/dev/null; wait "$SERVEUR" 2>/dev/null
	apres="$(awk '/^MemAvailable:/ {print $2}' /proc/meminfo)"
	info "$nom : MiniBrowser sorti avec le code $code (124 = arrêté à la fin du délai, attendu) ; mémoire disponible $((avant / 1024)) puis $((apres / 1024)) Mio"
	return 0
}

# MiniBrowser dans l'espace privé, sous le compte de la session, borné par timeout
lance_moteur() {
	local r="$1" duree="$2" adresse="$3" variables=()
	shift 3
	while [ "$1" != "--" ]; do variables+=("$1"); shift; done
	shift
	# shellcheck disable=SC2086
	dans "$MOI" interne-compte "${variables[@]}" -- \
		timeout -k 5 "$duree" "$MB" "$@" ${ZT_OPTIONS:-} --profile-dir="$D/profil/minibrowser" "$adresse" \
		>"$r/journal.txt" 2>&1
}

# lecture des rapports de la page
rapports() { [ -s "$1/rapports.jsonl" ] && wc -l <"$1/rapports.jsonl" || echo 0; }
champ() { # champ FICHIER CLE : valeur de la clé dans le DERNIER rapport
	tail -1 "$1" | python3 -c 'import json,sys
d = json.loads(sys.stdin.readline())
v = d
for k in sys.argv[1].split("."):
    v = v.get(k, "") if isinstance(v, dict) else ""
print(v if not isinstance(v, (dict, list)) else json.dumps(v, ensure_ascii=False))' "$2" 2>/dev/null
}
plus_grand() { # plus_grand FICHIER CLE : maximum de la clé sur tous les rapports
	python3 -c 'import json,sys
m = 0
for l in open(sys.argv[1], encoding="utf-8"):
    try: m = max(m, json.loads(l).get(sys.argv[2], 0) or 0)
    except ValueError: pass
print(m)' "$1" "$2" 2>/dev/null || echo 0
}

sans_tete() {
	local duree="${1:-30}" r="$RES/sans-tete" n
	pose_faite || die "lot non posé"
	session || die "session graphique introuvable"
	note "=== sans tête, $duree s ($(date '+%F %T'))"
	passe sans-tete "$duree" -- --headless || return 1
	n="$(rapports "$r")"
	if [ "$n" -gt 0 ]; then
		bon "sans tête : la page a rendu $n rapport(s) : processus web et réseau démarrés, JavaScript exécuté"
		info "agent : $(champ "$r/rapports.jsonl" agent)"
		info "WebGL : $(champ "$r/rapports.jsonl" gl) ; pilote vu par la page : $(champ "$r/rapports.jsonl" gl_pilote)"
		info "formats annoncés : $(champ "$r/rapports.jsonl" video)"
		info "stockage local : $(champ "$r/rapports.jsonl" stockage) ; TLS : $(champ "$r/rapports.jsonl" tls)"
		grep -q '[b]wrap' "$r/processus.txt" && bon "les processus web tournent sous bubblewrap (isolation active)" || info "aucun bwrap vu dans $r/processus.txt : isolation à vérifier"
	else
		manque "sans tête : aucun rapport de la page (journal : $r/journal.txt)"
		info "dernières lignes du journal : $(tail -3 "$r/journal.txt" | tr '\n' '|')"
		# pour cerner la cause seulement : la même passe sans l'isolation
		note "=== sans tête, sans isolation (diagnostic), $duree s"
		passe sans-tete-sans-isolation "$duree" WEBKIT_DISABLE_SANDBOX_THIS_IS_DANGEROUS=1 -- --headless
		n="$(rapports "$RES/sans-tete-sans-isolation")"
		[ "$n" -gt 0 ] && info "sans isolation, la page répond ($n rapports) : la cause est l'isolation (bubblewrap, seccomp, espaces de noms)" \
			|| info "sans isolation non plus : la cause est ailleurs (journal : $RES/sans-tete-sans-isolation/journal.txt)"
	fi
}

ecran() {
	local duree="${1:-60}" r="$RES/ecran" n v
	pose_faite || die "lot non posé"
	session || die "session graphique introuvable"
	[ -n "$SWAY" ] || die "aucune prise Wayland : étape impossible"
	note "=== à l'écran, $duree s ($(date '+%F %T'))"
	echo "    Pendant $duree s : regarder l'écran, toucher la page, la faire défiler,"
	echo "    poser deux doigts, toucher le champ de saisie."
	passe ecran "$duree" WAYLAND_DISPLAY="$SWAY" -- || return 1
	n="$(rapports "$r")"
	if [ "$n" -gt 0 ]; then
		bon "à l'écran : la page a rendu $n rapport(s)"
		info "fenêtre : $(champ "$r/rapports.jsonl" fenetre) points, échelle $(champ "$r/rapports.jsonl" dpr)"
		v="$(plus_grand "$r/rapports.jsonl" images_par_s)"
		[ "$v" -gt 0 ] && bon "images : jusqu'à $v par seconde ; pire écart entre deux images : $(plus_grand "$r/rapports.jsonl" pire_ecart_ms) ms" || manque "aucune image dessinée (requestAnimationFrame muet) : la fenêtre n'est sans doute pas affichée"
		info "WebGL : $(champ "$r/rapports.jsonl" gl) ; $(champ "$r/rapports.jsonl" gl_pilote)"
		info "tactile : $(champ "$r/rapports.jsonl" touchers) toucher(s), $(champ "$r/rapports.jsonl" mouvements) mouvement(s), $(champ "$r/rapports.jsonl" doigts_max) doigt(s) au plus, $(champ "$r/rapports.jsonl" clics) clic(s)"
		info "défilement : jusqu'à $(plus_grand "$r/rapports.jsonl" defilement_max) points sur $(champ "$r/rapports.jsonl" hauteur_page) ; touches reçues : $(champ "$r/rapports.jsonl" touches)"
	else
		manque "à l'écran : aucun rapport de la page (journal : $r/journal.txt)"
		info "dernières lignes du journal : $(tail -3 "$r/journal.txt" | tr '\n' '|')"
	fi
}

# --- séance du navigateur (suite 1 du shell 26) : ztnavigateur, construit
# avec WPE et rangé dans le lot, ouvert dans la session ; relevé toutes les
# 10 s des températures, de la mémoire, de la mémoire du GPU et du temps
# processeur de l'appli et du moteur. Lecture seule ; rien n'est écrit hors
# du tmpfs et de $RES. x13alx suit les consignes affichées.

# une ligne du relevé : secondes, températures (°C, une par zone), sonde de
# la batterie, mémoire disponible (Mo), mémoire propre de l'appli et du
# moteur (Mo), mémoire du GPU qu'ils tiennent (Mo), leur temps processeur (s)
echantillon() {
	local t=$1 z pss=0 gpu=0 cpu=0 p v
	local ligne="$t"
	for z in /sys/class/thermal/thermal_zone*/temp; do
		v=$(cat "$z" 2>/dev/null || echo "")
		ligne="$ligne,${v:+$((v / 1000))}"
	done
	ligne="$ligne,$(cat /run/zsonde/batterie 2>/dev/null | head -1 | tr -d ' \n')"
	ligne="$ligne,$(awk '/^MemAvailable:/ {print int($2 / 1024)}' /proc/meminfo)"
	for p in $(nos_processus); do
		v=$(awk '/^Pss:/ {print $2}' "/proc/$p/smaps_rollup" 2>/dev/null)
		pss=$((pss + ${v:-0}))
		v=$(cat "/proc/$p"/fdinfo/* 2>/dev/null | awk '/^drm-(total|resident)-[a-z]*:/ {s += $2} END {print int(s)}')
		gpu=$((gpu + ${v:-0}))
		v=$(awk '{print $14 + $15}' "/proc/$p/stat" 2>/dev/null)
		cpu=$((cpu + ${v:-0}))
	done
	echo "$ligne,$((pss / 1024)),$((gpu / 1024)),$((cpu / $(getconf CLK_TCK)))"
}

seance() {
	local duree="${1:-600}" r="$RES/seance" appli="$USR/lib/ztos-essai/ztnavigateur" t0 t z entete serv app
	pose_faite || die "lot non posé"
	session || die "session graphique introuvable"
	[ -n "$SWAY" ] || die "aucune prise Wayland : séance impossible"
	[ -x "$D/racine/usr/lib/ztos-essai/ztnavigateur" ] || die "le lot n'a pas ztnavigateur (navigateur-wpe-appli-arm64.sh, puis prepare-lot-wpe.sh)"
	rm -rf "${r:?}"; mkdir -p "$r"; chown "$SUID_:$SGID_" "$r"
	note "=== séance du navigateur, $duree s ($(date '+%F %T'))"
	compte python3 "$D/page/serveur-essai.py" "$PORT" - - "$r" >"$r/serveur.txt" 2>&1 &
	serv=$!
	for t in 1 2 3 4 5 6 7 8 9 10; do [ -s "$r/serveur.pret" ] && break; sleep 0.5; done
	[ -s "$r/serveur.pret" ] || info "serveur local absent : pages du réseau seulement"
	entete="t"
	for z in /sys/class/thermal/thermal_zone*; do entete="$entete,$(cat "$z/type" 2>/dev/null || basename "$z")"; done
	echo "$entete,sonde_batterie,mem_dispo_mo,pss_mo,gpu_mo,cpu_s" >"$r/mesures.csv"
	echantillon 0 >>"$r/mesures.csv"
	dans "$MOI" interne-compte WAYLAND_DISPLAY="$SWAY" -- "$appli" "http://127.0.0.1:$PORT/lourde.html" >"$r/journal.txt" 2>&1 &
	app=$!
	cat <<-CONSIGNES
	    Consignes pour x13alx (le temps est compté depuis maintenant) :
	      0 à 1 min    ne rien toucher : la page lourde, à l'écran, au repos ;
	      1 à 3 min    la faire défiler de haut en bas, plusieurs fois, vite et lentement ;
	      3 à 5 min    ouvrir cinq onglets (menu « … », nouvel onglet) sur des sites du réseau,
	                   puis revenir à chacun par la page des onglets ;
	      5 à 7 min    revenir à l'accueil de ztMETRO (le navigateur en arrière-plan), ne rien toucher ;
	      7 min à fin  éteindre l'écran.
	CONSIGNES
	t0=$(date +%s)
	while t=$(( $(date +%s) - t0 )); [ "$t" -lt "$duree" ]; do
		kill -0 "$app" 2>/dev/null || { info "le navigateur s'est fermé à $t s"; break; }
		sleep 10
		echantillon "$(( $(date +%s) - t0 ))" >>"$r/mesures.csv"
	done
	for p in $(nos_processus); do [ "$p" = "$serv" ] || kill "$p" 2>/dev/null; done
	kill "$serv" 2>/dev/null
	# le lanceur (ce script rappelé en « interne-compte ») n'a pas la marque de
	# l'essai dans son environnement : arrêté par sa ligne de commande
	for p in $(pgrep -f -- "$MOI interne-compte .*ztos-essai/ztnavigateur"); do kill "$p" 2>/dev/null; done
	wait "$app" 2>/dev/null
	sleep 2
	echantillon "$(( $(date +%s) - t0 ))" >>"$r/mesures.csv"
	info "mesures : $r/mesures.csv ($(($(wc -l <"$r/mesures.csv") - 1)) relevés)"
	# le résumé : pour chaque colonne, la première valeur et la plus haute
	awk -F, 'NR == 1 {for (i = 2; i <= NF; i++) n[i] = $i; next}
		NR == 2 {for (i = 2; i <= NF; i++) {d[i] = $i; m[i] = $i}; next}
		{for (i = 2; i <= NF; i++) if ($i != "" && $i + 0 > m[i] + 0) m[i] = $i}
		END {for (i = 2; i <= length(n) + 1; i++) if (n[i] != "") printf "NOTE   %s : %s au début, %s au plus\n", n[i], d[i], m[i]}' \
		"$r/mesures.csv" | tee -a "$RES/bilan.txt"
}

defaire() {
	local p reste
	note "=== défaire ($(date '+%F %T'))"
	for p in $(nos_processus); do kill "$p" 2>/dev/null; done
	sleep 1
	for p in $(nos_processus); do kill -9 "$p" 2>/dev/null; done
	if mountpoint -q "$D"; then
		umount "$D" || { sleep 2; umount "$D"; } || manque "$D ne se démonte pas ($(nos_processus | wc -l) processus restants)"
	fi
	[ ! -d "$D" ] || rmdir "$D" 2>/dev/null
	if [ -e "$D" ]; then manque "$D existe encore"; else bon "tmpfs démonté, $D retiré"; fi
	reste="$(nos_processus | wc -l)"
	[ "$reste" = 0 ] && bon "aucun processus de l'essai ne reste" || manque "$reste processus de l'essai restent"
	if [ -s "$RES/domicile-avant.txt" ] && session; then
		ls -A "$SHOME/.local/share" "$SHOME/.cache" "$SHOME/.config" >"$RES/domicile-apres.txt" 2>&1
		if cmp -s "$RES/domicile-avant.txt" "$RES/domicile-apres.txt"; then
			bon "domicile : .local/share, .cache et .config inchangés"
		else
			info "domicile : la liste a changé pendant l'essai (peut venir d'une autre appli) : $(diff "$RES/domicile-avant.txt" "$RES/domicile-apres.txt" | grep -c '^[<>]') ligne(s), voir $RES/domicile-apres.txt"
		fi
	fi
	if [ "${1:-}" = tout ]; then
		rm -rf "${RES:?}"
		echo "résultats effacés : plus rien de l'essai sur le téléphone"
	fi
}

bilan() {
	echo
	echo "=== bilan : $(grep -c '^BON' "$RES/bilan.txt") bon(s), $(grep -c '^MANQUE' "$RES/bilan.txt") manque(s)"
	grep '^MANQUE' "$RES/bilan.txt"
	echo "résultats : $RES (à copier vers releves/ avant « defaire tout » ou un redémarrage)"
}

case "${1:-}" in
interne-compte)
	# rappel de ce script DANS l'espace privé : quitte root, pose l'environnement
	shift
	session || exit 96
	variables=()
	while [ "$1" != "--" ]; do variables+=("$1"); shift; done
	shift
	compte env "${variables[@]}" "$@"
	exit $?
	;;
prerequis) prerequis; bilan ;;
pose) [ $# -eq 2 ] || die "usage : essai-wpe.sh pose LOT.tar.zst"; pose "$2"; bilan ;;
liens) liens; bilan ;;
sans-tete) sans_tete "${2:-30}"; bilan ;;
ecran) ecran "${2:-60}"; bilan ;;
seance) seance "${2:-600}"; bilan ;;
defaire) defaire "${2:-}" ;;
tout)
	[ $# -eq 2 ] || die "usage : essai-wpe.sh tout LOT.tar.zst"
	: >"$RES/bilan.txt"
	prerequis
	if [ "$ECHECS" -gt 0 ]; then
		info "prérequis manqués : rien n'est posé"
	elif pose "$2"; then
		liens
		sans_tete "${ZT_ESSAI_SANS_TETE_S:-30}"
		ecran "${ZT_ESSAI_ECRAN_S:-60}"
		defaire
	fi
	bilan
	;;
*) sed -n '2,36p' "$0"; exit 2 ;;
esac
[ "$ECHECS" = 0 ]

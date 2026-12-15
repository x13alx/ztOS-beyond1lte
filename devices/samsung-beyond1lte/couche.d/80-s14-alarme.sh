# Fragment de la couche, ztOS 0.6 (shell 14, 2026-12-14, suite 1, lot 2) :
# les sons d'alarme, faits par synthèse à la construction de l'image
# (scripts/son-alarme.py ; aucun fichier repris d'ailleurs), posés dans
# /usr/local/share/sounds/ztos/alarm, où zalarmd (shell 23) cherche d'abord
# ztos-alarme.wav (applis/zalarmd/sortie.c). Image seule ; aucune écriture
# matérielle. Essai : scripts/test-son-alarme-b1lte.sh.

pose_s14_alarme() {
	local d=$R/usr/local/share/sounds/ztos/alarm
	dans_R "$d"
	mkdir -p "$d"
	python3 -I "$DEVROOT/scripts/son-alarme.py" "$d" > /dev/null || die "sons d'alarme : son-alarme.py a échoué"
	chmod 755 "$d"
	chmod 644 "$d"/ztos-alarme*.wav
	# zson-alarme (overlay-son, que layer.sh pose en 644) : exécutable
	[ -f "$R/usr/local/bin/zson-alarme" ] && [ ! -L "$R/usr/local/bin/zson-alarme" ] || die "zson-alarme absent de overlay-son, ou lien"
	chmod 755 "$R/usr/local/bin/zson-alarme"
}

# s14_alarme_wav FICHIER : vrai fichier (pas un lien), WAV PCM (RIFF, WAVE,
# fmt de type 1), au moins 1 s à 48 kHz, 16 bits, stéréo
s14_alarme_wav() {
	local f=$1 t
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	t=$(head -c 12 "$f" | tr -c 'A-Z' '.')
	[ "$t" = "RIFF....WAVE" ] || return 1
	[ "$(od -An -tu2 -j20 -N2 "$f" | tr -d ' ')" = 1 ] || return 1
	[ "$(stat -c %s "$f")" -ge 192044 ] || return 1
}

# controle_s14_alarme RACINE : les trois sons, et ztos-alarme.wav d'abord
controle_s14_alarme() {
	local d=$1/usr/local/share/sounds/ztos/alarm n
	[ -d "$d" ] && [ ! -L "$d" ] || return 1
	for n in ztos-alarme ztos-alarme-douce ztos-alarme-vive; do
		s14_alarme_wav "$d/$n.wav" || return 1
	done
	# zson-alarme : vrai fichier exécutable, qui ne touche que le volume logiciel
	local z=$1/usr/local/bin/zson-alarme
	[ -f "$z" ] && [ ! -L "$z" ] && [ -x "$z" ] || return 1
	grep -q '^NOM=zrn-speakers$' "$z" || return 1
}

# Fragment de la couche, ztOS 0.6 (shell 26, 2026-12-14, ligne 7.2 a) : le
# Terminal. foot reste le terminal de l'image (même choix que l'amont, étude
# etude-06-logiciels-magasin.md, 7.2 a) ; ce lot lui donne des réglages à nous,
# /etc/xdg/foot/foot.ini, à la place du fichier du paquet où tout est en
# commentaire. Les fichiers viennent de la surcouche (overlay/etc/xdg/foot/
# foot.ini, overlay/usr/local/share/applications/foot.desktop) ; ici : les
# droits et le contrôle. Rien n'est activé, rien ne dépend d'un BOOT.
# Essai : scripts/test-terminal-b1lte.sh.

pose_terminal() {
	local f=$R/etc/xdg/foot/foot.ini
	dans_R "$f"
	[ -f "$f" ] && [ ! -L "$f" ] || die "foot.ini absent de la surcouche, ou lien"
	chmod 644 "$f"
	# si pacman a posé le fichier du paquet à côté du nôtre, il ne sert à rien
	dans_R "$f.pacnew"
	rm -f -- "$f.pacnew"
}

# terminal_actif FICHIER : les lignes qui comptent (ni vides, ni commentaires)
terminal_actif() {
	grep -vE '^[[:space:]]*(#|$)' "$1"
}

# terminal_section FICHIER SECTION : les lignes actives d'une section ; la
# section « main » est ce qui précède le premier crochet
terminal_section() {
	terminal_actif "$1" | awk -v s="$2" '
		BEGIN { c = "main" }
		/^\[.*\]$/ { c = substr($0, 2, length($0) - 2); next }
		c == s { print }'
}

# controle_terminal RACINE : foot présent ; foot.ini est le nôtre, en fichier
# ordinaire ; la police nommée existe dans la racine ; l'identifiant de la
# fenêtre et les raccourcis de copie, dont ztMETRO dépend, ne sont pas
# changés ; pas de curseur clignotant, pas de barre de titre ; l'entrée
# « Terminal » de la liste des applications lance foot et n'est pas cachée.
controle_terminal() {
	local f=$1/etc/xdg/foot/foot.ini e=$1/usr/local/share/applications/foot.desktop police
	[ -x "$1/usr/bin/foot" ] || return 1
	[ -f "$f" ] && [ ! -L "$f" ] || return 1
	grep -q '^# /etc/xdg/foot/foot.ini : réglages du Terminal de ztOS' "$f" || return 1
	# la police : une seule ligne, une famille nommée, une taille entière
	[ "$(terminal_section "$f" main | grep -c '^font=')" = 1 ] || return 1
	police=$(terminal_section "$f" main | sed -n 's/^font=\(.*\):size=[0-9][0-9]*$/\1/p')
	[ "$police" = 'Noto Sans Mono' ] || return 1
	[ -n "$(find "$1/usr/share/fonts" -name 'NotoSansMono-Regular.*' 2>/dev/null | head -1)" ] || return 1
	terminal_section "$f" main | grep -qx 'dpi-aware=no' || return 1
	# ce dont ztMETRO dépend : identifiant « foot », terminfo et shell par défaut
	! terminal_actif "$f" | grep -qE '^(app-id|term|shell|login-shell)[[:space:]]*=' || return 1
	! terminal_actif "$f" | grep -qE '^\[(key-bindings|text-bindings|mouse-bindings|environment)\]$' || return 1
	# repos et fenêtre
	terminal_section "$f" cursor | grep -qx 'blink=no' || return 1
	terminal_section "$f" csd | grep -qx 'preferred=none' || return 1
	terminal_section "$f" bell | grep -qx 'system=no' || return 1
	terminal_section "$f" colors-dark | grep -qx 'background=000000' || return 1
	terminal_section "$f" colors-dark | grep -qx 'foreground=ffffff' || return 1
	[ "$(terminal_section "$f" colors-dark | grep -cE '^(regular|bright)[0-7]=[0-9a-f]{6}$')" = 16 ] || return 1
	# aucun reste du fichier du paquet à côté du nôtre
	[ ! -e "$f.pacnew" ] || return 1
	# l'entrée de la liste des applications
	[ -f "$e" ] && [ ! -L "$e" ] || return 1
	grep -qx 'Name=Terminal' "$e" && grep -qx 'Exec=foot' "$e" && grep -qx 'Icon=foot' "$e" || return 1
	! grep -qiE '^(NoDisplay|Hidden)=true' "$e" || return 1
}

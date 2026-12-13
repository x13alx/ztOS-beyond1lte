# Partie « recovery-retour » : ztOS redémarré après l'essai de la recovery 1.2
# (052-recovery.md, section 11, adaptée : procédure, section 9). Lue par run.sh.
# Lecture seule. Le seul fait d'être connecté par la console série prouve que
# le témoin reposé par la recovery (étape 8) est lu par la 0.5.2.

t=$VARF/lib/ztos/console-serie.on
if [ -f "$t" ]; then
	u=$(cut -d' ' -f1 "$PROCF/uptime"); u=${u%.*}
	m=$(( $(date +%s) - $(stat -c %Y "$t") ))
	[ "$m" -gt "$u" ] && ok r1 "témoin de la console présent, posé avant ce démarrage (il y a $((m / 60)) min : par la recovery)" ||
		ecart r1 "témoin de la console posé PENDANT ce démarrage (il y a $m s)"
else arret r1 "témoin de la console absent (et pourtant connecté ?)"; fi
e=$(systemctl is-active serial-getty@ttyGS0.service 2>/dev/null)
[ "$e" = active ] && ok r2 "serial-getty@ttyGS0 active" || ecart r2 "serial-getty@ttyGS0 « $e »"
f=$(systemctl --failed --no-legend --plain 2>/dev/null | awk '{print $1}' | tr '\n' ' ')
[ -z "${f// /}" ] && ok r3 "0 unité en échec" || ecart r3 "unités en échec : $f"
[ "$(boot_courant)" = "$(boot_attendu)" ] && ok r4 "noyau #$(boot_courant), celui de la 0.5.2 : la recovery n'a pas touché BOOT" || ecart r4 "noyau #$(boot_courant), image #$(boot_attendu)"

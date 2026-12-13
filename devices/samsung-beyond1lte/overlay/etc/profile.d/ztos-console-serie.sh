# ztOS (Galaxy S10), 2026-12-12 (0.5.2, défaut relevé par x13alx : la console
# série rendait la session précédente sans nouvelle connexion).
# Sur la console série (ttyGS0, le port ACM du gadget USB), un shell laissé à
# son invite se ferme après 10 minutes sans saisie (TMOUT de bash ; la valeur
# est à la main de x13alx). Lu par les shells de connexion (/etc/profile) et, par
# la ligne que layer.sh ajoute à la fin de /etc/bash.bashrc, par les autres
# shells interactifs (sudo -s, bash), puisque sudo ne transmet pas
# l'environnement. Rien ailleurs que sur ttyGS0 (l'interface n'est pas
# concernée). Le délai ne coupe jamais une commande en cours : bash ne le
# compte qu'à l'invite.
# Fermer le terminal du PC termine aussi la session, par le noyau
# (scripts/patch-acm-dtr-hangup.py : raccrochage quand le PC lâche DTR).
if [ -n "${BASH_VERSION:-}" ] && [ "$(tty 2>/dev/null)" = /dev/ttyGS0 ]; then
	if [ "${TMOUT:-}" != 600 ]; then
		TMOUT=600
	fi
	readonly TMOUT
	export TMOUT
fi

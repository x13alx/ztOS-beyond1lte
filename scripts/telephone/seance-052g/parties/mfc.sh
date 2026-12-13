# Partie « mfc » : M0 de la ligne 13 de la 0.6 (docs/versions/06-gpu-video.md,
# section 5), à insérer dans la séance groupée de la 0.5.2 : copier ce fichier
# dans scripts/telephone/seance-052g/parties/ et ajouter « mfc » à la liste
# des parties de run.sh. Lue par run.sh, jamais lancée seule.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
#
# LECTURE SEULE. Aucune écriture nommée. Trois lectures du PMU par la garde
# devmem (bloc 1586, déjà permis) et des fichiers de /proc et /sys :
#   MFC_CONFIGURATION 0x15862600 et MFC_STATUS 0x15862604 (bit 0) : l'état
#   dans lequel S-Boot laisse le domaine du décodeur vidéo (Samsung,
#   flexpmu_cal_local_exynos9820.h l.896-899 ; relevé 06-live.dts l.5280-5284) ;
#   G3D_STATUS 0x15862104 : témoin (le GPU tourne, bit 0 = 1 attendu).
# Jamais rien dans 0x1880_0000 à 0x188F_FFFF : sans le domaine allumé ET
# l'appel SMC de restauration, une lecture y fige le téléphone.
#
# Le résultat sert au socle (06-socle) : si le domaine est allumé au
# démarrage, genpd l'éteindra dès que le noyau le connaîtra ; le
# « tzpc-base » doit donc être dans l'arbre avant (06-gpu-video.md, 3.2).

PMU_MFC_CONF=0x15862600 PMU_MFC_STAT=0x15862604 PMU_G3D_STAT=0x15862104
mfc_mot() {	# mfc_mot ADRESSE : la valeur lue (0x…), ou rien
	local v
	v=$(devmem "$1" 32 2>/dev/null) || return 1
	case $v in 0x*|0X*) echo "$v" ;; *) return 1 ;; esac
}

section "MFC : domaine laissé par S-Boot (lecture seule)"

if g=$(mfc_mot $PMU_G3D_STAT); then
	if [ $((g & 1)) = 1 ]; then ok m1 "PMU lisible : G3D_STATUS $g (bit 0 = 1, GPU allumé, comme attendu)"
	else ecart m1 "G3D_STATUS $g : bit 0 = 0 alors que le GPU tourne (lecture du PMU à revoir)"; fi
else
	arret m1 "lecture du PMU impossible (0x15862104) : les deux lectures suivantes ne sont pas faites"
fi

if [ "$N_AR" = 0 ]; then
	c=$(mfc_mot $PMU_MFC_CONF) || c=
	s=$(mfc_mot $PMU_MFC_STAT) || s=
	if [ -z "$c" ] || [ -z "$s" ]; then
		ecart m2 "MFC_CONFIGURATION « ${c:-illisible} », MFC_STATUS « ${s:-illisible} »"
	else
		ec=$((c & 1)) es=$((s & 1))
		if [ $ec = $es ]; then
			ok m2 "domaine MFC $( [ $es = 1 ] && echo ALLUMÉ || echo ÉTEINT ) au démarrage : CONFIGURATION $c, STATUS $s"
		else
			ecart m2 "demande et état différents : CONFIGURATION $c (bit 0 = $ec), STATUS $s (bit 0 = $es)"
		fi
		mkdir -p "$S" && echo "MFC_PD $es $c $s" > "$S/mfc-m0.txt"
	fi
fi

# m3 : la 0.5.2 ne connaît pas le MFC (aucun nœud, aucun module) : ce relevé
# est bien celui de S-Boot, sans pilote entre les deux
n=0
for d in "$PROCF"/device-tree/mfc* "$PROCF"/device-tree/soc*/*188d0000*; do [ -e "$d" ] && n=$((n + 1)); done
m=$(grep -c '^s5p_mfc ' "$PROCF/modules" 2>/dev/null); m=${m:-0}
if [ "$n" = 0 ] && [ "$m" = 0 ]; then ok m3 "aucun nœud MFC dans l'arbre, s5p_mfc non chargé"
else ecart m3 "nœud(s) MFC : $n, s5p_mfc chargé : $m (attendu 0 et 0 en 0.5.2)"; fi

# m4 : la ligne de commande (pd_ignore_unused attendu ; clk_ignore_unused relevé)
l=$(lit "$PROCF/cmdline")
case " $l " in *" pd_ignore_unused "*) p=oui ;; *) p=non ;; esac
case " $l " in *" clk_ignore_unused "*) k=oui ;; *) k=non ;; esac
if [ $p = oui ]; then ok m4 "pd_ignore_unused : oui ; clk_ignore_unused : $k"
else ecart m4 "pd_ignore_unused absent (clk_ignore_unused : $k)"; fi

# Partie « cam » : relevés de la ligne 12 de la 0.6 (docs/versions/06-camera.md,
# sections 3 et 7), à insérer dans la séance groupée de la 0.5.2 : copier ce
# fichier dans scripts/telephone/seance-052g/parties/, ajouter « cam » à la
# liste des parties de run.sh et les lignes de cam-garde.txt à garde/devmem
# (procédure : docs/procedures/seance-052g-partie-cam.md). Lue par run.sh,
# jamais lancée seule.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
#
# LECTURE SEULE. Aucune écriture nommée. Lectures 32 bits par la garde devmem :
#   PMU 0x15862500/04 : état de pd_isppre (DT l.5239 ; SAM flexpmu) ;
#   CMU_CMU 0x1a24… : CIS_CLK3 (ultra grand-angle) et CIS_CLK1 (témoin, 26 MHz
#     relevés en K1), CLKCMU_PERIC1_IP et ses PLL (SAM cmucal-sfr.c) ;
#   CMU_PERIC1 0x1080… : horloge de I2C_CAM1 (hsi2c@10870000, horloges 0x242
#     DOUT_CLK_PERIC1_I2C_CAM1 et 0x224 GATE_I2C_CAM1 du DT l.9219) ;
#   SEULEMENT si le PMU dit pd_isppre allumé (demande ET état, bit 0) :
#     CMU_ISPPRE 0x1700…, puis, si la porte de la SysMMU n'est pas fermée,
#     la SysMMU 0x17210000 (CTRL, CFG, STATUS, PT_BASE, VERSION ; jamais
#     FLUSH 0x10-0x18, jamais la base sécurisée 0x17200000).
#   Sinon : « domaine éteint, non lu », et la partie continue. La garde
#   refait la même vérification avant chaque lecture de 0x17…
# Rien dans le bloc du capteur ni du bus (0x10870000) : l'USI n'est pas lue.

CAM_PD_CONF=0x15862500 CAM_PD_STAT=0x15862504
R_CAM=$S/cam-releve.txt
# cam_lit NOM ADRESSE : la valeur dans cv (nombre), une ligne au relevé ; code 1 si illisible
cam_lit() {
	local x
	x=$(devmem "$2" 32 2>/dev/null) || { echo "$1 $2 illisible" >> "$R_CAM"; return 1; }
	case $x in 0x*|0X*) ;; *) echo "$1 $2 illisible" >> "$R_CAM"; return 1 ;; esac
	cv=$((x))
	printf '%-28s %s 0x%08x\n' "$1" "$2" "$cv" >> "$R_CAM"
}
# porte fermée : MANUAL (bit 20) à 1 et CG_VAL (bit 21) à 0 (comme seance/camera.sh)
cam_fermee() { [ $(( ($1 >> 20) & 3 )) = 1 ]; }
# cam_pll ADRESSE : fréquence d'une PLL (PLL_CON0 : ENABLE 31, M 25:16, P 13:8, S 2:0), 0 si éteinte
cam_pll() {
	cam_lit pll "$1" || return 1
	local m=$(( (cv >> 16) & 0x3ff )) p=$(( (cv >> 8) & 0x3f )) s=$(( cv & 7 ))
	if [ $(( (cv >> 31) & 1 )) = 1 ] && [ $p != 0 ]; then echo $(( 26000000 * m / (p << s) )); else echo 0; fi
}
# cam_peric1_ip : CLKCMU_PERIC1_IP en Hz (sélecteur 0 : SHARED0/2/4, 1 : SHARED2/2 ; SAM
# cmucal-node.c l.446-449), 0 si inconnue
cam_peric1_ip() {
	local h0 h2 a b c d
	h0=$(cam_pll 0x1a240160) && h2=$(cam_pll 0x1a2401a0) || { echo 0; return; }
	cam_lit cmu.mux_pll_shared0 0x1a2410dc || { echo 0; return; }
	[ $((cv & 1)) = 1 ] && { h0=$(cam_pll 0x1a240100) || { echo 0; return; }; }
	cam_lit cmu.div_shared0_div2 0x1a2418cc && a=$(( (cv & 1) + 1 )) &&
	cam_lit cmu.div_shared0_div4 0x1a2418d4 && b=$(( (cv & 1) + 1 )) &&
	cam_lit cmu.div_shared2_div2 0x1a2418e4 && c=$(( (cv & 1) + 1 )) &&
	cam_lit cmu.mux_peric1_ip 0x1a2410c4 && m=$((cv & 1)) &&
	cam_lit cmu.div_peric1_ip 0x1a2418b0 && d=$(( (cv & 15) + 1 )) || { echo 0; return; }
	if [ $m = 0 ]; then echo $(( h0 / a / b / d )); else echo $(( h2 / c / d )); fi
}

section "Caméra : horloges et domaine laissés par S-Boot (lecture seule)"
mkdir -p "$S" && echo "# partie cam, $(date '+%F %T')" > "$R_CAM"

# c1 : le domaine ISPPRE
pd=0
if cam_lit pd_isppre.conf $CAM_PD_CONF && pc=$cv && cam_lit pd_isppre.status $CAM_PD_STAT && ps=$cv; then
	if [ $((pc & 1)) = 1 ] && [ $((ps & 1)) = 1 ]; then pd=1; ok c1 "pd_isppre ALLUMÉ (demande $(printf 0x%08x $pc), état $(printf 0x%08x $ps)) : CMU_ISPPRE et SysMMU lus"
	elif [ $((pc & 1)) = 0 ] && [ $((ps & 1)) = 0 ]; then ok c1 "pd_isppre ÉTEINT (demande $(printf 0x%08x $pc), état $(printf 0x%08x $ps)) : rien n'est lu dans 0x17…"
	else ecart c1 "pd_isppre en transition (demande $(printf 0x%08x $pc), état $(printf 0x%08x $ps)) : rien n'est lu dans 0x17…"; fi
else
	ecart c1 "état de pd_isppre illisible : rien n'est lu dans 0x17…"
fi
echo "PD_ISPPRE $pd" >> "$R_CAM"

# c2 : CIS_CLK3 (et CIS_CLK1, témoin) ; 26 MHz = sélecteur bit 0 à 0 (OSCCLK), DIVRATIO 4:0 à 0
for n in 3 1; do
	o=$(( n * 4 ))
	if cam_lit cmu.cis_clk$n.mux $(printf 0x%08x $((0x1a241010 + o))) && mx=$cv &&
	   cam_lit cmu.cis_clk$n.div $(printf 0x%08x $((0x1a24180c + o))) && dv=$cv &&
	   cam_lit cmu.cis_clk$n.gate $(printf 0x%08x $((0x1a242028 + o))) && gt=$cv &&
	   cam_lit cmu.cis_clk$n.qch $(printf 0x%08x $((0x1a243008 + o))) && qc=$cv; then
		t="sélecteur $(printf 0x%08x $mx), diviseur $(printf 0x%08x $dv), porte $(printf 0x%08x $gt), Q-channel $(printf 0x%08x $qc)"
		if [ $((mx & 1)) = 0 ]; then hz=$(( 26000000 / ((dv & 0x1f) + 1) )); else hz=inconnue; fi
		echo "CIS_CLK${n}_HZ=$hz" >> "$R_CAM"
		if [ "$hz" = 26000000 ]; then ok c$((n == 3 ? 2 : 3)) "CIS_CLK$n à 26 MHz ($t)"
		else ecart c$((n == 3 ? 2 : 3)) "CIS_CLK$n à $hz Hz, pas 26 MHz ($t) : le socle ne réécrit rien sans accord"; fi
	else
		arret c$((n == 3 ? 2 : 3)) "CMU_CMU illisible (CIS_CLK$n)"
	fi
done

# c4 : horloge de I2C_CAM1 (hsi2c@10870000) : sélecteur USER 0x10800140 bit 4
# (0 OSCCLK 26 MHz, 1 CLKCMU_PERIC1_IP), DIVRATIO 0x10801804 bits 3:0 ;
# portes IPCLK 0x1080203c, PCLK 0x10802040, RSTNSYNC 0x1080200c ; QCH 0x10803018
if [ "$N_AR" = 0 ] && cam_lit peric1.i2c_cam1.mux 0x10800140 && mu=$(( (cv >> 4) & 1 )) &&
   cam_lit peric1.i2c_cam1.div 0x10801804 && du=$(( (cv & 15) + 1 )); then
	f=
	for g in rstn:0x1080200c ipclk:0x1080203c pclk:0x10802040 qch:0x10803018; do
		cam_lit peric1.i2c_cam1.${g%%:*} ${g#*:} || { f="$f ${g%%:*} illisible"; continue; }
		[ "${g%%:*}" = qch ] || ! cam_fermee $cv || f="$f ${g%%:*} fermée"
	done
	if [ $mu = 0 ]; then hz=$(( 26000000 / du )); else ip=$(cam_peric1_ip); [ "$ip" -gt 0 ] && hz=$(( ip / du )) || hz=0; fi
	if [ "$hz" -ge 1000000 ] && [ "$hz" -le 400000000 ]; then
		echo "CAM_I2C1_HZ=$hz" >> "$R_CAM"
		[ -z "$f" ] && ok c4 "I2C_CAM1 : CAM_I2C1_HZ=$hz (source $( [ $mu = 0 ] && echo OSCCLK || echo CLKCMU_PERIC1_IP ), /$du), portes ouvertes" ||
			ecart c4 "I2C_CAM1 : CAM_I2C1_HZ=$hz, portes :$f (le pilote i2c-exynos5 ne doit pas démarrer porte fermée)"
	else ecart c4 "I2C_CAM1 : fréquence inconnue ou hors de 1 à 400 MHz ($hz)"; fi
else
	[ "$N_AR" = 0 ] && ecart c4 "CMU_PERIC1 illisible (I2C_CAM1)" || pasfaite c4 "CMU_CMU illisible : I2C_CAM1 non lu"
fi

# c5, c6 : seulement domaine allumé
if [ $pd = 1 ]; then
	f=
	for g in user_mux:0x17000100 busp_div:0x17001804 qch_csis1:0x17003050 qch_pdp_dma:0x1700305c qch_sysmmu:0x17003088 gate_sysmmu:0x17002060; do
		cam_lit isppre.${g%%:*} ${g#*:} || f="$f ${g%%:*}"
	done
	[ -z "$f" ] && ok c5 "CMU_ISPPRE : sélecteur du bus, diviseur, Q-channels CSIS1, PDP_DMA, SysMMU et porte de la SysMMU lus" ||
		ecart c5 "CMU_ISPPRE illisible :$f"
	g=$(awk '$1 == "isppre.gate_sysmmu" { print $3 }' "$R_CAM")
	if [ -z "$g" ]; then ok c6 "SysMMU : porte illisible, non lue"
	elif cam_fermee $((g)); then ok c6 "SysMMU : porte fermée ($g), non lue"
	else
		f= w=
		for r in ctrl:0x17210000 cfg:0x17210004 status:0x17210008 pt_base:0x1721000c version:0x17210034; do
			cam_lit sysmmu.${r%%:*} ${r#*:} && w="$w ${r%%:*}=$(printf 0x%08x $cv)" || f="$f ${r%%:*}"
		done
		c=$(awk '$1 == "sysmmu.ctrl" { print $3 }' "$R_CAM")
		[ -z "$f" ] && ok c6 "SysMMU $( [ $((c & 1)) = 1 ] && echo ACTIVE || echo INACTIVE ) :$w" || ecart c6 "SysMMU illisible :$f"
	fi
else
	ok c5 "CMU_ISPPRE : domaine éteint, non lu"
	ok c6 "SysMMU 0x17210000 : domaine éteint, non lue"
fi

# c7 : la 0.5.2 ne connaît ni le bus du capteur ni le capteur : ce relevé est celui de S-Boot
n=0
for d in "$PROCF"/device-tree/soc*/i2c@10870000 "$PROCF"/device-tree/soc*/csis@17040000 "$PROCF"/device-tree/soc*/*/camera@2d; do [ -e "$d" ] && n=$((n + 1)); done
m=$(grep -cE '^(zcam_s5k_b1lte|i2c_exynos5) ' "$PROCF/modules" 2>/dev/null); m=${m:-0}
if [ "$n" = 0 ]; then ok c7 "ni i2c@10870000, ni csis@17040000, ni camera@2d dans l'arbre ($m module(s) i2c_exynos5/zcam chargé(s))"
else ecart c7 "$n nœud(s) de l'ultra grand-angle dans l'arbre (attendu 0 en 0.5.2)"; fi
echo "# fin" >> "$R_CAM"

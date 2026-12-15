#!/bin/bash
# fragment-socle-build-boot.sh : ce que le socle de la 0.6 demande aux
# fichiers carrefours (scripts/build-boot-b1lte.sh, devices/samsung-beyond1lte/
# layer.sh), livré par le shell 11 pour le shell 1 (docs/versions/06-shells/
# LISEZ-MOI.md, règle 2). Écrit pour ztOS beyond1lte par x13alx, avec Claude
# (Anthropic), 2026-12-14. docs/versions/06-socle.md, sections 5, 15.3 et 18.
#
# Ce fichier se lit avec « . » : il ne définit que des fonctions, de la même
# forme que choix_tmu et controle_dtb_tmu. Elles sont rejouées telles quelles
# par scripts/test-socle-s1s2.sh (partie 5).
#
# SOCLE=0 (défaut) : rien du socle. Ni symbole, ni nœud, ni module, ni mot
# sur la ligne de commande : le BOOT est celui d'avant.
# SOCLE=1, profil root seulement : le pilote d'horloges intégré (sonde sans
# écriture), les nœuds du fichier exynos9820-beyond1lte-socle.dtsi, les
# modules du socle dans OUT/NOM.modules, « regulator_ignore_unused » sur la
# ligne de commande. Sur le téléphone, rien n'est chargé sans le témoin
# /var/lib/ztos/socle.on (zsocle-b1lte) : SOCLE=1 sans témoin ne fait aucune
# écriture.
#
# ---------------------------------------------------------------------------
# À POSER DANS scripts/build-boot-b1lte.sh (repères : les lignes du TMU)
#
# 1. Fonctions : ce fichier, lu avec « . », ou recopié entre « # >>> socle »
#    et « # <<< socle ».
# 2. Choix (après la ligne « TM=$(choix_tmu … ») :
#      SO=$(choix_socle "${SOCLE:-0}" "$PROFILE") || exit 1
#      if [ "$SO" = 1 ]; then echo "SOCLE=1 : horloges CMU_APM intégrées (sonde sans écriture), nœuds ACPM et PMIC ; modules chargés par zsocle-b1lte avec le témoin seulement"
#      else echo "socle absent (SOCLE=0) : zacpm-b1lte seul"; fi
# 3. Correctifs, tous les profils (après « patch-tmu-exynos9820.py ») :
#      python3 -I "$ROOT/scripts/patch-acpm-exynos9820.py" "$SRC"
#      python3 -I "$ROOT/scripts/patch-clk-exynos9820-ztos.py" "$SRC" "$ROOT"
#      python3 -I "$ROOT/scripts/patch-sec-s2mps19.py" "$SRC" "$ROOT"
#    (le troisième : marche S3, lot E ; à poser avec lui).
# 4. Arbre (après la ligne du TMU ; RTC=1 et SOCLE=1 vont ensemble, le socle
#    n'exclut plus zrtc) :
#      [ "$SO" = 0 ] || printf '#include "exynos9820-beyond1lte-socle.dtsi"\n' >> "$E/$DTS"
# 5. Configuration (à côté de « cfg --enable ZTOS_EXYNOS9820_TMU ») :
#      if [ "$SO" = 1 ]; then cfg --enable ZTOS_EXYNOS9820_CLK; else cfg --disable ZTOS_EXYNOS9820_CLK; fi
#    EXYNOS_MBOX, EXYNOS_ACPM_PROTOCOL et MFD_SEC_ACPM sont déjà « m » dans
#    notre .config ; ils ne doivent JAMAIS passer à « y » (intégrés, ils
#    sonderaient sans témoin) : controle_config_socle le vérifie.
# 6. Ligne de commande (avant « cfg --set-str CMDLINE ») :
#      [ "$SO" = 0 ] || CMDLINE="$CMDLINE regulator_ignore_unused"
#    Effet sans témoin : le noyau ne coupe plus à 30 s une sortie allumée et
#    sans utilisateur. Aujourd'hui deux régulateurs existent
#    (regulator-dummy, haptic) : demande R2 du fichier « prêt » (lire l'état
#    de « haptic » avant de construire).
# 7. Contrôles (après ceux du TMU) :
#      controle_config_socle "$KOUT/.config" "$SO" || exit 1
#      controle_cmdline_socle "$CMDLINE" "$SO" || exit 1
#      grep -q "ztos beyond1lte: Exynos 9820 ACPM" "$SRC/drivers/firmware/samsung/exynos-acpm.c" &&
#        grep -q "config ZTOS_EXYNOS9820_CLK" "$SRC/drivers/clk/samsung/Kconfig" ||
#        { echo "socle : un correctif absent de $SRC" >&2; exit 1; }
#    et, après « controle_dtb_tmu » :
#      DTC=$SRC/$KOUT/scripts/dtc/dtc controle_dtb_socle "$DTB" "$SO" || exit 1
# 8. Modules (avant la ligne « ROOT_MODS= ») : avec SOCLE=1 et le profil
#    root, construire et copier dans "$WORK/root-modules/" :
#      make -j"$(nproc)" O=$KOUT drivers/mailbox/exynos-mailbox.ko \
#        drivers/firmware/samsung/acpm-protocol.ko
#    SOCLE_MODS="exynos-mailbox.ko acpm-protocol.ko", ajouté à ROOT_MODS.
#    Jamais dans l'initramfs (ni ALL_MODS ni /lib/modules/zboot).
#    Les modules des marches suivantes sont listés dans le fichier « prêt »
#    du shell 11, lot par lot.
# 9. Marche S6, fréquences des cœurs (06-socle.md section 19) :
#    a. Arbre, après les lignes du TMU et du socle, seulement avec SOCLE=1
#       ET TMU=1 (le fichier cite les points passifs du TMU) :
#         [ "$SO" = 1 ] && [ "$TM" = 1 ] && printf '#include "exynos9820-beyond1lte-dvfs.dtsi"\n' >> "$E/$DTS"
#       SOCLE=1 avec TMU=0 : refusé (ou construit sans S6, au choix du
#       shell 1 ; recommandé : refus, un seul BOOT du socle).
#    b. Configuration : aujourd'hui « cfg --disable CPU_FREQ ». Avec SOCLE=1 :
#         cfg --enable CPU_FREQ --enable CPU_FREQ_GOV_SCHEDUTIL \
#           --enable CPU_FREQ_DEFAULT_GOV_SCHEDUTIL --enable CPU_THERMAL \
#           --enable CPU_FREQ_THERMAL --disable CPUFREQ_DT --disable ARM_SCMI_CPUFREQ
#       et AUCUN pilote cpufreq intégré. Sans SOCLE=1 : inchangé. Sans
#       pilote chargé, le cœur cpufreq intégré ne fait rien (aucune
#       politique, aucun refroidisseur) : controle_config_socle le vérifie.
#    c. controle_dtb_tmu exige aujourd'hui « trips » seul dans chaque zone :
#       avec SOCLE=1, big-thermal et mid-thermal portent aussi
#       « cooling-maps ». À assouplir pour ces deux zones avec SO=1 ; le
#       contenu est vérifié par controle_dtb_dvfs (ci-dessous) :
#         DTC=… controle_dtb_dvfs "$DTB" "$SO" "$TM" || exit 1
#    d. Module hors arbre, comme zrtc (kernel/beyond1lte/rtc) : copier
#       kernel/beyond1lte/cpufreq/ dans le dossier de travail,
#         make -j"$(nproc)" O=$KOUT M=<copie> modules
#       zt_cpufreq_exynos9820.ko et zt_g3d_exynos9820.ko (S6 bis) ajoutés à
#       SOCLE_MODS ; S6 bis demande aussi GPU=1 (controle_dtb_dvfs). Jamais dans
#       l'initramfs. Il demande le correctif ACPM (point 3) dans sa seconde
#       partie : grep -q "ztos beyond1lte: Exynos 9820 DVFS" sur
#       exynos-acpm.c, exynos-acpm-dvfs.c et exynos-acpm-dvfs.h.
#    e. Horloges des capteurs (06-socle.md section 27) : module hors arbre
#       kernel/beyond1lte/clk/ (Kbuild : zt_cis_exynos9820.ko), dans
#       SOCLE_MODS. L'arbre de la caméra (CAM=1, CAM06=1) est inclus APRÈS
#       exynos9820-beyond1lte-socle.dtsi, qui définit SOCLE_CIS_CLK0, 1, 3 :
#       la caméra demande donc SOCLE=1.
# 10. Marches S3 et S5, PMIC et RTC (06-socle.md sections 17 et 20) :
#    a. Correctifs, dans cet ordre, tous les profils (point 3) :
#         python3 -I "$ROOT/scripts/patch-sec-s2mps19.py" "$SRC" "$ROOT"
#         python3 -I "$ROOT/scripts/patch-rtc-s5m-s2mps19.py" "$SRC"
#       patch-acpm-exynos9820.py porte une 3e partie (marque « Exynos 9820
#       PMIC » : mot 3 à 0 dans les commandes PMIC simples) ; contrôle :
#         grep -q "ztos beyond1lte: Exynos 9820 PMIC" "$SRC/drivers/firmware/samsung/exynos-acpm-pmic.c"
#         grep -q "ztos beyond1lte: S2MPS19 RTC" "$SRC/drivers/rtc/rtc-s5m.c"
#    b. Modules : sec-acpm.ko (drivers/mfd) et s2mps19-ztos-regulator.ko
#       (drivers/regulator), à ajouter à la ligne make du point 8 et à
#       SOCLE_MODS. rtc-s5m est intégré (RTC_DRV_S5M=y, déjà) : il ne se lie
#       qu'à la cellule que crée sec-acpm, donc jamais sans témoin. Les
#       fichiers intégrés touchés (sec-common.c, sec-irq.c, rtc-s5m.c) sont
#       recompilés par la construction, comme tout fichier changé.
#    c. RTC_HCTOSYS et RTC_SYSTOHC (=y, « rtc0 ») restent ; décision D2.
#       controle_config_socle vérifie RTC_DRV_S5M=y et RTC_SYSTOHC=y.
# 11. Point critique du TMU à 110 °C (question Q10, 06-socle.md section 24),
#    indépendant du socle. Variable TMU110=0|1. DÉCISION DE MAX du
#    2026-12-14 (13 h 30) : 110 °C. Par défaut, TMU110 suit TMU : 1 avec
#    TMU=1, 0 sans (il n'y a alors pas de zones). TMU110=0 garde 115 °C
#    (retour en arrière, sur demande).
#    a. Choix (après « TM=$(choix_tmu … ») ; TMU110 vide = défaut :
#         T110=$(choix_tmu110 "${TMU110-}" "$TM") || exit 1
#    b. Arbre (après la ligne du TMU) :
#         [ "$T110" = 0 ] || printf '#include "exynos9820-beyond1lte-tmu-110.dtsi"\n' >> "$E/$DTS"
#    c. controle_dtb_tmu exige aujourd'hui « temperature = 115000 » sur les
#       cinq points critiques : la remplacer par la valeur que donne
#         critique_tmu110 "$T110"      (115000 ou 110000)
#       et appeler, après controle_dtb_tmu :
#         DTC=… controle_dtb_tmu110 "$DTB" "$T110" "$TM" || exit 1
#    d. Avec TMU110=0, l'arbre construit est celui d'avant, à l'octet près ;
#       avec le défaut et TMU=1, les cinq points critiques sont à 110 °C et
#       rien d'autre ne change (scripts/test-tmu-110.sh le vérifie).
#
# À POSER DANS devices/samsung-beyond1lte/layer.sh (ou son fragment couche.d)
#      dans_R "$R/usr/local/sbin/zsocle-b1lte" "$R/etc/systemd/system/multi-user.target.wants"
#      chmod 755 "$R/usr/local/sbin/zsocle-b1lte"
#      chmod 644 "$R/etc/modprobe.d/zsocle-b1lte.conf" "$R/etc/systemd/system/zsocle-b1lte.service"
#      ln -sfT /etc/systemd/system/zsocle-b1lte.service "$R/etc/systemd/system/multi-user.target.wants/zsocle-b1lte.service"
#    Contrôle de couche : AUCUN fichier socle.on nulle part dans l'image
#    (le témoin vit dans les données, absent par défaut) ; la liste noire
#    porte bien les modules de modules_socle (ci-dessous).
# ---------------------------------------------------------------------------

# >>> socle
# choix_socle VALEUR PROFIL : affiche 0 (vide ou 0 : rien du socle) ou 1
# (profil root seulement) ; code 1 sinon.
choix_socle() {
	local v=${1:-0} p=${2-}
	case $v:$p in
	0:*) echo 0 ;;
	1:root) echo 1 ;;
	1:*) echo "SOCLE=1 : profil root seulement, pas « ${p:0:20} »" >&2; return 1 ;;
	*) echo "SOCLE=${v:0:20} refusé (0 ou 1)" >&2; return 1 ;;
	esac
}
# modules_socle : les modules que zsocle-b1lte charge, tous sur liste noire
# (overlay/etc/modprobe.d/zsocle-b1lte.conf), un par ligne. rtc_s5m, intégré,
# n'en est pas : il ne se lie qu'à la cellule de sec_acpm.
modules_socle() {
	printf '%s\n' exynos_mailbox acpm_protocol sec_acpm s2mps19_ztos_regulator zt_cpufreq_exynos9820 zt_g3d_exynos9820 zt_cis_exynos9820
}
# controle_config_socle CONFIG SO : SO=0 : pas de pilote d'horloges à nous.
# SO=1 : il est intégré, et les pilotes qui écrivent (boîte aux lettres,
# ACPM, PMIC) sont des modules, jamais intégrés.
controle_config_socle() {
	local c=$1 so=$2 s
	if [ "$so" = 0 ]; then
		grep -q '^CONFIG_ZTOS_EXYNOS9820_CLK=' "$c" && { echo "socle : pilote d'horloges sans SOCLE=1" >&2; return 1; }
		grep -q '^CONFIG_CPU_FREQ=' "$c" && { echo "socle : CPU_FREQ sans SOCLE=1" >&2; return 1; }
		return 0
	fi
	[ "$so" = 1 ] || { echo "socle : SO=$so (0 ou 1)" >&2; return 1; }
	grep -qx 'CONFIG_ZTOS_EXYNOS9820_CLK=y' "$c" || { echo "socle : CONFIG_ZTOS_EXYNOS9820_CLK=y absent" >&2; return 1; }
	for s in EXYNOS_MBOX EXYNOS_ACPM_PROTOCOL MFD_SEC_ACPM; do
		grep -qx "CONFIG_$s=m" "$c" || { echo "socle : CONFIG_$s doit être « m » (intégré, il sonderait sans témoin)" >&2; return 1; }
	done
	# S6 : le cœur cpufreq, schedutil et le refroidissement par les cœurs ;
	# aucun pilote cpufreq intégré (le nôtre est un module hors arbre)
	for s in CPU_FREQ CPU_FREQ_GOV_SCHEDUTIL CPU_FREQ_DEFAULT_GOV_SCHEDUTIL CPU_THERMAL CPU_FREQ_THERMAL \
		RTC_DRV_S5M RTC_SYSTOHC; do
		grep -qx "CONFIG_$s=y" "$c" || { echo "socle : CONFIG_$s=y absent (marches S5, S6)" >&2; return 1; }
	done
	s=$(grep -E '^CONFIG_(CPUFREQ_DT|CPUFREQ_DT_PLATDEV|ARM_SCMI_CPUFREQ|ARM_SCPI_CPUFREQ|ACPI_CPPC_CPUFREQ|ARM_[A-Z0-9_]*CPUFREQ)=' "$c" | head -n1)
	[ -z "$s" ] || { echo "socle : un pilote cpufreq du noyau est activé ($s)" >&2; return 1; }
	return 0
}
# controle_cmdline_socle CMDLINE SO : regulator_ignore_unused une fois avec
# SO=1, jamais sinon ; aucun mot « zboot.socle » (le socle se met en marche
# par son témoin, décision D3).
controle_cmdline_socle() {
	local l=" $1 " so=$2 n
	case $l in *" zboot.socle"*) echo "socle : zboot.socle interdit (le témoin socle.on seul)" >&2; return 1 ;; esac
	n=$(tr ' ' '\n' <<<"$1" | grep -cx regulator_ignore_unused)
	if [ "$so" = 1 ]; then
		[ "$n" = 1 ] || { echo "socle : regulator_ignore_unused absent ou en double avec SOCLE=1" >&2; return 1; }
		case $l in *" clk_ignore_unused "*) ;; *) echo "socle : clk_ignore_unused absent" >&2; return 1 ;; esac
		case $l in *" pd_ignore_unused "*) ;; *) echo "socle : pd_ignore_unused absent" >&2; return 1 ;; esac
	else
		[ "$n" = 0 ] || { echo "socle : regulator_ignore_unused sans SOCLE=1" >&2; return 1; }
	fi
	return 0
}
# controle_dtb_socle DTB SO : relit le DTB construit. SO=0 : aucun nœud du
# socle. SO=1 : les nœuds tels que exynos9820-beyond1lte-socle.dtsi les pose,
# et les règles qui gardent la sonde sans écriture : SRAM sans compatible,
# aucun assigned-clock-rates, sorties du PMIC sans tension, rampe, mode,
# always-on, boot-on, et pas de wakeup-source.
controle_dtb_socle() {
	local b=$1 so=$2 d=${DTC:-dtc} t c n a p x
	command -v fdtget >/dev/null || { echo "socle : fdtget introuvable (paquet device-tree-compiler)" >&2; return 1; }
	t=$("$d" -q -I dtb -O dts "$b" 2>/dev/null) || { echo "socle : $d ne relit pas $b" >&2; return 1; }
	if [ "$so" = 0 ]; then
		for c in samsung,exynos9820-acpm-ipc samsung,exynos9820-cmu-apm samsung,exynos9820-mbox \
			samsung,s2mps19-pmic samsung,exynos9820-acpm-dvfs-clk ztos,exynos9820-cpufreq ztos,exynos9820-cis-clk; do
			grep -q "\"$c\"" <<<"$t" && { echo "socle : un nœud $c sans SOCLE=1" >&2; return 1; }
		done
		fdtget -l "$b" /soc@0 2>/dev/null | grep -qx 'sram@2039000' && { echo "socle : sram@2039000 sans SOCLE=1" >&2; return 1; }
		return 0
	fi
	[ "$so" = 1 ] || { echo "socle : SO=$so (0 ou 1)" >&2; return 1; }
	n=/soc@0/sram@2039000
	[ "$(fdtget -t x "$b" $n reg 2>/dev/null)" = "2039000 30000" ] || { echo "socle : $n reg" >&2; return 1; }
	fdtget "$b" $n compatible >/dev/null 2>&1 && { echo "socle : $n a un compatible (mmio-sram prendrait la zone sans témoin)" >&2; return 1; }
	n=/soc@0/clock-controller@15800000
	[ "$(fdtget -t s "$b" $n compatible 2>/dev/null)" = samsung,exynos9820-cmu-apm ] &&
		[ "$(fdtget -t x "$b" $n reg 2>/dev/null)" = "15800000 8000" ] || { echo "socle : $n" >&2; return 1; }
	n=/soc@0/mailbox@15900000
	[ "$(fdtget -t s "$b" $n compatible 2>/dev/null | tr '\0' ' ')" = "samsung,exynos9820-mbox samsung,exynos850-mbox" ] &&
		[ "$(fdtget -t x "$b" $n reg 2>/dev/null)" = "15900000 1000" ] &&
		[ "$(fdtget -t x "$b" $n clocks 2>/dev/null | cut -d' ' -f2)" = 6 ] &&
		[ "$(fdtget -t s "$b" $n clock-names 2>/dev/null)" = pclk ] || { echo "socle : $n" >&2; return 1; }
	a=/firmware/power-management
	[ "$(fdtget -t s "$b" $a compatible 2>/dev/null)" = samsung,exynos9820-acpm-ipc ] || { echo "socle : $a" >&2; return 1; }
	grep -q 'assigned-clock-rates' <<<"$t" && { echo "socle : assigned-clock-rates présent (une demande de fréquence au démarrage)" >&2; return 1; }
	p=$a/pmic
	if fdtget "$b" $p compatible >/dev/null 2>&1; then
		[ "$(fdtget -t s "$b" $p compatible)" = samsung,s2mps19-pmic ] || { echo "socle : $p" >&2; return 1; }
		fdtget "$b" $p wakeup-source >/dev/null 2>&1 && { echo "socle : $p wakeup-source" >&2; return 1; }
		for n in $(fdtget -l "$b" $p/regulators 2>/dev/null); do
			for x in regulator-min-microvolt regulator-max-microvolt regulator-ramp-delay \
				regulator-initial-mode regulator-always-on regulator-boot-on; do
				fdtget "$b" "$p/regulators/$n" $x >/dev/null 2>&1 &&
					{ echo "socle : $n porte $x (une écriture à l'enregistrement)" >&2; return 1; }
			done
		done
	fi
	return 0
}
# controle_dtb_dvfs DTB SO TM : la marche S6. Sans SOCLE=1 et TMU=1 : ni
# nœud du pilote, ni #cooling-cells sur un cœur, ni cooling-maps. Avec : le
# nœud tel que exynos9820-beyond1lte-dvfs.dtsi le pose (canal, fvmap,
# domaines, PLL, bornes, cœurs), les deux points passifs reliés à leur
# grappe, et rien qui fasse demander une fréquence au démarrage.
controle_dtb_dvfs() {
	local b=$1 so=$2 tm=$3 d=/firmware/power-management/dvfs c z x att got ph cpus
	command -v fdtget >/dev/null || { echo "dvfs : fdtget introuvable" >&2; return 1; }
	if [ "$so" != 1 ] || [ "$tm" != 1 ]; then
		fdtget "$b" $d compatible >/dev/null 2>&1 && { echo "dvfs : nœud $d sans SOCLE=1 et TMU=1" >&2; return 1; }
		for c in 0 1 2 3 4 5 100 101; do
			fdtget "$b" /cpus/cpu@$c '#cooling-cells' >/dev/null 2>&1 && { echo "dvfs : cpu@$c refroidisseur sans SOCLE=1 et TMU=1" >&2; return 1; }
		done
		fdtget "$b" /soc@0/gpu@18500000 '#cooling-cells' >/dev/null 2>&1 && { echo "dvfs : GPU refroidisseur sans SOCLE=1 et TMU=1" >&2; return 1; }
		fdtget -l "$b" / 2>/dev/null | grep -qx opp-table-gpu && { echo "dvfs : opp-table-gpu sans SOCLE=1 et TMU=1" >&2; return 1; }
		for z in $(fdtget -l "$b" /thermal-zones 2>/dev/null); do
			fdtget -l "$b" "/thermal-zones/$z" | grep -qx cooling-maps && { echo "dvfs : $z a des cooling-maps sans SOCLE=1 et TMU=1" >&2; return 1; }
		done
		return 0
	fi
	[ "$(fdtget -t s "$b" $d compatible 2>/dev/null)" = ztos,exynos9820-cpufreq ] &&
		[ "$(fdtget -t x "$b" $d ztos,acpm-channel 2>/dev/null)" = 0 ] &&
		[ "$(fdtget -t x "$b" $d ztos,fvmap 2>/dev/null)" = 29000 ] &&
		[ "$(fdtget -l "$b" $d | tr '\n' ' ')" = "little mid big " ] || { echo "dvfs : $d (compatible, canal 0, fvmap 0x29000, trois grappes)" >&2; return 1; }
	# grappe : domaine PLL mux alt plancher plafond maximum, puis ses cœurs
	while read -r c att cpus; do
		att=${att//,/ }
		got="$(fdtget -t u "$b" $d/$c ztos,domain 2>/dev/null) $(fdtget -t x "$b" $d/$c ztos,pll 2>/dev/null)"
		got="$got $(fdtget -t x "$b" $d/$c ztos,pll-mux 2>/dev/null || echo -) $(fdtget -t x "$b" $d/$c ztos,pll-alt 2>/dev/null || echo -)"
		got="$got $(fdtget -t u "$b" $d/$c ztos,floor-khz 2>/dev/null) $(fdtget -t u "$b" $d/$c ztos,ceiling-khz 2>/dev/null) $(fdtget -t u "$b" $d/$c ztos,max-khz 2>/dev/null)"
		[ "$got" = "$att" ] || { echo "dvfs : grappe $c : « $got », attendu « $att »" >&2; return 1; }
		ph=
		for x in $cpus; do
			[ "$(fdtget -t u "$b" /cpus/cpu@$x '#cooling-cells' 2>/dev/null)" = 2 ] || { echo "dvfs : cpu@$x sans #cooling-cells = 2" >&2; return 1; }
			ph="$ph$(fdtget -t x "$b" /cpus/cpu@$x phandle) "
		done
		[ "$(fdtget -t x "$b" $d/$c cpus 2>/dev/null) " = "$ph" ] || { echo "dvfs : grappe $c : cœurs" >&2; return 1; }
	done <<-'EOF'
	little 2,1d020160,1d021008,1d020100,442000,1053000,1950000 0 1 2 3
	mid 3,1d030120,-,-,507000,1222000,2210000 4 5
	big 4,1d120120,-,-,520000,1378000,2080000 100 101
	EOF
	[ $? = 0 ] || return 1
	# refroidissement : le point passif de BIG et de MID, chacun sa grappe
	while read -r z cpus; do
		x=/thermal-zones/$z-thermal
		[ "$(fdtget -l "$b" $x 2>/dev/null | sort | tr '\n' ' ')" = "cooling-maps trips " ] &&
			[ "$(fdtget -l "$b" $x/cooling-maps | tr '\n' ' ')" = "map0 " ] || { echo "dvfs : $x (trips et une cooling-map)" >&2; return 1; }
		[ "$(fdtget -t s "$b" $x/trips/$z-passif type 2>/dev/null)" = passive ] &&
			[ "$(fdtget -t x "$b" $x/cooling-maps/map0 trip 2>/dev/null)" = "$(fdtget -t x "$b" $x/trips/$z-passif phandle 2>/dev/null)" ] ||
			{ echo "dvfs : $x : la cooling-map ne cite pas le point passif" >&2; return 1; }
		ph=
		for c in $cpus; do ph="$ph$(fdtget -t x "$b" /cpus/cpu@$c phandle) ffffffff ffffffff "; done
		[ "$(fdtget -t x "$b" $x/cooling-maps/map0 cooling-device 2>/dev/null) " = "$ph" ] || { echo "dvfs : $x : refroidisseurs" >&2; return 1; }
	done <<-'EOF'
	big 100 101
	mid 4 5
	EOF
	[ $? = 0 ] || return 1
	for z in little isp; do
		fdtget -l "$b" /thermal-zones/$z-thermal 2>/dev/null | grep -qx cooling-maps && { echo "dvfs : $z-thermal a des cooling-maps" >&2; return 1; }
	done
	# G3D (S6 bis, 06-socle.md section 23) : nœud du pilote, table OPP sans
	# tension, GPU allumé dans l'arbre et INCHANGÉ (horloge fixe, sans table
	# d'OPP : c'est le pilote qui l'y branche, avec le témoin seulement),
	# point passif du G3D relié au GPU
	g=/firmware/power-management/g3d gp=/soc@0/gpu@18500000
	[ "$(fdtget -t s "$b" $g compatible 2>/dev/null)" = ztos,exynos9820-g3d ] &&
		[ "$(fdtget -t u "$b" $g ztos,domain 2>/dev/null) $(fdtget -t x "$b" $g ztos,pll 2>/dev/null) $(fdtget -t u "$b" $g ztos,floor-khz 2>/dev/null) $(fdtget -t u "$b" $g ztos,max-khz 2>/dev/null)" = "10 1a240140 156000 572000" ] &&
		[ "$(fdtget -t x "$b" $g ztos,acpm-channel 2>/dev/null) $(fdtget -t x "$b" $g ztos,fvmap 2>/dev/null) $(fdtget -t u "$b" $g '#clock-cells' 2>/dev/null)" = "0 29000 0" ] &&
		[ "$(fdtget -t x "$b" $g ztos,gpu 2>/dev/null)" = "$(fdtget -t x "$b" $gp phandle 2>/dev/null)" ] &&
		[ "$(fdtget -t x "$b" $g ztos,opp-table 2>/dev/null)" = "$(fdtget -t x "$b" /opp-table-gpu phandle 2>/dev/null)" ] &&
		[ -n "$(fdtget -t x "$b" $g phandle 2>/dev/null)" ] || { echo "dvfs : $g (domaine 10, PLL_G3D, 156 à 572 MHz, GPU, table OPP, phandle)" >&2; return 1; }
	[ "$(fdtget -t s "$b" $gp status 2>/dev/null)" = okay ] || { echo "dvfs : GPU absent de ce BOOT (S6 bis le demande)" >&2; return 1; }
	fdtget "$b" $gp operating-points-v2 >/dev/null 2>&1 && { echo "dvfs : le GPU a une table d'OPP dans l'arbre (le pilote la branche, avec le témoin)" >&2; return 1; }
	[ "$(fdtget -t x "$b" $gp clocks 2>/dev/null)" = "$(fdtget -t x "$b" /clock-g3d phandle 2>/dev/null)" ] || { echo "dvfs : l'horloge du GPU n'est plus l'horloge fixe g3d" >&2; return 1; }
	[ "$(fdtget -t u "$b" $gp '#cooling-cells' 2>/dev/null)" = 2 ] || { echo "dvfs : GPU sans #cooling-cells = 2" >&2; return 1; }
	x=$(fdtget -l "$b" /opp-table-gpu | tr '\n' ' ')
	[ "$x" = "opp-156000000 opp-200000000 opp-260000000 opp-325000000 opp-377000000 opp-433000000 opp-572000000 " ] || { echo "dvfs : opp-table-gpu : $x" >&2; return 1; }
	for c in $x; do
		fdtget "$b" /opp-table-gpu/$c opp-microvolt >/dev/null 2>&1 && { echo "dvfs : $c porte une tension" >&2; return 1; }
	done
	z=/thermal-zones/g3d-thermal
	[ "$(fdtget -t x "$b" $z/cooling-maps/map0 trip 2>/dev/null)" = "$(fdtget -t x "$b" $z/trips/g3d-passif phandle 2>/dev/null)" ] &&
		[ "$(fdtget -t x "$b" $z/cooling-maps/map0 cooling-device 2>/dev/null)" = "$(fdtget -t x "$b" $gp phandle) ffffffff ffffffff" ] ||
		{ echo "dvfs : $z : point passif relié au GPU" >&2; return 1; }
	# rien qui fasse demander une fréquence sans le pilote, ni à sa sonde :
	# une seule table d'OPP (celle du G3D, référencée par le seul pilote)
	x=$("${DTC:-dtc}" -q -I dtb -O dts "$b" 2>/dev/null) || { echo "dvfs : dtc ne relit pas $b" >&2; return 1; }
	grep -qE 'operating-points-v2 =|assigned-clock-rates|opp-microvolt' <<<"$x" && { echo "dvfs : table d'OPP utilisée, tension ou assigned-clock-rates dans l'arbre" >&2; return 1; }
	[ "$(grep -c 'opp-hz' <<<"$x")" = 7 ] || { echo "dvfs : des opp-hz hors de opp-table-gpu" >&2; return 1; }
	return 0
}
# choix_tmu110 VALEUR TM : VALEUR vide = défaut (décision de x13alx : 110 °C),
# c'est-à-dire 1 avec TMU=1 et 0 sans ; 0 ou 1 explicites ; 1 seulement avec
# TMU=1 (les zones n'existent pas sans lui) ; code 1 sinon.
choix_tmu110() {
	local v=${1-} tm=${2:-0}
	[ -n "$v" ] || { [ "$tm" = 1 ] && v=1 || v=0; }
	case $v:$tm in
	0:*) echo 0 ;;
	1:1) echo 1 ;;
	1:*) echo "TMU110=1 : demande TMU=1 (les zones du SoC)" >&2; return 1 ;;
	*) echo "TMU110=${v:0:20} refusé (0 ou 1)" >&2; return 1 ;;
	esac
}
# critique_tmu110 T110 : la température critique attendue, en m°C
critique_tmu110() { [ "${1:-0}" = 1 ] && echo 110000 || echo 115000; }
# controle_dtb_tmu110 DTB T110 TM : relit le DTB. TM=0 : rien à voir. Sinon :
# les cinq points critiques à la valeur choisie, hystérésis 5 °C, type
# critical ; les points passifs inchangés (83, 83, 88 °C) et sous le point
# critique ; aucun autre point « critical » ou « hot ».
controle_dtb_tmu110() {
	local b=$1 v=$2 tm=$3 z c n
	command -v fdtget >/dev/null || { echo "tmu110 : fdtget introuvable" >&2; return 1; }
	case $v in 0|1) ;; *) echo "tmu110 : T110=$v (0 ou 1)" >&2; return 1 ;; esac
	if [ "$tm" != 1 ]; then
		[ "$v" = 0 ] || { echo "tmu110 : T110=1 sans TMU=1" >&2; return 1; }
		return 0
	fi
	c=$(critique_tmu110 "$v")
	for z in big mid little g3d isp; do
		n=/thermal-zones/$z-thermal/trips/$z-critique
		[ "$(fdtget -t s "$b" $n type 2>/dev/null)" = critical ] &&
			[ "$(fdtget -t u "$b" $n temperature 2>/dev/null)" = "$c" ] &&
			[ "$(fdtget -t u "$b" $n hysteresis 2>/dev/null)" = 5000 ] ||
			{ echo "tmu110 : $n : critique $c m°C attendu" >&2; return 1; }
		for n in $(fdtget -l "$b" /thermal-zones/$z-thermal/trips 2>/dev/null); do
			case $n in $z-critique) continue ;; esac
			[ "$(fdtget -t s "$b" /thermal-zones/$z-thermal/trips/$n type 2>/dev/null)" = passive ] &&
				[ "$(fdtget -t u "$b" /thermal-zones/$z-thermal/trips/$n temperature 2>/dev/null)" -lt "$c" ] ||
				{ echo "tmu110 : $z : point $n autre qu'un passif sous $c" >&2; return 1; }
		done
	done
	[ "$(fdtget -t u "$b" /thermal-zones/big-thermal/trips/big-passif temperature) $(fdtget -t u "$b" /thermal-zones/mid-thermal/trips/mid-passif temperature) $(fdtget -t u "$b" /thermal-zones/g3d-thermal/trips/g3d-passif temperature)" = "83000 83000 88000" ] ||
		{ echo "tmu110 : points passifs changés" >&2; return 1; }
	return 0
}
# <<< socle

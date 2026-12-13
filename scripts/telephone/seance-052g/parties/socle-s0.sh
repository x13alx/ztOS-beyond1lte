# Partie « socle-s0 » : relevé S0 du socle de la 0.6 (docs/versions/06-socle.md,
# section 3 et 9), à insérer dans la séance groupée de la 0.5.2. Écrit pour
# ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-12.
# Lue par run.sh. LECTURE SEULE, sans aucune écriture nommée :
#   - devmem en lecture 32 bits, par la garde, dans trois blocs ajoutés pour
#     cette partie (06-socle.md 9.2) : SRAM de l'APM 0x0203c000-0x02068ffc,
#     CMU_APM 0x158000xx-0x158020xx, boîte aux lettres 0x15900010-0x1590002c
#     (registres d'état et de masque, jamais INTGR ni INTCR) ;
#   - le journal du noyau de ce démarrage (lignes « zacpm[…] » laissées par
#     ztouch, le codec et zgov) ; /sys, /proc, /lib/modules.
# N'APPELLE PAS zacpm-b1lte : même « etat » écrit dans la file de la SRAM et
# dans la sonnette. Ne lit PAS la RTC (une lecture fait un RUDR, une écriture
# dans le PMIC). Durée : quelques secondes.
#
# Ce que la partie établit, pour le pilote ACPM de Linux 7.3.7 et le patch
# scripts/patch-acpm-exynos9820.py : la table des canaux à SRAM + 0x7000 telle
# que le pilote la lira (struct acpm_shmem, acpm_chan_shmem, 72 octets par
# canal), et qu'aucune file ne tombe dans les trois premières pages de la SRAM
# (0x02039000-0x0203bfff, qui fautent : exynos9820-beyond1lte-rtc.dtsi) ;
# l'état du masque INTMR1 que la sonde du pilote réécrira (W1) ; l'état des
# portes de CMU_APM, dont celle de la boîte aux lettres (W3).

SRAM=$((0x02039000)) SRAM_TAILLE=$((0x30000)) SRAM_LO=$((0x3000)) INITDATA=$((0x7000))
MBOX=$((0x15900000)) CMU_APM=$((0x15800000))
lit32() { local v; v=$(devmem "$(printf '0x%08x' "$1")" 32 2>/dev/null) || return 1; case $v in 0x*|0X*) echo $((v)) ;; *) return 1 ;; esac; }
dans_sram() { [ "$1" -ge "$SRAM_LO" ] && [ "$1" -lt "$SRAM_TAILLE" ]; }
R=$S/releve-socle-s0-$(date +%Y%m%d-%H%M%S).txt

# s1 : aucun pilote du socle lié ; zacpm en service (zboot.acpm=on)
c=$(cat "$PROCF/cmdline" 2>/dev/null)
l=
for d in exynos-acpm-protocol exynos-mbox sec-pmic-acpm s2mps11-regulator s5m-rtc; do
	ls "$SYSF/bus/platform/drivers/$d" 2>/dev/null | grep -q -- '-\|\.' && l="$l $d"
done
case " $c " in *" zboot.acpm=on "*) a=on ;; *) a=absent ;; esac
if [ -z "$l" ] && [ "$a" = on ]; then ok s1 "aucun pilote du socle lié ; zboot.acpm=on (zacpm-b1lte seul sur l'ACPM)"
else ecart s1 "pilotes liés :${l:- aucun} ; zboot.acpm $a"; fi
m=
for k in firmware/samsung/acpm-protocol mailbox/exynos-mailbox mfd/sec-acpm; do
	ls /lib/modules/"$UNAME_R"/kernel/drivers/$k.ko* > /dev/null 2>&1 || m="$m ${k##*/}"
done
[ -z "$m" ] && ok s2 "modules présents dans /lib/modules/$UNAME_R : acpm-protocol, exynos-mailbox, sec-acpm" ||
	ecart s2 "modules absents de /lib/modules/$UNAME_R :$m (pour information : le BOOT du socle les portera)"

# s3 : la table des canaux, comme acpm_channels_init la lira
{
	echo "# relevé S0 du socle, $(date '+%F %T'), noyau $(boot_courant)"
	echo "# SRAM 0x02039000, initdata +0x7000 ; canal : id rx_rear rx_front rx_base tx_rear tx_front tx_base qlen mlen poll"
} > "$R"
if t=$(lit32 $((SRAM + INITDATA + 8))) && n=$(lit32 $((SRAM + INITDATA + 24))); then
	printf 'initdata chans=0x%x num_chans=%d\n' "$t" "$n" >> "$R"
	if [ "$n" -ge 1 ] && [ "$n" -le 16 ] && dans_sram "$t" && dans_sram $((t + n * 72 - 4)); then
		ok s3 "table des canaux à SRAM+0x$(printf %x "$t"), $n canaux"
		b= p2= dv=
		for i in $(seq 0 $((n - 1))); do
			o=$((SRAM + t + i * 72)) w=
			for j in 0 4 5 6 10 11 12 13 14 17; do v=$(lit32 $((o + j * 4))) || { v=x; b="$b canal $i illisible ;"; }; w="$w $v"; done
			echo "canal$w" >> "$R"
			set -- $w
			[ "$1" = x ] && continue
			for q in "$2" "$3" "$4" "$5" "$6" "$7"; do dans_sram "$q" || b="$b canal $1 : 0x$(printf %x "$q") hors de [0x3000, 0x30000) ;"; done
			[ $(($4 + $8 * $9)) -le "$SRAM_TAILLE" ] && [ $(($7 + $8 * $9)) -le "$SRAM_TAILLE" ] || b="$b canal $1 : file plus grande que la SRAM ;"
			[ "$1" = 2 ] && p2="qlen $8, mlen $9, poll ${10}"
		done
		[ -z "$b" ] && ok s4 "les $n files dans [0x3000, 0x30000) : le pilote ne touchera pas les pages qui fautent" ||
			arret s4 "files :$b (le pilote de Linux ferait une faute : socle à revoir avant tout essai)"
		[ -n "$p2" ] && ok s5 "canal 2 (PMIC) : $p2" || ecart s5 "canal 2 (PMIC) absent de la table"
	else
		arret s3 "table des canaux invraisemblable : chans 0x$(printf %x "$t"), $n canaux"
	fi
else
	ecart s3 "SRAM illisible (garde : blocs du socle ajoutés ? 06-socle.md 9.2)"
fi

# s6 : la boîte aux lettres, registres d'état et de masque
w=
for r in 0x10 0x14 0x18 0x24 0x28 0x2c; do v=$(lit32 $((MBOX + r))) || v=x; w="$w $r=$( [ "$v" = x ] && echo x || printf '0x%08x' "$v")"; done
echo "mailbox$w" >> "$R"
case $w in *=x*) ecart s6 "boîte aux lettres en partie illisible :$w" ;;
*) ok s6 "boîte aux lettres (INTMR0 INTSR0 INTMSR0 0x10-0x18, INTMR1 INTSR1 INTMSR1 0x24-0x2c) :$w ; la sonde du pilote écrira INTMR1=0x0000ffff (W1)" ;; esac

# s7 : CMU_APM, tous les registres que déclare le bloc APM (B0 e4852ec3,
# clk-exynos9820.c l.1585-1633) ; s8 : la porte de la boîte aux lettres
w= x=0
for r in 0x0100 0x0120 0x0140 0x0800 0x1004 0x1008 0x100c 0x1804 0x1808 0x180c $(seq 8192 4 8340); do
	v=$(lit32 $((CMU_APM + r))) || { v=x; x=$((x + 1)); }
	w="$w $(printf '0x%04x' $((r)))=$( [ "$v" = x ] && echo x || printf '0x%08x' "$v")"
done
echo "cmu_apm$w" | tr ' ' '\n' | sed '1!s/^/  /' >> "$R"
[ "$x" = 0 ] && ok s7 "CMU_APM : 48 registres lus, dans $R" || ecart s7 "CMU_APM : $x registre(s) illisible(s)"
g=$(lit32 $((CMU_APM + 0x205c))) && {
	m=$(( (g >> 21) & 1 )) au=$(( (g >> 28) & 1 ))
	[ "$m" = 1 ] || [ "$au" = 1 ] && ok s8 "porte MAILBOX_APM_AP (0x1580205c) = $(printf '0x%08x' "$g") : bit 21 = $m, coupure automatique (bit 28) = $au" ||
		ecart s8 "porte MAILBOX_APM_AP (0x1580205c) = $(printf '0x%08x' "$g") : ni bit 21 ni bit 28 (W3 l'allumera)"
} || ecart s8 "porte 0x1580205c illisible"

# s9 : l'état des sorties tel que le démarrage l'a laissé au journal
k=$(noyau | grep -E 'zacpm\[[a-z]+\]: (tsp_|LDO1[78]M|L19|L27|ldo1[89]|.*vsel)' | tail -n 8)
if [ -n "$k" ]; then
	printf '%s\n' "$k" | sed 's/^/journal /' >> "$R"
	ok s9 "sorties au journal du démarrage : $(printf '%s' "$k" | wc -l) ligne(s), dans $R"
else ecart s9 "aucune ligne zacpm des sorties au journal de ce démarrage"; fi
echo "# fin" >> "$R"

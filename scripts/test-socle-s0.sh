#!/bin/bash
# test-socle-s0.sh : essai à vide de la partie « socle-s0 » de la séance
# groupée (docs/versions/06-socle.md, section 9). Écrit pour ztOS beyond1lte
# par x13alx, avec Claude (Anthropic), 2026-12-12.
#
#   bash scripts/test-socle-s0.sh DOSSIER_DE_LA_SEANCE
#
# DOSSIER_DE_LA_SEANCE : le dossier seance-052g du shell 12 (run.sh,
# commun.sh, garde/). Il est COPIÉ dans un dossier temporaire ; l'original
# n'est pas modifié. Dans la copie : la partie est ajoutée, run.sh l'accepte,
# la garde devmem reçoit les trois blocs du socle (06-socle.md 9.2), et devmem
# est un faux qui lit une table. Rien sur le téléphone, rien dans /sys.
set -u
R=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
SRC=${1:-}
[ -f "$SRC/run.sh" ] && [ -f "$SRC/commun.sh" ] && [ -f "$SRC/garde/devmem" ] ||
	{ echo "usage : bash $0 DOSSIER_DE_LA_SEANCE (run.sh, commun.sh, garde/devmem)"; exit 2; }
T=$(mktemp -d) || exit 1
trap 'rm -rf -- "${T:?}"' EXIT
OK=0 KO=0
ok() { OK=$((OK + 1)); echo "OK  $*"; }
ko() { KO=$((KO + 1)); echo "KO  $*"; }

prepare() {	# prepare : une copie neuve de la séance, avec la partie
	rm -rf -- "${T:?}/s"
	cp -r "$SRC" "$T/s"
	rm -rf -- "${T:?}/s/sortie"
	cp "$R/scripts/telephone/seance-052g/parties/socle-s0.sh" "$T/s/parties/"
	sed -i 's/^avant|systeme|/avant|socle-s0|systeme|/' "$T/s/run.sh"
	# les trois blocs du socle, avant le refus final de la garde
	sed -i 's/^\*) refus "\$@" ;;$/0203[c-f]???|0204????|0205????|0206[0-8]???) ;;\n1580[0-2]???) ;;\n15900010|15900014|15900018|15900024|15900028|1590002c) ;;\n&/' "$T/s/garde/devmem"
	mkdir -p "$T/bin" "$T/sys/bus/platform/drivers/exynos-acpm-protocol" "$T/proc"
	cat > "$T/bin/devmem" <<'EOF'
#!/bin/sh
# faux devmem : « ADRESSE 32 » lit la table, sinon 0
[ $# -eq 2 ] || { echo "faux devmem : écriture refusée ($*)" >&2; exit 1; }
v=$(awk -v a="$1" 'tolower($1) == tolower(a) { print $2 }' "$FAUX_TABLE")
echo "${v:-0x00000000}"
EOF
	chmod +x "$T/bin/devmem"
	echo "x zboot.acpm=on y" > "$T/proc/cmdline"
	: > "$T/proc/interrupts"
}
lance() {	# lance : la partie, sortie dans $T/out
	SG_ID=0 SG_CHEMIN="$T/bin:/usr/bin:/bin" SG_SYS="$T/sys" SG_PROC="$T/proc" SG_RUN="$T/run" \
	SG_ETC="$T/etc" SG_VAR="$T/var" SG_UNAME_R=essai SG_UNAME_V='#103 SMP' SG_TTY=/dev/null \
	FAUX_TABLE="$T/table" bash "$T/s/run.sh" socle-s0 > "$T/out" 2>&1
}
voit() { grep -q -- "$1" "$T/out"; }

# table : initdata à 0x02040000 ; chans = 0x7100 -> 0x02040100 ; 3 canaux
table() {	# table BASE_RX_DU_CANAL_2
	{
		echo "0x02040008 0x00007100"; echo "0x02040018 0x00000003"
		c=0
		for id in 0 2 3; do
			o=$((0x02040100 + c * 72)) b=$((0x8000 + c * 0x1000))
			[ "$id" = 2 ] && b=$1
			w() { printf '0x%08x 0x%08x\n' $((o + $1 * 4)) "$2"; }
			w 0 $id; w 4 $((0x7800 + c * 16)); w 5 $((0x7804 + c * 16)); w 6 $b
			w 10 $((0x7808 + c * 16)); w 11 $((0x780c + c * 16)); w 12 $((b + 0x800))
			w 13 16; w 14 16; w 17 1
			c=$((c + 1))
		done
		echo "0x15900024 0x0000fffb"; echo "0x15900028 0x00000000"
		echo "0x1580205c 0x10200000"
	} > "$T/table"
}

# 1 : cas nominal
prepare; table $((0x9000)); lance
voit 'socle-s0.s1 OK' && ok "s1 : aucun pilote lié, zboot.acpm=on" || ko "s1 : $(grep s0.s1 "$T/out")"
voit 'socle-s0.s3 OK : table des canaux à SRAM+0x7100, 3 canaux' && ok "s3 : table lue" || ko "s3 : $(grep s0.s3 "$T/out")"
voit 'socle-s0.s4 OK' && ok "s4 : files dans la SRAM" || ko "s4 : $(grep s0.s4 "$T/out")"
voit 'socle-s0.s5 OK : canal 2 (PMIC) : qlen 16, mlen 16, poll 1' && ok "s5 : canal 2" || ko "s5 : $(grep s0.s5 "$T/out")"
voit 'socle-s0.s6 OK.*0x24=0x0000fffb' && ok "s6 : INTMR1 relevé" || ko "s6 : $(grep s0.s6 "$T/out")"
voit 'socle-s0.s7 OK : CMU_APM : 48 registres' && ok "s7 : 48 registres de CMU_APM" || ko "s7 : $(grep s0.s7 "$T/out")"
voit 'socle-s0.s8 OK.*bit 21 = 1, coupure automatique (bit 28) = 1' && ok "s8 : porte de la boîte aux lettres" || ko "s8 : $(grep s0.s8 "$T/out")"
voit 'socle-s0.s9 ECART' && ok "s9 : pas de journal des sorties hors du téléphone : ECART" || ko "s9 : $(grep s0.s9 "$T/out")"
voit 'VERDICT socle-s0 ECART' && ok "verdict ECART (s2, s9 attendus hors du téléphone)" || ko "verdict : $(grep VERDICT "$T/out")"
grep -q 'garde devmem : REFUS' "$T/out" && ko "la garde a refusé une lecture : $(grep -m1 REFUS "$T/out")" || ok "aucune lecture refusée par la garde"
f=$(ls "$T"/s/sortie/releve-socle-s0-*.txt 2>/dev/null | head -n 1)
[ -n "$f" ] && [ "$(grep -c '^canal ' "$f")" = 3 ] && [ "$(grep -c '^  0x' "$f")" = 48 ] && ok "relevé : 3 canaux, 48 registres" || ko "relevé incomplet ($f)"

# 2 : une file dans les pages qui fautent : ARRET
prepare; table $((0x2000)); lance
voit 'socle-s0.s4 ARRET.*canal 2 : 0x2000 hors' && ok "s4 : file à 0x2000 : ARRET" || ko "s4 (0x2000) : $(grep s0.s4 "$T/out")"
voit 'VERDICT socle-s0 ARRET' && ok "verdict ARRET" || ko "verdict : $(grep VERDICT "$T/out")"

# 3 : un pilote du socle lié : ECART ; garde sans les blocs : ECART, pas d'écriture
prepare; table $((0x9000)); mkdir -p "$T/sys/bus/platform/drivers/exynos-acpm-protocol/15900000.mailbox"; lance
voit 'socle-s0.s1 ECART : pilotes liés : exynos-acpm-protocol' && ok "s1 : pilote lié vu" || ko "s1 (lié) : $(grep s0.s1 "$T/out")"
prepare; table $((0x9000)); cp "$SRC/garde/devmem" "$T/s/garde/devmem"; lance
voit 'socle-s0.s3 ECART : SRAM illisible' && ok "garde d'origine : SRAM refusée, ECART" || ko "garde d'origine : $(grep s0.s3 "$T/out")"

# 4 : la partie n'écrit jamais : aucun appel à devmem à trois arguments, ni zacpm, ni rtc
p=$R/scripts/telephone/seance-052g/parties/socle-s0.sh
grep -vE '^\s*#' "$p" | grep -qE 'devmem [^|;]* 32 0x|^[^"]*zacpm-b1lte |/dev/rtc|rtc0|(^|[;&|] *)ecrit ' && ko "la partie contient une écriture" || ok "la partie ne contient ni écriture, ni zacpm, ni RTC"
bash -n "$p" && ok "bash -n" || ko "bash -n"

echo "test-socle-s0 : $OK OK, $KO KO"
[ "$KO" = 0 ]

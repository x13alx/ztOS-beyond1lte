#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-11-24, ztOS 0.4
#
# test-panfrost-b1lte : les correctifs panfrost de ztOS 0.4
# (kernel/beyond1lte/panfrost/0001 à 0006) et corrige_panfrost (extraite TELLE
# QUELLE de scripts/build-boot-b1lte.sh, entre ses marques), essayés À VIDE :
# sur une COPIE de drivers/gpu/drm/panfrost des sources d'origine du noyau
# (LINUX_SRC, ~/src/linux-$KVER par défaut, KVER=7.3.7 par défaut, jamais
# modifiées), dans un dossier temporaire effacé à la fin. Rien n'est compilé.
# Série choisie d'après le Makefile de LINUX_SRC (2026-12-02,
# docs/materiel/noyau-7.3.md) : 7.1 → kernel/beyond1lte/panfrost (0001 à 0006) ;
# 7.3 → kernel/beyond1lte/panfrost/7.3 (0001 à 0004 et 0006 rebasés, même code,
# pas de 0005 : panfrost_mmu_init() de la 7.3 active elle-même les
# interruptions de la MMU).
#   1. en-têtes des correctifs (licence GPL-2.0-only, provenance, crédit) ;
#   2. corrige_panfrost : application (sans approximation), marque, deuxième
#      passage sans effet, refus d'une autre série, d'un arbre déjà touché,
#      d'un correctif qui ne s'applique plus (arbre laissé intact) ;
#   3. le code obtenu : compatible exynos9820 avant les génériques, quirk
#      AARCH64_4K, contrôle PMU avant tout accès, TTRX_921 du G76 r0p0,
#      COHERENCY_ENABLE, panfrost_mmu_reset, dry=1 par défaut (0444) et arrêt
#      avant la première écriture ;
#   4. build-boot-b1lte.sh appelle corrige_panfrost au bon endroit.
#
#   bash scripts/test-panfrost-b1lte.sh
set -uo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
KVER=${KVER:-7.3.7}
LINUX_SRC=${LINUX_SRC:-$HOME/src/linux-$KVER}
BB=$SRC/scripts/build-boot-b1lte.sh
[ -f "$LINUX_SRC/drivers/gpu/drm/panfrost/panfrost_drv.c" ] ||
	{ echo "sources du noyau absentes ($LINUX_SRC) : LINUX_SRC=… bash $0" >&2; exit 1; }
SERIE=$(awk '/^VERSION =/ { v = $3 } /^PATCHLEVEL =/ { p = $3 } END { print v "." p }' "$LINUX_SRC/Makefile")
case $SERIE in
7.1) PD=$SRC/kernel/beyond1lte/panfrost; NP=6 ;;
7.3) PD=$SRC/kernel/beyond1lte/panfrost/7.3; NP=5 ;;
*) echo "noyau $SERIE ($LINUX_SRC) : aucune série de correctifs panfrost" >&2; exit 1 ;;
esac
echo "noyau $SERIE : $PD"
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
vrai() {	# vrai DESCRIPTION COMMANDE… : la commande doit réussir
	local d=$1; shift
	if "$@" >"$T/sortie" 2>&1; then echo "OK  $d"; ok=$((ok + 1))
	else echo "KO  $d"; sed 's/^/    /' "$T/sortie"; ko=$((ko + 1)); fi
}
faux() {	# faux DESCRIPTION COMMANDE… : la commande doit échouer
	local d=$1; shift
	if "$@" >"$T/sortie" 2>&1; then echo "KO  $d (accepté)"; ko=$((ko + 1))
	else echo "OK  $d (refusé : $(head -n 1 "$T/sortie"))"; ok=$((ok + 1)); fi
}
arbre() {	# arbre NOM : une copie de panfrost d'origine, dans un faux arbre
	mkdir -p "$T/$1/drivers/gpu/drm"
	cp -r "$LINUX_SRC/drivers/gpu/drm/panfrost" "$T/$1/drivers/gpu/drm/"
	echo "$T/$1"
}
empreinte() { (cd "$1/drivers/gpu/drm/panfrost" && cat ./* | sha256sum | cut -d' ' -f1); }
sed -n '/^# >>> panfrost$/,/^# <<< panfrost$/p' "$BB" > "$T/cp.sh"
[ "$(grep -c '^corrige_panfrost()' "$T/cp.sh")" = 1 ] || { echo "extraction ratée (build-boot-b1lte.sh)"; exit 1; }
cp_() { bash -c '. "$1"; corrige_panfrost "$2" "$3" "$4"' _ "$T/cp.sh" "$@"; }

echo "== 1. en-têtes"
n=$(ls "$PD"/0*.patch | wc -l)
vrai "$NP correctifs (6 sur 7.1 ; 5 sur 7.3, sans 0005)" [ "$n" = "$NP" ]
if [ "$SERIE" = 7.3 ]; then
	vrai "7.3 : pas de 0005" bash -c '! ls "$1"/0005-*.patch 2>/dev/null | grep -q .' _ "$PD"
	for p in "$PD"/000[1-46]-*.patch; do
		vrai "7.3 : ${p##*/} rebasé, même code que celui du 7.1" bash -c '[ "$(grep "^[+-][^+-]" "$1")" = "$(grep "^[+-][^+-]" "$2")" ]' _ "$p" "$SRC/kernel/beyond1lte/panfrost/${p##*/}"
	done
fi
for p in "$PD"/0*.patch; do
	vrai "${p##*/} : 1re ligne « # SPDX-License-Identifier: GPL-2.0-only »" \
		bash -c '[ "$(head -n 1 "$1")" = "# SPDX-License-Identifier: GPL-2.0-only" ]' _ "$p"
done
for p in "$PD"/000[1-5]-*.patch; do
	vrai "${p##*/} : provenance et « Modified for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-11-24, ztOS 0.4: »" \
		bash -c 'grep -q "^# Provenance : " "$1" && grep -qx "# Modified for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-11-24, ztOS 0.4:" "$1"' _ "$p"
done
vrai "0006 : « Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-11-24, ztOS 0.4 »" \
	grep -qx "# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-11-24, ztOS 0.4" "$PD/0006-dry.patch"
vrai "crédits : butztill d8135b2 (0001, 0004, 0005), omnipha 20f4947 (0002), pulpoff e4852ec (0003), beyondx b05e159 (0001)" bash -c '
	grep -q "butztill/s10-linux.*d8135b2\|commit d8135b2" "$1/0001-exynos9820-aarch64-pgtable.patch" && grep -q "b05e159" "$1/0001-exynos9820-aarch64-pgtable.patch" &&
	grep -q "20f4947" "$1/0002-pmu-power-check.patch" && grep -q "e4852ec" "$1/0003-g76-r0p0-ttrx-921.patch" &&
	grep -q "d8135b2" "$1/0004-coherency-enable.patch" && { [ ! -e "$1/0005-mmu-init-interrupts.patch" ] || grep -q "d8135b2" "$1/0005-mmu-init-interrupts.patch"; }' _ "$PD"
vrai "les correctifs ne touchent que drivers/gpu/drm/panfrost" \
	bash -c '! grep -h "^+++ \|^--- " "$1"/0*.patch | grep -v " [ab]/drivers/gpu/drm/panfrost/panfrost_[a-z]*\.[ch]$"' _ "$PD"

echo "== 2. corrige_panfrost"
A=$(arbre a); O=$(empreinte "$A")
vrai "sources d'origine : les $NP s'appliquent (--fuzz=0), marque posée" cp_ "$A" "$PD" "$T/w"
vrai "marque = empreinte de la série" bash -c '[ "$(cat "$1/.ztos-panfrost")" = "$(cat "$2"/0*.patch | sha256sum | cut -d" " -f1)" ]' _ "$A" "$PD"
vrai "aucun fichier .orig ni .rej" bash -c '! ls "$1"/drivers/gpu/drm/panfrost/*.orig "$1"/drivers/gpu/drm/panfrost/*.rej 2>/dev/null | grep -q .' _ "$A"
P1=$(empreinte "$A")
vrai "deuxième passage : rien de refait" cp_ "$A" "$PD" "$T/w"
vrai "deuxième passage : arbre inchangé" [ "$(empreinte "$A")" = "$P1" ]
vrai "les sources d'origine (LINUX_SRC) n'ont pas bougé" bash -c '! grep -q exynos9820 "$1/drivers/gpu/drm/panfrost/panfrost_drv.c"' _ "$LINUX_SRC"
echo autre > "$A/.ztos-panfrost"
faux "marque d'une autre série : refus" cp_ "$A" "$PD" "$T/w"
B=$(arbre b); sed -i 's/{ .compatible = "arm,mali-bifrost", .data = &default_data, },/{ .compatible = "samsung,exynos9820-mali", .data = \&exynos9820_data },\n&/' "$B/drivers/gpu/drm/panfrost/panfrost_drv.c"
faux "panfrost déjà touché sans marque (ex. correctif de beyondx) : refus" cp_ "$B" "$PD" "$T/w"
C=$(arbre c); sed -i 's/^#define hw_issues_g76 0$/#define hw_issues_g76 (0)/' "$C/drivers/gpu/drm/panfrost/panfrost_issues.h"; OC=$(empreinte "$C")
faux "un correctif (0003) qui ne s'applique plus : refus" cp_ "$C" "$PD" "$T/w"
vrai "… et l'arbre est laissé intact (l'essai se fait sur une copie), sans marque" bash -c '[ "$(cd "$1/drivers/gpu/drm/panfrost" && cat ./* | sha256sum | cut -d" " -f1)" = "$2" ] && [ ! -e "$1/.ztos-panfrost" ]' _ "$C" "$OC"
vrai "corrige_panfrost : patch --forward --fuzz=0, essai d'abord" \
	bash -c '[ "$(grep -c -- "--forward --fuzz=0" "$1")" = 2 ] && grep -q "panfrost-essai" "$1"' _ "$T/cp.sh"

echo "== 3. le code obtenu"
F=$A/drivers/gpu/drm/panfrost
fn() { awk -v d="$2" 'index($0, d) == 1 { p = 1 } p { print } p && /^}/ { exit }' "$F/$1"; }
vrai "dt_match : samsung,exynos9820-mali en tête, avant les compatibles génériques" bash -c '
	awk "/^static const struct of_device_id dt_match\\[\\] = \\{/ { p = 1; next } p && /\\.compatible/ { print; exit }" "$1/panfrost_drv.c" |
		grep -qF "{ .compatible = \"samsung,exynos9820-mali\", .data = &exynos9820_data },"' _ "$F"
fn panfrost_drv.c 'static const struct panfrost_compatible exynos9820_data = {' > "$T/data"
vrai "exynos9820_data : AARCH64_4K, contrôle PMU, sans pm_features (pas de runtime PM imposé)" bash -c '
	grep -qx "	.gpu_quirks = BIT(GPU_QUIRK_FORCE_AARCH64_PGTABLE)," "$1" && grep -qx "	.needs_pmu_power_check = true," "$1" && ! grep -q pm_features "$1"' _ "$T/data"
fn panfrost_device.c 'int panfrost_device_init(struct panfrost_device *pfdev)' > "$T/init"
vrai "panfrost_device_init : contrôle PMU AVANT domaine, reset, horloge et iomem" bash -c '
	l() { grep -n "$1" "$2" | head -n 1 | cut -d: -f1; }
	a=$(l "panfrost_check_pmu_power(pfdev)" "$1"); b=$(l "panfrost_pm_domain_init(pfdev)" "$1"); c=$(l "devm_platform_ioremap_resource" "$1")
	[ -n "$a" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ]' _ "$T/init"
fn panfrost_device.c 'static int panfrost_check_pmu_power(struct panfrost_device *pfdev)' > "$T/pmu"
vrai "contrôle PMU : samsung,pmu-syscon obligatoire, bit 0 à 0 → -ENODEV, lecture seule (regmap_read)" bash -c '
	grep -q "\"samsung,pmu-syscon\"" "$1" && grep -q "if (!(status & 1))" "$1" && grep -q -- "-ENODEV" "$1" &&
	grep -q "regmap_read(pmu, args, &status)" "$1" && ! grep -qE "regmap_(write|update)" "$1"' _ "$T/pmu"
vrai "TTRX_921 : erratum, G76 r0p0 (GPU_REV(g76, 0, 0))" bash -c '
	grep -qx "	HW_ISSUE_TTRX_921," "$1/panfrost_issues.h" && grep -qx "	BIT_ULL(HW_ISSUE_TTRX_921))" "$1/panfrost_issues.h" &&
	grep -qx "		GPU_REV(g76, 0, 0))," "$1/panfrost_gpu.c"' _ "$F"
fn panfrost_gpu.c 'void panfrost_gpu_power_off(struct panfrost_device *pfdev)' > "$T/off"
vrai "panfrost_gpu_power_off : nettoyage du L2 AVANT l'extinction des cœurs" bash -c '
	a=$(grep -n "HW_ISSUE_TTRX_921" "$1" | cut -d: -f1); b=$(grep -n "SHADER_PWROFF_LO" "$1" | cut -d: -f1)
	[ -n "$a" ] && [ "$a" -lt "$b" ] && grep -q "GPU_CMD_CLEAN_INV_CACHES" "$1"' _ "$T/off"
fn panfrost_gpu.c 'static void panfrost_gpu_init_quirks(struct panfrost_device *pfdev)' > "$T/quirks"
vrai "COHERENCY_ENABLE écrit (selected_coherency) avec les quirks, donc après chaque reset" bash -c '
	grep -q "gpu_write(pfdev, GPU_COHERENCY_ENABLE," "$1" && grep -q "pfdev->features.selected_coherency);" "$1"' _ "$T/quirks"
fn panfrost_mmu.c 'int panfrost_mmu_init(struct panfrost_device *pfdev)' > "$T/mmu"
if [ "$SERIE" = 7.1 ]; then
	vrai "panfrost_mmu_init : panfrost_mmu_reset avant le return 0" bash -c '
		a=$(grep -n "panfrost_mmu_reset(pfdev);" "$1" | cut -d: -f1); b=$(grep -n "return 0;" "$1" | tail -n 1 | cut -d: -f1)
		[ -n "$a" ] && [ "$a" -lt "$b" ]' _ "$T/mmu"
else
	vrai "panfrost_mmu_init (7.3, d'origine) : panfrost_mmu_enable_interrupts avant le return 0" bash -c '
		a=$(grep -n "panfrost_mmu_enable_interrupts(pfdev);" "$1" | cut -d: -f1); b=$(grep -n "return 0;" "$1" | tail -n 1 | cut -d: -f1)
		[ -n "$a" ] && [ "$a" -lt "$b" ]' _ "$T/mmu"
	vrai "panfrost_mmu_enable_interrupts : MMU_INT_CLEAR et MMU_INT_MASK à ~0" bash -c '
		grep -q "mmu_write(pfdev, MMU_INT_CLEAR, ~0);" "$1" && grep -q "mmu_write(pfdev, MMU_INT_MASK, ~0);" "$1"' _ "$F/panfrost_mmu.c"
fi
vrai "dry : 1 par défaut, non modifiable après chargement (0444), description « 1 (default) »" bash -c '
	grep -qx "static bool dry = true;" "$1" && grep -qx "module_param(dry, bool, 0444);" "$1" &&
	grep -q "^MODULE_PARM_DESC(dry, \"1 (default): " "$1"' _ "$F/panfrost_gpu.c"
fn panfrost_gpu.c 'int panfrost_gpu_init(struct panfrost_device *pfdev)' > "$T/ginit"
vrai "panfrost_gpu_init : « if (dry) » → -ENODEV AVANT le soft reset (première écriture)" bash -c '
	a=$(grep -n "if (dry) {" "$1" | cut -d: -f1); b=$(grep -n "return -ENODEV;" "$1" | head -n 1 | cut -d: -f1)
	c=$(grep -n "panfrost_gpu_soft_reset(pfdev)" "$1" | cut -d: -f1)
	[ -n "$a" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ]' _ "$T/ginit"
fn panfrost_gpu.c 'static void panfrost_gpu_dry_report(struct panfrost_device *pfdev)' > "$T/rapport"
vrai "rapport de dry : lectures seulement (gpu_read), aucune écriture, « STOP »" bash -c '
	[ "$(grep -o "gpu_read(" "$1" | wc -l)" = 11 ] && ! grep -qE "gpu_write|writel|_write\(" "$1" && grep -q "STOP before the first write" "$1"' _ "$T/rapport"
vrai "panfrost_device_init : rien du GPU avant panfrost_gpu_init (pas d'écriture gpu_/mmu_/job_)" bash -c '
	awk "/panfrost_gpu_init\\(pfdev\\)/ { exit } { print }" "$1" | grep -qE "(gpu|mmu|job)_write" && exit 1; exit 0' _ "$T/init"

echo "== 4. build-boot-b1lte.sh"
vrai "corrige_panfrost appelé après les correctifs de brcmfmac, avant le device tree, arrêt sur refus" bash -c '
	l() { grep -n "$1" "$2" | head -n 1 | cut -d: -f1; }
	a=$(l "^python3 -I \"\$ROOT/scripts/patch-brcmfmac-ordering.py\" \"\$SRC\"" "$1")
	b=$(l "^corrige_panfrost \"\$SRC\" \"\$PANFROST\" \"\$WORK\" || exit 1$" "$1"); c=$(l "^echo \"=== device tree ===\"" "$1")
	[ -n "$a" ] && [ -n "$b" ] && [ "$a" -lt "$b" ] && [ "$b" -lt "$c" ]' _ "$BB"
vrai "build-boot-b1lte.sh : syntaxe" bash -n "$BB"

echo "== $ok OK, $ko KO"
[ "$ko" = 0 ]

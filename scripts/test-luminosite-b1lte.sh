#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Written for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic), 2026-12-04
# test-luminosite-b1lte : essai à vide de la luminosité (docs/etudes/etude-luminosite.md,
# voie A, marche L0). Sans root, sans téléphone, sans compilation.
#
# Lancement (WSL, depuis la racine du dépôt) :
#   wsl -e bash scripts/test-luminosite-b1lte.sh
#
#   A la table : bx-bl-table.h est bien celui que produit
#     scripts/mk-bx-bl-table.py ; 512 niveaux, AOR décroissant, dans
#     [0x0014, 0x0BC9] (les extrêmes de Samsung pour le S10), du plancher
#     0x0BC9 au maximum 0x0014, pas égaux de L* ; paquets attendus pour les
#     niveaux 0, 255 et 511 ;
#   B bx-decon.c, lu (pas compilé) : bl_dry=1 par défaut, bx-panel
#     enregistré, seulement F0 / B1 / F7 dans la luminosité, jamais CA, B5,
#     B0 ni lecture DSI, bornes vérifiées avant envoi, déclenchement masqué
#     puis démasqué, verrou, taille 66 × 140 mm ;
#   C controle_luminosite, extrait TEL QUEL de layer.sh, sur une racine posée
#     avec la vraie surcouche, puis sur des pièges ; appelé avec arrêt dans
#     layer.sh et dans build-b1lte-image.sh ; brightnessctl dans packages.txt ;
#   D build-boot-b1lte.sh : backlight.ko construit, copié et dans DECON_MODS ;
#     contrôles CONFIG_BACKLIGHT_CLASS_DEVICE=m et bl_dry.
#
# Complété le 2026-12-04 (branche luminosite-2, docs/etudes/etude-luminosite.md
# sections 7 et 8) :
#   B bx_bl_send attend la fin de l'image qui sort (DECON, puis DSIM au
#     repos, lectures seules) avant les paquets ; un niveau qui la trouve
#     encore en route repart 20 ms plus tard (relance, au plus 25 fois) ;
#   E la cause du curseur qui ne suit plus le doigt, rejouée sur un modèle
#     du temps (scripts/test-luminosite-collision.py) : avant, 0 niveau arrive
#     pendant un glissement ; après, tous ;
#   F la vraie luminosité d'office : zluminosite-b1lte.service et
#     controle_luminosite (pièges : unité absente, modifiée, non liée,
#     /etc/ztos/bl.dry dans l'image, bl_dry nommé ailleurs), l'unité jouée à
#     vide (faux /sys, avec et sans bl.dry) ; build-boot-b1lte.sh : rien
#     dans l'initramfs ni sur la ligne de commande.
#
# Complété le 2026-12-06 (branche luminosite-051, ztOS 0.5.1,
# docs/etudes/etude-luminosite.md 7.2) :
#   B l'attente de DSIM lit l'arrêt des voies de données (DPHY_STATUS, comme
#     le S9), plus LINK_STATUS1 ; 3 essais ; un niveau nouveau part avec la
#     relance en attente ; après 2 envois forcés de suite, plus d'attente ;
#   E l'attente rejouée, 0.5 contre 0.5.1 (images perdues, retard d'un niveau
#     pendant le glissement, retard du niveau du doigt levé).
set -euo pipefail
SRC=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
D=$SRC/kernel/beyond1lte/decon
C=$D/bx-decon.c
H=$D/bx-bl-table.h
L=$SRC/devices/samsung-beyond1lte/layer.sh
RULE=$SRC/devices/samsung-beyond1lte/overlay/etc/udev/rules.d/90-zb1lte-backlight.rules
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
ok=0 ko=0
attendu() {	# attendu oui|non DESCRIPTION COMMANDE…
	local a=$1 d=$2 r; shift 2
	if "$@"; then r=oui; else r=non; fi
	if [ "$r" = "$a" ]; then echo "OK  $d"; ok=$((ok + 1)); else echo "KO  $d (accepté : $r, attendu $a)"; ko=$((ko + 1)); fi
}

echo "== A. table"
python3 "$SRC/scripts/mk-bx-bl-table.py" > "$T/h"
attendu oui "bx-bl-table.h identique à la sortie de mk-bx-bl-table.py" cmp -s "$T/h" "$H"
sed -n '/^static const u16 bx_aor/,/^};/p' "$H" | grep -oE '0x[0-9a-f]{4}' > "$T/aor"
attendu oui "512 valeurs" test "$(grep -c '' "$T/aor")" = 512
attendu oui "BX_BL_LEVELS 512" grep -qP '^#define BX_BL_LEVELS\t\t512$' "$H"
attendu oui "BX_AOR_DARKEST 0x0BC9" grep -qP '^#define BX_AOR_DARKEST\t\t0x0BC9\t' "$H"
attendu oui "BX_AOR_BRIGHTEST 0x0014" grep -qP '^#define BX_AOR_BRIGHTEST\t0x0014\t' "$H"
python3 - "$T/aor" > "$T/py" <<'EOF'
import sys
v = [int(x, 16) for x in open(sys.argv[1]).read().split()]
def lstar(aor):
    y = 1 - aor / 3064
    return 116 * y ** (1 / 3) - 16 if y > 216 / 24389 else y * 903.3
print("borne", all(0x14 <= a <= 0xBC9 for a in v))
print("decroissant", all(b <= a for a, b in zip(v, v[1:])))
print("extremes", v[0] == 0xBC9 and v[-1] == 0x14)
# pas égaux de L* : chaque niveau à au plus un demi-AOR de l'idéal (l'AOR est
# entier : près du plancher, deux niveaux voisins peuvent avoir le même), sauf
# en haut où l'idéal passe sous 20 et la table bute à 20
f = lstar(0xBC9)
def y_of(l):
    return ((l + 16) / 116) ** 3 if l > 8 else l / 903.3
good = True
for i, a in enumerate(v):
    ideal = 3064 * (1 - y_of(f + (100 - f) * i / 511))
    if ideal >= 20:
        good &= abs(a - ideal) <= 0.5 + 1e-9
    else:
        good &= a == 20
print("pas", good)
EOF
for m in borne decroissant extremes pas; do
	attendu oui "table : $m" grep -qx "$m True" "$T/py"
done
paquet() {	# paquet NIVEAU : « B1 hh ll » attendu
	local a; a=$(sed -n "$(($1 + 1))p" "$T/aor"); printf 'B1 %s %s' "${a:2:2}" "${a:4:2}"
}
attendu oui "niveau 0 : B1 0b c9 (plancher, 2 nits de Samsung)" test "$(paquet 0)" = "B1 0b c9"
attendu oui "niveau 511 : B1 00 14 (défaut de Samsung)" test "$(paquet 511)" = "B1 00 14"
p=$(paquet 255)
attendu oui "niveau 255 : $p, entre les deux" test "$p" != "B1 0b c9" -a "$p" != "B1 00 14"

echo "== B. bx-decon.c (lecture)"
code=$(grep -v '^[[:space:]]*\*' "$C" | grep -v '^[[:space:]]*/\*' | grep -v '^[[:space:]]*//')
attendu oui "bl_dry=1 par défaut" grep -qx 'static bool bx_bl_dry = true;' "$C"
attendu oui "bl_dry : paramètre bl_dry" grep -qF 'module_param_named(bl_dry, bx_bl_dry, bool, 0644);' "$C"
attendu oui "bx-panel enregistré" grep -qF 'devm_backlight_device_register(dev, "bx-panel"' "$C"
attendu oui "max_brightness = BX_BL_LEVELS - 1" grep -qF '.max_brightness = BX_BL_LEVELS - 1,' "$C"
attendu oui "aucune écriture au chargement (brightness = max)" grep -qF '.brightness = BX_BL_LEVELS - 1,' "$C"
attendu oui "BACKLIGHT_RAW" grep -qF '.type = BACKLIGHT_RAW,' "$C"
attendu oui "jamais CA, B5, B0 envoyés" bash -c '! grep -qiE "bx_seq\([a-z]+, 0x(CA|B5|B0)\b" <<<"$1"' _ "$code"
attendu oui "aucune lecture DSI (RXFIFO, réponse)" bash -c '! grep -qiE "RXFIFO|DCS_READ|MIPI_DSI_DCS_READ" <<<"$1"' _ "$code"
f=$(sed -n '/^static int bx_panel_brightness(/,/^}/p' "$C")
attendu oui "bx_panel_brightness : bornes avant tout envoi" bash -c 'awk "/BX_AOR_BRIGHTEST \\|\\| aor > BX_AOR_DARKEST/{b=NR} /KEY2_ON/{k=NR} END{exit !(b && k && b<k)}" <<<"$1"' _ "$f"
attendu oui "bx_panel_brightness : seulement F0 (clé), B1, F7 03" bash -c '[ "$(grep -oE "KEY2_ON|KEY2_OFF|0xB1|bx_seq\(priv, 0x[0-9A-F]+" <<<"$1" | tr "\n" " ")" = "0xB1 KEY2_ON bx_seq(priv, 0xF7 KEY2_OFF " ]' _ "$f"
s=$(sed -n '/^static int bx_bl_send(/,/^}/p' "$C")
attendu oui "bx_bl_send : simulation avant tout accès matériel" bash -c 'awk "/bx_bl_dry/{d=NR} /bx_hw_trigger_mask|bx_panel_brightness|bx_wait_shadow_idle/{if(!h)h=NR} END{exit !(d && h && d<h)}" <<<"$1"' _ "$s"
attendu oui "bx_bl_send : « would send » en simulation" grep -qF '"bl: would send B1 %02x %02x, F7 03' <<<"$s"
attendu oui "bx_bl_send : masque, attente, envoi, démasque" bash -c '[ "$(grep -oE "bx_hw_trigger_mask|bx_wait_shadow_idle|bx_panel_brightness\(priv, aor\);|bx_hw_trigger_unmask" <<<"$1" | tail -n 4 | tr "\n" " ")" = "bx_hw_trigger_mask bx_wait_shadow_idle bx_panel_brightness(priv, aor); bx_hw_trigger_unmask " ]' _ "$s"
attendu oui "bx_bl_send : verrou tenu" grep -qF 'lockdep_assert_held(&priv->lock);' <<<"$s"
attendu oui "bx_bl_send : masque, shadow, fin de l'image, envoi, démasque (luminosite-2)" bash -c '[ "$(grep -oE "bx_hw_trigger_mask|bx_wait_shadow_idle|bx_bl_wait_frame_out|bx_panel_brightness\(priv, aor\);|bx_hw_trigger_unmask" <<<"$1" | tail -n 5 | tr "\n" " ")" = "bx_hw_trigger_mask bx_wait_shadow_idle bx_bl_wait_frame_out bx_panel_brightness(priv, aor); bx_hw_trigger_unmask " ]' _ "$s"
attendu oui "bx_bl_send : image encore en route → -EBUSY, rien envoyé" bash -c 'grep -A1 -F "} else if (!force && bx_bl_wait_frame_out(priv)) {" <<<"$1" | grep -qF "ret = -EBUSY;"' _ "$s"
attendu oui "bx_bl_send : force ne saute que l'attente de la fin de l'image ; sans force, l'attente réussie remet bl_forced à 0 (0.5.1)" bash -c '[ "$(grep -c "force" <<<"$1")" = 4 ] && grep -qF "static int bx_bl_send(struct bx_decon *priv, bool force)" <<<"$1" && grep -A1 -F "if (!force)" <<<"$1" | grep -qF "priv->bl_forced = 0;"' _ "$s"
w=$(sed -n '/^static int bx_bl_wait_frame_out(/,/^}/p' "$C")
attendu oui "fin de l'image (0.5.1) : DECON au repos (GLOBAL_CONTROL bit 5) puis DSIM, voies de données à l'arrêt (DPHY_STATUS 3:0)" bash -c '[ "$(grep -oE "DECON_GLOBAL_IDLE_STATUS|DSIM_DPHY_STATUS|DSIM_DPHY_STOP_STATE_DAT|DSIM_LINK" <<<"$1" | tr "\n" " ")" = "DECON_GLOBAL_IDLE_STATUS DSIM_DPHY_STATUS DSIM_DPHY_STATUS DSIM_DPHY_STOP_STATE_DAT DSIM_DPHY_STOP_STATE_DAT " ] && grep -qF "(v & DSIM_DPHY_STOP_STATE_DAT) == DSIM_DPHY_STOP_STATE_DAT," <<<"$1"' _ "$w"
attendu oui "fin de l'image : lectures seules (aucun writel)" bash -c '! grep -q writel <<<"$1"' _ "$w"
attendu oui "fin de l'image : 17 ms au plus (sous une image et le délai TE du DSIM), DSIM 5 ms" bash -c 'grep -qF "20, 17000);" <<<"$1" && grep -qF "10, 5000);" <<<"$1"' _ "$w"
attendu oui "fin de l'image : les deux valeurs gardées pour le journal, DPHY_STATUS lu aussi si DECON occupé" bash -c 'grep -qF "priv->bl_gc = v;" <<<"$1" && [ "$(grep -c "priv->bl_dphy = " <<<"$1")" = 3 ] && grep -qF "priv->bl_dphy = readl_relaxed(priv->dsim + DSIM_DPHY_STATUS);" <<<"$1" && grep -qF "priv->bl_busy = \"DECON\";" <<<"$1" && grep -qF "priv->bl_busy = \"DSIM\";" <<<"$1"' _ "$w"
attendu oui "registres cités : GLOBAL_CONTROL 0x0000 bit 5, DPHY_STATUS 0x001c bits 3:0 (4 voies), sources" bash -c 'grep -qP "^#define DECON_GLOBAL_CONTROL\t\t0x0000$" "$1" && grep -qP "^#define  DECON_GLOBAL_IDLE_STATUS\tBIT\(5\)$" "$1" && grep -qP "^#define DSIM_DPHY_STATUS\t\t0x001c$" "$1" && grep -qP "^#define  DSIM_DPHY_STOP_STATE_DAT\t0xf$" "$1" && grep -qF "regs-decon.h" "$1" && grep -qF "regs-dsim.h l.48" "$1" && grep -qF "data_lane = <4>" "$1" && grep -qF "patch-decon-panel-io.py b05e159 l.58-59" "$1"' _ "$C"
attendu oui "0.5.1 : LINK_STATUS1 n'est plus lu (le bit 26 ne passe à 0 qu'horloge HS coupée)" bash -c '! grep -q "DSIM_LINK" <<<"$1"' _ "$code"
attendu oui "DSIM : 0x001c dans la plage lue (ioremap 0x100)" grep -qF 'devm_ioremap(&pdev->dev, DSIM_PHYS, 0x100);' "$C"
y=$(sed -n '/^static void bx_bl_try(/,/^}/p' "$C")
attendu oui "relance : seulement sur -EBUSY, 20 ms, au plus BX_BL_TRIES" bash -c 'grep -qF "if (ret != -EBUSY) {" <<<"$1" && grep -qF "mod_delayed_work(system_wq, &priv->bl_retry, msecs_to_jiffies(BX_BL_RETRY_MS));" <<<"$1" && grep -qF "if (++priv->bl_tries < BX_BL_TRIES) {" <<<"$1"' _ "$y"
attendu oui "relance (0.5.1) : BX_BL_RETRY_MS 20, BX_BL_TRIES 3, BX_BL_FORCED 2" bash -c 'grep -qP "^#define BX_BL_RETRY_MS\t20$" "$1" && grep -qP "^#define BX_BL_TRIES\t3$" "$1" && grep -qP "^#define BX_BL_FORCED\t2$" "$1"' _ "$C"
attendu oui "relance : rien écran éteint ou masqué" grep -qF 'if (priv->enabled && !backlight_is_blank(priv->bl))' <<<"$y"
attendu oui "relance (0.5.1) : un niveau nouveau pendant une relance en attente ne remet pas le compte à zéro (il part avec elle)" bash -c 'awk "/if \(!again\) \{/{a=NR} /if \(delayed_work_pending\(&priv->bl_retry\)\)/{p=NR} /return;.*the waiting retry sends this level/{r=NR} /priv->bl_tries = 0;/{if(!z)z=NR} END{exit !(a && p && r && z && a<p && p<r && r<z)}" <<<"$1"' _ "$y"
attendu oui "relance (0.5.1) : envoi sans attente quand elle est abandonnée (bl_nowait)" grep -qF 'ret = bx_bl_send(priv, priv->bl_nowait);' <<<"$y"
attendu oui "relance : au dernier essai, les deux registres au journal, puis envoi quand même (comme 0.4.4)" bash -c 'awk "/GLOBAL_CONTROL %08x, DPHY_STATUS %08x\), level %d sent anyway/{m=NR} /priv->bl_gc, priv->bl_dphy, priv->bl->props.brightness/{g=NR} /bx_bl_send\(priv, true\);/{f=NR} END{exit !(m && g && f && m<g && g<f)}" <<<"$1"' _ "$y"
attendu oui "relance (0.5.1) : après BX_BL_FORCED envois forcés de suite, plus d'attente, dit une fois avec les registres" bash -c 'grep -qF "if (++priv->bl_forced >= BX_BL_FORCED && !priv->bl_nowait) {" <<<"$1" && grep -A1 -F "if (++priv->bl_forced >= BX_BL_FORCED" <<<"$1" | grep -qF "priv->bl_nowait = true;" && grep -qF "levels go out without waiting from now on, as in 0.4.4" <<<"$1"' _ "$y"
attendu oui "relance : plus de « not sent », un seul envoi forcé dans le module, bl_nowait jamais remis à false" bash -c '! grep -qF "level %d not sent" "$1" && [ "$(grep -c "bx_bl_send(priv, true);" "$1")" = 1 ] && ! grep -qF "bl_nowait = false" "$1"' _ "$C"
bi=$(sed -n '/^static void bx_backlight_init(/,/^}/p' "$C")
attendu oui "relance : préparée avant bx-panel, annulée avant son retrait (devm après lui)" bash -c 'awk "/INIT_DELAYED_WORK\\(&priv->bl_retry, bx_bl_retry_work\\);/{i=NR} /devm_backlight_device_register/{r=NR} /devm_add_action_or_reset\\(dev, bx_bl_retry_cancel, priv\\)/{a=NR} END{exit !(i && r && a && i<r && r<a)}" <<<"$1"' _ "$bi"
attendu oui "relance : l'annulation attend la fin (cancel_delayed_work_sync)" grep -qF 'cancel_delayed_work_sync(&priv->bl_retry);' "$C"
u=$(sed -n '/^static int bx_bl_update(/,/^}/p' "$C")
attendu oui "update_status : niveau hors bornes refusé (-EINVAL)" grep -qF 'return -EINVAL;' <<<"$u"
attendu oui "update_status : par bx_bl_try (relance comprise)" grep -qF 'bx_bl_try(priv, false);' <<<"$u"
for fn in bx_pipe_enable bx_pipe_disable bx_pipe_update bx_bl_update bx_bl_retry_work; do
	b=$(sed -n "/^static [a-z]* $fn(/,/^}/p" "$C")
	attendu oui "$fn : sous le verrou" bash -c '[ "$(grep -c "mutex_lock(&priv->lock);" <<<"$1")" = 1 ] && [ "$(grep -c "mutex_unlock(&priv->lock);" <<<"$1")" = 1 ]' _ "$b"
done
attendu oui "niveau renvoyé après display on (relancé si une image sortait)" bash -c 'sed -n "/^static void bx_panel_up(/,/^}/p" "$1" | tail -n 5 | tr -d "\n" | grep -qE "bx_bl_send\(priv, priv->bl_nowait\) == -EBUSY\)[[:space:]]*mod_delayed_work\(system_wq, &priv->bl_retry"' _ "$C"
attendu oui "taille 66 × 140 mm" bash -c 'grep -qF "width_mm = 66;" "$1" && grep -qF "height_mm = 140;" "$1" && ! grep -qE "(width|height)_mm = (72|153);" "$1"' _ "$C"
attendu oui "66 × 140 cité depuis releves/06-live.dts" grep -qF 'size = <0x42 0x8c>' "$C"

echo "== C. controle_luminosite"
sed -n '/^# >>> controles-couche$/,/^# <<< controles-couche$/p' "$L" > "$T/f.sh"
grep -q '^controle_luminosite()' "$T/f.sh" || { echo "extraction ratée"; exit 1; }
# shellcheck disable=SC1091
. "$T/f.sh"
UNIT=$SRC/devices/samsung-beyond1lte/overlay/etc/systemd/system/zluminosite-b1lte.service
racine() {	# racine DOSSIER : la règle et l'unité de la surcouche (liée comme
	# le fait want de layer.sh), un faux brightnessctl
	mkdir -p "$1/etc/udev/rules.d" "$1/usr/bin" "$1/usr/lib/modprobe.d" "$1/etc/modprobe.d" \
		"$1/etc/systemd/system/sysinit.target.wants" "$1/etc/ztos" "$1/usr/local/sbin"
	install -m644 "$RULE" "$1/etc/udev/rules.d/90-zb1lte-backlight.rules"
	install -m644 "$UNIT" "$1/etc/systemd/system/zluminosite-b1lte.service"
	ln -sfT /etc/systemd/system/zluminosite-b1lte.service "$1/etc/systemd/system/sysinit.target.wants/zluminosite-b1lte.service"
	printf '\177ELF' > "$1/usr/bin/brightnessctl"; chmod 755 "$1/usr/bin/brightnessctl"
	echo "options panfrost dry=1" > "$1/etc/modprobe.d/zgpu.conf"
}
racine "$T/r0"
attendu oui "racine posée avec la surcouche" controle_luminosite "$T/r0"
p=$T/p1; racine "$p"; rm "$p/usr/bin/brightnessctl"
attendu non "piège : brightnessctl absent" controle_luminosite "$p"
p=$T/p2; racine "$p"; chmod 644 "$p/usr/bin/brightnessctl"
attendu non "piège : brightnessctl non exécutable" controle_luminosite "$p"
p=$T/p3; racine "$p"; rm "$p/etc/udev/rules.d/90-zb1lte-backlight.rules"
attendu non "piège : règle udev absente" controle_luminosite "$p"
p=$T/p4; racine "$p"; ln -sf "$RULE" "$p/etc/udev/rules.d/90-zb1lte-backlight.rules"
attendu non "piège : règle udev en lien" controle_luminosite "$p"
p=$T/p5; racine "$p"; sed -i 's/chmod g+w/chmod 666/' "$p/etc/udev/rules.d/90-zb1lte-backlight.rules"
attendu non "piège : brightness ouvert à tous (666)" controle_luminosite "$p"
p=$T/p6; racine "$p"; echo 'ACTION=="add", SUBSYSTEM=="backlight", RUN+="/usr/bin/chmod 666 /sys%p/brightness"' >> "$p/etc/udev/rules.d/90-zb1lte-backlight.rules"
attendu non "piège : une ligne de plus" controle_luminosite "$p"
p=$T/p7; racine "$p"; echo "options bx_decon bl_dry=0" > "$p/etc/modprobe.d/bx.conf"
attendu non "piège : bl_dry=0 dans /etc/modprobe.d" controle_luminosite "$p"
p=$T/p8; racine "$p"; echo "options bx_decon bl_dry=0" > "$p/usr/lib/modprobe.d/bx.conf"
attendu non "piège : bl_dry=0 dans /usr/lib/modprobe.d" controle_luminosite "$p"
p=$T/p9; racine "$p"; echo "# options bx_decon bl_dry=0 (exemple)" > "$p/etc/modprobe.d/bx.conf"
attendu oui "bl_dry en commentaire seulement : accepté" controle_luminosite "$p"
attendu oui "layer.sh : appelé, arrêt sur refus" \
	bash -c 'grep -A1 -x "controle_luminosite \"\$R\" ||" "$1" | grep -q "^	die \"luminosité : "' _ "$L"
attendu oui "build-b1lte-image.sh : relu sur l'image finie, arrêt sur refus" \
	bash -c 'grep -A1 -x "controle_luminosite \"\$R\" ||" "$1" | grep -q "^	die \"luminosité : "' _ "$SRC/scripts/build-b1lte-image.sh"
attendu oui "packages.txt : brightnessctl" grep -qx brightnessctl "$SRC/devices/samsung-beyond1lte/packages.txt"

echo "== D. build-boot-b1lte.sh"
B=$SRC/scripts/build-boot-b1lte.sh
attendu oui "backlight.ko construit avec drm_dma_helper.ko" grep -qF 'drivers/gpu/drm/drm_dma_helper.ko drivers/video/backlight/backlight.ko ' "$B"
attendu oui "backlight.ko copié" grep -qF 'cp "$KOUT/drivers/video/backlight/backlight.ko"' "$B"
# 0.6, lot M5 (2026-12-14) : avec ou sans la sortie DP (câblage du shell 1)
attendu oui "DECON_MODS : backlight d'abord" grep -qxE '	DECON_MODS="backlight.ko (cec.ko drm_display_helper.ko )?drm_dma_helper.ko (zdp-b1lte.ko )?bx-decon.ko"' "$B"
attendu oui "contrôle CONFIG_BACKLIGHT_CLASS_DEVICE=m" grep -qF "grep -qx 'CONFIG_BACKLIGHT_CLASS_DEVICE=m'" "$B"
attendu oui "contrôle bl_dry=1 (profil root)" grep -qF "grep -qx 'static bool bx_bl_dry = true;'" "$B"
attendu oui "contrôle : ni zdecon ni pre-root ne nomment bl_dry (luminosite-2)" grep -qF "grep -v '^[[:space:]]*#' \"\$B1LTE/zdecon-b1lte.sh\" \"\$B1LTE/pre-root.sh\" | grep -q 'bl_dry' &&" "$B"
attendu oui "contrôle : bl_dry refusé sur la ligne de commande, tous profils" grep -qF 'case " $CMDLINE " in *bl_dry*) echo' "$B"
attendu oui "contrôle : attente de la fin de l'image dans bx-decon.c" grep -qF "grep -q '} else if (!force && bx_bl_wait_frame_out(priv)) {'" "$B"
attendu oui "zdecon et pre-root, tels quels : bl_dry hors commentaires absent" bash -c '! grep -v "^[[:space:]]*#" "$1/zdecon-b1lte.sh" "$1/pre-root.sh" | grep -q bl_dry' _ "$SRC/kernel/beyond1lte"
attendu oui "syntaxe (bash -n)" bash -n "$B"

echo "== E. la cause, rejouée sur un modèle du temps (test-luminosite-collision.py)"
python3 "$SRC/scripts/test-luminosite-collision.py" > "$T/col"
sed 's/^/    /' "$T/col"
res() { sed -n "s/^RESULTAT $1 //p" "$T/col"; }
attendu oui "avant : 0 niveau sur $(res exemple_avant | cut -d/ -f2) arrive pendant un glissement (Ttx 8 ms, dessin 5 ms)" test "$(res exemple_avant | cut -d/ -f1)" = 0
attendu oui "avant : aucun niveau n'arrive quand le dessin est plus court que la sortie d'une image (image à chaque TE)" test "$(res avant_glisse_r_le_ttx_chaque_te)" = 0.000
attendu oui "avant : de même, image seulement si nouvelle" test "$(res avant_glisse_r_le_ttx_si_nouvelle)" = 0.000
attendu oui "avant : le niveau du doigt levé arrive le plus souvent (image seulement si nouvelle : $(res avant_final_si_nouvelle))" \
	bash -c 'n=${1%/*}; t=${1#*/}; [ $((n * 4)) -ge $((t * 3)) ]' _ "$(res avant_final_si_nouvelle)"
attendu oui "après : tous les niveaux arrivent pendant le glissement ($(res exemple_apres))" bash -c '[ "${1%/*}" = "${1#*/}" ]' _ "$(res exemple_apres)"
attendu oui "après : 100 % dans tous les cas balayés (Ttx 4-12 ms, dessin 1-12 ms, brightnessctl 10-80 ms)" test "$(res apres_glisse_min)" = 1.000
attendu oui "après : le niveau du doigt levé arrive toujours" test "$(res apres_final)" = arrive
# 0.5.1 (docs/etudes/etude-luminosite.md 7.2) : l'attente elle-même, 0.5 contre 0.5.1
a() { res "attente_$1"; }
attendu oui "0.5, DSIM jamais au repos : la moitié des images perdues pendant le glissement ($(a 0.5_DSIM_images_min))" \
	bash -c 'awk -v x="$1" "BEGIN{exit !(x <= 0.6)}"' _ "$(a 0.5_DSIM_images_min)"
attendu oui "0.5, DSIM jamais au repos : un niveau du glissement attend la levée du doigt ($(a 0.5_DSIM_retard_max_ms) ms)" test "$(a 0.5_DSIM_retard_max_ms)" -ge 3000
attendu oui "0.5, DSIM jamais au repos : le niveau du doigt levé arrive plus d'une demi-seconde après ($(a 0.5_DSIM_final_max_ms) ms)" test "$(a 0.5_DSIM_final_max_ms)" -ge 500
for at in DSIM DECON; do
	attendu oui "0.5.1, $at jamais au repos : au moins 95 % des images ($(a 0.5.1_${at}_images_min))" \
		bash -c 'awk -v x="$1" "BEGIN{exit !(x >= 0.95)}"' _ "$(a 0.5.1_${at}_images_min)"
	attendu oui "0.5.1, $at jamais au repos : aucun niveau du glissement n'attend plus de 150 ms ($(a 0.5.1_${at}_retard_max_ms) ms)" test "$(a 0.5.1_${at}_retard_max_ms)" -le 150
	attendu oui "0.5.1, $at jamais au repos : le niveau du doigt levé part aussitôt ($(a 0.5.1_${at}_final_max_ms) ms)" test "$(a 0.5.1_${at}_final_max_ms)" -le 1
done
attendu oui "0.5.1, attente qui aboutit : toutes les images, niveau en 30 ms au plus, doigt levé en 15 ms au plus" \
	bash -c '[ "$1" = 1.000 ] && [ "$2" -le 30 ] && [ "$3" -le 15 ]' _ "$(a 0.5.1_ok_images_min)" "$(a 0.5.1_ok_retard_max_ms)" "$(a 0.5.1_ok_final_max_ms)"

echo "== F. la vraie luminosité d'office (zluminosite-b1lte)"
attendu oui "unité : un vrai fichier dans la surcouche" test -f "$UNIT" -a ! -L "$UNIT"
attendu oui "layer.sh : liée dans sysinit.target" grep -qx 'want sysinit.target zluminosite-b1lte' "$L"
p=$T/f1; racine "$p"; rm "$p/etc/systemd/system/zluminosite-b1lte.service"
attendu non "piège : unité absente" controle_luminosite "$p"
p=$T/f2; racine "$p"; rm "$p/etc/systemd/system/sysinit.target.wants/zluminosite-b1lte.service"
attendu non "piège : unité non liée" controle_luminosite "$p"
p=$T/f3; racine "$p"; sed -i 's/echo 0 >/echo 0 >>/' "$p/etc/systemd/system/zluminosite-b1lte.service"
attendu non "piège : unité modifiée (commande)" controle_luminosite "$p"
p=$T/f4; racine "$p"; sed -i '/ConditionPathExists=!\/etc\/ztos\/bl.dry/d' "$p/etc/systemd/system/zluminosite-b1lte.service"
attendu non "piège : unité sans retour par /etc/ztos/bl.dry" controle_luminosite "$p"
p=$T/f5; racine "$p"; echo 'ExecStartPost=/bin/sh -c "echo 1 > /sys/class/backlight/bx-panel/brightness"' >> "$p/etc/systemd/system/zluminosite-b1lte.service"
attendu non "piège : une écriture de plus dans l'unité" controle_luminosite "$p"
p=$T/f6; racine "$p"; touch "$p/etc/ztos/bl.dry"
attendu non "piège : /etc/ztos/bl.dry dans l'image" controle_luminosite "$p"
p=$T/f7; racine "$p"; printf '#!/bin/sh\necho 0 > /sys/module/bx_decon/parameters/bl_dry\n' > "$p/usr/local/sbin/zautre"
attendu non "piège : bl_dry réglé par un autre outil" controle_luminosite "$p"
p=$T/f8; racine "$p"; rm "$p/etc/systemd/system/zluminosite-b1lte.service"; ln -s "$UNIT" "$p/etc/systemd/system/zluminosite-b1lte.service"
attendu non "piège : unité en lien" controle_luminosite "$p"
# l'unité jouée à vide : ses conditions et sa commande, sur un faux /sys et /etc
joue() {	# joue RACINE : rejoue l'unité de RACINE ; écrit « lancé » ou « sauté »
	local r=$1 u=$1/etc/systemd/system/zluminosite-b1lte.service c x
	while IFS= read -r c; do
		case $c in
		'ConditionPathExists=!'*) x=${c#ConditionPathExists=!}; [ ! -e "$r$x" ] || { echo sauté; return; } ;;
		ConditionPathExists=*) x=${c#ConditionPathExists=}; [ -e "$r$x" ] || { echo sauté; return; } ;;
		esac
	done < "$u"
	c=$(sed -n "s/^ExecStart=\/bin\/sh -c '\(.*\)'$/\1/p" "$u")
	sh -c "${c//\/sys\//$r/sys/}"
	echo lancé
}
export -f joue
p=$T/g1; racine "$p"; mkdir -p "$p/sys/module/bx_decon/parameters"; echo Y > "$p/sys/module/bx_decon/parameters/bl_dry"
attendu oui "à vide : lancé, bl_dry passe à 0" bash -c '[ "$(joue "$1")" = lancé ] && [ "$(cat "$1/sys/module/bx_decon/parameters/bl_dry")" = 0 ]' _ "$p"
p=$T/g2; racine "$p"; mkdir -p "$p/sys/module/bx_decon/parameters"; echo Y > "$p/sys/module/bx_decon/parameters/bl_dry"; touch "$p/etc/ztos/bl.dry"
attendu oui "à vide : /etc/ztos/bl.dry → sauté, bl_dry reste Y (simulation)" bash -c '[ "$(joue "$1")" = sauté ] && [ "$(cat "$1/sys/module/bx_decon/parameters/bl_dry")" = Y ]' _ "$p"
p=$T/g3; racine "$p"
attendu oui "à vide : sans bx-decon (simpledrm) → sauté, rien écrit" bash -c '[ "$(joue "$1")" = sauté ] && [ ! -e "$1/sys" ]' _ "$p"
attendu oui "unité : DefaultDependencies=no, avant sysinit.target (avant la session ztMETRO)" bash -c 'grep -qx DefaultDependencies=no "$1" && grep -qx Before=sysinit.target "$1"' _ "$UNIT"

echo "---"
[ "$ko" = 0 ] && echo "TOUT OK ($ok contrôles)" || echo "$ko KO, $ok OK"
[ "$ko" = 0 ]

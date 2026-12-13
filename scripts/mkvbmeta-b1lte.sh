#!/bin/bash
# Le vbmeta de l'installation de ztOS (partition VBMETA du Galaxy S10, de
# 65 536 octets) : vérification et hashtree désactivés (flags 3), signé de
# notre clé, sans aucun descripteur ni propriété.
#
# Fichier COURT, 4 096 octets (--padding_size 4096), décision de x13alx du
# 2026-12-12 : il n'occupe que le début de la partition, et le reste de la
# partition n'est pas réécrit. Le bloc de signature de Samsung
# (« SignerVer03 », 784 octets à l'octet 8 768, posé par le vbmeta de
# Samsung) reste donc en place, comme sous Evolution X : la sauvegarde de
# la partition du 2026-11-21 montre que l'installateur d'Evolution X avait
# écrit 8 192 octets (son vbmeta, 5 568 octets, et des zéros jusqu'à 8 192),
# et que les octets 8 192 à 9 551 étaient restés ceux du vbmeta de Samsung.
# Notre bloc AVB fait 1 920 octets ; le fichier finit à l'octet 4 095, bien
# avant 8 768 (contrôlé). libavb ne lit que les tailles déclarées dans
# l'en-tête : ce qui reste après le fichier n'est pas lu comme du vbmeta.
# Écrit pour ztOS
# beyond1lte, 2026-12-12 (docs/recovery/plan-de-construction.md, section 14 ;
# décision de x13alx : pas de vbmeta d'Evolution X dans l'installation).
# Tourne dans WSL.
#
#   bash scripts/mkvbmeta-b1lte.sh CLE.pem SORTIE.img
#
# CLE : notre clé RSA 4096 (celle de la recovery), HORS DÉPÔT
# (dans le dossier des sauvegardes, à côté des autres clés). Jamais
# dans le dépôt, jamais copiée par ce script.
# AVBTOOL : avbtool 1.4.0 (~/src/avb/avbtool.py, platform/external/avb,
# hors dépôt), le même que pour le pied de la recovery.
#
# Fabriqué par make_vbmeta_image --flags 3 --algorithm SHA256_RSA4096
# --rollback_index 0 --padding_size 4096, puis relu : taille 4 096 (fin avant l'octet 8 768),
# en-tête AVB0, flags 3, indice 0, aucun descripteur, signature vérifiée
# (verify_image). Le fichier n'est écrit à SORTIE qu'après ces contrôles.
# Ce script n'écrit rien sur le téléphone : le flash se fait par Odin, à la
# main, avec l'accord exprès de x13alx (règle 2).
set -euo pipefail
KEY=${1:?usage : mkvbmeta-b1lte.sh CLE.pem SORTIE.img}
OUT=${2:?usage : mkvbmeta-b1lte.sh CLE.pem SORTIE.img}
AVBTOOL=${AVBTOOL:-$HOME/src/avb/avbtool.py}
PART=65536	# partition VBMETA (sda23), relevé du 2026-11-21 et PIT de HWC1
SIZE=4096	# le fichier : le début de la partition seulement (en-tête)
SAMSUNG=8768	# début du bloc SignerVer03 de Samsung dans la partition
av() { python3 -I "$AVBTOOL" "$@"; }

[ -r "$KEY" ] || { echo "clé illisible : $KEY" >&2; exit 1; }
[ "$(av version)" = "avbtool 1.4.0" ] || { echo "avbtool n'est pas la 1.4.0 : $(av version)" >&2; exit 1; }
T=$(mktemp -d)
trap 'rm -rf "${T:?}"' EXIT
av make_vbmeta_image --output "$T/vbmeta.img" --flags 3 --algorithm SHA256_RSA4096 \
	--key "$KEY" --rollback_index 0 --padding_size "$SIZE"

[ "$(stat -c %s "$T/vbmeta.img")" = "$SIZE" ] || { echo "taille différente de $SIZE" >&2; exit 1; }
[ "$SIZE" -le "$SAMSUNG" ] && [ "$SIZE" -le "$PART" ] ||
	{ echo "le fichier déborderait sur le bloc de Samsung (octet $SAMSUNG) ou hors de la partition" >&2; exit 1; }
# fin du bloc AVB = en-tête + authentification + auxiliaire, le reste du fichier à zéro
used=$(( 256 + $(od -An -tu8 --endian=big -j 12 -N 8 "$T/vbmeta.img") + $(od -An -tu8 --endian=big -j 20 -N 8 "$T/vbmeta.img") ))
[ "$used" -le "$SIZE" ] && [ -z "$(tail -c +$((used + 1)) "$T/vbmeta.img" | tr -d '\0' | head -c 1)" ] ||
	{ echo "bloc AVB de $used octets, ou fin du fichier non nulle" >&2; exit 1; }
echo "bloc AVB : octets 0 à $((used - 1)) ; fichier : 0 à $((SIZE - 1)) ; bloc de Samsung à $SAMSUNG, non touché"
[ "$(head -c 4 "$T/vbmeta.img")" = AVB0 ] || { echo "en-tête AVB0 absent" >&2; exit 1; }
av info_image --image "$T/vbmeta.img" > "$T/info"
grep -qx 'Flags:                    3' "$T/info" && grep -qx 'Rollback Index:           0' "$T/info" &&
	grep -qx 'Algorithm:                SHA256_RSA4096' "$T/info" &&
	[ "$(sed -n '/^Descriptors:/,$p' "$T/info" | sed 1d)" = '    (none)' ] ||
	{ cat "$T/info" >&2; echo "info_image : flags, indice, algorithme ou descripteurs non conformes" >&2; exit 1; }
# la clé publique de l'image est celle de CLE
av extract_public_key --key "$KEY" --output "$T/pub"
want=$(sha1sum < "$T/pub" | cut -d' ' -f1)
grep -qx "Public key (sha1):        $want" "$T/info" || { echo "clé publique différente de $KEY" >&2; exit 1; }
av verify_image --image "$T/vbmeta.img" --key "$KEY" > "$T/verify" 2>&1 ||
	{ cat "$T/verify" >&2; echo "verify_image refuse" >&2; exit 1; }
cat "$T/info"
cat "$T/verify"
mv -f "$T/vbmeta.img" "$OUT"
sha256sum "$OUT"
echo "MKVBMETA_OK $OUT ($SIZE octets, flags 3, clé $want)"

#!/bin/bash
# Test de scripts/mkrecovery-b1lte.py sur des fichiers fabriqués ici : aucune
# image du téléphone n'est nécessaire. Écrit pour ztOS beyond1lte, 2026-12-11.
#   bash scripts/test-mkrecovery-b1lte.sh
set -u
D=$(cd "$(dirname "$0")/.." && pwd)
M="python3 -I $D/scripts/mkrecovery-b1lte.py"
T=$(mktemp -d); trap 'rm -rf "${T:?}"' EXIT
KO=0
ok() { echo "OK  $*"; }
ko() { echo "KO  $*"; KO=$((KO + 1)); }
PART=67633152	# 16512 x 4096, taille de RECOVERY relevée par l'autre portage (à confirmer sur le nôtre)

# fabrique une image de référence : ref.py SORTIE VERSION TABLE(0|1|faux)
cat > "$T/ref.py" <<'PY'
import struct, sys
out, version, tab = sys.argv[1], int(sys.argv[2]), sys.argv[3]
page = 2048
pad = lambda b: b + bytes(-len(b) % page)
k, r = b"NOYAU-REF" * 300, b"DISQUE-REF" * 100
dt = b""
if tab != "0":
    magic = bytes.fromhex("d7b7ab1e") if tab == "1" else b"FAUX"
    body = b"\xd0\x0d\xfe\xed" + bytes(508)
    dt = magic + struct.pack(">IIIIIII", 32 + 9 * 32 + len(body), 32, 32, 9, 32, page, 0) + bytes(9 * 32) + body
doff = page + len(pad(k)) + len(pad(r))
h = struct.pack("<8sIIIIIIIIII16s512s32s1024sIQI", b"ANDROID!", len(k), 0x10008000, len(r), 0x11000000,
                0, 0x10f00000, 0x10000100, page, version, 0x18000167, b"SRPRL05B001", b"ref cmdline",
                bytes(32), b"", len(dt), doff if dt else 0, 1648)
open(out, "wb").write(pad(h) + pad(k) + pad(r) + pad(dt))
PY
python3 -I "$T/ref.py" "$T/ref.img" 1 1
python3 -I "$T/ref.py" "$T/ref-sans.img" 1 0
python3 -I "$T/ref.py" "$T/ref-faux.img" 1 faux
python3 -I "$T/ref.py" "$T/ref-v0.img" 0 1
head -c 3000000 /dev/urandom > "$T/noyau"
head -c 5000 /dev/urandom > "$T/disque"

echo "--- faire"
OUT=$($M faire --ref "$T/ref.img" --kernel "$T/noyau" --ramdisk "$T/disque" --cmdline "zboot.recovery=1" \
	--taille-partition $PART -o "$T/r.img" 2>&1) && ok "image faite : $(head -n 1 <<<"$OUT")" || ko "faire : $OUT"
L=$($M lire "$T/r.img" 2>&1); RC=$?
[ $RC = 0 ] && ok "relecture sans écart" || ko "relecture : $L"
grep -q "en-tête : v1, page 2048, noyau 3000000, disque mémoire 5000, second 0" <<<"$L" && ok "en-tête v1, tailles justes" || ko "$L"
grep -q "table jointe : .* 9 entrées" <<<"$L" && ok "table jointe reprise de la référence (9 entrées)" || ko "$L"
grep -q "identifiant : conforme" <<<"$L" && ok "identifiant conforme" || ko "$L"
grep -q "'zboot.recovery=1'" <<<"$L" && ok "ligne de commande posée" || ko "$L"
grep -q "pied de vérification : AUCUN" <<<"$L" && ok "pas de pied (posé ensuite par avbtool)" || ko "$L"
# le noyau, le disque et la table sont bien aux bons endroits, octet pour octet
cmp -s <(dd if="$T/r.img" bs=1 skip=2048 count=3000000 status=none) "$T/noyau" && ok "noyau intact dans l'image" || ko "noyau déplacé"
cmp -s <(dd if="$T/r.img" bs=1 skip=$((2048 + 3000320)) count=5000 status=none) "$T/disque" && ok "disque mémoire intact" || ko "disque déplacé"
[ $(( $(stat -c %s "$T/r.img") % 2048 )) = 0 ] && ok "taille multiple de la page" || ko "taille non alignée"
# sans --cmdline : celle de la référence ; adresses de chargement reprises
$M faire --ref "$T/ref.img" --kernel "$T/noyau" --taille-partition $PART -o "$T/r2.img" >/dev/null 2>&1
$M lire "$T/r2.img" | grep -q "'ref cmdline'" && ok "sans --cmdline : celle de la référence" || ko "cmdline de référence perdue"
cmp -s <(dd if="$T/r2.img" bs=1 skip=12 count=4 status=none) <(dd if="$T/ref.img" bs=1 skip=12 count=4 status=none) && ok "adresse de chargement reprise" || ko "adresse changée"
# même identifiant que l'outil de beyondx (vérifié sur l'image d'origine) quand il n'y a pas de table
python3 -I "$D/scripts/mkboot-v1.py" --ref "$T/ref.img" --kernel "$T/noyau" --ramdisk "$T/disque" -o "$T/b.img" >/dev/null 2>&1
$M lire "$T/b.img" | grep -q "identifiant : conforme" && ok "identifiant : même calcul que mkboot-v1.py" || ko "calcul d'identifiant différent de mkboot-v1.py"
$M lire "$T/b.img" | grep -q "table jointe : AUCUNE" && ok "image de BOOT : pas de table, dit clairement" || ko "table non signalée absente"

echo "--- refus"
refus() { OUT=$($M faire "${@:3}" -o "$T/x.img" 2>&1); RC=$?; [ $RC != 0 ] && grep -q -- "$1" <<<"$OUT" && [ ! -e "$T/x.img" ] && ok "$2" || ko "$2 : code $RC, $OUT"; rm -f "$T/x.img"; }
refus "pas de table matérielle jointe" "référence sans table" --ref "$T/ref-sans.img" --kernel "$T/noyau" --taille-partition $PART
refus "signature d'une dt_table" "référence à table fausse" --ref "$T/ref-faux.img" --kernel "$T/noyau" --taille-partition $PART
refus "attendu v1" "référence en v0" --ref "$T/ref-v0.img" --kernel "$T/noyau" --taille-partition $PART
refus "pas une image de démarrage" "référence quelconque" --ref "$T/noyau" --kernel "$T/noyau" --taille-partition $PART
refus "laisser 1048576 octets au pied" "image trop grande pour la partition" --ref "$T/ref.img" --kernel "$T/noyau" --taille-partition 4000000
: > "$T/vide"; refus "noyau vide" "noyau vide" --ref "$T/ref.img" --kernel "$T/vide" --taille-partition $PART
refus "plus de 511 octets" "ligne de commande trop longue" --ref "$T/ref.img" --kernel "$T/noyau" --cmdline "$(head -c 600 /dev/zero | tr '\0' a)" --taille-partition $PART

echo "--- lire : altérations et pied"
cp "$T/r.img" "$T/alt.img"; printf 'X' | dd of="$T/alt.img" bs=1 seek=5000 conv=notrunc status=none
$M lire "$T/alt.img" >/dev/null 2>&1; [ $? = 1 ] && ok "un octet changé : identifiant non conforme, code 1" || ko "altération non vue"
# une partition de vérification et un pied fabriqués (flags = 3, comme sous Evolution X)
python3 -I - "$T" $PART <<'PY'
import struct, sys
t, part = sys.argv[1], int(sys.argv[2])
vb = bytearray(256); vb[0:4] = b"AVB0"; struct.pack_into(">I", vb, 28, 0); struct.pack_into(">I", vb, 120, 3)
open(t + "/vbmeta.img", "wb").write(vb)
vb2 = bytearray(256); vb2[0:4] = b"AVB0"; struct.pack_into(">I", vb2, 28, 2); struct.pack_into(">Q", vb2, 72, 1032)
struct.pack_into(">Q", vb2, 112, 1)
img = bytearray(open(t + "/r.img", "rb").read()); n = len(img)
img += bytes(-len(img) % 4096); voff = len(img); img += vb2; img += bytes(part - 64 - len(img))
img += b"AVBf" + struct.pack(">IIQQQ", 1, 0, n, voff, 256) + bytes(28)
open(t + "/r-pied.img", "wb").write(img)
PY
L=$($M lire "$T/vbmeta.img")
grep -q "flags = 3 (hashtree désactivé, vérification désactivée)" <<<"$L" && ok "vbmeta : flags = 3 lu et expliqué" || ko "$L"
grep -q "algorithme : aucun" <<<"$L" && ok "vbmeta : non signé" || ko "$L"
L=$($M lire "$T/r-pied.img" --taille-partition $PART)
grep -q "pied de vérification : présent (version 1.0), image d'origine $(stat -c %s "$T/r.img") octets" <<<"$L" && ok "pied lu à la fin de la partition" || ko "$L"
grep -q "algorithme : SHA256_RSA4096 ; clé publique : 1032 octets ; indice de retour arrière : 1" <<<"$L" && ok "pied : algorithme, clé, indice" || ko "$L"
grep -q "flags = 0 (vérification active)" <<<"$L" && ok "pied : flags = 0" || ko "$L"
$M lire "$T/r.img" --taille-partition $PART | grep -q "pas la taille de la partition" && ok "fichier plus court que la partition : pied non cherché, dit" || ko "taille non signalée"

echo
[ "$KO" = 0 ] && echo "MKRECOVERY_OK" || { echo "$KO KO"; exit 1; }

#!/usr/bin/env python3
# extraire-correctif-hub : fabrique le correctif en RAM du hub BCM4775
# (« bbd_patch ») depuis l'arbre de Samsung, HORS du dépôt. Écrit pour ztOS
# beyond1lte, 2026-12-06 (marche H0, docs/etudes/etude-capteurs-plan.md 1.1 et
# docs/etudes/etude-gps.md E-G4).
#
#   scripts/extraire-correctif-hub.py SORTIE [SAM] [COMMIT]
#
#   SORTIE : fichier à écrire (refusé s'il est dans le dépôt : décision D3 de
#            capteurs-etude.md, le micrologiciel du hub n'y entre jamais).
#   SAM    : arbre git de Samsung (défaut ~/src/samsung-ref/k9820).
#   COMMIT : défaut a412cfa (celui cité par toutes nos études).
#
# Source : SAM drivers/sensorhub/brcm/bbdpl/r_os/bbd_patch_file_beyond.h, la
# variante « bbd_current » que choisit get_patch_version() pour ap_type 1 et la
# révision 26 (etude-capteurs-plan.md 1.1, prouvé). Le fichier est une suite de
# chaînes C ; leur concaténation est le texte que lit /dev/bbd_patch chez
# Samsung et request_firmware() dans le pilote de B0 (bcm4775-shub.c,
# shub_parse_patch : <AsicVersion=…>, <PatchAddress=…>, <BlobLength=…>,
# <Blob=hex>).
#
# Contrôles, tous bloquants (rien n'est écrit au moindre écart) :
#   en-tête : FormatVersion 0x00010003, AsicVersion 0x004775B0 (R2 de PL),
#             BlobLength 445094, PatchAddress 0x00800161, Name bcm_sensorhub_a1 ;
#   blob    : exactement BlobLength octets en hexadécimal, terminé par « > » ;
#   enregistrements : le blob est une suite de [0xF1][le16 n][4 octets
#             d'adresse][n-4 octets], qui le couvre exactement (c'est ce que
#             découpe shub_download() de B0) ;
#   empreinte SHA-256 du texte produit, affichée (à reporter dans le journal).
# Variables d'essai : ZT_CORRECTIF_SOURCE (fichier .h à la place de git show),
# ZT_DEPOT (racine du dépôt à protéger, défaut : celle de ce script).
import hashlib
import os
import re
import subprocess
import sys
from pathlib import Path

CHEMIN = 'drivers/sensorhub/brcm/bbdpl/r_os/bbd_patch_file_beyond.h'
ATTENDU = {
    'FormatVersion': '0x00010003',
    'AsicVersion': '0x004775B0',
    'BlobLength': '445094',
    'PatchAddress': '0x00800161',
    'Name': 'bcm_sensorhub_a1',
}


def die(msg):
    print('extraire-correctif-hub: ' + msg, file=sys.stderr)
    sys.exit(1)


def lire_source(sam, commit):
    f = os.environ.get('ZT_CORRECTIF_SOURCE')
    if f:
        return Path(f).read_bytes().decode('ascii')
    r = subprocess.run(['git', '-C', str(sam), 'show', f'{commit}:{CHEMIN}'],
                       capture_output=True)
    if r.returncode:
        die(f'git show {commit}:{CHEMIN} : ' + r.stderr.decode(errors='replace').strip())
    return r.stdout.decode('ascii')


def concatener(src):
    """Concatène les chaînes C ; seul échappement admis : \\n."""
    morceaux = []
    for n, ligne in enumerate(src.splitlines(), 1):
        ligne = ligne.strip()
        if not ligne:
            continue
        m = re.fullmatch(r'"((?:[^"\\]|\\n)*)"', ligne)
        if not m:
            die(f'ligne {n} : pas une chaîne C simple')
        morceaux.append(m.group(1).replace('\\n', '\n'))
    return ''.join(morceaux)


def controler(texte):
    for cle, val in ATTENDU.items():
        trouve = re.findall(r'<' + cle + r'=([^>\n]*)>', texte)
        if trouve != [val]:
            die(f'{cle} : {trouve!r}, attendu [{val!r}]')
    i = texte.find('<Blob=')
    if i < 0 or texte.count('<Blob=') != 1:
        die('<Blob= absent ou en double')
    fin = texte.find('>', i)
    if fin < 0 or texte[fin + 1:].strip():
        die('blob non terminé par « > », ou texte après lui')
    hexa = re.sub(r'\s', '', texte[i + 6:fin])
    if not re.fullmatch(r'[0-9A-Fa-f]*', hexa) or len(hexa) % 2:
        die('blob : caractère non hexadécimal ou nombre impair de chiffres')
    blob = bytes.fromhex(hexa)
    if len(blob) != int(ATTENDU['BlobLength']):
        die(f'blob de {len(blob)} octets, BlobLength {ATTENDU["BlobLength"]}')
    k = nrec = 0
    while k < len(blob):
        if blob[k] != 0xF1 or k + 7 > len(blob):
            die(f'enregistrement {nrec} à {k} : pas de 0xF1')
        n = int.from_bytes(blob[k + 1:k + 3], 'little')
        if n < 4 or k + 3 + n > len(blob):
            die(f'enregistrement {nrec} à {k} : longueur {n}')
        k += 3 + n
        nrec += 1
    return nrec


def main():
    if not 2 <= len(sys.argv) <= 4:
        die('usage : extraire-correctif-hub.py SORTIE [SAM] [COMMIT]')
    sortie = Path(sys.argv[1]).resolve()
    sam = Path(sys.argv[2] if len(sys.argv) > 2 else Path.home() / 'src/samsung-ref/k9820')
    commit = sys.argv[3] if len(sys.argv) > 3 else 'a412cfa'
    depot = Path(os.environ.get('ZT_DEPOT', Path(__file__).resolve().parent.parent)).resolve()
    if sortie == depot or depot in sortie.parents:
        die(f'{sortie} est dans le dépôt : refusé (D3, jamais de micrologiciel dans le dépôt)')
    texte = concatener(lire_source(sam, commit))
    nrec = controler(texte)
    donnees = texte.encode('ascii')
    sortie.parent.mkdir(parents=True, exist_ok=True)
    tmp = sortie.with_name(sortie.name + '.tmp')
    tmp.write_bytes(donnees)
    os.replace(tmp, sortie)
    print(f'CORRECTIF_OK {sortie} octets={len(donnees)} blob={ATTENDU["BlobLength"]} '
          f'enregistrements={nrec} sha256={hashlib.sha256(donnees).hexdigest()}')


if __name__ == '__main__':
    main()

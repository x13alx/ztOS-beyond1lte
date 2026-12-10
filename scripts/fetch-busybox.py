#!/usr/bin/env python3
"""Récupère le busybox statique arm64 de l'initramfs, avec une chaîne de
confiance complète.

  fetch-busybox.py <fichier de destination>

Écrit pour ztOS beyond1lte (novembre 2026), sur le modèle de
scripts/build/fetch_busybox.py du portage S9+ (utilisé par omonullos-beyondx),
qui vérifie le paquet contre l'index mais pas la signature de l'index. Ici :

  1. InRelease de la suite (noble-updates, sinon noble) : signature vérifiée
     par gpgv avec /usr/share/keyrings/ubuntu-archive-keyring.gpg ; seul le
     texte signé est lu ensuite ;
  2. main/binary-arm64/Packages.gz : taille et SHA-256 comparés à ceux
     d'InRelease ;
  3. le paquet busybox-static : taille et SHA-256 comparés à ceux de
     Packages.gz ;
  4. bin/busybox extrait (dpkg-deb), contrôlé : ELF 64 bits, aarch64, sans
     interpréteur (statique).

Le moindre écart arrête tout. UBUNTU_MIRROR remplace le miroir (par défaut
http://ports.ubuntu.com/ubuntu-ports ; le HTTP suffit puisque tout est vérifié).
"""
import gzip
import hashlib
import os
import struct
import subprocess
import sys
import tempfile
import urllib.request
from pathlib import Path

MIRROR = os.environ.get("UBUNTU_MIRROR", "http://ports.ubuntu.com/ubuntu-ports").rstrip("/")
KEYRING = "/usr/share/keyrings/ubuntu-archive-keyring.gpg"
SUITES = ("noble-updates", "noble")
INDEX = "main/binary-arm64/Packages.gz"
PACKAGE = "busybox-static"


def fetch(url):
    with urllib.request.urlopen(url, timeout=120) as r:
        return r.read()


def die(msg):
    sys.exit(f"fetch-busybox: {msg}")


def signed_release(suite, tmp):
    raw = fetch(f"{MIRROR}/dists/{suite}/InRelease")
    path = Path(tmp) / f"{suite}.InRelease"
    path.write_bytes(raw)
    out = Path(tmp) / f"{suite}.Release"
    r = subprocess.run(["gpgv", "--keyring", KEYRING, "--output", str(out), str(path)],
                       capture_output=True, text=True)
    if r.returncode != 0:
        die(f"signature d'InRelease ({suite}) refusée par gpgv :\n{r.stderr}")
    good = [l for l in r.stderr.splitlines() if "Good signature" in l or "Bonne signature" in l]
    print(f"InRelease {suite} : signature valide ({good[0].strip() if good else 'gpgv OK'})")
    return out.read_text()


def sha256_entry(release, name):
    section = False
    for line in release.splitlines():
        if line.startswith("SHA256:"):
            section = True
            continue
        if section:
            if not line.startswith(" "):
                break
            h, size, path = line.split()
            if path == name:
                return h, int(size)
    die(f"{name} absent de la section SHA256 d'InRelease")


def checked(data, sha, size, what):
    if len(data) != size or hashlib.sha256(data).hexdigest() != sha:
        die(f"{what} : taille ou SHA-256 différents de l'index signé")
    print(f"{what} : SHA-256 conforme ({sha[:16]}…)")
    return data


def main():
    if len(sys.argv) != 2:
        die("usage : fetch-busybox.py <destination>")
    dest = Path(sys.argv[1])
    with tempfile.TemporaryDirectory() as tmp:
        for suite in SUITES:
            release = signed_release(suite, tmp)
            sha, size = sha256_entry(release, INDEX)
            index = gzip.decompress(checked(fetch(f"{MIRROR}/dists/{suite}/{INDEX}"), sha, size,
                                            f"{suite}/{INDEX}"))
            fields = None
            for stanza in index.decode("utf-8", "replace").split("\n\n"):
                f = dict(l.split(": ", 1) for l in stanza.splitlines()
                         if ": " in l and not l.startswith(" "))
                if f.get("Package") == PACKAGE:
                    fields = f
                    break
            if fields:
                break
        else:
            die(f"{PACKAGE} introuvable")
        print(f"{PACKAGE} {fields['Version']} ({suite})")
        deb = checked(fetch(f"{MIRROR}/{fields['Filename']}"), fields["SHA256"], int(fields["Size"]),
                      Path(fields["Filename"]).name)
        debp = Path(tmp) / "bb.deb"
        debp.write_bytes(deb)
        root = Path(tmp) / "root"
        subprocess.run(["dpkg-deb", "-x", str(debp), str(root)], check=True)
        bins = [p for p in (root / "usr/bin/busybox", root / "bin/busybox") if p.is_file()]
        if not bins:
            die("busybox absent du paquet")
        elf = bins[0].read_bytes()
    # ELF64 little-endian, e_machine 183 (aarch64), pas de PT_INTERP (statique)
    if elf[:4] != b"\x7fELF" or elf[4] != 2 or elf[5] != 1:
        die("bin/busybox n'est pas un ELF 64 bits little-endian")
    if struct.unpack_from("<H", elf, 18)[0] != 183:
        die("bin/busybox n'est pas un binaire aarch64")
    phoff, = struct.unpack_from("<Q", elf, 32)
    phentsize, phnum = struct.unpack_from("<HH", elf, 54)
    for i in range(phnum):
        if struct.unpack_from("<I", elf, phoff + i * phentsize)[0] == 3:
            die("bin/busybox a un interpréteur : il n'est pas statique")
    dest.write_bytes(elf)
    dest.chmod(0o755)
    print(f"{dest} : {len(elf):,} octets, aarch64 statique, sha256 {hashlib.sha256(elf).hexdigest()}")


main()

# SPDX-License-Identifier: GPL-2.0
# zmodemd : démarrage du modem par notre programme, à la place de cbd.
# ztOS beyond1lte, 0.5.2, 2026-12-12.
#
# Ordre : celui de cpboot.py (pulpoff/linux-beyond0lte e4852ec3, lu en
# entier, 93 l.), qui est celui de cbd observé sous Android (MODEM-SPEC.md)
# et a trois appels de sécurité ; pas celui de vendor.c (libsamsung-ipc,
# deux appels, autre génération : docs/reference/11, section 7).
# Morceaux de 62 Kio comme cbd (vendor.c VENDOR_CHUNK_SIZE ; MODEM-SPEC.md :
# MAIN en ~630 envois). Commandes et structures : celles de notre module
# (modem_prj.h de BX b05e159 l.58-109, 145-156 ; docs/reference/11 §6-7).
#
# Écritures matérielles : aucune ici. Ce sont les ioctl de notre module qui
# écrivent (mailbox, AP2CP_CFG, SMC, PMU : etude-modem.md 15.2, lignes 1 à 7,
# prouvées en séance 2 avec cbd et sys_rev=0xaa). Avec le module en sim=1,
# rien n'est écrit et la poignée de main échoue : c'est l'essai T2.
import ctypes
import fcntl
import os
import select
import struct


def _io(nr):
    return (ord('o') << 8) | nr


MODEM_ON, MODEM_OFF, MODEM_RESET = _io(0x19), _io(0x20), _io(0x21)
MODEM_BOOT_ON, MODEM_BOOT_OFF = _io(0x22), _io(0x23)
MODEM_STATUS, MODEM_DL_START = _io(0x27), _io(0x28)
XMIT_BOOT, SECURITY_REQ = _io(0x40), _io(0x53)

HORS_LIGNE, PLANTE_RAZ, PLANTE_SORTIE, DEMARRAGE, EN_LIGNE = 0, 1, 2, 3, 4
ETAT_NOM = {0: 'hors ligne', 1: 'plante (remise a zero)', 2: 'plante (vidage)',
            3: 'demarrage', 4: 'en ligne', 5: 'reconstruction NV', 6: 'chargeur fini',
            7: 'carte inseree', 8: 'carte retiree', 9: 'plante (chien de garde)'}

MORCEAU = 62 * 1024
TAILLE_RADIO = 52428800          # PARTNAME radio, etude-modem.md 1.3
TAILLE_NV = 0x100000             # entrée NV de la TOC du S10 (etude-modem.md 1.3)
TOC_NOMS = ('TOC', 'BOOT', 'MAIN', 'VSS', 'NV', 'OFFSET')


class ErreurDemarrage(Exception):
    pass


def lit_toc(tete):
    """Entrées de 32 octets : nom[12], position, adresse, taille, somme,
    numéro (etude-modem.md 1.3 ; cpboot.py parse_toc)."""
    toc = {}
    for k in range(16):
        e = tete[32 * k:32 * (k + 1)]
        if len(e) < 32:
            break
        nom = e[:12].split(b'\0')[0].decode('ascii', 'replace')
        if not nom:
            break
        pos, adr, taille, somme, num = struct.unpack('<5I', e[12:32])
        toc[nom] = (pos, adr, taille, somme)
    for n in ('TOC', 'BOOT', 'MAIN', 'VSS', 'NV'):
        if n not in toc:
            raise ErreurDemarrage('TOC : entree %s absente' % n)
    base = toc['BOOT'][1]
    for n in ('TOC', 'BOOT', 'MAIN', 'VSS', 'NV'):
        pos, adr, taille, _ = toc[n]
        if adr < base or taille == 0:
            raise ErreurDemarrage('TOC : entree %s incoherente' % n)
        if n != 'NV' and pos + taille > TAILLE_RADIO:
            raise ErreurDemarrage('TOC : %s depasse la partition' % n)
    return toc


class Materiel:
    """Les accès réels. Les essais en donnent un faux (scripts/test-zmodemd.py)."""
    BOOT = '/dev/umts_boot0'
    IPC = '/dev/umts_ipc0'
    RFS = '/dev/umts_rfs0'

    def __init__(self):
        self.fd = None
        self._tampons = []

    def ouvre_boot(self):
        self.fd = os.open(self.BOOT, os.O_RDWR)

    def ferme_boot(self):
        if self.fd is not None:
            os.close(self.fd)
            self.fd = None
        self._tampons = []

    def ioctl(self, req, arg=None):
        if arg is None:
            return fcntl.ioctl(self.fd, req)
        return fcntl.ioctl(self.fd, req, arg)

    def envoie_morceau(self, donnees, m_offset, b_offset, taille_totale):
        tampon = ctypes.create_string_buffer(donnees, len(donnees))
        self._tampons = [tampon]        # vivant pendant l'ioctl
        mf = struct.pack('<QIIIII', ctypes.addressof(tampon), taille_totale,
                         m_offset, b_offset, 0, len(donnees))
        fcntl.ioctl(self.fd, XMIT_BOOT, mf)

    def ecrit_mot(self, mot):
        os.write(self.fd, struct.pack('<I', mot))

    def lit_mot(self, delai=5.0):
        # cpboot.py lit sans délai : un CP qui ne répond pas (module en
        # simulation, sys_rev faux) bloquerait le démon pour toujours.
        p = select.poll()
        p.register(self.fd, select.POLLIN)
        if not p.poll(int(delai * 1000)):
            raise ErreurDemarrage('poignee de main : pas de reponse en %g s' % delai)
        return struct.unpack('<I', os.read(self.fd, 4)[:4].ljust(4, b'\0'))[0]

    def statut(self):
        fd = os.open(self.BOOT, os.O_RDWR | os.O_NONBLOCK)
        try:
            return fcntl.ioctl(fd, MODEM_STATUS)
        finally:
            os.close(fd)

    def ouvre_canaux(self):
        # les deux, ou aucun : le module ne fait passer de messages qu'avec
        # les deux ouverts (link_device_shmem.c rild_ready, reference/11 §7)
        ipc = os.open(self.IPC, os.O_RDWR | os.O_NONBLOCK)
        try:
            rfs = os.open(self.RFS, os.O_RDWR | os.O_NONBLOCK)
        except OSError:
            os.close(ipc)
            raise
        return ipc, rfs


def demarre(mat, radio, nv, journal):
    """radio : chemin de la partition (déjà trouvée par son nom, taille et
    lecture seule vérifiées) ; nv : les octets de la copie de travail, déjà
    contrôlée (zmodem_nv). Rend la TOC. Aucune écriture sur radio ni NV."""
    with open(radio, 'rb') as f:
        toc = lit_toc(f.read(0x1000))
        if len(nv) != toc['NV'][2]:
            raise ErreurDemarrage('NV : %d octets, la TOC en annonce %d'
                                  % (len(nv), toc['NV'][2]))
        base = toc['BOOT'][1]
        mat.ouvre_boot()
        try:
            journal('demarrage : remise a zero')
            mat.ioctl(MODEM_RESET)
            securite(mat, journal, 2)
            for nom in ('TOC', 'BOOT', 'MAIN', 'VSS'):
                pos, adr, taille, _ = toc[nom]
                journal('demarrage : %s %d octets a +0x%x' % (nom, taille, adr - base))
                f.seek(pos)
                envoie(mat, f.read(taille), adr - base, pos, taille, nom)
            journal('demarrage : NV %d octets a +0x%x (copie de travail)'
                    % (len(nv), toc['NV'][1] - base))
            envoie(mat, nv, toc['NV'][1] - base, 0, len(nv), 'NV')
        except Exception:
            mat.ferme_boot()
            raise
    try:
        securite(mat, journal, 7, toc['TOC'][1] - base, toc['TOC'][2])
        securite(mat, journal, 0, toc['BOOT'][2], toc['MAIN'][2])
        journal('demarrage : marche')
        mat.ioctl(MODEM_ON)
        mat.ioctl(MODEM_BOOT_ON)
        mat.ioctl(MODEM_DL_START)
        for envoi, attendu in ((0x900d, 0xa00d), (0x9f00, 0xaf00)):
            mat.ecrit_mot(envoi)
            recu = mat.lit_mot()
            journal('demarrage : poignee de main 0x%04x -> 0x%04x' % (envoi, recu))
            if recu != attendu:
                raise ErreurDemarrage('poignee de main : 0x%04x attendu' % attendu)
        journal('demarrage : fin (attente du modem)')
        mat.ioctl(MODEM_BOOT_OFF)
    finally:
        mat.ferme_boot()
    return toc


def envoie(mat, donnees, m_offset, b_offset, taille, nom):
    if len(donnees) != taille:
        raise ErreurDemarrage('%s : %d octets lus sur %d' % (nom, len(donnees), taille))
    for k in range(0, taille, MORCEAU):
        mat.envoie_morceau(donnees[k:k + MORCEAU], m_offset + k, b_offset + k, taille)


def securite(mat, journal, mode, p2=0, p3=0):
    journal('demarrage : securite mode %d' % mode)
    mat.ioctl(SECURITY_REQ, struct.pack('<4I', mode, p2, p3, 0))

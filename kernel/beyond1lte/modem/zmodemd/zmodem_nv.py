# SPDX-License-Identifier: GPL-2.0
# zmodemd : partitions par leur nom, copie de NV, service des fichiers du
# modem (RFS). ztOS beyond1lte, 0.5.2, 2026-12-12.
#
# Règles (EFS n'est jamais écrit, règle 4 du projet ; libsamsung-ipc 81066b5,
# rfs.c et le commit « rfs: Restore NV data only from a checked backup »,
# reference/26 section 3 ; cpd.py Rfs, l.47-173) :
#   1. la taille de NV est celle que la TOC annonce ; sinon on ne touche à rien ;
#   2. la copie de travail est contrôlée (taille, MD5 avec le secret) avant
#      chaque démarrage ; abîmée, elle est remplacée par la copie d'origine
#      contrôlée, et gardée à côté (.abimee) ;
#   3. la copie d'origine n'est faite qu'une fois, depuis EFS en lecture
#      seule, et relue ; elle ne change plus ensuite ;
#   4. toute écriture passe par un fichier neuf, synchronisé, puis renommé.
# Le contenu de NV (IMEI, étalonnage) n'est jamais lu par nous ni écrit dans
# un journal : seulement sa taille et son empreinte.
import errno
import hashlib
import os
import stat
import struct
import subprocess
import tempfile

SECRET = b'Samsung_Android_RIL'           # rfs.h NV_DATA_SECRET ; cpd.py l.24
TAILLE_EFS = 20971520                     # etude-modem.md 1.3


def cherche_partition(nom, taille, sysfs='/sys/class/block', dev='/dev'):
    """Règle 12 : par PARTNAME, une seule, taille vérifiée, en lecture seule."""
    trouves = []
    for b in sorted(os.listdir(sysfs)):
        try:
            with open(os.path.join(sysfs, b, 'uevent')) as f:
                ue = f.read().split('\n')
        except OSError:
            continue
        if 'PARTNAME=%s' % nom in ue:
            trouves.append(b)
    if len(trouves) != 1:
        raise OSError(errno.ENODEV, 'partition %s : %d trouvee(s)' % (nom, len(trouves)))
    b = trouves[0]
    with open(os.path.join(sysfs, b, 'size')) as f:
        n = int(f.read()) * 512
    if n != taille:
        raise OSError(errno.EINVAL, 'partition %s : %d octets, %d attendus' % (nom, n, taille))
    with open(os.path.join(sysfs, b, 'ro')) as f:
        if f.read().strip() != '1':
            raise OSError(errno.EPERM, 'partition %s pas en lecture seule' % nom)
    return os.path.join(dev, b)


def empreinte(donnees):
    return hashlib.md5(bytes(donnees) + SECRET).hexdigest()


def ecrit_atomique(chemin, donnees, mode=0o600):
    d = os.path.dirname(chemin)
    fd, tmp = tempfile.mkstemp(dir=d, prefix='.neuf-')
    try:
        os.fchmod(fd, mode)
        with os.fdopen(fd, 'wb') as f:
            f.write(donnees)
            f.flush()
            os.fsync(f.fileno())
        os.rename(tmp, chemin)
    except BaseException:
        try:
            os.unlink(tmp)
        except OSError:
            pass
        raise
    dfd = os.open(d, os.O_RDONLY)
    try:
        os.fsync(dfd)
    finally:
        os.close(dfd)


def _lit_controle(chemin, taille):
    """-> les octets si taille et empreinte sont justes, sinon None."""
    try:
        st = os.lstat(chemin)
        if not stat.S_ISREG(st.st_mode) or st.st_size != taille:
            return None
        with open(chemin, 'rb') as f:
            d = f.read()
        with open(chemin + '.md5') as f:
            m = f.read().strip()
    except OSError:
        return None
    return d if len(d) == taille and empreinte(d) == m else None


class Nv:
    """<etat>/nv/origine.bin : copie d'origine (depuis EFS, jamais changée) ;
    <etat>/nv/nv_data.bin : copie de travail, que le modem écrit par RFS."""

    def __init__(self, etat, taille, journal):
        self.dossier = os.path.join(etat, 'nv')
        self.origine = os.path.join(self.dossier, 'origine.bin')
        self.travail = os.path.join(self.dossier, 'nv_data.bin')
        self.taille, self.journal = taille, journal
        self.donnees = None
        self.ecritures = 0

    def prepare(self):
        """Rend la copie de travail contrôlée, ou lève OSError."""
        os.makedirs(self.dossier, mode=0o700, exist_ok=True)
        os.chmod(self.dossier, 0o700)
        orig = _lit_controle(self.origine, self.taille)
        if orig is None:
            if os.path.exists(self.origine):
                raise OSError(errno.EINVAL, 'copie d origine de NV abimee ou de mauvaise taille : '
                              'rien n est remplace (a examiner)')
            raise OSError(errno.ENOENT, 'pas de copie d origine de NV : zmodemd copie-nv')
        d = _lit_controle(self.travail, self.taille)
        if d is None:
            if os.path.exists(self.travail):
                os.rename(self.travail, self.travail + '.abimee')
                self.journal('nv : copie de travail abimee, gardee en .abimee, '
                             'reprise de la copie d origine')
            else:
                self.journal('nv : premiere copie de travail, depuis la copie d origine')
            ecrit_atomique(self.travail, orig)
            ecrit_atomique(self.travail + '.md5', empreinte(orig).encode())
            d = orig
        self.donnees = bytearray(d)
        self.journal('nv : copie de travail controlee (%d octets)' % len(d))
        return bytes(d)

    def lit(self, pos, n):
        if self.donnees is None or pos >= self.taille:
            return b''
        return bytes(self.donnees[pos:pos + min(n, self.taille - pos)])

    def ecrit(self, pos, octets):
        if self.donnees is None or not octets or pos >= self.taille \
                or len(octets) > self.taille - pos:
            return False
        neuf = bytearray(self.donnees)
        neuf[pos:pos + len(octets)] = octets
        ecrit_atomique(self.travail + '.md5', b'')     # pas d'empreinte juste pendant l'écriture
        ecrit_atomique(self.travail, bytes(neuf))
        ecrit_atomique(self.travail + '.md5', empreinte(neuf).encode())
        self.donnees = neuf
        self.ecritures += 1
        return True


def copie_nv(etat, taille, journal, efs=None, monte='/run/zmodemd/efs'):
    """Une fois : nv_data.bin lu dans EFS, monté en lecture seule depuis une
    partition déjà verrouillée en lecture seule. Ne remplace jamais une copie
    d'origine existante. Commande explicite (pas faite par le démon seul)."""
    dossier = os.path.join(etat, 'nv')
    origine = os.path.join(dossier, 'origine.bin')
    if os.path.exists(origine):
        raise OSError(errno.EEXIST, 'la copie d origine existe deja : rien n est fait')
    os.makedirs(dossier, mode=0o700, exist_ok=True)
    if efs is None:
        efs = cherche_partition('efs', TAILLE_EFS)
    os.makedirs(monte, mode=0o700, exist_ok=True)
    subprocess.run(['mount', '-t', 'ext4', '-o', 'ro,noload,nosuid,nodev,noexec', efs, monte],
                   check=True)
    try:
        src = os.path.join(monte, 'nv_data.bin')
        st = os.lstat(src)
        if not stat.S_ISREG(st.st_mode) or st.st_size != taille:
            raise OSError(errno.EINVAL, 'nv_data.bin : %d octets, %d attendus' % (st.st_size, taille))
        with open(src, 'rb') as f:
            d = f.read()
    finally:
        subprocess.run(['umount', monte], check=False)
    ecrit_atomique(origine, d)
    ecrit_atomique(origine + '.md5', empreinte(d).encode())
    if _lit_controle(origine, taille) != d:
        raise OSError(errno.EIO, 'copie d origine : relecture differente')
    journal('nv : copie d origine faite depuis EFS (%d octets), relue' % len(d))


# --- service des fichiers du modem ------------------------------------------

NV_LIT, NV_ECRIT, LIT, ECRIT, DEPLACE, FERME = 0x01, 0x02, 0x03, 0x04, 0x05, 0x06
EFFACE, OUVRE = 0x0b, 0x11
LECTURE_MAX = 2044


class Rfs:
    """Les demandes de fichiers du modem, servies dans <etat>/rfs (cpd.py
    l.47-173 ; reference/11 §4) : nom ramené dans ce dossier, jamais de
    chemin absolu ni de '..', une demande qui échoue ne tue pas le service.
    Les noms de fichiers du modem ne sont pas des identités : ils sont
    journalisés ; les contenus jamais."""


    def __init__(self, etat, nv, envoie, journal):
        self.racine = os.path.join(etat, 'rfs')
        os.makedirs(self.racine, mode=0o700, exist_ok=True)
        self.nv, self.envoie, self.journal = nv, envoie, journal
        self.fichiers = {}
        self.demandes = 0
        self.evenement_carte = 0.0

    def chemin(self, nom):
        nom = nom.replace('\\', '/').lstrip('/')
        parts = [p for p in nom.split('/') if p not in ('', '.')]
        if not parts or '..' in parts:
            return None
        return os.path.join(self.racine, *parts)

    def repond(self, idx, ident, ret, err=0, donnees=b''):
        self.envoie(idx, ident, struct.pack('<iI', ret, err) + donnees)

    def ferme_tout(self):
        for fd in list(self.fichiers):
            try:
                os.close(fd)
            except OSError:
                pass
        self.fichiers.clear()

    def traite(self, idx, ident, d, maintenant):
        self.demandes += 1
        try:
            self._traite(idx, ident, d, maintenant)
        except Exception as e:
            self.journal('rfs : demande 0x%02x en echec (%s)' % (idx, type(e).__name__))
            self.repond(idx, ident, -1, errno.EIO)

    def _traite(self, idx, ident, d, maintenant):
        s = struct
        if idx == NV_ECRIT:
            pos, n = s.unpack_from('<II', d)
            octets = d[8:8 + n]
            ok = len(octets) == n and self.nv.ecrit(pos, octets)
            if not ok:
                self.journal('rfs : ecriture de NV hors bornes refusee')
            self.envoie(idx, ident, s.pack('<BII', 1 if ok else 0, pos, n))
        elif idx == NV_LIT:
            pos, n = s.unpack_from('<II', d)
            octets = self.nv.lit(pos, n)
            self.envoie(idx, ident, s.pack('<BII', 1, pos, len(octets)) + octets)
        elif idx == OUVRE:
            drapeaux, n = s.unpack_from('<II', d)
            nom = d[8:8 + n].split(b'\0')[0].decode('utf-8', 'replace')
            p = self.chemin(nom)
            if p is None:
                return self.repond(idx, ident, -1, errno.EACCES)
            if drapeaux & os.O_CREAT:
                os.makedirs(os.path.dirname(p), mode=0o700, exist_ok=True)
            garde = os.O_ACCMODE | os.O_CREAT | os.O_TRUNC | os.O_APPEND
            try:
                fd = os.open(p, (drapeaux & garde) | os.O_NOFOLLOW | os.O_CLOEXEC, 0o600)
            except OSError as e:
                return self.repond(idx, ident, -1, e.errno)
            self.fichiers[fd] = nom
            if nom.endswith('simdetetct_count.dat'):   # (sic) le modem compte les tiroirs
                self.evenement_carte = maintenant
            self.repond(idx, ident, fd)
        elif idx in (LIT, ECRIT, DEPLACE, FERME):
            fd = s.unpack_from('<i', d)[0]
            if fd not in self.fichiers:
                return self.repond(idx, ident, -1, errno.EBADF)
            if idx == LIT:
                n = s.unpack_from('<I', d, 4)[0]
                octets = os.read(fd, min(n, LECTURE_MAX))
                self.repond(idx, ident, len(octets), 0, octets)
            elif idx == ECRIT:
                n = s.unpack_from('<I', d, 4)[0]
                self.repond(idx, ident, os.write(fd, d[8:8 + n]))
            elif idx == DEPLACE:
                pos, d_ou = s.unpack_from('<iI', d, 4)
                self.repond(idx, ident, os.lseek(fd, pos, d_ou))
            else:
                os.close(fd)
                del self.fichiers[fd]
                self.repond(idx, ident, 0)
        elif idx == EFFACE:
            n = s.unpack_from('<I', d)[0]
            p = self.chemin(d[4:4 + n].split(b'\0')[0].decode('utf-8', 'replace'))
            if p is None:
                return self.repond(idx, ident, -1, errno.EACCES)
            try:
                os.unlink(p)
                self.repond(idx, ident, 0)
            except OSError as e:
                self.repond(idx, ident, -1, e.errno)
        else:
            self.journal('rfs : demande inconnue 0x%02x' % idx)
            self.repond(idx, ident, -1, errno.ENOSYS)

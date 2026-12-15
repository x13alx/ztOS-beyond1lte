#!/usr/bin/python3
# SPDX-License-Identifier: GPL-2.0
# faux-zmodemd-052 : zmodemd contre un FAUX MODEM, avec les mêmes commandes
# que kernel/beyond1lte/modem/zmodemd/zmodemd.py, pour l'essai à vide de la
# partie modem de la séance groupée de la 0.5.2
# (scripts/test-parties-052-modem.sh). Écrit pour ztOS beyond1lte, 2026-12-12.
#
#   faux-zmodemd-052.py demon|verifie|copie-nv|mesures --etat D --run D --status F
#
# Le VRAI code de zmodemd tourne (Demon, Nv, copie_nv, cherche_partition,
# Proprietaire) ; seuls le matériel et le modem sont faux, repris de
# scripts/test-zmodemd.py (FauxModem, FauxMateriel). Les chemins système sont
# pris sous PARTIES_RACINE (sys/class/block, dev, proc, run/zmodemd/efs).
# Scénario : FAUX_MODEM = conforme (défaut) | refus | panne | sim | absente.
#   sim : la poignée de main ne répond pas (FAUX_POIGNEE s, puis l'erreur
#         du vrai Materiel.lit_mot) ; panne : le modem n'est jamais en ligne ;
#   refus : inscription refusée (cause 15) ; absente : pas de carte.
# Le faux CP lit 64 octets de NV par RFS dès qu'il est en ligne.
# Tiroir : le fichier <run>/../faux-tiroir posé, le faux modem envoie 05:01
# NOTI 0x80 (carte absente, comme le CP quand le tiroir sort), puis le
# fichier est retiré. zmodemd redémarre le modem si cet état dure
# Reglages.attente_carte ; l'ouverture de simdetetct_count.dat ne le fait
# plus depuis e7d0d77.
import importlib.util
import os
import signal
import struct
import sys
import time

ICI = os.path.dirname(os.path.abspath(__file__))
spec = importlib.util.spec_from_file_location('tz', os.path.join(ICI, 'test-zmodemd.py'))
tz = importlib.util.module_from_spec(spec)
spec.loader.exec_module(tz)
zd, boot, znv = tz.zd, tz.boot, tz.znv

R = os.environ.get('PARTIES_RACINE', '')
SC = os.environ.get('FAUX_MODEM', 'conforme')
POIGNEE = float(os.environ.get('FAUX_POIGNEE', '2'))
TAILLE_NV = 0x100000

# délais : ceux de test-zmodemd (courts), sauf la reprise (lisible au journal)
zd.Reglages.reprise = (1.0, 2.0, 4.0)
zd.Reglages.reprises_max = 3
zd.Reglages.attente_apn = 0.5
zd.Reglages.attente_en_ligne = 0.5
zd.Reglages.attente_carte = 2.0


class MaterielSim(tz.FauxMateriel):
    """Module en simulation : le CP ne répond pas à la poignée de main."""
    def lit_mot(self, delai=5.0):
        time.sleep(POIGNEE)
        raise boot.ErreurDemarrage('poignee de main : pas de reponse en %g s' % delai)


def radio():
    return znv.cherche_partition('radio', boot.TAILLE_RADIO, sysfs=R + '/sys/class/block', dev=R + '/dev')


def main():
    import argparse
    ap = argparse.ArgumentParser()
    ap.add_argument('commande', choices=('demon', 'verifie', 'copie-nv', 'mesures'))
    # par défaut, ceux du vrai zmodemd, sous la racine des essais (le lanceur
    # de l'image appelle « zmodemd.py demon » sans chemins)
    ap.add_argument('--etat', default=R + zd.ETAT)
    ap.add_argument('--run', default=R + zd.RUN)
    ap.add_argument('--status', default=R + zd.STATUS)
    a = ap.parse_args()
    os.umask(0o077)
    if a.commande == 'mesures':
        return zd.main(['mesures', '--run', a.run])
    try:
        rad = radio()
        with open(rad, 'rb') as f:
            toc = boot.lit_toc(f.read(0x1000))
    except (OSError, boot.ErreurDemarrage) as e:
        zd.journal_stdout('radio : %s' % e)
        return 1
    if a.commande == 'copie-nv':
        try:
            efs = znv.cherche_partition('efs', znv.TAILLE_EFS, sysfs=R + '/sys/class/block', dev=R + '/dev')
            znv.copie_nv(a.etat, toc['NV'][2], zd.journal_stdout, efs=efs, monte=R + '/run/zmodemd/efs')
            return 0
        except Exception as e:
            zd.journal_stdout('copie-nv : %s' % e)
            return 1
    if a.commande == 'verifie':
        zd.journal_stdout('radio : TOC lue, NV de %d octets' % toc['NV'][2])
        try:
            znv.Nv(a.etat, toc['NV'][2], zd.journal_stdout).prepare()
        except OSError as e:
            zd.journal_stdout('nv : %s' % e)
            return 1
        return 0
    prop = zd.Proprietaire(a.run, proc=R + '/proc')
    try:
        prop.prend()
    except OSError as e:
        zd.journal_stdout(str(e))
        return 1
    sc = {}
    if SC == 'refus':
        sc = dict(inscription=4)
    elif SC == 'absente':
        sc = dict(pin=(0x80, 0x00))
    elif SC == 'panne':
        sc = dict(statut=0)
    modem = tz.FauxModem(sc)
    mat = MaterielSim(modem) if SC == 'sim' else tz.FauxMateriel(modem)
    d = zd.Demon(mat, rad, a.etat, a.run, a.status, journal=zd.journal_stdout, prevenir=lambda: None)
    signal.signal(signal.SIGTERM, lambda *x: setattr(d, 'arret', True))
    signal.signal(signal.SIGUSR1, lambda *x: d.mesures.ecrit(force=True))
    tiroir = os.path.join(os.path.dirname(a.run), 'faux-tiroir')
    inscription_refus_dite = False
    nv_lue = None       # le CP lit NV dès qu'il est en ligne (comme le vrai)
    try:
        if not d.demarre_modem() and 'reprise' not in d.minuteries:
            return 1
        while not d.arret:
            d.tour(0.05)
            modem.pompe()
            if modem.rfs is not None and nv_lue is not modem.rfs:
                nv_lue = modem.rfs
                modem.demande_rfs(0x01, 1, struct.pack('<II', 0, 64))
            if SC == 'refus' and not inscription_refus_dite and modem.ipc is not None and modem.recus:
                modem.inscription(3, etat=4, cause=15, typ=3)
                inscription_refus_dite = True
            if os.path.exists(tiroir) and modem.rfs is not None:
                os.unlink(tiroir)
                modem.envoie(0x05, 0x01, 3, b'\x80\x00')
            if d.etat.modem == 'panne':
                break
        d.mesures.ecrit(force=True)
        return 0 if d.etat.modem != 'panne' else 1
    finally:
        d.arrete()


if __name__ == '__main__':
    sys.exit(main())

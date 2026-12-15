#!/usr/bin/env python3
# juge-seance-son.py SORTIE... : le juge des séances du son des appels.
# Écrit pour ztOS beyond1lte par x13alx, avec Claude (Anthropic), 2026-12-14,
# branche 06-s14-son (0.6, suite 2, lot 1).
#
# Lit la sortie brute d'une marche (M1 à M4) de
# scripts/telephone/seance-son-appel.sh, telle que le shell 1 la garde dans
# releves/systeme/ (déjà masquée), et rend, marche par marche, « conforme »
# ou chaque écart exact : ce qui est vérifié, la valeur attendue, la valeur
# lue. Il ne lit que le fichier donné, n'écrit rien, n'envoie rien.
#   python3 -I scripts/juge-seance-son.py releves/systeme/seance-son-appel-*.txt
# Code de sortie : le nombre de marches non conformes (0 : toutes conformes).
# La liste de ce qui est vérifié, marche par marche, et pourquoi :
# docs/seances/seance-son-appel-06-marche.md.
import re
import sys

ZLOG = 'snd-zrn-abox-b1lte: '


PREFIXE = re.compile(r'^\d\d:\d\d:\d\d ')     # l'heure du lanceur pilote-b1lte (releves/pilote/)


def sans_prefixe(texte):
    """Les lignes sans l'heure que le lanceur du shell 1 met devant chacune."""
    return '\n'.join(PREFIXE.sub('', l) for l in texte.splitlines())


class Juge:
    def __init__(self, texte):
        texte = sans_prefixe(texte)
        self.lignes = texte.splitlines()
        self.texte = texte
        self.ecarts = []

    # --- outils
    def a(self, motif):
        """La première ligne qui contient le motif (expression régulière), ou None."""
        r = re.compile(motif)
        for l in self.lignes:
            if r.search(l):
                return l
        return None

    def toutes(self, motif):
        r = re.compile(motif)
        return [l for l in self.lignes if r.search(l)]

    def ecart(self, quoi, attendu, lu):
        self.ecarts.append('%s : attendu %s, lu %s' % (quoi, attendu, lu))

    def present(self, quoi, motif):
        if self.a(motif) is None:
            self.ecart(quoi, 'la ligne « %s »' % motif.replace('\\', ''), 'rien')
            return False
        return True

    def absent(self, quoi, motif):
        l = self.a(motif)
        if l is not None:
            self.ecart(quoi, 'aucune ligne « %s »' % motif.replace('\\', ''), l.strip())
            return False
        return True

    def cles(self, quoi, ligne_motif, attendu):
        """Une ligne « nom=valeur nom=valeur… » (params du script, call_diag) :
        chaque clé attendue avec sa valeur."""
        l = self.a(ligne_motif)
        if l is None:
            self.ecart(quoi, 'une ligne « %s »' % ligne_motif, 'rien')
            return
        lu = dict(re.findall(r'(\w+)=(\S*)', l))
        for k, v in attendu.items():
            if lu.get(k) != v:
                self.ecart('%s, %s' % (quoi, k), v, lu.get(k, 'absent'))

    def registre(self, quoi, motif, masque, valeur):
        """Une écriture du pilote au journal du noyau : « … sfr+XXXX <- VVVVVVVV
        (written) » : (valeur lue & masque) == valeur."""
        l = self.a(motif + r'.*<- ([0-9a-f]{8}) \(written\)')
        if l is None:
            self.ecart(quoi, 'une écriture « %s … (written) » au journal du pilote' % motif, 'rien')
            return
        v = int(re.search(r'<- ([0-9a-f]{8}) \(written\)', l).group(1), 16)
        if v & masque != valeur:
            self.ecart(quoi, '0x%08x sous le masque 0x%08x' % (valeur, masque), '0x%08x' % v)

    # --- commun à toutes les marches
    def commun(self, marche):
        self.present('sortie entière (borne de fin)', r'^FIN_SEANCE_SON$')
        r = self.a(r'^== resultat M[1-4] : ')
        if r is None:
            self.ecart('résultat de la marche', '« == resultat %s : CONFORME »' % marche, 'rien (sortie coupée ?)')
        elif not r.endswith('CONFORME'):
            self.ecart('résultat de la marche', 'CONFORME', r.split(': ', 1)[1])
        for l in self.toutes(r'^ARRET '):
            self.ecart('arrêt du script', 'aucun', l[6:].strip())
        # 2026-12-15 (forme de x13alx, toutes les marches) : ses réponses O/N
        for l in self.toutes(r'^ECART reponse '):
            self.ecart('ce que x13alx a entendu', 'la réponse attendue', l[len('ECART reponse '):].strip())
        self.present('remise : dossiers de séance retirés', r'^ok  /run/zseance-son et /dev/shm/zseance-son retirés')
        if marche in ('M1', 'M2', 'M3', 'M4'):
            self.present('remise : pilote rechargé comme au départ', r'^ok  pilote rechargé comme au démarrage')

    def pilote_06(self):
        return self.a(r'pilote de la 0\.6 \(call_voies\)') is not None

    # --- les marches
    def m1(self):
        self.present('BOOT', r'^ok  BOOT ')
        self.cles('pilote rechargé en simulation', r'^ok  pilote : seance_son=Y',
                  {'seance_son': 'Y', 'vss_cp': '0', 'call_mode': '1'})
        self.present('VSS du CP pas projeté', r'^ok  VSS du CP pas projeté')
        self.present('S1 à S10 simulés par le zmodemd installé', r'^17 etapes simulees')
        self.present('call_on resté à 0', r'^ok  call_on resté à 0')
        self.absent('rien envoyé ni écrit en simulation', ZLOG + r'call #\d+: .*\((sent|written|done|set)')

    def sons(self):
        """M2 : bips et micros avant et après la projection."""
        hp = self.toutes(r'^pw-play haut-parleur : code ')
        ec = self.toutes(r'^pw-play écouteur : code ')
        if len(hp) != 2 or any(not l.endswith('code 0') for l in hp):
            self.ecart('bip au haut-parleur, avant et après', '2 fois « code 0 »', ' | '.join(hp) or 'rien')
        if len(ec) != 2 or any(not l.endswith('code 0') for l in ec):
            self.ecart('bip à l écouteur, avant et après', '2 fois « code 0 »', ' | '.join(ec) or 'rien')
        for m in ('dmic1', 'dmic2'):
            c = [float(x) for x in re.findall(r'^micro %s : crête (-?[0-9.]+) dBFS' % m, self.texte, re.M)]
            if len(c) != 2:
                self.ecart('micro %s, avant et après' % m, '2 mesures', '%d' % len(c))
            elif abs(c[1] - c[0]) > 3.0:
                self.ecart('micro %s : crête après la projection' % m, '%.1f dBFS ± 3' % c[0], '%.1f dBFS' % c[1])

    def m2(self):
        self.cles('pilote rechargé avec la projection', r'^ok  pilote : seance_son=Y',
                  {'seance_son': 'Y', 'vss_cp': '1', 'call_mode': '0'})
        self.present('VSS du CP projeté', r'^ok  VSS du CP projeté')
        self.present('marque du VSS remise à zéro', r'^ok  marque du VSS remise à zéro \(probe\)')
        self.cles('call_diag sans appel', r'^call_diag : call=', {'call': '0', 'vss_cp': '1', 'mark': '00000000'})
        self.sons()

    def appel_commun(self):
        self.cles('pilote rechargé en réel', r'^ok  pilote : seance_son=Y',
                  {'seance_son': 'Y', 'vss_cp': '1', 'call_mode': '2'})
        self.present('VSS du CP projeté', r'^ok  VSS du CP projeté')
        self.present('modem en ligne (zmodemd de la séance)', r'^ok  modem en ligne \(zmodemd de la séance\)')
        self.present('S1 : ABOX_START_VSS', r'^ok  S1 : ABOX_START_VSS envoyé')
        self.present('inscription au réseau', r'inscrit home après \d+ s')
        self.absent('le CP tient l appel', r'modem perdu|modem hors ligne|demarrage du modem dans')
        for l in self.toutes(ZLOG + r'call #\d+: .*\(sent, (-\d+)\)'):
            self.ecart('message au DSP', '« (sent, 0) »', l.split(ZLOG, 1)[1].strip())
        for l in self.toutes(ZLOG + r'call #\d+: DSP control .*\(set, (-\d+)\)'):
            self.ecart('contrôle du DSP', '« (set, 0) »', l.split(ZLOG, 1)[1].strip())
        for l in self.toutes(ZLOG + r'call #\d+ failed'):
            self.ecart('suite des messages du décroché', 'aucun échec', l.split(ZLOG, 1)[1].strip())
        if self.pilote_06():
            # les voies de l'appel (call_voies), comme le pilote les écrit
            self.registre('RDMA4 vers SIFS0 (SPUS_CTRL0)', r'rx: RDMA4 out to SIFS0: sfr\+0200', 0x01f00000, 0x00200000)
            self.registre('RDMA4 par son convertisseur (SPUS_CTRL0)', r'rx: RDMA4 through its converter: sfr\+0200',
                          0x01f00000, 0x00300000)
            self.registre('banque de RDMA4', r"rx: RDMA4's bank: sfr\+0230", 0x3ff00000, 512 << 16)
            self.registre('convertisseurs de la voie montante (SPUM_CTRL0)',
                          r'tx: SIFM0, SIFM1 to WDMA, NSRC0, NSRC1 converters: sfr\+0300', 0x990, 0x110)
            self.present('voie montante sur les micros (pas le remplaçant)',
                         r'tx: NSRC0 and NSRC1 take UAIF0: sfr\+0044')
            self.registre('NSRC0 et NSRC1 sur UAIF0 (ROUTE_CTRL1)', r'tx: NSRC0 and NSRC1 take UAIF0: sfr\+0044',
                          0xff, 0x88)
            self.present('à la fin : sources rendues comme trouvées', r'tx: sources as found: sfr\+0044')
            self.present('à la fin : flux 4 rendu comme trouvé', r'rx: stream 4 as found: sfr\+0200')

    def m3(self):
        self.appel_commun()
        self.present('appel décroché', r'^ok  appel décroché \(call=active\)')
        self.present('S10 : call=0 au pilote', r'^ok  S10 : call=0 au pilote')
        diag = self.toutes(r'^call_diag : call=1 ')
        if not diag:
            self.ecart('call_diag pendant l appel', 'des lignes « call=1 »', 'aucune')
        else:
            rx = max(int(x) for l in diag for x in re.findall(r'\brx=(-?\d+)', l)) if any('rx=' in l for l in diag) else -1
            if rx <= 0:
                self.ecart('voix reçue jusqu à l ABOX (rx de call_diag, quand l iPhone parle)', '> 0', rx)
            if self.pilote_06():
                tx = max(int(x) for l in diag for x in re.findall(r'\btx=(-?\d+)', l)) if any('tx=' in l for l in diag) else -1
                if tx <= 0:
                    self.ecart('voix envoyée (tx de call_diag, quand on parle au S10)', '> 0', tx)
            # 2026-12-15 : call_diag porte l'état des amplis (pilote d'après
            # M3) : l'écouteur et le haut-parleur ont-ils joué, par leur protection
            if any('amp_rcv=' in l for l in diag):
                if not any(re.search(r'\bamp_rcv=1p\b', l) for l in diag):
                    self.ecart('écouteur joué par sa protection pendant l appel', 'une ligne « amp_rcv=1p »', 'aucune')
                if not any(re.search(r'\bamp_bot=1p\b', l) for l in diag):
                    self.ecart('haut-parleur du bas joué par sa protection (état haut-parleur)', 'une ligne « amp_bot=1p »', 'aucune')
        # 2026-12-15, M3 simple : les réponses de x13alx, une par état
        if self.a(r'^ZALERTE_ ETAT 1 SUR ') is not None:
            for q in ('Q1', 'Q2', 'Q3', 'Q4', 'Q5', 'Q6', 'Q7'):
                self.present('réponse de x13alx à %s' % q, r'^(ECART )?reponse %s : [ON] ' % q)

    def m4(self):
        self.appel_commun()
        for n in (1, 2, 3, 4):
            self.present('appel %d décroché' % n, r'^ok  appel %d décroché' % n)
            self.present('appel %d : micros rendus' % n, r'^ok  appel %d : micros rendus \(mic=0\)' % n)
        gains = self.toutes(ZLOG + r'codec mics on \(')
        attendu = ('TONE', 'gain +6.0 dB', 'gain +10.0 dB', 'gain +0.0 dB')
        for i, a in enumerate(attendu):
            if i >= len(gains):
                self.ecart('micros de l appel %d' % (i + 1), a, 'pas de « codec mics on »')
            elif a not in gains[i]:
                self.ecart('micros de l appel %d' % (i + 1), a, gains[i].split('codec mics on ', 1)[1].strip())
        self.present('les quatre appels passés', r'^ok  M4 : les quatre appels sont passés')


def marche_de(texte):
    m = re.search(r'^===== séance du son des appels, marche (M[1-4])$', texte, re.M) or \
        re.search(r'^== resultat (M[1-4]) : ', texte, re.M)
    return m.group(1) if m else None


def juge(texte):
    """-> (marche ou None, [écarts])"""
    texte = sans_prefixe(texte)
    marche = marche_de(texte)
    if marche is None:
        return None, ['marche : attendu « séance du son des appels, marche M1 à M4 », lu rien (pas une sortie de séance)']
    j = Juge(texte)
    j.commun(marche)
    getattr(j, marche.lower())()
    return marche, j.ecarts


def main(argv):
    if len(argv) < 2:
        print('usage : juge-seance-son.py SORTIE...', file=sys.stderr)
        return 255
    mauvaises = 0
    for f in argv[1:]:
        try:
            with open(f, encoding='utf-8', errors='replace') as fo:
                texte = fo.read()
        except OSError as e:
            print('%s : illisible (%s)' % (f, e.strerror))
            mauvaises += 1
            continue
        marche, ecarts = juge(texte)
        if not ecarts:
            print('%s : %s : conforme' % (f, marche))
        else:
            mauvaises += 1
            print('%s : %s : %d écart(s)' % (f, marche or '?', len(ecarts)))
            for e in ecarts:
                print('  ÉCART  %s' % e)
    return min(mauvaises, 254)


if __name__ == '__main__':
    sys.exit(main(sys.argv))

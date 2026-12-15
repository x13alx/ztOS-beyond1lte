# SPDX-License-Identifier: GPL-2.0
# zims : description des médias d'un appel VoLTE (SDP, RFC 4566), offre et
# réponse (RFC 3264), conditions de qualité (RFC 3312, TS 24.229, GSMA
# IR.92). ztOS beyond1lte, 0.6, ligne 6.
#
# Notre code, après lecture complète de shannond c17ee97 core/ims/sdp.h,
# sdp.cc et media.h (2026-12-12). Ce que nous gardons de ses règles :
#   - un seul flux audio ; les autres flux d'une offre reviennent refusés
#     (port 0), à leur place (RFC 3264 §6) ;
#   - l'offre suit l'ordre des codecs du profil ; la réponse prend le
#     premier codec de voix de l'offre que nous savons faire, avec ses
#     numéros de charge, et ses touches à la même fréquence ;
#   - conditions de qualité : nos ressources « mandatory », celles d'en face
#     « optional » dans l'offre (IR.92 §2.4.1), « mandatory » dans la réponse.
# Ce qui est à nous : EVS (profil de Free, ROM d'origine), offert seulement
# quand le modem l'accepte (essai E1, docs/versions/06-telephonie.md) ;
# shannond n'offre qu'AMR-WB et AMR.
# Rien ici ne parle au modem ni au réseau ; aucune adresse au journal.

ENVOI_RECEPTION, ENVOI, RECEPTION, INACTIF = 'sendrecv', 'sendonly', 'recvonly', 'inactive'
SENS = (ENVOI_RECEPTION, ENVOI, RECEPTION, INACTIF)
VOIX = ('EVS', 'AMR-WB', 'AMR')


def inverse(sens):
    return {ENVOI: RECEPTION, RECEPTION: ENVOI}.get(sens, sens)


def envoie(sens):
    return sens in (ENVOI_RECEPTION, ENVOI)


def recoit(sens):
    return sens in (ENVOI_RECEPTION, RECEPTION)


def sens_de(envoi, reception):
    if envoi and reception:
        return ENVOI_RECEPTION
    return ENVOI if envoi else RECEPTION if reception else INACTIF


def _prm(fmtp):
    r = {}
    for p in fmtp.replace(',', ';').split(';'):
        k, _, v = p.strip().partition('=')
        if k:
            r[k.strip().lower()] = v.strip()
    return r


class Codec:
    def __init__(self, charge, nom, frequence, fmtp=''):
        self.charge, self.nom, self.frequence, self.fmtp = charge, nom, frequence, fmtp

    @property
    def octet_aligne(self):
        return _prm(self.fmtp).get('octet-align') == '1'

    def mode_haut(self):
        """Le mode le plus haut de mode-set (le dernier, comme le programme
        de Samsung le lit, d'après sdp.cc), sinon None."""
        ms = _prm(self.fmtp).get('mode-set', '')
        return int(ms[-1]) if ms[-1:].isdigit() else None

    def pareil(self, autre):
        return (self.nom.upper() == autre.nom.upper() and self.frequence == autre.frequence
                and self.octet_aligne == autre.octet_aligne)

    def __repr__(self):
        return '%s/%d (%d)' % (self.nom, self.frequence, self.charge)


class Qualite:
    """Conditions de qualité (RFC 3312 §5). « local » : l'auteur du SDP."""

    def __init__(self):
        self.present = False
        self.local_pret = False
        self.distant_pret = False
        self.local_voulu = 'mandatory'
        self.distant_voulu = 'mandatory'
        self.confirmer = False


class Sdp:
    def __init__(self):
        self.origine = '-'
        self.session = 0
        self.version = 0
        self.adresse = ''
        self.port = 0
        self.codecs = []
        self.sens = ENVOI_RECEPTION
        self.ptime, self.maxptime = 20, 240
        self.b_as = self.b_rs = self.b_rr = 0
        self.rtcp = None
        self.qos = Qualite()
        self.refuses_avant, self.refuses_apres = [], []

    @staticmethod
    def _ligne_adresse(a):
        return ('IN IP6 ' if ':' in a else 'IN IP4 ') + a

    def texte(self):
        o = ['v=0',
             'o=%s %d %d %s' % (self.origine, self.session, self.version, self._ligne_adresse(self.adresse)),
             's=-', 'c=' + self._ligne_adresse(self.adresse), 't=0 0']
        o += self.refuses_avant
        o.append('m=audio %d RTP/AVP %s' % (self.port, ' '.join(str(c.charge) for c in self.codecs)))
        # débits sur le flux (TS 26.114 §6.2.5) : la porteuse en vient
        for k, v in (('AS', self.b_as), ('RS', self.b_rs), ('RR', self.b_rr)):
            if v:
                o.append('b=%s:%d' % (k, v))
        for c in self.codecs:
            o.append('a=rtpmap:%d %s/%d%s' % (c.charge, c.nom, c.frequence,
                                              '' if c.nom == 'telephone-event' else '/1'))
            if c.fmtp:
                o.append('a=fmtp:%d %s' % (c.charge, c.fmtp))
        if self.ptime:
            o.append('a=ptime:%d' % self.ptime)
        if self.maxptime:
            o.append('a=maxptime:%d' % self.maxptime)
        if self.rtcp:
            o.append('a=rtcp:%d' % self.rtcp)
        q = self.qos
        if q.present:
            o.append('a=curr:qos local %s' % ('sendrecv' if q.local_pret else 'none'))
            o.append('a=curr:qos remote %s' % ('sendrecv' if q.distant_pret else 'none'))
            o.append('a=des:qos %s local sendrecv' % q.local_voulu)
            o.append('a=des:qos %s remote sendrecv' % q.distant_voulu)
            if q.confirmer:
                o.append('a=conf:qos remote sendrecv')
        o.append('a=' + self.sens)
        o += self.refuses_apres
        return ('\r\n'.join(o) + '\r\n').encode()

    def voix(self, avec_evs=True):
        for c in self.codecs:
            if c.nom.upper() in VOIX and (avec_evs or c.nom.upper() != 'EVS'):
                return c
        return None

    def touches(self, frequence=None):
        tous = [c for c in self.codecs if c.nom.lower() == 'telephone-event']
        for c in tous:
            if frequence is None or c.frequence == frequence:
                return c
        return tous[0] if tous else None

    def pareil_a(self, codec):
        for c in self.codecs:
            if c.pareil(codec):
                return c
        return None


def _nombre(t, defaut=None):
    t = t.strip()
    return int(t) if t.isdigit() else defaut


def lit(corps):
    """Corps SDP -> Sdp, ou None sans version ni flux audio."""
    try:
        texte = corps.decode('utf-8', 'replace') if isinstance(corps, bytes) else corps
    except AttributeError:
        return None
    s = Sdp()
    s.ptime = s.maxptime = 0
    audio = dans_flux = saute = vu_v = False
    ordre, adresse_session = [], ''
    for brut in texte.replace('\r\n', '\n').split('\n'):
        if len(brut) < 2 or brut[1] != '=':
            continue
        t, v = brut[0], brut[2:]
        if saute and t != 'm':
            continue
        w = v.split()
        if t == 'v':
            vu_v = True
        elif t == 'o' and len(w) >= 6:
            s.origine = w[0]
            s.session = _nombre(w[1], 0)
            s.version = _nombre(w[2], 0)
        elif t == 'c' and len(w) >= 3:
            if dans_flux:
                s.adresse = w[2]
            else:
                adresse_session = w[2]
        elif t == 'm':
            # seul le premier flux audio est le nôtre ; les autres reviennent refusés
            saute = audio or not (len(w) >= 3 and w[0] == 'audio')
            dans_flux = not saute
            if saute and len(w) >= 3:
                (s.refuses_apres if audio else s.refuses_avant).append(
                    'm=%s 0 %s' % (w[0], ' '.join(w[2:])))
            if not saute:
                audio = True
                s.port = _nombre(w[1], 0)
                ordre = [int(x) for x in w[3:] if x.isdigit() and int(x) < 128]
        elif t == 'b' and (dans_flux or not audio):
            k, _, n = v.partition(':')
            if k in ('AS', 'RS', 'RR') and n.strip().isdigit():
                setattr(s, 'b_' + k.lower(), int(n))
        elif t == 'a' and (dans_flux or not audio):
            nom, _, reste = v.partition(':')
            if nom == 'rtpmap':
                r = reste.split()
                if len(r) >= 2 and r[0].isdigit():
                    enc = r[1].split('/')
                    s.codecs.append(Codec(int(r[0]), enc[0], _nombre(enc[1], 0) if len(enc) > 1 else 0))
            elif nom == 'fmtp':
                pt, _, f = reste.partition(' ')
                for c in s.codecs:
                    if str(c.charge) == pt.strip():
                        c.fmtp = f.strip()
            elif nom == 'ptime':
                s.ptime = _nombre(reste, 0)
            elif nom == 'maxptime':
                s.maxptime = _nombre(reste, 0)
            elif nom == 'rtcp' and reste.split() and reste.split()[0].isdigit():
                s.rtcp = int(reste.split()[0])
            elif v in SENS:
                s.sens = v
            elif nom == 'curr' and reste.startswith('qos '):
                r = reste.split()
                if len(r) >= 3:
                    s.qos.present = True
                    if r[1] == 'local':
                        s.qos.local_pret = r[2] == 'sendrecv'
                    elif r[1] == 'remote':
                        s.qos.distant_pret = r[2] == 'sendrecv'
            elif nom == 'des' and reste.startswith('qos '):
                r = reste.split()
                if len(r) >= 4:
                    s.qos.present = True
                    if r[2] == 'local':
                        s.qos.local_voulu = r[1]
                    elif r[2] == 'remote':
                        s.qos.distant_voulu = r[1]
            elif nom == 'conf' and reste.startswith('qos remote'):
                s.qos.confirmer = True
    if not vu_v or not audio:
        return None
    if not s.adresse:
        s.adresse = adresse_session
    # codecs dans l'ordre de la ligne m= ; types fixes sans rtpmap laissés
    par_charge = {c.charge: c for c in s.codecs}
    s.codecs = [par_charge[p] for p in ordre if p in par_charge]
    if not s.ptime:
        s.ptime = 20
    return s


# --- ce que nous offrons (profil de l'opérateur) ----------------------------

def _amr(charge, large, aligne, max_red=220):
    return Codec(charge, 'AMR-WB' if large else 'AMR', 16000 if large else 8000,
                 ('octet-align=1; ' if aligne else '') + 'mode-change-capability=2; max-red=%d' % max_red)


def _evs(profil):
    # TS 26.445 annexe A : br et bw ; valeurs du profil (ROM d'origine)
    return Codec(profil.charges['EVS'], 'EVS', 16000,
                 'br=%s; bw=%s' % (profil.evs_debits, profil.evs_bandes))


def codecs_du_profil(profil, evs_modem):
    """L'ordre de « audio_codec » : EVS (si le profil et le modem le
    permettent), AMR-WB efficace puis aligné, AMR, touches 16 et 8 kHz."""
    out = []
    ch = profil.charges
    for nom in profil.codecs:
        if nom == 'EVS' and profil.evs and evs_modem:
            out.append(_evs(profil))
        elif nom == 'AMRBE-WB':
            out.append(_amr(ch['AMR-WB'], True, False))
        elif nom == 'AMR-WB':
            out.append(_amr(ch['AMR-WB/oa'], True, True))
        elif nom == 'AMRBE':
            out.append(_amr(ch['AMR'], False, False))
        elif nom == 'AMR':
            out.append(_amr(ch['AMR/oa'], False, True))
        elif nom == 'DTMFWB':
            out.append(Codec(ch['DTMFWB'], 'telephone-event', 16000, '0-15'))
        elif nom == 'DTMF':
            out.append(Codec(ch['DTMF'], 'telephone-event', 8000, '0-15'))
    return out


def offre(profil, adresse, port, session, evs_modem=False):
    s = Sdp()
    s.session = s.version = session
    s.adresse, s.port = adresse, port
    s.codecs = codecs_du_profil(profil, evs_modem)
    s.ptime, s.maxptime = profil.ptime, profil.maxptime
    s.b_as, s.b_rs, s.b_rr = profil.debit_as, profil.debit_rs, profil.debit_rr
    if profil.preconditions:
        s.qos.present = True
        s.qos.local_voulu, s.qos.distant_voulu = 'mandatory', 'optional'
    return s


def reponse(profil, o, adresse, port, session, evs_modem=False):
    """Notre réponse à une offre : son premier codec de voix que nous savons
    faire (numéro de charge gardé), ses touches à la même fréquence. None si
    aucun, ou flux refusé."""
    if o.port == 0:
        return None
    voix = o.voix(avec_evs=profil.evs and evs_modem)
    if voix is None:
        return None
    s = Sdp()
    s.session = s.version = session
    s.adresse, s.port = adresse, port
    s.codecs = [voix]
    t = o.touches(voix.frequence)
    if t:
        s.codecs.append(t)
    s.ptime = o.ptime or profil.ptime
    s.maxptime = profil.maxptime
    s.b_as, s.b_rs, s.b_rr = profil.debit_as, profil.debit_rs, profil.debit_rr
    s.sens = inverse(o.sens)
    s.refuses_avant, s.refuses_apres = list(o.refuses_avant), list(o.refuses_apres)
    if o.qos.present and profil.preconditions:
        s.qos.present = True
        s.qos.distant_pret = o.qos.local_pret
    return s


def fixe_qos(sdp, local, distant, confirmer=False):
    if sdp.qos.present:
        sdp.qos.local_pret, sdp.qos.distant_pret, sdp.qos.confirmer = local, distant, confirmer


def ressources_en_face(sdp):
    """Les ressources de l'autre côté, d'après SON SDP (son « local »)."""
    q = sdp.qos
    return not q.present or q.local_pret or q.local_voulu != 'mandatory'


def reglage_media(local, distant, entrant, profil, offre_sans_reponse=False):
    """Ce que le moteur de voix reçoit pour un appel (media.h MediaSetup) :
    le codec choisi est le premier codec de voix de la RÉPONSE ; on envoie
    avec les numéros d'en face, on reçoit avec les nôtres."""
    reponse_sdp = local if entrant and not offre_sans_reponse else distant
    choisi = reponse_sdp.voix()
    if choisi is None:
        return None
    leur = distant.pareil_a(choisi) or choisi
    notre = local.pareil_a(choisi)
    r = {'adresse_locale': local.adresse, 'port_local': local.port,
         'adresse_distante': distant.adresse, 'port_distant': distant.port,
         'rtcp_distant': distant.rtcp or 0, 'codec': leur,
         'charge_reception': notre.charge if notre else leur.charge,
         'ptime': distant.ptime or profil.ptime, 'maxptime': distant.maxptime or profil.maxptime,
         'touches': None, 'touches_reception': None,
         # un flux qu'on ne fait que recevoir (annonce, musique d'attente) tourne
         'actif': recoit(local.sens) and envoie(distant.sens)}
    t = distant.touches(leur.frequence)
    if t:
        r['touches'] = t
        m = local.touches(t.frequence)
        r['touches_reception'] = m.charge if m else t.charge
    return r

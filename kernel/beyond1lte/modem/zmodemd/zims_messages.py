# SPDX-License-Identifier: GPL-2.0
# zims : SMS par la 4G, transport SIP MESSAGE (TS 24.341 §5.3, RFC 3428).
# ztOS beyond1lte, 0.6, ligne 7.
#
# Notre code, après lecture complète de s21-modem 1cd7f76 src/sms_ims.py
# (2026-12-12). Déroulé repris (pas le code) :
#   envoi : MESSAGE vers le centre de messages (tel:+centre), corps
#     application/vnd.3gpp.sms = RP-DATA ; 202 ou 200 : accepté pour
#     transport ; le rapport arrive ensuite dans un MESSAGE du réseau
#     (RP-ACK : remis au centre ; RP-ERROR : refusé, avec sa cause) ;
#   réception : MESSAGE du réseau avec un RP-DATA : 200, puis notre RP-ACK
#     dans un MESSAGE vers la passerelle nommée par P-Asserted-Identity,
#     lié par In-Reply-To (Call-ID reçu) ;
#   centre de messages : lu dans la carte, EF_SMSP (6F42, DF_TELECOM),
#     champ TP-SCA (TS 31.102 §4.2.27).
# À nous (le modèle ne le fait pas) : plusieurs parties (zims_sms) et leur
# réassemblage à la réception, un délai pour le rapport, une file.
# Journal : longueurs, nombres de parties, références, codes. Jamais de
# numéro ni de texte.
import os

import zims_sip as sip
import zims_sms as zsms

ATTENTE_RAPPORT = 60.0      # à nous : délai pour le RP-ACK d'une partie
ATTENTE_PARTIES = 600.0     # à nous : parties manquantes d'un message long


def centre_de_smsp(enr):
    """Enregistrement EF_SMSP -> '+33…' ou None. Fin fixe de 28 octets
    (indicateurs 1, TP-DA 12, TP-SCA 12, PID, DCS, VP) ; l'étiquette avant."""
    if not enr or len(enr) < 28:
        return None
    sca = enr[len(enr) - 28 + 13:len(enr) - 28 + 25]
    n = sca[0]
    if n in (0, 0xff) or n > 11:
        return None
    chiffres = ''.join('%x%x' % (b & 15, b >> 4) for b in sca[2:1 + n]).replace('f', '')
    if not chiffres.isdigit():
        return None
    return ('+' if sca[1] == 0x91 else '') + chiffres


class Messages:
    """`actions` : envoie(m, sur_reponse) ; repond(demande, r) ;
    enregistrement() -> dict (impu, routes, agent, pani) ou None ;
    centre() -> '+…' ou None ; recu(numero, texte) ; resultat(numero, ok) ;
    arme(nom, delai, f) ; desarme(nom)."""

    def __init__(self, actions, journal, alea=os.urandom):
        self.a, self.j, self.alea = actions, journal, alea
        self.mr = int.from_bytes(alea(1), 'big')
        self.ref = int.from_bytes(alea(1), 'big')
        self.envois = {}       # mr -> dict(numero, parties restantes, ok)
        self.recus = {}        # (expéditeur, ref) -> dict(total, parties, quand)

    def _message(self, uri, corps, en_plus=()):
        reg = self.a.enregistrement()
        m = sip.Message('MESSAGE', uri)
        m.ajoute('x13alx-Forwards', 70)
        for r in reg['routes']:
            m.ajoute('Route', r)
        m.ajoute('From', '<%s>;tag=%s' % (reg['impu'], self.alea(4).hex()))
        m.ajoute('To', '<%s>' % uri)
        m.ajoute('Call-ID', self.alea(12).hex())
        m.ajoute('CSeq', '1 MESSAGE')
        m.ajoute('P-Preferred-Identity', '<%s>' % reg['impu'])
        m.ajoute('Request-Disposition', 'no-fork')
        m.ajoute('Accept-Contact', '*;+g.3gpp.smsip')
        if reg.get('pani'):
            m.ajoute('P-Access-Network-Info', reg['pani'])
        m.ajoute('User-Agent', reg['agent'])
        for n, v in en_plus:
            m.ajoute(n, v)
        m.ajoute('Content-Type', zsms.TYPE)
        m.corps = corps
        return m

    # --- envoi
    def envoie(self, numero, texte):
        """Rend False si impossible tout de suite (pas d'enregistrement, pas
        de centre, numéro invalide) ; sinon le résultat vient par
        `resultat` quand toutes les parties ont leur rapport."""
        centre = self.a.centre()
        if not self.a.enregistrement() or not centre:
            self.j('sms : %s' % ('pas enregistre' if centre else 'centre de messages inconnu'))
            return False
        try:
            self.ref = (self.ref + 1) & 0xff
            tpdus = zsms.tpdu_envoi(numero, texte, ref_concat=self.ref, mr=self.mr)
        except ValueError:
            self.j('sms : numero refuse')
            return False
        envoi = {'numero': numero, 'reste': set(), 'ok': True}
        self.j('sms : envoi en %d partie(s), %d caracteres' % (len(tpdus), len(texte)))
        for t in tpdus:
            mr = self.mr = (self.mr + 1) & 0xff
            # la référence du TPDU suit celle du RP (une par partie)
            t = t[:1] + bytes([mr]) + t[2:]
            envoi['reste'].add(mr)
            self.envois[mr] = envoi
            m = self._message('tel:' + centre, zsms.rp_data(centre, t, mr))
            self.a.envoie(m, lambda r, mr=mr: self._accepte(mr, r))
            self.a.arme('sms-rapport-%d' % mr, ATTENTE_RAPPORT, lambda mr=mr: self._rapport(mr, False, 'delai'))
        return True

    def _accepte(self, mr, r):
        if r is not None and r.code < 200:
            return
        if r is None or r.code >= 300:
            self._rapport(mr, False, 'MESSAGE %s' % (r.code if r else 'sans reponse'))
        # 2xx : accepté pour transport ; le rapport vient après

    def _rapport(self, mr, ok, pourquoi=''):
        envoi = self.envois.pop(mr, None)
        self.a.desarme('sms-rapport-%d' % mr)
        if not envoi:
            return
        self.j('sms : partie ref %d %s%s' % (mr, 'remise au centre' if ok else 'en echec',
                                             '' if ok else ' (%s)' % pourquoi))
        envoi['ok'] = envoi['ok'] and ok
        envoi['reste'].discard(mr)
        if not ok:
            # les autres parties ne comptent plus : un seul résultat
            for autre in list(envoi['reste']):
                self.envois.pop(autre, None)
                self.a.desarme('sms-rapport-%d' % autre)
            envoi['reste'].clear()
        if not envoi['reste']:
            self.a.resultat(envoi['numero'], envoi['ok'])

    # --- réception
    def demande(self, m):
        """MESSAGE du réseau ; False si ce n'est pas un SMS."""
        if m.methode != 'MESSAGE' or (m.un('Content-Type') or '').split(';')[0].strip().lower() != zsms.TYPE:
            return False
        self.a.repond(m, sip.reponse_a(m, 200, 'OK', tag=self.alea(4).hex()))
        rp = zsms.lit_rp(m.corps)
        if not rp:
            self.j('sms : corps illisible')
            return True
        if rp['type'] == zsms.RP_ACK_MT:
            self._rapport(rp['mr'], True)
        elif rp['type'] == zsms.RP_ERROR_MT:
            self._rapport(rp['mr'], False, 'cause %s' % rp.get('cause'))
        elif rp['type'] == zsms.RP_DATA_MT and 'tpdu' in rp:
            self._livre(m, rp)
        return True

    def _livre(self, m, rp):
        d = zsms.lit_deliver(rp['tpdu'])
        passerelle = ''
        for v in m.tous('P-Asserted-Identity') or m.tous('From'):
            passerelle = sip.adresse_de(v)[0]
            break
        if passerelle:
            self.a.envoie(self._message(passerelle, zsms.rp_ack(rp['mr']),
                                        [('In-Reply-To', m.un('Call-ID', ''))]), lambda r: None)
        else:
            self.j('sms : pas de passerelle pour l accuse')
        if not d or d['texte'] is None:
            self.j('sms : recu, forme non lue')
            return
        if not d['concat']:
            self.j('sms : recu, %d caracteres' % len(d['texte']))
            self.a.recu(d['expediteur'], d['texte'])
            return
        ref, total, num = d['concat']
        cle = (d['expediteur'], ref)
        r = self.recus.setdefault(cle, {'total': total, 'parties': {}})
        r['parties'][num] = d['texte']
        self.a.arme('sms-parties-%s-%d' % (abs(hash(cle)) % 100000, ref), ATTENTE_PARTIES,
                    lambda: self._parties_perdues(cle))
        self.j('sms : partie %d/%d recue (ref %d)' % (num, total, ref))
        if len(r['parties']) == r['total']:
            self.recus.pop(cle)
            self.a.desarme('sms-parties-%s-%d' % (abs(hash(cle)) % 100000, ref))
            texte = ''.join(r['parties'][k] for k in sorted(r['parties']))
            self.j('sms : recu en %d parties, %d caracteres' % (total, len(texte)))
            self.a.recu(d['expediteur'], texte)

    def _parties_perdues(self, cle):
        r = self.recus.pop(cle, None)
        if not r:
            return
        texte = ''.join(r['parties'].get(k, ' […] ') for k in range(1, r['total'] + 1))
        self.j('sms : %d partie(s) sur %d seulement' % (len(r['parties']), r['total']))
        self.a.recu(cle[0], texte)

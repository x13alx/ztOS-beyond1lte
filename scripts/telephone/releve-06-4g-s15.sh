#!/bin/bash
# releve-06-4g-s15 : relevé en LECTURE SEULE de la liaison de données 4G
# (« 4G sans données » sur l'image b de la 0.6, vu par x13alx le 2026-12-14 à
# 21 h : en 4G seule, ni le Store ni le Navigateur ne chargent ; en Wi-Fi tout
# charge). Envoyé par scripts/pilote-b1lte.ps1 -Sudo (sudo -n seulement pour
# dmesg et le pare-feu). Le Wi-Fi est coupé par le shell 1 AVANT (nmcli radio
# wifi off, puis 40 s d'attente) et rallumé APRÈS : ce script ne le touche pas.
# Aucune écriture : ni au modem, ni au réseau, ni sur le disque. Durée : 3 min
# au plus (chaque essai a son délai).
# Jamais d'identifiant : pas d'IMEI (lignes imei retirées), adresses MAC
# masquées. Les sorties vont dans releves/pilote/ (ignoré par Git).
# Marche et lecture des résultats : docs/versions/06-s15-releve-4g.md.
# Écrit pour ztOS beyond1lte, 2026-12-14 (shell 15).
export LC_ALL=C
t() { echo; echo "===== $*"; }
masque() { sed -E 's/(link\/(ether|ieee802\.11)) [0-9a-f:]+/\1 (masquee)/; s/([0-9a-f]{2}:){5}[0-9a-f]{2}/(mac masquee)/g'; }
CURL_W='code %{http_code} ip %{remote_ip} dns %{time_namelookup} tcp %{time_connect} tls %{time_appconnect} premier %{time_starttransfer} total %{time_total} octets %{size_download}\n'

t "contexte"
date -u +%FT%TZ; uname -r; grep -E '^VERSION_ID=' /etc/os-release; cut -d' ' -f1 /proc/uptime
echo "temoins /var/lib/ztos : $(ls /var/lib/ztos 2>/dev/null | tr '\n' ' ')"
echo "temoins /etc/ztos : $(ls /etc/ztos 2>/dev/null | tr '\n' ' ')"

t "1. etat publie par zmodemd (sans imei)"
grep -v -E '^imei' /run/ztoscorenetworking/status 2>&1

t "2. Wi-Fi et NetworkManager (le Wi-Fi doit etre coupe)"
nmcli -t -f WIFI,WWAN,STATE,CONNECTIVITY general 2>&1
nmcli -t -f DEVICE,TYPE,STATE device 2>&1 | masque

t "3. interfaces"
ip -br link 2>&1 | masque
ip -br addr 2>&1 | masque
ip -d link show rmnet0 2>&1 | masque
for k in disable_ipv6 accept_ra; do echo "ipv6 $k : $(cat /proc/sys/net/ipv6/conf/rmnet0/$k 2>&1)"; done
for k in all/rp_filter rmnet0/rp_filter; do echo "ipv4 $k : $(cat /proc/sys/net/ipv4/conf/$k 2>&1)"; done
echo "tcp_mtu_probing : $(cat /proc/sys/net/ipv4/tcp_mtu_probing)"

t "4. routes et regles"
ip -4 route show table all 2>&1 | grep -v -E '^(local|broadcast) '
ip -6 route show table all 2>&1 | grep -v -E '^(local|multicast|anycast) ' | head -n 20
ip -4 rule 2>&1; ip -6 rule 2>&1
echo "-- route choisie vers 1.1.1.1 :"; ip route get 1.1.1.1 2>&1

t "5. compteurs avant"
ip -s link show rmnet0 2>&1 | masque
grep -E '^(Tcp|Udp):' /proc/net/snmp

t "6. resolution (systemd-resolved)"
ls -l /etc/resolv.conf; grep -v '^#' /etc/resolv.conf
resolvectl status --no-pager 2>&1 | masque | head -n 60
for n in dl.flathub.org free.fr; do
	echo "-- resolvectl query $n :"; s=$(date +%s%N)
	r=$(timeout 25 resolvectl query --legend=no "$n" 2>&1); c=$?
	printf '%s\n' "$r" | head -n 6
	echo "   ($(( ($(date +%s%N) - s) / 1000000 )) ms, code $c)"
done
echo "-- par rmnet0 seulement :"; timeout 25 resolvectl query --legend=no -i rmnet0 free.fr 2>&1 | head -n 4

t "7. IP sans DNS (ping)"
timeout 15 ping -n -c 3 -W 3 -I rmnet0 1.1.1.1 2>&1 | tail -n 2
timeout 15 ping -n -c 3 -W 3 1.1.1.1 2>&1 | tail -n 2

t "8. taille des paquets (MTU, ne pas fragmenter)"
for s in 1200 1300 1372 1400 1422 1432 1452 1472; do
	if timeout 6 ping -n -c 1 -W 4 -M do -s "$s" -I rmnet0 1.1.1.1 >/dev/null 2>&1; then r=passe; else r=perdu; fi
	echo "$((s + 28)) octets : $r"
done

t "9. TCP et TLS (curl, 20 s au plus chacun)"
for u in https://1.1.1.1/ https://dl.flathub.org/repo/summary.idx https://www.google.fr/ http://free.fr/; do
	printf '%s : ' "$u"; curl -4 -m 20 -sS -o /dev/null -w "$CURL_W" "$u" 2>&1 | tail -n 1
done
printf 'flathub, par rmnet0 : '; curl -4 -m 20 -sS --interface rmnet0 -o /dev/null -w "$CURL_W" https://dl.flathub.org/repo/summary.idx 2>&1 | tail -n 1
printf 'flathub, IPv6 : '; curl -6 -m 20 -sS -o /dev/null -w "$CURL_W" https://dl.flathub.org/repo/summary.idx 2>&1 | tail -n 1

t "10. compteurs apres"
ip -s link show rmnet0 2>&1 | masque
grep -E '^(Tcp|Udp):' /proc/net/snmp

t "11. journal (donnees de zmodemd)"
journalctl -b --no-pager -o short-monotonic 2>/dev/null | grep -E 'donnees|contexte cid|apn|rmnet0|dns de l operateur' | tail -n 40
# des données qui tombent et remontent (une erreur de zmodemd vaut « modem
# perdu » depuis la 0.6, R3) : invisible en Wi-Fi, « chargement sans fin » en 4G
echo "-- mises en service des donnees depuis le demarrage : $(journalctl -b --no-pager 2>/dev/null | grep -c 'donnees en service')"
echo "-- modem perdu ou erreur interne : $(journalctl -b --no-pager 2>/dev/null | grep -c -E 'modem perdu|erreur interne|interne :|mise en ligne :')"
journalctl -b --no-pager -o short-monotonic 2>/dev/null | grep -E 'modem perdu|erreur interne|interne :|mise en ligne :|demarrage du modem|en ligne apres' | tail -n 15

t "12. noyau (pktproc, lien du modem)"
sudo -n dmesg 2>&1 | grep -i -E 'pktproc|rmnet|premier paquet|modem_spare' | tail -n 30
echo "-- lignes mif / mcu_ipc depuis le demarrage : $(sudo -n dmesg 2>/dev/null | grep -c -i -E 'mif|mcu_ipc')"
sudo -n dmesg 2>&1 | grep -i -E 'mif|mcu_ipc' | tail -n 15

t "13. pare-feu"
sudo -n nft list ruleset 2>&1 | head -n 40
sudo -n iptables -S 2>&1 | head -n 20

t "fin"
date -u +%FT%TZ

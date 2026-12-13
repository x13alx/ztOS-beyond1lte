#!/bin/sh
# Provenance : omonullos-beyondx (https://github.com/urinbayevoff/omonullos-beyondx, GPL-3.0), commit b05e159, kernel/beyondx/zthermal.sh
# zthermal: a thermal guard for the Galaxy S10 5G until a real thermal driver
# (TMU + cpufreq) is in. Nothing else limits heat: four big cores loaded take
# the SoC from 41 to 57 C in six seconds. Reads the TMU once a second, every
# two below CLEAR - 10 (as ztemp does, devmem only) and acts on the hottest
# of its eleven sensors:
#
#   >= SOFT (75 C): every task's affinity to the A55s (cpu0-3), so the A75s
#                   and M4s go idle; undone below CLEAR (60 C)
#   >= HARD (85 C): tasks on cpu0-3 as SOFT, and $HOT for zgov, which then
#                   keeps cpucl1/cpucl2 at their floor (520 MHz); undone
#                   below CLEAR. It used to take cpu4-7 offline, but that
#                   CPU_OFF hung the phone (15.11, 17.11: PSCI -110, APM
#                   silent, reset)
#   >= CRIT (95 C): reset now through uniLoader's watchdog (WTCNT = 1), the
#                   way back to TWRP already proven; sysrq-b if that
#                   watchdog is not running (recovery too: no reboot
#                   notifier, so INFORM3 keeps uniLoader's value)
#
# Usage: zthermal [SOFT HARD CRIT CLEAR] (whole degrees); started from
# /etc/zboot/early unless zboot.thermal=off, levels from zboot.thermal=75,85,95,60.
# Writes nothing but task affinities, cpu4-7's online files, and in the last
# case WTCNT and /proc/sysrq-trigger; no PMIC or TMU register.
#
# Added for OmonullOS, October 2026. Tested on the phone (bx15): each level
# triggered on purpose with low test levels, see docs/s10-5g/log.md.
# Modified for OmonullOS, November 2026: every 2 s while well below CLEAR
# (the guards took ~35 % of a core at idle). 17.11: HARD no longer takes
# cpu4-7 offline (it hung the phone), it asks zgov for the floor instead.
# Modified for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic),
# 2026-11-24, ztOS 0.4: also watches the second TMU block (0x100A0000: G3D
# sensors 1-4 and 9, ISP sensor 8) with its own calibration, only when its
# clock gate (CMU_PERIS +0x2048) reads like the TOP block's (+0x204c);
# otherwise the behaviour is unchanged (TOP sensors 0-10 only). See
# docs/etudes/gpu-etude.md 3.4.
# Modified for ztOS (Galaxy S10) by x13alx, with Claude (Anthropic),
# 2026-12-03: at CRIT without the watchdog, sysrq-b instead of reboot -f.
# reboot -f now runs the reboot notifiers, and reboot-mode sends a restart
# with no argument to the system (docs/etudes/etude-redemarrage.md 3.3); sysrq-b
# skips them, the same in the initramfs (busybox) and in ztOS.

B=0x10090000
SUB=0x100A0000
PERIS=0x10020000
WDT=0x10050000
HOT=/run/zthermal.hot	# zgov keeps the big clusters at their floor while it exists
rm -f $HOT
SOFT=${1:-75} HARD=${2:-85} CRIT=${3:-95} CLEAR=${4:-60}

say() {
	echo "zboot| thermal: $*" > /dev/kmsg 2>/dev/null
}

# calibration, per sensor: c25 and c85 codes (see ztemp)
two=$(( ($(devmem $B 32) >> 23) & 1 ))
s=0
while [ $s -le 10 ]; do
	t=$(devmem $((B + 4 * s)) 32)
	eval "c25_$s=$((t & 0x1ff)) c85_$s=$(((t >> 9) & 0x1ff))"
	s=$((s + 1))
done

# second block: only if its clock gate reads like the TOP one
sub=0
if [ "$(devmem $((PERIS + 0x2048)) 32)" = "$(devmem $((PERIS + 0x204c)) 32)" ]; then
	sub=1
	twos=$(( ($(devmem $SUB 32) >> 23) & 1 ))
	for s in 1 2 3 4 8 9; do
		t=$(devmem $((SUB + 4 * s)) 32)
		eval "d25_$s=$((t & 0x1ff)) d85_$s=$(((t >> 9) & 0x1ff))"
	done
else
	say "TMU SUB gate differs from TOP: G3D and ISP not watched"
fi

# hottest: HOTTEST = whole degrees, the hottest of TOP sensors 0-10 and SUB
# 1-4, 8, 9. Sets a variable instead of printing, so no subshell is forked
# (ztOS, 2026-12-12, docs/etudes/etude-reveils.md: same reads, same order)
hottest() {
	max=-100
	s=0
	for o in 0x84 0x88 0x8c 0x90 0x94 0x98; do
		w=$(devmem $((B + o)) 32)
		for code in $((w & 0x1ff)) $(((w >> 16) & 0x1ff)); do
			[ $s -le 10 ] || break
			eval "a=\$c25_$s b=\$c85_$s"
			if [ "$two" -eq 1 ] && [ "$b" -gt "$a" ]; then
				v=$(( (code - a) * 60 / (b - a) + 25 ))
			else
				v=$((code - a + 25))
			fi
			[ $v -gt $max ] && max=$v
			s=$((s + 1))
		done
	done
	[ "$sub" -eq 1 ] || { HOTTEST=$max; return; }
	for s in 1 2 3 4 8 9; do
		w=$(devmem $((SUB + 0x84 + 4 * (s / 2))) 32)
		code=$(((w >> (16 * (s % 2))) & 0x1ff))
		eval "a=\$d25_$s b=\$d85_$s"
		if [ "$twos" -eq 1 ] && [ "$b" -gt "$a" ]; then
			v=$(( (code - a) * 60 / (b - a) + 25 ))
		else
			v=$((code - a + 25))
		fi
		[ $v -gt $max ] && max=$v
	done
	HOTTEST=$max
}

affinity() {	# affinity <mask>: every task that allows it
	for t in /proc/[0-9]*/task/[0-9]*; do
		taskset -p "$1" "${t##*/}" >/dev/null 2>&1
	done
}

state=normal
hottest
say "on: soft $SOFT, hard $HARD, crit $CRIT, clear $CLEAR C; now $HOTTEST C"
while :; do
	hottest; T=$HOTTEST
	if [ "$T" -ge "$CRIT" ]; then
		say "$T C >= $CRIT: resetting now"
		touch /run/zboot.nopet
		sync
		con=$(devmem $WDT 32)
		if [ $((con & 0x21)) -eq $((0x21)) ]; then
			devmem $((WDT + 8)) 32 1
			sleep 1
		fi
		echo b > /proc/sysrq-trigger
	elif [ "$T" -ge "$HARD" ] && [ "$state" != hard ]; then
		: > $HOT
		affinity 0f
		state=hard
		say "$T C >= $HARD: tasks on cpu0-3, cpucl1/cpucl2 at their floor"
	elif [ "$T" -ge "$SOFT" ] && [ "$state" = normal ]; then
		affinity 0f
		state=soft
		say "$T C >= $SOFT: tasks kept on cpu0-3"
	elif [ "$T" -lt "$CLEAR" ] && [ "$state" != normal ]; then
		rm -f $HOT
		affinity ff
		state=normal
		say "$T C < $CLEAR: all CPUs again"
	fi
	# a soft state keeps new tasks off the big cores too: they inherit it
	# from their parents, but recheck so nothing escapes
	[ "$state" != normal ] && [ $((n = ${n:-0} + 1)) -ge 10 ] && { affinity 0f; n=0; }
	# well below every level, every other second: four loaded big cores
	# climb ~3 C/s (41 -> 57 C in 6 s), so from under CLEAR - 10 the next
	# read is still far from SOFT, and from there on it is every second
	if [ "$state" = normal ] && [ "$T" -lt $((CLEAR - 10)) ]; then
		sleep 2
	else
		sleep 1
	fi
done

#!/bin/sh
# Extra fastfetch lines read straight from sysfs/procfs (instant, no sampling).
# Usage: stats.sh cores|ram|fans. Prints nothing where the hardware or
# kernel interface is missing (macOS, VMs), and fastfetch then hides the line.
# hwmon devices are matched by name: their hwmonN numbers change between boots.

hwmon() {
	for h in /sys/class/hwmon/hwmon*; do
		[ "$(cat "$h/name" 2>/dev/null)" = "$1" ] && echo "$h" && return
	done
}

# millidegrees file -> whole degrees
deg() { echo $(($(cat "$1") / 1000)); }

case "$1" in
cores)
	# Intel coretemp: "Core N" per physical core, in core order.
	h=$(hwmon coretemp) || exit 0
	[ -n "$h" ] || exit 0
	out=
	for l in "$h"/temp*_label; do
		case $(cat "$l") in
		Core*) out="$out $(deg "${l%_label}_input")" ;;
		esac
	done
	[ -n "$out" ] && printf '%s°C\n' "${out# }"
	;;
ram)
	[ -r /proc/meminfo ] || exit 0
	line=$(awk '/^MemTotal:/{t=$2} /^MemAvailable:/{a=$2}
		END{printf "%.1f/%.1f GiB (%d%%)", (t-a)/1048576, t/1048576, (t-a)*100/t}' /proc/meminfo)
	# T2 Macs: the SMC's memory proximity sensor (TM0P).
	h=$(hwmon macsmc_hwmon)
	if [ -n "$h" ]; then
		for l in "$h"/temp*_label; do
			case $(cat "$l") in
			*"(TM0P)"*) line="$line · $(deg "${l%_label}_input")°C" ;;
			esac
		done
	fi
	echo "$line"
	;;
fans)
	h=$(hwmon macsmc_hwmon)
	[ -n "$h" ] || exit 0
	out=
	for f in "$h"/fan*_input; do
		[ -r "$f" ] && out="$out  $(cat "$f")"
	done
	[ -n "$out" ] && echo "${out#  } RPM"
	;;
esac

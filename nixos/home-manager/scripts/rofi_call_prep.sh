#!/usr/bin/env bash
# call-prep — minimal, reliable A2DP <-> HFP headset switching.
#
# HISTORY (2026-08 → 2026-10-19): this script grew a defense tower — triage,
# R1-R4 recovery ladder, AUTO escalation, verified entry, wedge healing,
# ~800 lines. The layers interacted fatally: the 2h failure look-back sent
# EVERY switch into R4a reconnects after a bad day; R4a churn rolled the
# link's ~1/8 establishment-stumble dice, generating NEW failures that
# re-poisoned the 2h window — a self-perpetuating loop (see log 17:20–17:23,
# 2026-10-19). R4a disconnects also dropped the default sink to alsa with no
# restore ("switch worked but no audio"). Tower deleted.
#
# ONE way to switch now:
#   call:  WirePlumber autoswitch off → profile off → headset-head-unit
#   music: profile a2dp-sink
# Kept, because each maps to a *proven* fatality, is O(1), and cannot loop:
#   - moonlight guard (any sink): re-linking a moonlight stream hangs the
#     whole stack (live-captured WirePlumber races, 2026-10-19 16:35–17:03)
#   - F9 debounce (3s): double-press ping-pong (17:03)
#   - default-sink re-pin after every switch (17:20 "no audio")
#   - ONE retry, then an honest error message. No ladders. No escalation.
#   - hung stack (pactl timeout): refuse to touch anything, tell the user
#     the exact restart command instead of automating recovery.
#
# Actions: call | music | toggle | menu | status
# Log: ~/.local/state/call-prep.log (one line per action)

set -u

LOG="$HOME/.local/state/call-prep.log"
TOGGLE_TS="/tmp/call-prep.last-toggle"
HFP_PROFILES=("headset-head-unit" "headset-head-unit-cvsd")
A2DP_PROFILES=("a2dp-sink" "a2dp-sink-sbc")

# ---- tiny helpers ----------------------------------------------------------

bt_card() {
	LC_ALL=C timeout 3 pactl list cards short 2>/dev/null |
		awk '$2 ~ /^bluez_card\./ {print $2; exit}'
}

active_profile() {
	LC_ALL=C timeout 3 pactl list cards 2>/dev/null |
		awk -v c="$1" '$1 == "Name:" && $2 == c {m = 1}
			m && $1 == "Active" && $2 == "Profile:" {print $3; exit}'
}

bt_sink() {
	LC_ALL=C timeout 3 pactl list sinks short 2>/dev/null |
		awk '$2 ~ /^bluez_output\./ {print $2; exit}'
}

bt_source() {
	LC_ALL=C timeout 3 pactl list sources short 2>/dev/null |
		awk '$2 ~ /^bluez_input\./ {print $2; exit}'
}

def_sink_tag() {
	LC_ALL=C timeout 3 pactl info 2>/dev/null |
		awk -F': ' '$1 == "Default Sink" {
			if ($2 ~ /^bluez_output/) print "bt"
			else if ($2 ~ /hdmi/) print "hdmi"
			else if ($2 ~ /^alsa_output/) print "alsa"
			else print "other"
			exit
		}'
}

notify() { notify-send -u normal -t 4000 "Call prep" "$1" 2>/dev/null || true; }
notify_force() { notify-send -u critical -t 6000 "Call prep" "$1" 2>/dev/null || true; }

log() {
	# ts  action  pre  post  switch=Xs  def_sink=tag
	local action="$1" pre="$2" post="$3" sw="$4"
	mkdir -p "$(dirname "$LOG")"
	printf '%s\t%s\t%s\t%s\t%s\t%s\n' \
		"$(date '+%F %T')" "$action" "$pre" "$post" "switch=${sw}" "def_sink=$(def_sink_tag)" >>"$LOG"
}

stack_alive() { timeout 3 pactl info >/dev/null 2>&1; }

moonlight_active() {
	# ANY sink, not just the BT one: the stream can attach to the headset
	# only DURING the switch churn (2026-10-19 17:03 bypass).
	LC_ALL=C timeout 3 pactl list sink-inputs 2>/dev/null |
		awk '/^Sink Input #/ {inblock = 1}
			inblock && tolower($0) ~ /moonlight/ {found = 1}
			END {exit (found ? 0 : 1)}'
}

set_profile() {
	# Try profile candidates in order; success = active profile prefix match.
	local card="$1"; shift
	local p
	for p in "$@"; do
		if timeout 3 pactl set-card-profile "$card" "$p" 2>/dev/null; then
			case "$(active_profile "$card")" in
				"$p"*) return 0 ;;
			esac
		fi
	done
	return 1
}

wait_bt_sink() {
	# The 2026-10-19 17:20 zombie: profile CAN report a2dp while WirePlumber
	# never created the sink node — profile verification alone is cosmetic.
	# Wait up to $1 s (default 3) for a real bluez sink. rc 1 = zombie.
	local i=0 sink
	while [ "$i" -lt $((${1:-3} * 2)) ]; do
		sink="$(bt_sink)"
		[ -n "$sink" ] && return 0
		sleep 0.5
		i=$((i + 1))
	done
	return 1
}

pin_default_sink() {
	# Belt against the "switch worked but no audio" default-sink loss.
	# The sink can take a moment to appear after a profile switch — wait for
	# it, then pin (2026-10-19 17:30: the silent no-op pin left def=alsa).
	local sink i=0
	while [ "$i" -lt 6 ]; do
		sink="$(bt_sink)"
		[ -n "$sink" ] && break
		sleep 0.5
		i=$((i + 1))
	done
	[ -n "$sink" ] && timeout 3 pactl set-default-sink "$sink" 2>/dev/null || true
}

bt_mac_from_card() { echo "$1" | sed 's/^bluez_card\.//; s/_/:/g'; }

card_has_a2dp() {
	# Does the card currently OFFER an a2dp profile? Post-restart WirePlumber
	# sometimes never registers the A2DP endpoint — the card then lists only
	# off + HFP and every a2dp switch fails "entity does not exist"
	# (2026-10-19 17:32). This is the pre-check for register_a2dp.
	LC_ALL=C timeout 3 pactl list cards 2>/dev/null |
		awk -v c="$1" '$1 == "Name:" && $2 == c {m = 1; next}
			m && $1 == "Active" && $2 == "Profile:" {exit}
			m && $1 ~ /^a2dp/ {found = 1}
			END {exit (found ? 0 : 1)}'
}

register_a2dp() {
	# One BT reconnect registers the missing A2DP endpoint (proven manually
	# 2026-10-19 17:33). The card provably supports A2DP, so this is endpoint
	# registration — deliberately NOT the old R4a recovery machinery. Runs
	# only from to_music when card_has_a2dp failed.
	local card="$1" mac i
	mac="$(bt_mac_from_card "$card")"
	notify "🔁 Re-registering A2DP on the headset (~15s)…"
	timeout 8 bluetoothctl disconnect "$mac" >/dev/null 2>&1
	sleep 1
	timeout 15 bluetoothctl connect "$mac" >/dev/null 2>&1
	i=0
	while [ "$i" -lt 15 ]; do
		card_has_a2dp "$card" && return 0
		sleep 1
		i=$((i + 1))
	done
	return 1
}

STATE_MAC="$HOME/.local/state/call-prep.mac"

bt_mac() {
	# MAC of the headset: from the card if present, else the last one we
	# successfully used (state file, written by remember_mac).
	local c
	c="$(bt_card)"
	if [ -n "$c" ]; then
		bt_mac_from_card "$c"
		return
	fi
	[ -s "$STATE_MAC" ] && cat "$STATE_MAC"
}

bt_mac_candidates() {
	# Paired AUDIO devices, newest first — used only when there is no state
	# file yet. BlueZ lists oldest first, so reversing puts the most recently
	# paired device (usually the current headset) first. 2026-12-16: a naive
	# forward scan picked the CMF Buds and the reconnect failed.
	LC_ALL=C timeout 5 bluetoothctl devices Paired 2>/dev/null |
		awk '{print $2}' |
		awk '{a[NR] = $0} END {for (i = NR; i > 0; i--) print a[i]}' |
		while read -r mac; do
			LC_ALL=C timeout 3 bluetoothctl info "$mac" 2>/dev/null |
				grep -qE 'Icon: audio-(headset|headphones|card)' && echo "$mac"
		done
}

device_connected() {
	LC_ALL=C timeout 3 bluetoothctl info "$1" 2>/dev/null | grep -q 'Connected: yes'
}

ensure_card() {
	# Card name, reconnecting the headset first if needed. A power-cycled
	# headset reconnects to its LAST device (multipoint — usually the phone)
	# and never pages us: 2026-12-16 a power cycle produced ZERO connection
	# attempts in the journal, while a PC-initiated `bluetoothctl connect`
	# brought it up instantly. So initiate — do not tell the user to toggle
	# the headset power.
	local card mac i tried=""
	card="$(bt_card)"
	[ -n "$card" ] && { echo "$card"; return 0; }
	notify "🔌 Reconnecting the headset…"
	for mac in $(bt_mac) $(bt_mac_candidates); do
		case " $tried " in *" $mac "*) continue ;; esac
		tried="$tried $mac"
		timeout 10 bluetoothctl connect "$mac" >/dev/null 2>&1
		i=0
		while [ "$i" -lt 12 ]; do
			card="$(bt_card)"
			[ -n "$card" ] && { echo "$card"; return 0; }
			sleep 0.5
			i=$((i + 1))
		done
	done
	return 1
}

remember_mac() {
	# Persist the working headset MAC for the next cold start.
	local card mac
	card="$(bt_card)"
	[ -z "$card" ] && return 0
	mac="$(bt_mac_from_card "$card")"
	mkdir -p "$(dirname "$STATE_MAC")"
	echo "$mac" >"$STATE_MAC"
}

# ---- preflight -------------------------------------------------------------

preflight() {
	# Returns: 0 = ok. 1 = refused (message already shown).
	if ! stack_alive; then
		notify_force "$(printf '⛔ Audio stack is hung (pactl times out).\nNothing will be switched. Fix:\nsystemctl --user restart wireplumber pipewire pipewire-pulse')"
		log "$1" hung hung 0s
		return 1
	fi
	if moonlight_active; then
		notify_force "$(printf '🛑 Moonlight audio is active — switching can hang the whole audio stack.\nStop the stream, then press again.')"
		log "$1" moonlight refused 0s
		return 1
	fi
	return 0
}

# ---- the one way to switch -------------------------------------------------

to_call() {
	local card pre sw0 sw1
	preflight call || return 1
	card="$(ensure_card)"
	if [ -z "$card" ]; then
		notify "$(printf '⚠️ Headset not reachable.\nPower it on, then press again.')"
		log call none none 0s
		return 1
	fi
	remember_mac
	pre="$(active_profile "$card")"
	case "$pre" in
		headset-head-unit*)
			# Already call mode — RE-CYCLE deliberately: the off→HFP cycle is
			# also the cure for the stale-loopback mic delay mid-call
			# (2026-08-26). No-op avoidance would remove that cure.
			:
			;;
	esac
	sw0=$(date +%s)
	# WirePlumber autoswitch off (2026-08-26 poisoning), then the cycle:
	local as_prev
	as_prev="$(wpctl settings bluetooth.autoswitch-to-headset-profile 2>/dev/null |
		awk -F': ' '$1 == "Value" {print $2; exit}')"
	wpctl settings bluetooth.autoswitch-to-headset-profile false >/dev/null 2>&1 || true
	timeout 3 pactl set-card-profile "$card" off 2>/dev/null || true
	sleep 1
	if ! set_profile "$card" "${HFP_PROFILES[@]}"; then
		sleep 2 # one retry — the link stumbles ~1/8 on establishment
		set_profile "$card" "${HFP_PROFILES[@]}" || {
			wpctl settings bluetooth.autoswitch-to-headset-profile "${as_prev:-true}" >/dev/null 2>&1 || true
			notify_force "$(printf '❌ Could not enter call mode.\nToggle the headset power once, then retry.')"
			log call "$pre" "$(active_profile "$card")" "${sw1:-?}s"
			return 1
		}
	fi
	wpctl settings bluetooth.autoswitch-to-headset-profile "${as_prev:-true}" >/dev/null 2>&1 || true
	if ! wait_bt_sink 3; then
		notify_force "$(printf '❌ Call profile set but no headset sink appeared (stack zombie).\nFix: systemctl --user restart wireplumber pipewire pipewire-pulse')"
		log call "$pre" "$(active_profile "$card")" "${sw1:-?}s"
		return 1
	fi
	pin_default_sink
	sw1=$(( $(date +%s) - sw0 ))
	if [ -n "$(bt_source)" ]; then
		notify "📞 Call mode ($(active_profile "$card")) — mic available."
	else
		notify_force "⚠️ Call mode set, but the mic source is missing. Re-press once."
	fi
	log call "$pre" "$(active_profile "$card")" "${sw1}s"
}

to_music() {
	local card pre sw0 sw1
	preflight music || return 1
	card="$(ensure_card)"
	if [ -z "$card" ]; then
		notify "$(printf '⚠️ Headset not reachable.\nPower it on, then press again.')"
		log music none none 0s
		return 1
	fi
	remember_mac
	pre="$(active_profile "$card")"
	# Endpoint pre-check (2026-10-19): a2dp missing from the card = post-
	# restart amnesia — register it ourselves instead of failing the switch.
	if ! card_has_a2dp "$card"; then
		register_a2dp "$card" || {
			notify_force "$(printf '❌ A2DP did not register after reconnect.\nToggle the headset power once, then retry.')"
			log music "$pre" "$(active_profile "$card")" 0s
			return 1
		}
	fi
	sw0=$(date +%s)
	if ! set_profile "$card" "${A2DP_PROFILES[@]}"; then
		sleep 2 # one retry, same stumble odds as the other direction
		set_profile "$card" "${A2DP_PROFILES[@]}" || {
			notify_force "$(printf '❌ Could not enter music mode.\nToggle the headset power once, then retry.')"
			log music "$pre" "$(active_profile "$card")" "${sw1:-?}s"
			return 1
		}
	fi
	if ! wait_bt_sink 3; then
		notify_force "$(printf '❌ Music profile set but no headset sink appeared (stack zombie).\nFix: systemctl --user restart wireplumber pipewire pipewire-pulse')"
		log music "$pre" "$(active_profile "$card")" "${sw1:-?}s"
		return 1
	fi
	pin_default_sink
	sw1=$(( $(date +%s) - sw0 ))
	notify "🎵 Music mode ($(active_profile "$card"))."
	log music "$pre" "$(active_profile "$card")" "${sw1}s"
}

toggle() {
	local card pre
	# debounce: two presses within 3s ping-pong the modes (2026-10-19 17:03)
	local now last
	now="$(date +%s)"
	last="$(cat "$TOGGLE_TS" 2>/dev/null || echo 0)"
	[ $((now - last)) -lt 3 ] && return 0
	echo "$now" >"$TOGGLE_TS"

	preflight toggle || return 1
	card="$(bt_card)"
	[ -z "$card" ] && { to_music; return; }
	pre="$(active_profile "$card")"
	case "$pre" in
		headset-head-unit*) to_music ;;
		*) to_call ;;
	esac
}

status() {
	notify "$(printf 'card: %s\nprofile: %s\nsink: %s\nmic: %s\ndefault: %s\nmoonlight: %s' \
		"$(bt_card || echo none)" \
		"$(active_profile "$(bt_card)" 2>/dev/null || echo none)" \
		"$(bt_sink || echo none)" \
		"$(bt_source || echo none)" \
		"$(def_sink_tag)" \
		"$(moonlight_active && echo ACTIVE || echo no)")"
}

menu() {
	local pick
	pick="$(printf '📞 Call mode\n🎵 Music mode\n↔ Toggle\nℹ Status' |
		rofi -dmenu -i -p 'call-prep' 2>/dev/null)"
	case "$pick" in
		'📞 Call mode') to_call ;;
		'🎵 Music mode') to_music ;;
		'↔ Toggle') toggle ;;
		'ℹ Status') status ;;
	esac
}

# ---- dispatch --------------------------------------------------------------

case "${1:-toggle}" in
	call) to_call ;;
	music) to_music ;;
	toggle) toggle ;;
	status) status ;;
	menu) menu ;;
	*)
		echo "usage: $0 {call|music|toggle|menu|status}" >&2
		exit 64
		;;
esac

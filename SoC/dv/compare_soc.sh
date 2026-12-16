#!/usr/bin/env bash
# soc_compare.sh REF.log RUN.log [RUN.log ...]
#   REF must be a B0 run of the same program. For every RUN:
#     B1/B2 : sig_arch, sig_timed and window must equal B0 (cycle-exact)
#     B3    : sig_arch must equal B0 (program must not read mcycle);
#             prints delta = window - window_B0 next to the measured hold/idle cycles
#   Every run: errors=0, done=1, no "SB ERROR". Exit code 1 if any check fails.
set -euo pipefail

field() {   # field <log> <key>: value of <key>=... in the [SOC-DV] summary line
  grep -m1 '^\[SOC-DV\]' "$1" | tr ' ' '\n' | sed -n "s/^$2=//p"
}

ref=$1; shift
[[ "$(field "$ref" B)" == 0 ]] || { echo "ERROR: $ref is not a B0 run"; exit 2; }
r_arch=$(field "$ref" sig_arch); r_timed=$(field "$ref" sig_timed); r_win=$(field "$ref" window)

printf '%-30s %2s %-5s %-5s %8s %9s %9s %7s %10s %s\n' \
       run B arch timed delta hold idle reshuf delta-idle status
fail=0
for log in "$@"; do
  b=$(field "$log" B);       arch=$(field "$log" sig_arch); timed=$(field "$log" sig_timed)
  win=$(field "$log" window); hold=$(field "$log" hold);    idle=$(field "$log" idle)
  resh=$(field "$log" reshuf); err=$(field "$log" errors);  done_=$(field "$log" done)
  sb_err=$(grep -c 'SB ERROR' "$log" || true)
  delta=$(( win - r_win ))

  a=OK; [[ "$arch"  == "$r_arch"  ]] || a=DIFF
  t=OK; [[ "$timed" == "$r_timed" ]] || t=DIFF
  status=PASS
  [[ $a == OK ]]                               || status=FAIL
  [[ $err == 0 && $done_ == 1 && $sb_err == 0 ]] || status=FAIL
  if [[ $b != 3 ]]; then [[ $t == OK && $delta == 0 ]] || status=FAIL; fi
  [[ $status == PASS ]] || fail=1

  printf '%-30s %2s %-5s %-5s %8d %9d %9d %7d %10d %s\n' \
         "$(basename "$log")" "$b" "$a" "$t" "$delta" "$hold" "$idle" "$resh" "$(( delta - idle ))" "$status"
done
exit $fail

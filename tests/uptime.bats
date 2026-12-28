#!/usr/bin/env bats
load common

@test "uptime — the usual line" {
  run "$BIN/uptime"
  assert_success
  assert_output --regexp '^ [0-9]{2}:[0-9]{2}:[0-9]{2} up ([0-9]+ days?, )?( ?[0-9]+:[0-9]{2}|[0-9]+ min),  [0-9]+ users?,  load average: [0-9]+\.[0-9]{2}, [0-9]+\.[0-9]{2}, [0-9]+\.[0-9]{2}$'
}

@test "uptime — the time is the local one" {
  # one of the zones has an hour of two digits, and the minutes are those of date
  for z in XXX-1 XXX-7 XXX-13 XXX+5:30; do
    a=$(TZ=$z date +%H:%M)
    run env TZ=$z "$BIN/uptime"
    b=$(TZ=$z date +%H:%M)
    [[ "$output" == " $a:"* || "$output" == " $b:"* ]]
  done
}

@test "uptime — -s and -p" {
  now=$(date +%s)
  run env TZ=XXX-3 "$BIN/uptime" -s
  assert_success
  t=$(TZ=XXX-3 date -d "$output" +%s)
  read -r up _ </proc/uptime
  d=$((now - ${up%.*} - t))
  [ "${d#-}" -le 3 ]
  run "$BIN/uptime" -p
  assert_success
  assert_output --regexp '^up [0-9]+ (decade|year|week|day|hour|minute)s?(, [0-9]+ (year|week|day|hour|minute)s?)*$'
  run "$BIN/uptime" -z
  assert_failure 1
}

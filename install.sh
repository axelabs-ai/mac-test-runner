#!/bin/bash
# Paste-once installer for a Mac that only runs AXE's tests. release.sh prints the line to paste: it checks this
# file's SHA-256 before running it, and this file checks files.tar and vfkit before installing anything.
# It reads this Mac first and stops without changing anything when a condition is missing.
# Everything goes into ~/.axe-runner, plus one login item (macOS shows a "background item added" notice).
# On a Mac that already takes tests it replaces the program files only: the device key and its number stay.
# No sudo, no password, no new account, no Docker.   Remove everything:  bash ~/.axe-runner/remove.sh
set -euo pipefail
parts="vfkit vmrun.py enroll.sh remove.sh NOTICE.md bin image"   # and axe-cli: first out and last in, see replace()
alone() {  # one paste at a time, from here until enroll.sh has ended: every program started from here on keeps fd 7
    local n
    exec 7<"$HOME"   # the lock is on the folder itself: no file is added, and there is one before the first install
    for n in {1..10}; do
        ! /usr/bin/python3 -Ic 'import fcntl; fcntl.flock(7, fcntl.LOCK_EX | fcntl.LOCK_NB)' 2>/dev/null || return 0
        sleep 1
    done
    echo "다른 창에서 설치가 진행 중입니다. 이 창에서는 아무것도 바꾸지 않았습니다. 그 창이 끝난 뒤 다시 붙여 넣으세요."
    exit 1
}
stop_old() {  # 0 only when the old worker is seen to be gone. launchctl and pgrep: "none" and "could not tell" differ.
    local domain re rc n
    domain=gui/$(id -u)
    launchctl bootout "$domain/$label" 2>/dev/null || true   # not loaded, still ending or refused: print tells
    for n in {1..60}; do
        rc=0; launchctl print "$domain/$label" >/dev/null 2>&1 || rc=$?
        [ "$rc" != 113 ] || break   # 113: no such service
        sleep 0.5
    done
    [ "$rc" = 113 ] || return 1
    # Only a Python that runs this folder's worker: not another command of the same file, nor a process that names it.
    re="^/.*/[Pp]ython[0-9.]* -I -B $(printf %s "$dir" | sed 's/[][\.*^$+?(){}|]/\\&/g')/axe-cli/axe compute auto worker\$"
    for n in {1..20}; do
        rc=0; pkill -KILL -U "$(id -u)" -f "$re" || rc=$?
        [ "$rc" != 1 ] || return 0   # 1: no such process
        [ "$rc" = 0 ] || return 1
        sleep 0.5
    done
    return 1
}
restore() {  # $dir/old exists only while a swap is unfinished: put the version before it back. Safe to repeat.
    local n
    [ -d "$dir/old" ] || return 0
    # The new axe-cli goes first and comes back last. If it cannot be removed, nothing else is touched.
    if [ -e "$dir/old/axe-cli" ] || [ -e "$dir/old/axe-cli.none" ]; then rm -rf -- "$dir/axe-cli" || return 1; fi
    for n in $parts axe-cli; do
        if [ -e "$dir/old/$n.none" ]; then rm -rf -- "$dir/$n" && rm -- "$dir/old/$n.none" || return 1
        elif [ -e "$dir/old/$n" ]; then rm -rf -- "$dir/$n" && mv "$dir/old/$n" "$dir/$n" || return 1; fi
    done
    rmdir "$dir/old"
}
hold() {  # no test runs, none can start and the old worker is gone, or exit with the files as they were
    label=ai.axelabs.mac-test-runner; plist=$HOME/Library/LaunchAgents/$label.plist   # global: undo runs at exit
    echo "돌고 있는 시험이 끝나기를 기다립니다(최대 30분)."
    # The worker holds worker.lock from before it accepts a test until its result is sent, and vmrun.py holds lock while
    # a VM runs, also when its worker is gone. With both held here no test runs and none can start until they are let go.
    exec 9>>"$dir/.axe-cli/compute/worker.lock" 8>>"$dir/lock"
    /usr/bin/python3 -Ic 'import fcntl, os, signal
signal.signal(signal.SIGALRM, lambda *_: os._exit(1))
signal.alarm(1800)
fcntl.flock(9, fcntl.LOCK_EX)
fcntl.flock(8, fcntl.LOCK_EX)' || { echo "시험이 끝나지 않았습니다. 아무것도 바꾸지 않았습니다."; exit 1; }
    : >"$dir/restart"   # from here until the worker is seen to be registered again: the next paste starts with repair
    if ! stop_old; then
        echo "전 프로그램이 끝난 것을 확인하지 못했습니다. 파일은 바꾸지 않았습니다."
        restart || true   # the mark stays: what launchd shows may still be the old job on its way out
        exit 1
    fi
}
restart() {  # 0 only when launchd shows the worker's job again
    local n
    exec 9>&- 8>&-   # the worker needs them
    for n in {1..10}; do
        launchctl bootstrap "gui/$(id -u)" "$plist" 2>/dev/null || true
        ! launchctl print "gui/$(id -u)/$label" >/dev/null 2>&1 || return 0
        sleep 1
    done
    return 1
}
started() { restart && rm -f -- "$dir/restart"; }
stuck() { echo "바꾸다 멈췄습니다. 시험은 받지 않습니다. 같은 줄을 다시 붙여 넣으면 이어집니다."; }
repair() {  # an earlier paste was cut while the worker was stopped: the version that is whole runs again, from this disk
    hold
    trap '' INT TERM HUP
    restore || { stuck; exit 1; }
    trap - INT TERM HUP
    if started; then echo "전에 멈춘 곳을 되돌렸습니다. 이 맥에 있던 프로그램이 다시 돕니다."
    else echo "이 맥에 있던 프로그램을 다시 시작하지 못했습니다. 새 프로그램으로 이어서 해 봅니다."; fi
}
undo() {  # on any exit before the swap is complete. Only a version that is whole again is started.
    if restore && started; then echo "바꾸지 못했습니다. 전 프로그램을 그대로 두었습니다."
    else stuck; fi
    rm -rf -- "$tmp"
}
replace() {
    local n
    hold
    trap undo EXIT
    trap '' INT TERM HUP   # the swap is a few renames; what still cuts it (a kill, a power cut) the next paste undoes
    restore
    rm -rf -- "$dir/old.done"
    # While $dir/old exists axe-cli is either missing or the last new part: a half-changed program cannot start.
    mkdir "$dir/old"
    for n in axe-cli $parts; do
        if [ -e "$dir/$n" ]; then mv "$dir/$n" "$dir/old/"; else : >"$dir/old/$n.none"; fi   # none: undo removes it
        [ "$n" = axe-cli ] || mv "$tmp/$n" "$dir/$n"
    done
    mv "$tmp/axe-cli" "$dir/axe-cli"
    mv "$dir/old" "$dir/old.done"   # complete from here on
    trap 'rm -rf -- "$tmp"' EXIT
    trap - INT TERM HUP
    exec 9>&- 8>&-   # the new worker needs them
    rm -rf -- "$dir/old.done" "$tmp"
}
main() {
    local base=https://github.com/axelabs-ai/mac-test-runner/releases/download/v2 files_sha=4901633d1a14c78bed35c3d8972b261dbcf43134b2fad31bec5fad81471647fb  # filled in by release.sh
    local vfkit_url=https://github.com/crc-org/vfkit/releases/download/v0.6.1/vfkit   # 0.6.3+ needs macOS 26
    local vfkit_sha=751fb934d8234c0fa0e6558d86010eb36f156a92547f791c5573767af38a2936
    local job=${1:-} bad=0 update= v n
    dir=$HOME/.axe-runner   # global, like tmp: a trap that runs at exit no longer sees main's local names
    say() { printf '%-5s %s\n' "$1" "$2"; [ "$1" != STOP ] || bad=1; }

    if [ ! -f "$dir/enrolled" ] && [ -f "$dir/enroll.sh" ]; then
        alone
        if [ ! -f "$dir/enrolled" ]; then
            echo "이미 설치돼 있습니다. 등록을 이어서 합니다."
            exec caffeinate -i bash "$dir/enroll.sh" "$job" </dev/null
        fi   # else another paste enrolled this Mac meanwhile: its worker may have a test, so only an update may follow
    fi
    if [ -f "$dir/enrolled" ]; then
        update=1; job=$(uuidgen)   # enroll.sh wants a job number; an enrolled Mac has no use for it
    fi
    echo "== 1. 읽기만 하는 점검"
    [[ $job =~ ^[0-9a-fA-F-]{36}$ ]] && say OK "작업 번호" || say STOP "줄 끝에 작업 번호가 없습니다"
    [ "$(id -u)" != 0 ] && say OK "관리자(root)가 아님" || say STOP "sudo 없이 실행하세요"
    [ "$(uname -s) $(uname -m)" = "Darwin arm64" ] && say OK "Apple 칩" || say STOP "Apple 칩 맥이 아닙니다"
    v=$(sw_vers -productVersion); [ "${v%%.*}" -ge 14 ] && say OK "macOS $v" || say STOP "macOS $v: 14 이상이 필요합니다"
    v=$(($(sysctl -n hw.memsize) >> 30)); [ "$v" -ge 16 ] && say OK "메모리 ${v}GB" || say STOP "메모리 ${v}GB: 16GB 이상이 필요합니다"
    v=$(($(df -k "$HOME" | awk 'NR==2 {print $4}') >> 20)); [ "$v" -ge 21 ] && say OK "남은 디스크 ${v}GiB" || say STOP "남은 디스크 ${v}GiB: 21GiB 이상이 필요합니다(항상 남길 20 + 우리 폴더 최대 1)"
    fdesetup status | grep -qx 'FileVault is On.' && say OK "디스크 암호화(FileVault) 켜짐" || say STOP "디스크 암호화(FileVault)가 켜져 있지 않습니다"
    say INFO "코어 $(sysctl -n hw.ncpu)개, 지금 부하 $(sysctl -n vm.loadavg)"
    # /usr/bin/python3 without the Command Line Tools opens an install window: ask xcode-select first.
    if xcode-select -p >/dev/null 2>&1 && /usr/bin/python3 -Ic 'import sys; sys.exit(sys.version_info < (3, 9))' 2>/dev/null; then
        say OK "파이썬"
    else
        say STOP "파이썬 3.9 이상(애플 명령줄 도구)이 없습니다"
    fi
    if [ -n "$update" ]; then say OK "이미 설치됨: 프로그램만 새것으로 바꿉니다"
    else [ ! -e "$dir" ] && say OK "설치된 적 없음" || say STOP "$dir 가 이미 있습니다"; fi
    [ "$bad" = 0 ] || { echo "멈췄습니다. 아무것도 바꾸지 않았습니다."; exit 1; }

    alone
    if [ -z "$update" ] && [ -e "$dir" ]; then echo "그사이 다른 창에서 설치됐습니다. 아무것도 바꾸지 않았습니다."; exit 1; fi
    if [ -n "$update" ] && [ -e "$dir/restart" ]; then repair; fi   # before the download, which may fail

    echo "== 2. 내려받기와 해시 확인"
    tmp=$(mktemp -d "$HOME/.axe-runner.new.XXXXXX")   # global: the EXIT trap outlives this function
    trap 'rm -rf -- "$tmp"; [ ! -e "$dir/restart" ] || stuck' EXIT
    curl -fsSL --proto '=https' -o "$tmp/vfkit" "$vfkit_url"
    curl -fsSL --proto '=https' -o "$tmp/files.tar" "$base/files.tar"
    printf '%s  %s\n' "$vfkit_sha" "$tmp/vfkit" "$files_sha" "$tmp/files.tar" | shasum -a 256 -c - >/dev/null \
        || { echo "내려받은 파일이 다릅니다. 지웠습니다."; exit 1; }
    tar -xf "$tmp/files.tar" -C "$tmp"
    rm "$tmp/files.tar"   # it held axe-cli/axe bin/docker vmrun.py enroll.sh remove.sh NOTICE.md image/
    chmod 0755 "$tmp/vfkit"
    codesign --verify --strict "$tmp/vfkit"
    (cd "$tmp/image" && shasum -a 256 -c SHA256SUMS >/dev/null)
    chmod 0700 "$tmp"
    if [ -n "$update" ]; then replace; else mv "$tmp" "$dir"; fi
    trap - EXIT
    echo "== 3. 등록"
    exec caffeinate -i bash "$dir/enroll.sh" "$job" </dev/null
}
main "$@"

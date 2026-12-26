#!/bin/bash
# Paste-once installer for a Mac that only runs AXE's tests. release.sh prints the line to paste: it checks this
# file's SHA-256 before running it, and this file checks files.tar and vfkit before installing anything.
# It reads this Mac first and stops without changing anything when a condition is missing.
# Everything goes into ~/.axe-runner, plus one login item (macOS shows a "background item added" notice).
# No sudo, no password, no new account, no Docker.   Remove everything:  bash ~/.axe-runner/remove.sh
set -euo pipefail
main() {
    local base=https://github.com/axelabs-ai/mac-test-runner/releases/download/v1 files_sha=cf1928d9f650a9d41d0da250b6053c4b8403d0aed04d7b3a256ae302f2dbfb2d  # filled in by release.sh
    local vfkit_url=https://github.com/crc-org/vfkit/releases/download/v0.6.1/vfkit   # 0.6.3+ needs macOS 26
    local vfkit_sha=751fb934d8234c0fa0e6558d86010eb36f156a92547f791c5573767af38a2936
    local dir=$HOME/.axe-runner job=${1:-} bad=0 v
    say() { printf '%-5s %s\n' "$1" "$2"; [ "$1" != STOP ] || bad=1; }

    if [ -f "$dir/enroll.sh" ]; then
        echo "이미 설치돼 있습니다. 등록을 이어서 합니다."
        exec caffeinate -i bash "$dir/enroll.sh" "$job" </dev/null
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
    [ ! -e "$dir" ] && say OK "설치된 적 없음" || say STOP "$dir 가 이미 있습니다"
    [ "$bad" = 0 ] || { echo "멈췄습니다. 아무것도 바꾸지 않았습니다."; exit 1; }

    echo "== 2. 내려받기와 해시 확인"
    tmp=$(mktemp -d "$HOME/.axe-runner.new.XXXXXX")   # global: the EXIT trap outlives this function
    trap 'rm -rf -- "$tmp"' EXIT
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
    mv "$tmp" "$dir"
    trap - EXIT
    echo "== 3. 등록"
    exec caffeinate -i bash "$dir/enroll.sh" "$job" </dev/null
}
main "$@"

#!/bin/zsh -f
# Run with zsh -f tests/cli.zsh. No external requests or real CLI.
source "${0:A:h:h}/macos/claude.zsh" || exit 1
tmp=$(mktemp -d) || exit 1
trap 'rm -f "$tmp/claude"; rmdir "$tmp"' EXIT
cat > "$tmp/claude" <<'MOCK'
#!/bin/sh
printf 'mock argc=%s arg1=%s arg2=%s\n' "$#" "$1" "$2"
exit 17
MOCK
chmod 700 "$tmp/claude" || exit 1
path=("$tmp" $path)
[[ $(whence -p claude) == "$tmp/claude" ]] || exit 2
function /usr/bin/curl {
  [[ "$*" == '-q -fsS --max-time 3 https://claude.ai/cdn-cgi/trace' ]] || return 99
  case "$scenario" in
    good) printf 'fl=123\nip=192.0.2.84\r\n' ;;
    wrong) print 'ip=192.0.2.1' ;;
    timeout) return 28 ;;
    empty) return 0 ;;
    http) return 22 ;;
    double) printf 'ip=192.0.2.84\nip=192.0.2.1\n' ;;
  esac
}
[[ $(whence -w /usr/bin/curl) == '/usr/bin/curl: function' ]] || exit 3
for scenario in good wrong timeout empty http double bypass;do
 if [[ $scenario == bypass ]];then
  out=$(command claude 'A B' '*' 2>&1)
 else
  out=$(claude 'A B' '*' 2>&1)
 fi
 rc=$?
 print "$scenario $rc $out"
 case $scenario in
 good|bypass) [[ $rc == 17 && "$out" == 'mock argc=2 arg1=A B arg2=*' ]] || exit 4 ;;
 *) [[ $rc == 1 && "$out" != *mock* && "$out" == *拒绝启动* ]] || exit 5 ;;
 esac
done

# BEGIN CLAUDE EXIT GUARD
claude() {
    local expected="192.0.2.84"
    local trace ip rc

    trace=$(/usr/bin/curl -q -fsS --max-time 3 \
        https://claude.ai/cdn-cgi/trace) || {
        rc=$?
        print -u2 -- "[Claude] 出口检测失败，curl 错误码 $rc，拒绝启动。"
        return 1
    }

    ip=$(printf '%s\n' "$trace" |
        /usr/bin/awk -F= '$1=="ip" {sub(/\r$/, "", $2); print $2}')

    if [[ "$ip" != "$expected" ]]; then
        print -u2 -- "[Claude] 当前出口：${ip:-无法识别}"
        print -u2 -- "[Claude] 预期出口：$expected，拒绝启动。"
        return 1
    fi

    command claude "$@"
}
# END CLAUDE EXIT GUARD

# Mac 配置、测试与回滚

[返回首页](../README.md) · [实测记录](results.md)

样机为 macOS 27.3、arm64、Claude Desktop 19.9903.1。CLI 安装目录带版本号 2.1.226，未用该值推断当前运行版本。样机已安装 Homebrew、SleepWatcher、Shadowrocket 及开发工具。下面的命令以仓库根目录为起点，按需分段执行。

## 1. 先记录基线

```zsh
sw_vers
uname -m
whence -va claude
codesign --verify --deep --strict /Applications/Claude.app
spctl -a -vv /Applications/Claude.app
scutil --proxy
scutil --dns
scutil --nc list
scutil --nc show Shadowrocket | grep -E 'OnDemand|Action|DisconnectOnSleep'
scutil --nc status Shadowrocket | grep -E '^Connected|ConnectedCount|ConnectTime|LastStatusChangeTime'
scutil --nc ondemand
route -n get default | grep interface
ifconfig -l
networksetup -listallnetworkservices
networksetup -getinfo Wi-Fi
networksetup -getinfo "iPhone USB"
dscacheutil -q host -a name claude.ai
env | cut -d= -f1 | grep -Ei 'proxy|anthropic|claude'
```

样机 HTTP 与 HTTPS 代理均为 `127.0.0.1:1082`，SOCKS 和 PAC 关闭。主 DNS 为 `198.18.0.2`，默认 IPv4 路由为 `utun9`，Wi-Fi 的作用域 DNS 仍指向本地网关。接口编号和映射地址可能改变。多个 utun 同时存在不能单独证明冲突。

`claude.ai` 当时解析为 `198.18.0.12` 和 `::ffff:198.18.0.12`，符合 Fake-IP 映射。最初 `curl -q -6 --max-time 4 https://ifconfig.co` 返回 HTTP 200，但对端是 IPv4 映射地址，正文也为 IPv4。不能凭这个结果判断原生 IPv6 可达，更不能据此判定泄露。

**可选出口检查**　下面会实际联网。仅在确认可以访问目标服务后使用。去掉显式 HTTP 代理仍可能走系统隧道，切勿将这一列解释为物理直连。

```zsh
for host in claude.ai anthropic.com claude.com claudeusercontent.com api.ip.sb; do
  url="https://$host/cdn-cgi/trace"
  [[ $host == api.ip.sb ]] && url="https://$host/ip"
  for proxy in '' 'http://127.0.0.1:1082'; do
    print -r -- "$host ${proxy:-无显式代理}"
    /usr/bin/curl -q -fsS --max-time 9 -x "$proxy" "$url" \
      -w '\nHTTP=%{http_code} peer=%{remote_ip}\n' |
      grep -E '^(ip=|HTTP=|[0-9a-fA-F:.]+$)'
  done
done
```

回显中的 `ip=` 是远端观察到的来源。`peer` 是 curl 的连接对端，可能只是本地代理或映射地址。目标未提供 trace、返回 HTML、重定向或超时时，结论是未获得有效回显。

## 2. Shadowrocket 与启动项

- Shadowrocket → 设置 → 按需连接。样机开启「按需连接」，保留「连接 · Any」一条规则，SSID、域名、DNS 条件均为空。「始终开启」「睡眠时断开」关闭。节点、分流和按需规则属于不同设置。
- 回到系统查看 `OnDemandEnabled : TRUE`、`Action : Connect`、`DisconnectOnSleep : 0`。若全局查询与具体服务冲突，同时保留两份结果，再看[会话重建记录](results.md)。
- 系统设置 → 通用 → 登录项与扩展。样机没有启用 Claude 登录时打开。后台任务实际启用，ShipIt 为更新组件，不据此认定主程序自启。没有发现 Shadowrocket 普通登录项，按需重连不等于 Mac 冷启动后必然已连接。

桌面端保留 Application Support、Cookies、IndexedDB、偏好与钥匙串 Safe Storage。当前账号登录后会产生这些数据，存在记录不能说明属于旧账号。检查时只看元数据，不要用 `security ... -w` 读取密码。遇到异常先核对当前账号和备份，勿按文件名批量清理。

## 3. 可选 IPv6 调整

样机两项原先均为 Automatic。下列命令会更改网络，可能需要管理员权限，可能影响 IPv6-only 网络、热点及局域网设备。先记下自己的原值，非 Automatic 时不要套用这里的恢复命令。

```zsh
networksetup -setv6off Wi-Fi
networksetup -setv6off "iPhone USB"
networksetup -getinfo Wi-Fi | grep IPv6
networksetup -getinfo "iPhone USB" | grep IPv6
```

这是 Mac 的两个网络服务，不改变 iPhone 自身设置。若希望保持双栈，可跳过此项。

## 4. 安装前备份

以下示例适用于普通文件、默认 Zsh 配置目录。已使用自定义 ZDOTDIR、符号链接、受管理配置或其他休眠钩子时先手工合并。保留备份路径，用于下文恢复。不要把备份放进公开仓库。

```zsh
guard_backup=$(mktemp -d "$HOME/Library/ClaudeGuard-backup.XXXXXX") || return 1
print -r -- "$guard_backup"
for f in .sleep .wakeup .zshrc; do
  if [[ -e "$HOME/$f" || -L "$HOME/$f" ]]; then
    cp -pP "$HOME/$f" "$guard_backup/$f" || return 1
  else
    touch "$guard_backup/$f.absent"
  fi
done
```

### Zsh 启动前检查

1. 先运行 `/bin/zsh -f tests/cli.zsh`，确认七个离线用例通过。随后复制模板到本地，在本地副本中替换示例 IP。
2. 检查 `whence -va claude` 和现有 `.zshrc`，发现同名别名、函数或旧版代码块时先合并，避免重复追加。

```zsh
cp macos/claude.zsh "$guard_backup/claude.local.zsh"
nano "$guard_backup/claude.local.zsh"
# 确认已将示例地址改成自己的预期值，再执行
if ! grep -qF '192.0.2.84' "$guard_backup/claude.local.zsh" &&
   ! grep -qF '# BEGIN CLAUDE EXIT GUARD' "$HOME/.zshrc" 2>/dev/null; then
  { printf '\n'; cat "$guard_backup/claude.local.zsh"; } >> "$HOME/.zshrc"
  /bin/zsh -fn "$HOME/.zshrc"
fi
```

新开交互式终端，`whence -w claude` 应为 function，`whence -p claude` 仍指向原始程序。样机路径为 `/opt/homebrew/bin/claude`。函数使用系统 curl，忽略 .curlrc，超时 3 秒，检查完整 IP，移除行尾回车。常规重复 ip 行无法与单一预期值相等。失败返回 1，成功使用 `command claude "$@"` 保留参数及真实返回码。代理环境变量仍可能影响 curl。

### SleepWatcher 钩子

先确认 `/usr/bin/python3` 可用。脚本调用 Darwin libproc，依赖本机进程结构布局，样机 Python 为 3.9.6。系统升级后先只调用只读扫描，确认没有报错。**直接执行 sleep.py 会终止匹配到的应用进程。**

```zsh
/usr/bin/python3 -IB -c 'import runpy; print(runpy.run_path("macos/sleep.py")["scan"]())'
/bin/sh -n macos/wakeup.sh
brew services list | grep sleepwatcher
pgrep -fl sleepwatcher
```

未安装时可用 `brew install sleepwatcher`。已存在自定义钩子时切勿直接覆盖。完成备份并确定可替换后执行：

```zsh
mkdir -p "$HOME/Library/Logs"
install -m 700 macos/sleep.py "$HOME/.sleep"
install -m 700 macos/wakeup.sh "$HOME/.wakeup"
# 只在服务原先未启动时执行下一行
brew services start sleepwatcher
pgrep -fl sleepwatcher
tail -n 15 "$HOME/Library/Logs/claude-sleep-guard.log"
```

检查服务参数是否实际包含 `-s` 指向当前用户的 .sleep、`-w` 指向 .wakeup。样机 LaunchAgent 为 `~/Library/LaunchAgents/sh.brew.sleepwatcher.plist`，RunAtLoad、KeepAlive 开启。若路径不同先停止验收，不要重复注册第二个服务。

**退出顺序**　只枚举当前用户的进程，读取真实可执行路径和启动时间，跳过僵尸进程。先向 `/Applications/Claude.app/Contents/MacOS/Claude` 发送 SIGTERM，每约 100 ms 复查，等待最多 3 秒。再逐个核实包内残留进程的路径、PID 和启动时间，发送 SIGKILL。等待最多 0.6 秒，清零后再隔约 80 ms 复查。每行独立时间戳。唤醒脚本只追加 WAKE。

| 日志 | 含义 |
|---|---|
| IDLE | 未发现进程。不能据此认定退出功能通过 |
| SUCCESS | 当次扫描已清零。要看前面的信号记录才能区分退出方式 |
| FAILED | 有残留，记录 PID，返回 1 |
| ERROR | 扫描等步骤发生异常，结果未验证，返回 2 |

脚本不调用 AppleScript，不用模糊命令行匹配。SIGTERM 无法保证保存进度，SIGKILL 可能造成数据丢失。进程复核与发信号之间仍有极短竞争窗口。它不处理另装的 CLI、浏览器网页或其他应用目录下的程序。

## 5. 回滚

- Shadowrocket 总开关恢复至先前状态，保留原有规则。只在原先为 Automatic 时执行 `networksetup -setv6automatic Wi-Fi` 和 `networksetup -setv6automatic "iPhone USB"`，再回读。
- 仅当本次新启动了 SleepWatcher，且没有其他任务依赖它时才执行 `brew services stop sleepwatcher`。样机原来就在运行，因此保留。
- 以下恢复钩子并保留现有版本。跨终端操作时先把 guard_backup 设成实际备份目录。若 .zshrc 后续有其他改动，只移除两条 GUARD 标记及中间的函数，不整份覆盖。

```zsh
(
  set -e
  test -n "$guard_backup" && test -d "$guard_backup" || exit 1
  save=$(mktemp -d "$guard_backup/before-restore.XXXXXX")
  for f in .sleep .wakeup; do
    [[ -f "$guard_backup/$f" || -f "$guard_backup/$f.absent" ]] || exit 1
    if [[ -e "$HOME/$f" ]]; then mv "$HOME/$f" "$save/$f"; fi
    if [[ -f "$guard_backup/$f" ]]; then cp -p "$guard_backup/$f" "$HOME/$f"; fi
  done
)
nano "$HOME/.zshrc"
# 仅移除 BEGIN CLAUDE EXIT GUARD 到 END CLAUDE EXIT GUARD（含标记）
/bin/zsh -fn "$HOME/.zshrc"
unfunction claude 2>/dev/null || true
```

新开终端确认 `whence -w claude` 已恢复。原版 .sleep 若有旧的强杀逻辑，恢复文件后也会恢复该行为。不要直接执行旧版脚本验证。

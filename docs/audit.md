# Shadowrocket 规则与日志复核

[返回首页](../README.md) · [只读 SQL](audit.sql) · [合盖时间线](results.md)

## 1. 找对数据库

样机正在写入的库位于共享容器。下载目录里的导出文件只代表过去的一个快照。复核历史窗口时要按记录的最早、最晚时间选库，不能只看文件名或修改时间。

```zsh
dir="$HOME/Library/Group Containers/group.com.liguangming.Shadowrocket/Library/Caches/Logs"
lsof -nP -c MacPacket | grep 'proxy-.*db'
ls -lt "$dir"/proxy-*.db*
# 替换成覆盖目标窗口的文件名
db="$dir/proxy-2026-12-12-233123.db"
sqlite3 -readonly "$db" '.schema logging'
sqlite3 -readonly "$db" < docs/audit.sql
```

样本为 FTS3 虚拟表 `logging(url, ua, result, type, created)`，时间按本地字符串记录，只有秒级精度。SQL 用只读连接和读事务，查询 00:04:00 至 00:08:00，含结束秒。复测时同时修改两个主窗口和合盖子窗口。先确认表结构、时区、时间单位与 UA 格式一致。若数据库仍打开，使用可读的原始 WAL 与 SHM，不要复制单个主文件、删除边车文件、强制 checkpoint 或对活跃库使用 immutable 模式。

若 SQL 结果为零，先看覆盖范围与是否记录。规则名称、目标域名甚至 URL 查询串都可能含私密信息。仅在本地查看，只发布聚合结果。

## 2. Mac 真实应用窗口

12 月 13 日 00:04:00–00:08:00 全机 161 条记录，最早 00:04:07，最晚 00:07:53。按目标筛出 52 条相关记录，其中 UA 包含 `Claude/19.9903.1` 的有 44 条。该标识支持应用归属，但不等同于操作系统 PID 级审计。

| 目标 | 总计 | 带 Claude 标识 | 命中 DOMAIN-SUFFIX |
|---|---:|---:|---|
| claude.ai:443 | 15 | 13 | claude.ai |
| api.anthropic.com:443 | 1 | 1 | anthropic.com |
| assets-proxy.anthropic.com:443 | 20 | 20 | anthropic.com |
| s-cdn.anthropic.com:443 | 2 | 2 | anthropic.com |
| downloads.claude.ai:443 | 3 | 3 | claude.ai |
| bridge.claudeusercontent.com:443 | 4 | 4 | claudeusercontent.com |
| thumbs.frame.claudeusercontent.com:443 | 1 | 1 | claudeusercontent.com |
| support.claude.com:8000 | 6 | 0 | claude.com |
| **合计** | **52** | **44** | **全部策略 A** |

- 44 条中，阶段 B 有 16 条，阶段 C 有 28 条。Claude 主站的另外两条分别是 TCP Stream 和 curl，时间与命令行测试相符。
- 6 条 UDP Relay 的时刻为 00:04:16、00:04:58、00:05:39、00:06:21、00:07:03、00:07:45。间隔约 41–42 秒，跨越应用启动与退出。无法归属具体进程，不能直接称为客户端心跳。
- 00:06:34–00:07:06 全机 42 条，策略 A 29 条、DIRECT 11 条、默认回退 2 条。11 条带 Claude 标识的记录集中在前两秒。进程清零后到主窗口结束未见新 Claude UA，仍有两条上述 UDP 记录。
- 全机 161 条中，策略 A 为 93、DIRECT 为 61、FINAL,PROXY 为 6、其他指定代理为 1。61 条直连按规则分为 cn 37、qq.com 12、apple.com 8、GEOIP CN 3 和 apple-cloudkit.com 1。6 条回退来自 Meta 相关目标和 muse.ai。不能因其他进程有直连就判定 Claude 直连。
- 当前窗口无指定第三方遥测、Stripe、Intercom、Statsig 或 ntp.org 样本。有一条 time.apple.com:123 按 apple.com 直连。域名中偶然出现连续字母 ntp 不能据此判为时间同步。

## 3. iPhone 历史导出及重复记录

| 12 月 12 日的导出 | 条数 | 覆盖时间 | 处理 |
|---|---:|---|---|
| 第一份 | 2,982 | 19:42:00–22:03:14 | 保留 |
| 第二份较早快照 | 1,409 | 22:39:12–23:21:00 | 已包含在后一次快照内 |
| 第二份较晚快照 | 1,660 | 22:39:12–23:35:15 | 保留 |

按 (url, result, created) 比较多重集合，保留同一秒内重复出现的次数。较早快照没有额外记录。合并后为 4,642 条，中间有 **35 分 58 秒** 未覆盖，空白无法证明是否发生直连。

| 目标 | 次数 | 日志策略 |
|---|---:|---|
| claude.ai | 26 | A |
| api.anthropic.com | 2 | A |
| api3.siftscience.com | 6 | A |
| browser-intake-us5-datadoghq.com | 10 | A |
| 指定 Sentry ingest 主机 | 6 | A |
| 0–3.datadog.pool.ntp.org:123 | 20 | DIRECT |

以上是选定目标，未列全机无关流量。没有 Stripe 样本无法推断将来都不会使用 Stripe。NTP 和共享遥测域名本身也无法唯一确定发起应用。

## 4. 如何理解分流规则

以下是历史配置和命中记录的说明，不是可直接覆盖当前配置的完整订阅。策略 A 只是本地标签，代替原来的策略与节点名。

| 类型 | 范围或例子 | 注意事项 |
|---|---|---|
| DOMAIN-SUFFIX | claude.ai、claude.com、anthropic.com、claudeusercontent.com | 基础域名和子域名分别检查，记录规则、策略与最终节点 |
| DOMAIN-SUFFIX | siftscience.com、stripe.com、stripe.network | 可能被多个应用共用，不能按域名直接归属 |
| DOMAIN-KEYWORD | datadoghq | 能覆盖 us5-datadoghq.com 这类带连字符的名字，匹配范围也更宽 |
| DOMAIN | 指定的 Sentry ingest 主机 | 单个项目的主机不能代表所有 Sentry 流量 |
| DOMAIN-SUFFIX | ntp.org | 样本中命中 DIRECT，实际时间同步流量单列 |
| FINAL | 默认策略 | 回退到代理和 DIRECT 分开统计，不混为一类 |

历史上 12 月 11 日 18:18–18:22 的主站测试使用 ROUTING,PROXY，18:38 起观察到策略 A。12 月 12 日 23:25:17 的指定 Sentry 记录为 FINAL,PROXY，23:26:35 改为明确的 DOMAIN 规则。配置生效前后的样本应拆开看。更新订阅后也要复核本地规则是否还在。

**最重要的边界**　这些数字是代理记录条数，不是对话数、HTTP 请求总数或抓包计数。已有连接可被复用。分流命中、实际来源 IP、进程退出和账户状态必须分别论证。

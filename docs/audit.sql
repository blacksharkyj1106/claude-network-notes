-- sqlite3 -readonly "$db" < docs/audit.sql
-- Times are literal values in the captured database, UTC+8, whole seconds.
.headers on
.mode column
PRAGMA query_only=ON;
BEGIN;
SELECT min(created) AS first_seen, max(created) AS last_seen FROM logging;
WITH w AS (
 SELECT * FROM logging WHERE created >= '2026-12-13 00:04:00'
 AND created < '2026-12-13 00:08:01'
)
SELECT count(*) AS total, sum(ua LIKE '%Claude/%') AS desktop,
 sum(result LIKE 'FINAL,PROXY%') AS fallback,
 sum(type='DIRECT') AS direct,
 sum(ua LIKE '%Claude/%' AND type='DIRECT') AS desktop_direct,
 sum(ua LIKE '%Claude/%' AND result LIKE 'FINAL,PROXY%') AS desktop_fallback
FROM w;
WITH w AS (
 SELECT created, lower(url) AS dest, ua, trim(substr(result,1,instr(result||'#','#')-1)) AS rule
 FROM logging WHERE created >= '2026-12-13 00:04:00' AND created < '2026-12-13 00:08:01'
)
SELECT dest, rule, count(*) AS n, sum(ua LIKE '%Claude/%') AS desktop,
 sum(created >= '2026-12-13 00:06:34' AND created < '2026-12-13 00:07:07') AS lid_window
FROM w WHERE ua LIKE '%Claude/%' OR dest LIKE '%claude%' OR dest LIKE '%anthropic%'
 OR dest LIKE '%siftscience%' OR dest LIKE '%datadog%' OR dest LIKE '%sentry%'
 OR dest LIKE '%stripe%' OR dest LIKE '%intercom%' OR dest LIKE '%statsig%'
 OR dest LIKE '%.ntp.org:%' OR dest LIKE 'ntp.org:%' OR dest LIKE '%:123'
GROUP BY dest,rule ORDER BY n DESC,dest;
COMMIT;

/*
 * WorkBuddy 每日签到（国内版 copilot.tencent.com）
 * 1) 抓取：开着 Surge MITM 打开 WorkBuddy（iPhone 用 Safari 打开 workbuddy.cn/app，
 *    或桌面端），经过 copilot.tencent.com / www.workbuddy.cn 的请求会自动保存登录态。
 * 2) 签到：cron 每 30 分钟唤醒一次；每天在 START~END 点之间随机挑一个时间，
 *    到点后先查状态，未签才签，签完复核并通知。当天签完后其余唤醒直接跳过。
 *    模块参数 argument 可写 start=8&end=22 调整随机时间段。
 */
const KEY = "workbuddy_auth";
const STATUS_PATH = "/v2/billing/meter/checkin-activity-status";
const CLAIM_PATH = "/v2/billing/meter/daily-checkin";
const TITLE = "WorkBuddy 签到";
const PLAN_KEY = "workbuddy_plan";
const ARGS = Object.fromEntries(
  String(typeof $argument !== "undefined" ? $argument : "").split("&").filter(Boolean).map((kv) => kv.split("="))
);
const START_H = Number(ARGS.start ?? 8);
const END_H = Number(ARGS.end ?? 22);

const isCapture = typeof $request !== "undefined";

if (isCapture) {
  capture();
} else {
  run().catch((e) => notify("❌ 出错", String(e && e.message ? e.message : e))).finally(() => $done());
}

function getHeader(h, name) {
  const k = Object.keys(h || {}).find((x) => x.toLowerCase() === name.toLowerCase());
  return k ? h[k] : "";
}

function stableCred(d) {
  if (d.authorization) return "B:" + d.authorization.replace(/^Bearer\s+/i, "").trim();
  // 只取 token/session/ticket 相关的 cookie，忽略统计类 cookie（它们每次请求都在变）
  const parts = String(d.cookie || "").split(/;\s*/).filter((kv) => /^[^=]*(token|session|ticket)[^=]*=/i.test(kv)).sort();
  return "C:" + parts.join("; ");
}

function capture() {
  const h = $request.headers || {};
  const auth = getHeader(h, "Authorization");
  const cookie = getHeader(h, "Cookie");
  const bearer = auth && /^Bearer\s+/i.test(auth);
  if (bearer || /(?:^|;\s*)[^=]*(?:token|session|ticket)[^=]*=/i.test(cookie)) {
    const origin = ($request.url.match(/^https:\/\/[^/]+/) || [""])[0];
    const data = {
      origin,
      authorization: bearer ? auth : "",
      cookie: bearer ? "" : cookie,
      uid: getHeader(h, "X-User-Id"),
      domain: getHeader(h, "X-Domain"),
      ua: getHeader(h, "User-Agent"),
      savedAt: Date.now(),
    };
    let old = null;
    try { old = JSON.parse($persistentStore.read(KEY) || "null"); } catch (_) {}
    // 已有 Bearer 且新请求只带 Cookie：不降级，跳过
    if (old && old.authorization && !data.authorization && Date.now() - (old.savedAt || 0) < 7 * 864e5) return $done({});
    // 凭证没变：什么都不做
    if (old && stableCred(old) === stableCred(data)) return $done({});
    data.notifiedAt = old ? old.notifiedAt || 0 : 0;
    // 首次保存提醒一次；之后令牌自动续期只静默保存，最多每 12 小时提醒一次
    if (!old || Date.now() - data.notifiedAt > 12 * 3600e3) {
      data.notifiedAt = Date.now();
      notify(old ? "🔄 Token 已续期" : "✅ Token 已保存", data.uid ? `UID ${data.uid}` : "已保存登录态");
    }
    $persistentStore.write(JSON.stringify(data), KEY);
  }
  $done({});
}

function post(path, auth) {
  const headers = {
    Accept: "application/json",
    "Content-Type": "application/json",
  };
  if (auth.authorization) headers.Authorization = auth.authorization;
  if (auth.cookie) headers.Cookie = auth.cookie;
  if (auth.origin && auth.cookie) { headers.Origin = auth.origin; headers.Referer = auth.origin + "/app"; }
  const base = auth.origin || "https://copilot.tencent.com";
  if (auth.uid) headers["X-User-Id"] = auth.uid;
  if (auth.domain) headers["X-Domain"] = auth.domain;
  if (auth.ua) headers["User-Agent"] = auth.ua;
  return new Promise((resolve, reject) => {
    $httpClient.post({ url: base + path, headers, body: "{}", timeout: 15 }, (err, resp, body) => {
      if (err) return reject(new Error("网络错误：" + err));
      if (resp.status === 404 && path.startsWith("/v2/")) return post(path.slice(3), auth).then(resolve, reject);
      if (resp.status === 401 || resp.status === 403) return reject(new Error("登录已失效，请打开 WorkBuddy 重新抓取 Token"));
      let json;
      try { json = JSON.parse(body); } catch (_) { return reject(new Error("返回无法解析：HTTP " + resp.status)); }
      if (json.code !== 0) return reject(new Error(json.msg || "接口返回 code " + json.code));
      resolve(json.data || {});
    });
  });
}

function today() {
  const d = new Date();
  return `${d.getFullYear()}-${d.getMonth() + 1}-${d.getDate()}`;
}

async function run() {
  let plan = {};
  try { plan = JSON.parse($persistentStore.read(PLAN_KEY) || "{}"); } catch (_) {}
  if (plan.day !== today()) {
    const span = Math.max(1, END_H - START_H) * 60;
    const at = START_H * 60 + Math.floor(Math.random() * span);
    plan = { day: today(), at, done: false, tries: 0 };
    $persistentStore.write(JSON.stringify(plan), PLAN_KEY);
    const hh = String(Math.floor(at / 60)).padStart(2, "0");
    const mm = String(at % 60).padStart(2, "0");
    notify("🎲 今日计划", `将在 ${hh}:${mm} 左右签到`);
  }
  if (plan.done) return;
  const now = new Date();
  if (now.getHours() * 60 + now.getMinutes() < plan.at) return; // 还没到今天的随机时间
  plan.tries = (plan.tries || 0) + 1;
  try {
    await checkin();
    plan.done = true;
  } catch (e) {
    if (plan.tries >= 3) plan.done = true; // 连续失败 3 次，今天不再重试
    throw e;
  } finally {
    $persistentStore.write(JSON.stringify(plan), PLAN_KEY);
  }
}

async function checkin() {
  const raw = $persistentStore.read(KEY);
  if (!raw) throw new Error("还没有 Token，请先开着 MITM 打开一次 WorkBuddy");
  const auth = JSON.parse(raw);

  const s = await post(STATUS_PATH, auth);
  if (s.active === false) return notify("ℹ️ 活动未开放", s.end_time ? `结束时间 ${s.end_time}` : "");
  if (s.today_checked_in) return notify("☑️ 今天已签到", summary(s));

  const c = await post(CLAIM_PATH, auth);
  const v = await post(STATUS_PATH, auth);
  const got = c.credit ?? c.credits ?? c.today_credit ?? v.today_credit ?? "";
  notify(v.today_checked_in ? "🎉 签到成功" : "⚠️ 已请求，状态未确认", `${got !== "" ? "+" + got + " 积分  " : ""}${summary(v)}`);
}

function summary(s) {
  const p = [];
  if (s.streak_days != null) p.push(`累计 ${s.streak_days} 天`);
  if (s.total_credits != null) p.push(`共 ${s.total_credits} 积分`);
  return p.join("，");
}

function notify(sub, body) {
  $notification.post(TITLE, sub, body || "");
}

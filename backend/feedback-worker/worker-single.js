// src/index.ts
var DEFAULT_MAIL_TO = "zzh3012723276@gmail.com";
var ALIPAY_KV_KEY = "alipay_code";
var MAX_BODY_BYTES = 8 * 1024 * 1024;
var MAX_TITLE_CHARS = 120;
var MAX_CONTENT_CHARS = 1e4;
var MAX_LOG_CHARS = 2e4;
var MAX_CONTACT_CHARS = 200;
var MAX_VERSION_CHARS = 64;
var MAX_DEVICE_CHARS = 200;
var MAX_CODE_CHARS = 200;
var MAX_NOTE_CHARS = 500;
var MAX_ATTACHMENTS = 6;
var MAX_ATTACHMENT_BYTES = 2 * 1024 * 1024;
var MAX_ATTACHMENTS_TOTAL_BYTES = 5 * 1024 * 1024;
var RATE_LIMIT_WINDOW_SECONDS = 3600;
var RATE_LIMIT_FEEDBACK = 10;
var RATE_LIMIT_REPORT = 10;
var ALLOWED_ATTACHMENT_MIME_PREFIXES = ["image/", "video/", "text/"];
var ALLOWED_ATTACHMENT_MIME = /* @__PURE__ */ new Set([
  "application/pdf",
  "application/zip",
  "application/json",
  "application/octet-stream"
]);
function corsHeaders(env) {
  return {
    "Access-Control-Allow-Origin": env.ALLOWED_ORIGIN?.trim() || "*",
    "Access-Control-Allow-Methods": "GET, POST, PUT, OPTIONS",
    "Access-Control-Allow-Headers": "Content-Type, Authorization",
    "Access-Control-Max-Age": "86400"
  };
}
function jsonResponse(env, status, body, extraHeaders = {}) {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      ...corsHeaders(env),
      ...extraHeaders
    }
  });
}
function errorResponse(env, status, error, message) {
  return jsonResponse(env, status, { ok: false, error, message });
}
function asTrimmedString(value, maxChars) {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  if (trimmed.length > maxChars) return null;
  return trimmed;
}
function optionalString(value, maxChars) {
  if (value === void 0 || value === null) return "";
  return asTrimmedString(value, maxChars);
}
function parseDeviceInfo(value) {
  if (value === void 0 || value === null) return {};
  if (typeof value !== "object" || Array.isArray(value)) return null;
  const raw = value;
  const manufacturer = optionalString(raw.manufacturer, 100);
  const model = optionalString(raw.model, 100);
  const androidRelease = optionalString(raw.androidRelease, 50);
  const appVersion = optionalString(raw.appVersion, MAX_VERSION_CHARS);
  if (manufacturer === null || model === null || androidRelease === null || appVersion === null) {
    return null;
  }
  let sdkInt;
  if (raw.sdkInt !== void 0 && raw.sdkInt !== null) {
    if (typeof raw.sdkInt !== "number" || !Number.isInteger(raw.sdkInt) || raw.sdkInt < 0 || raw.sdkInt > 1e4) {
      return null;
    }
    sdkInt = raw.sdkInt;
  }
  return {
    manufacturer: manufacturer || void 0,
    model: model || void 0,
    androidRelease: androidRelease || void 0,
    sdkInt,
    appVersion: appVersion || void 0
  };
}
function deviceLines(device, info) {
  const lines = [];
  const model = [info.manufacturer, info.model].filter(Boolean).join(" ");
  if (model) lines.push(`\u624B\u673A\u578B\u53F7\uFF1A${model}`);
  if (info.androidRelease || info.sdkInt !== void 0) {
    const sdk = info.sdkInt !== void 0 ? `\uFF08SDK ${info.sdkInt}\uFF09` : "";
    lines.push(`\u5B89\u5353\u7248\u672C\uFF1AAndroid ${info.androidRelease ?? ""}${sdk}`.trim());
  }
  if (info.appVersion) lines.push(`App \u7248\u672C\uFF1A${info.appVersion}`);
  if (lines.length === 0 && device) lines.push(`\u8BBE\u5907\uFF1A${device}`);
  else if (device && device !== model) lines.push(`\u8BBE\u5907\uFF08\u5BA2\u6237\u7AEF\u4E0A\u62A5\uFF09\uFF1A${device}`);
  return lines;
}
function sanitizeFilename(name) {
  const base = name.split(/[\\/]/).pop() ?? "attachment";
  const cleaned = base.replace(/[\u0000-\u001f\u007f"]/g, "").trim();
  return (cleaned || "attachment").slice(0, 120);
}
function parseAttachments(value) {
  if (value === void 0 || value === null) return { attachments: [] };
  if (!Array.isArray(value)) {
    return { error: "invalid_attachments", message: "\u9644\u4EF6\u683C\u5F0F\u4E0D\u5BF9" };
  }
  if (value.length > MAX_ATTACHMENTS) {
    return {
      error: "too_many_attachments",
      message: `\u9644\u4EF6\u6700\u591A ${MAX_ATTACHMENTS} \u4E2A`
    };
  }
  const attachments = [];
  let total = 0;
  for (const item of value) {
    if (typeof item !== "object" || item === null || Array.isArray(item)) {
      return { error: "invalid_attachments", message: "\u9644\u4EF6\u683C\u5F0F\u4E0D\u5BF9" };
    }
    const raw = item;
    const filename = asTrimmedString(raw.filename, 200);
    const contentType = asTrimmedString(raw.contentType, 100)?.toLowerCase();
    const dataBase64 = typeof raw.dataBase64 === "string" ? raw.dataBase64 : null;
    if (!filename || !contentType || dataBase64 === null) {
      return { error: "invalid_attachments", message: "\u9644\u4EF6\u7F3A\u6587\u4EF6\u540D/\u7C7B\u578B/\u5185\u5BB9" };
    }
    const mimeOk = ALLOWED_ATTACHMENT_MIME.has(contentType) || ALLOWED_ATTACHMENT_MIME_PREFIXES.some((p) => contentType.startsWith(p));
    if (!mimeOk) {
      return {
        error: "attachment_type_not_allowed",
        message: `\u4E0D\u652F\u6301\u7684\u9644\u4EF6\u7C7B\u578B\uFF1A${contentType}`
      };
    }
    const compact = dataBase64.replace(/\s+/g, "");
    if (compact.length === 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(compact)) {
      return { error: "invalid_attachments", message: "\u9644\u4EF6\u5185\u5BB9\u4E0D\u662F\u5408\u6CD5\u7684 base64" };
    }
    const padding = compact.endsWith("==") ? 2 : compact.endsWith("=") ? 1 : 0;
    const decodedBytes = Math.floor(compact.length * 3 / 4) - padding;
    if (decodedBytes <= 0 || decodedBytes > MAX_ATTACHMENT_BYTES) {
      return {
        error: "attachment_too_large",
        message: `\u5355\u4E2A\u9644\u4EF6\u4E0D\u80FD\u8D85\u8FC7 ${MAX_ATTACHMENT_BYTES / 1024 / 1024}MB`
      };
    }
    total += decodedBytes;
    if (total > MAX_ATTACHMENTS_TOTAL_BYTES) {
      return {
        error: "attachments_too_large",
        message: `\u9644\u4EF6\u603B\u5927\u5C0F\u4E0D\u80FD\u8D85\u8FC7 ${MAX_ATTACHMENTS_TOTAL_BYTES / 1024 / 1024}MB`
      };
    }
    attachments.push({
      filename: sanitizeFilename(filename),
      contentType,
      dataBase64: compact,
      decodedBytes
    });
  }
  return { attachments };
}
async function readJsonBody(request, env) {
  const contentLength = Number(request.headers.get("content-length") ?? "0");
  if (contentLength > MAX_BODY_BYTES) {
    return {
      response: errorResponse(env, 413, "payload_too_large", "\u63D0\u4EA4\u5185\u5BB9\u592A\u5927\u4E86")
    };
  }
  const text = await request.text();
  if (new TextEncoder().encode(text).length > MAX_BODY_BYTES) {
    return {
      response: errorResponse(env, 413, "payload_too_large", "\u63D0\u4EA4\u5185\u5BB9\u592A\u5927\u4E86")
    };
  }
  let parsed;
  try {
    parsed = JSON.parse(text);
  } catch {
    return {
      response: errorResponse(env, 400, "invalid_json", "\u8BF7\u6C42\u4E0D\u662F\u5408\u6CD5\u7684 JSON")
    };
  }
  if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
    return {
      response: errorResponse(env, 400, "invalid_json", "\u8BF7\u6C42\u4F53\u5FC5\u987B\u662F JSON \u5BF9\u8C61")
    };
  }
  return { body: parsed };
}
function isHoneypotTripped(body) {
  const trap = body.website;
  return typeof trap === "string" && trap.trim().length > 0;
}
var memoryRateLimit = /* @__PURE__ */ new Map();
async function checkRateLimit(env, bucket, ip, limit) {
  const windowId = Math.floor(Date.now() / 1e3 / RATE_LIMIT_WINDOW_SECONDS);
  const key = `rl:${bucket}:${ip}:${windowId}`;
  if (env.FEEDBACK_KV) {
    const current = Number(await env.FEEDBACK_KV.get(key) ?? "0");
    if (current >= limit) return false;
    await env.FEEDBACK_KV.put(key, String(current + 1), {
      expirationTtl: RATE_LIMIT_WINDOW_SECONDS * 2
    });
    return true;
  }
  const now = Date.now();
  const entry = memoryRateLimit.get(key);
  if (!entry || now - entry.windowStart >= RATE_LIMIT_WINDOW_SECONDS * 1e3) {
    for (const [k, v] of memoryRateLimit) {
      if (now - v.windowStart >= RATE_LIMIT_WINDOW_SECONDS * 1e3) {
        memoryRateLimit.delete(k);
      }
    }
    memoryRateLimit.set(key, { count: 1, windowStart: now });
    return true;
  }
  if (entry.count >= limit) return false;
  entry.count += 1;
  return true;
}
function clientIp(request) {
  return request.headers.get("cf-connecting-ip") ?? request.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ?? "unknown";
}
async function sendMail(env, subject, text, attachments = []) {
  const apiKey = env.RESEND_API_KEY?.trim();
  const from = env.MAIL_FROM?.trim();
  if (!apiKey || !from) {
    return {
      ok: false,
      status: 503,
      error: "mail_not_configured",
      message: "\u90AE\u4EF6\u670D\u52A1\u8FD8\u6CA1\u914D\u7F6E\u597D\uFF0C\u8BF7\u5148\u7528\u90AE\u4EF6\u76F4\u63A5\u53D1\u9001"
    };
  }
  const to = env.MAIL_TO?.trim() || DEFAULT_MAIL_TO;
  const payload = {
    from,
    to: [to],
    // 主题去掉换行，防邮件头注入。
    subject: subject.replace(/[\r\n]+/g, " ").slice(0, 200),
    text
  };
  if (attachments.length > 0) {
    payload.attachments = attachments.map((a) => ({
      filename: a.filename,
      content: a.dataBase64,
      content_type: a.contentType
    }));
  }
  let response;
  try {
    response = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${apiKey}`,
        "Content-Type": "application/json"
      },
      body: JSON.stringify(payload)
    });
  } catch (err) {
    console.error("Resend request failed", err);
    return {
      ok: false,
      status: 502,
      error: "mail_send_failed",
      message: "\u90AE\u4EF6\u53D1\u9001\u5931\u8D25\uFF0C\u8BF7\u7A0D\u540E\u518D\u8BD5\u6216\u7528\u90AE\u4EF6\u76F4\u63A5\u53D1\u9001"
    };
  }
  if (!response.ok) {
    console.error("Resend rejected mail, status", response.status);
    return {
      ok: false,
      status: 502,
      error: "mail_send_failed",
      message: "\u90AE\u4EF6\u53D1\u9001\u5931\u8D25\uFF0C\u8BF7\u7A0D\u540E\u518D\u8BD5\u6216\u7528\u90AE\u4EF6\u76F4\u63A5\u53D1\u9001"
    };
  }
  return { ok: true };
}
async function handleFeedback(request, env) {
  const parsed = await readJsonBody(request, env);
  if ("response" in parsed) return parsed.response;
  const body = parsed.body;
  if (isHoneypotTripped(body)) return jsonResponse(env, 200, { ok: true });
  const title = asTrimmedString(body.title, MAX_TITLE_CHARS);
  const content = asTrimmedString(body.content, MAX_CONTENT_CHARS);
  const version = optionalString(body.version, MAX_VERSION_CHARS);
  const device = optionalString(body.device, MAX_DEVICE_CHARS);
  const contact = optionalString(body.contact, MAX_CONTACT_CHARS);
  const log = optionalString(body.log, MAX_LOG_CHARS);
  const deviceInfo = parseDeviceInfo(body.deviceInfo);
  if (!title || !content) {
    return errorResponse(env, 400, "invalid_feedback", "\u6807\u9898\u548C\u5185\u5BB9\u4E0D\u80FD\u4E3A\u7A7A\uFF08\u6216\u592A\u957F\u4E86\uFF09");
  }
  if (version === null || device === null || contact === null || log === null) {
    return errorResponse(env, 400, "invalid_feedback", "\u67D0\u4E2A\u5B57\u6BB5\u592A\u957F\u4E86");
  }
  if (deviceInfo === null) {
    return errorResponse(env, 400, "invalid_feedback", "\u8BBE\u5907\u4FE1\u606F\u683C\u5F0F\u4E0D\u5BF9");
  }
  const parsedAttachments = parseAttachments(body.attachments);
  if ("error" in parsedAttachments) {
    return errorResponse(env, 400, parsedAttachments.error, parsedAttachments.message);
  }
  const allowed = await checkRateLimit(
    env,
    "feedback",
    clientIp(request),
    RATE_LIMIT_FEEDBACK
  );
  if (!allowed) {
    return errorResponse(env, 429, "rate_limited", "\u63D0\u4EA4\u592A\u9891\u7E41\u4E86\uFF0C\u8FC7\u4E00\u4F1A\u513F\u518D\u8BD5");
  }
  const lines = [
    `\u6807\u9898\uFF1A${title}`,
    "",
    "\u5185\u5BB9\uFF1A",
    content,
    "",
    "\u2014\u2014 \u81EA\u52A8\u8BC6\u522B\u7684\u8BBE\u5907\u4FE1\u606F \u2014\u2014",
    ...deviceLines(device, deviceInfo)
  ];
  if (version && !deviceInfo.appVersion) lines.push(`App \u7248\u672C\uFF1A${version}`);
  if (contact) lines.push(`\u8054\u7CFB\u65B9\u5F0F\uFF1A${contact}`);
  if (log) lines.push("", "\u2014\u2014 \u65E5\u5FD7 \u2014\u2014", log);
  if (parsedAttachments.attachments.length > 0) {
    lines.push(
      "",
      `\u9644\u4EF6\uFF1A${parsedAttachments.attachments.map((a) => a.filename).join("\u3001")}`
    );
  }
  const ts = Date.now();
  let stored = false;
  if (env.FEEDBACK_KV) {
    await env.FEEDBACK_KV.put(`feedback:${ts}`, JSON.stringify({ title, content, version, device, contact, log, deviceInfo, attachments: parsedAttachments.attachments.map((a) => ({ filename: a.filename, contentType: a.contentType, decodedBytes: a.decodedBytes })), receivedAt: new Date(ts).toISOString() }));
    stored = true;
  }
  let mailed = false;
  if (env.RESEND_API_KEY?.trim()) {
    const mail = await sendMail(env, `[Pinely \u53CD\u9988] ${title}`, lines.join("\n"), parsedAttachments.attachments);
    mailed = mail.ok;
    if (!mail.ok && !stored) return errorResponse(env, mail.status, mail.error, mail.message);
  }
  if (!stored && !mailed) return errorResponse(env, 503, "mail_not_configured", "\u90AE\u4EF6\u670D\u52A1\u8FD8\u6CA1\u914D\u7F6E\u597D\uFF0C\u8BF7\u5148\u7528\u90AE\u4EF6\u76F4\u63A5\u53D1\u9001");
  return jsonResponse(env, 200, { ok: true, stored, mailed });
}
async function readAlipayCode(env) {
  if (env.FEEDBACK_KV) {
    const raw = await env.FEEDBACK_KV.get(ALIPAY_KV_KEY);
    if (raw) {
      try {
        const parsed = JSON.parse(raw);
        if (typeof parsed.code === "string" && parsed.code.trim()) {
          return {
            code: parsed.code,
            note: typeof parsed.note === "string" ? parsed.note : "",
            updatedAt: typeof parsed.updatedAt === "string" ? parsed.updatedAt : null
          };
        }
      } catch {
        if (raw.trim()) return { code: raw.trim(), note: "", updatedAt: null };
      }
    }
  }
  const fallback = env.ALIPAY_CODE?.trim();
  if (fallback) {
    return { code: fallback, note: env.ALIPAY_NOTE?.trim() ?? "", updatedAt: null };
  }
  return null;
}
async function handleGetAlipayCode(env) {
  const stored = await readAlipayCode(env);
  if (!stored) {
    return jsonResponse(env, 200, { ok: true, code: "", note: "\u4F5C\u8005\u8FD8\u6CA1\u8BBE\u7F6E\u5F53\u524D\u53E3\u4EE4", updatedAt: null });
  }
  return jsonResponse(
    env,
    200,
    { ok: true, code: stored.code, note: stored.note, updatedAt: stored.updatedAt },
    // 口令本来就是公开下发的，允许边缘缓存 60 秒；管理员改完口令
    // 最多晚 60 秒在客户端生效，换取少打 KV。
    { "Cache-Control": "public, max-age=60" }
  );
}
async function handleReportAlipayCode(request, env) {
  const parsed = await readJsonBody(request, env);
  if ("response" in parsed) return parsed.response;
  const body = parsed.body;
  if (isHoneypotTripped(body)) return jsonResponse(env, 200, { ok: true });
  const code = asTrimmedString(body.code, MAX_CODE_CHARS);
  const note = optionalString(body.note, MAX_NOTE_CHARS);
  const version = optionalString(body.version, MAX_VERSION_CHARS);
  const device = optionalString(body.device, MAX_DEVICE_CHARS);
  const deviceInfo = parseDeviceInfo(body.deviceInfo);
  if (!code) {
    return errorResponse(env, 400, "invalid_code", "\u53E3\u4EE4\u4E0D\u80FD\u4E3A\u7A7A\uFF08\u6216\u592A\u957F\u4E86\uFF09");
  }
  if (note === null || version === null || device === null || deviceInfo === null) {
    return errorResponse(env, 400, "invalid_code", "\u67D0\u4E2A\u5B57\u6BB5\u592A\u957F\u4E86\u6216\u683C\u5F0F\u4E0D\u5BF9");
  }
  const allowed = await checkRateLimit(
    env,
    "alipay-report",
    clientIp(request),
    RATE_LIMIT_REPORT
  );
  if (!allowed) {
    return errorResponse(env, 429, "rate_limited", "\u63D0\u4EA4\u592A\u9891\u7E41\u4E86\uFF0C\u8FC7\u4E00\u4F1A\u513F\u518D\u8BD5");
  }
  const lines = [
    `\u652F\u4ED8\u5B9D\u7EA2\u5305\u53E3\u4EE4\uFF1A${code}`,
    `\u5907\u6CE8\uFF1A${note || "\uFF08\u65E0\uFF09"}`,
    "",
    "\u2014\u2014 \u81EA\u52A8\u8BC6\u522B\u7684\u8BBE\u5907\u4FE1\u606F \u2014\u2014",
    ...deviceLines(device, deviceInfo)
  ];
  if (version && !deviceInfo.appVersion) lines.push(`App \u7248\u672C\uFF1A${version}`);
  const ts = Date.now();
  let stored = false;
  if (env.FEEDBACK_KV) {
    await env.FEEDBACK_KV.put(`alipay-report:${ts}`, JSON.stringify({ code, note, version, device, deviceInfo, receivedAt: new Date(ts).toISOString() }));
    stored = true;
  }
  let mailed = false;
  if (env.RESEND_API_KEY?.trim()) {
    const mail = await sendMail(env, "Pinely \u652F\u4ED8\u5B9D\u7EA2\u5305\u53E3\u4EE4\u8D5E\u8D4F", lines.join("\n"));
    mailed = mail.ok;
    if (!mail.ok && !stored) return errorResponse(env, mail.status, mail.error, mail.message);
  }
  if (!stored && !mailed) return errorResponse(env, 503, "mail_not_configured", "\u90AE\u4EF6\u670D\u52A1\u8FD8\u6CA1\u914D\u7F6E\u597D\uFF0C\u8BF7\u5148\u7528\u90AE\u4EF6\u76F4\u63A5\u53D1\u9001");
  return jsonResponse(env, 200, { ok: true, stored, mailed });
}
async function tokensEqual(a, b) {
  const encoder = new TextEncoder();
  const [digestA, digestB] = await Promise.all([
    crypto.subtle.digest("SHA-256", encoder.encode(a)),
    crypto.subtle.digest("SHA-256", encoder.encode(b))
  ]);
  const bytesA = new Uint8Array(digestA);
  const bytesB = new Uint8Array(digestB);
  let diff = 0;
  for (let i = 0; i < bytesA.length; i++) diff |= bytesA[i] ^ bytesB[i];
  return diff === 0;
}
async function handlePutAlipayCode(request, env) {
  const adminToken = env.ADMIN_TOKEN?.trim();
  if (!adminToken) {
    return errorResponse(
      env,
      503,
      "admin_not_configured",
      "\u7BA1\u7406\u5458\u4EE4\u724C\u8FD8\u6CA1\u914D\u7F6E\uFF0C\u4E0D\u80FD\u6539\u53E3\u4EE4"
    );
  }
  const auth = request.headers.get("authorization") ?? "";
  const presented = auth.startsWith("Bearer ") ? auth.slice("Bearer ".length) : "";
  if (!presented || !await tokensEqual(presented, adminToken)) {
    return errorResponse(env, 401, "unauthorized", "\u7BA1\u7406\u5458\u4EE4\u724C\u4E0D\u5BF9");
  }
  if (!env.FEEDBACK_KV) {
    return errorResponse(
      env,
      503,
      "kv_not_configured",
      "\u6CA1\u7ED1 KV\uFF0C\u53E3\u4EE4\u6CA1\u6CD5\u6301\u4E45\u5316\uFF1B\u8BF7\u5148\u7ED1 FEEDBACK_KV \u518D\u6539\u53E3\u4EE4"
    );
  }
  const parsed = await readJsonBody(request, env);
  if ("response" in parsed) return parsed.response;
  const code = asTrimmedString(parsed.body.code, MAX_CODE_CHARS);
  const note = optionalString(parsed.body.note, MAX_NOTE_CHARS);
  if (!code || note === null) {
    return errorResponse(env, 400, "invalid_code", "\u53E3\u4EE4\u4E0D\u80FD\u4E3A\u7A7A\uFF08\u6216\u5907\u6CE8\u592A\u957F\u4E86\uFF09");
  }
  const stored = {
    code,
    note,
    updatedAt: (/* @__PURE__ */ new Date()).toISOString()
  };
  await env.FEEDBACK_KV.put(ALIPAY_KV_KEY, JSON.stringify(stored));
  return jsonResponse(env, 200, { ok: true, ...stored });
}
var index_default = {
  async fetch(request, env) {
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";
    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: corsHeaders(env) });
    }
    try {
      if (path === "/") {
        if (request.method !== "GET") {
          return errorResponse(env, 405, "method_not_allowed", "\u8FD9\u4E2A\u63A5\u53E3\u53EA\u652F\u6301 GET");
        }
        return jsonResponse(env, 200, {
          ok: true,
          service: "pinely-feedback",
          version: 1,
          mailConfigured: Boolean(env.RESEND_API_KEY?.trim() && env.MAIL_FROM?.trim()),
          kvConfigured: Boolean(env.FEEDBACK_KV),
          endpoints: [
            "POST /feedback",
            "GET /alipay-code",
            "POST /alipay-code/report",
            "PUT /alipay-code"
          ]
        });
      }
      if (path === "/feedback") {
        if (request.method !== "POST") {
          return errorResponse(env, 405, "method_not_allowed", "\u8FD9\u4E2A\u63A5\u53E3\u53EA\u652F\u6301 POST");
        }
        return await handleFeedback(request, env);
      }
      if (path === "/alipay-code") {
        if (request.method === "GET") return await handleGetAlipayCode(env);
        if (request.method === "PUT") return await handlePutAlipayCode(request, env);
        return errorResponse(env, 405, "method_not_allowed", "\u8FD9\u4E2A\u63A5\u53E3\u53EA\u652F\u6301 GET / PUT");
      }
      if (path === "/alipay-code/report") {
        if (request.method !== "POST") {
          return errorResponse(env, 405, "method_not_allowed", "\u8FD9\u4E2A\u63A5\u53E3\u53EA\u652F\u6301 POST");
        }
        return await handleReportAlipayCode(request, env);
      }
      return errorResponse(env, 404, "not_found", "\u6CA1\u6709\u8FD9\u4E2A\u63A5\u53E3");
    } catch (err) {
      console.error("Unhandled error", err);
      return errorResponse(env, 500, "internal_error", "\u670D\u52A1\u5668\u5F00\u5C0F\u5DEE\u4E86\uFF0C\u8BF7\u7A0D\u540E\u518D\u8BD5");
    }
  }
};
export {
  index_default as default
};

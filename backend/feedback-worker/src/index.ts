/**
 * Pinely 反馈 / 赞赏后端（Cloudflare Worker）。
 *
 * 职责只有三件：
 *   1. POST /feedback          收安卓端 Bug 反馈，转发邮件到 MAIL_TO。
 *   2. GET  /alipay-code       下发当前支付宝口令文案（KV 优先，环境变量兜底）。
 *   3. POST /alipay-code/report 用户提交的口令上报，转发邮件到 MAIL_TO。
 *   4. PUT  /alipay-code       管理员（Bearer ADMIN_TOKEN）改口令，写 KV，
 *                              改完不用发版，安卓端下次打开支持页即取到新口令。
 *
 * 所有密钥只从环境变量 / secret 读，代码里不写死任何 key / 密码：
 *   RESEND_API_KEY  Resend API key（secret）
 *   MAIL_FROM       发信地址，如 Pinely <feedback@your-domain>（var 或 secret）
 *   MAIL_TO         收件人，默认 zzh3012723276@gmail.com（var，可改）
 *   ADMIN_TOKEN     改口令用的管理员令牌（secret，自己生成一串随机字符）
 *   ALIPAY_CODE     口令兜底文案（var/secret，KV 里有值时以 KV 为准）
 *   ALIPAY_NOTE     口令兜底备注（可选）
 *   ALLOWED_ORIGIN  CORS 允许源，默认 *（安卓原生请求不受 CORS 限制，
 *                   这个头主要给将来可能的网页端用）
 *   FEEDBACK_KV     KV namespace 绑定（存口令 + 限流计数），可选但强烈建议绑
 *
 * 邮件走 Resend API。没配 RESEND_API_KEY / MAIL_FROM 时返回 503
 * mail_not_configured，绝不假装发送成功——安卓端收到后会提示用户改走
 * mailto 兜底。
 *
 * 备选方案（未启用，仅留注释）：MailChannels
 *   Cloudflare Workers 曾可通过 https://api.mailchannels.net/tx/v1/send
 *   免费发信，但需先给发信域名配 SPF/DKIM 并做 Domain Lockdown TXT 记录，
 *   且免费政策已多次变动。要切过去时把 sendMail() 里的 fetch 换成
 *   MailChannels 的 personalizations 形状即可，其余校验/限流逻辑不动。
 */

export interface Env {
  FEEDBACK_KV?: KVNamespace;
  RESEND_API_KEY?: string;
  MAIL_FROM?: string;
  MAIL_TO?: string;
  ADMIN_TOKEN?: string;
  ALIPAY_CODE?: string;
  ALIPAY_NOTE?: string;
  ALLOWED_ORIGIN?: string;
}

const DEFAULT_MAIL_TO = "zzh3012723276@gmail.com";
const ALIPAY_KV_KEY = "alipay_code";

// ---- 限额（与安卓端 FeedbackBackend 的客户端预检保持一致） ----
const MAX_BODY_BYTES = 8 * 1024 * 1024; // 整个请求体（含 base64 附件）
const MAX_TITLE_CHARS = 120;
const MAX_CONTENT_CHARS = 10_000;
const MAX_LOG_CHARS = 20_000;
const MAX_CONTACT_CHARS = 200;
const MAX_VERSION_CHARS = 64;
const MAX_DEVICE_CHARS = 200;
const MAX_CODE_CHARS = 200;
const MAX_NOTE_CHARS = 500;
const MAX_ATTACHMENTS = 6;
const MAX_ATTACHMENT_BYTES = 2 * 1024 * 1024; // 单个附件解码后
const MAX_ATTACHMENTS_TOTAL_BYTES = 5 * 1024 * 1024; // 附件解码后总和

// ---- 限流：同一 IP 每小时窗口内 ----
const RATE_LIMIT_WINDOW_SECONDS = 3600;
const RATE_LIMIT_FEEDBACK = 10;
const RATE_LIMIT_REPORT = 10;

const ALLOWED_ATTACHMENT_MIME_PREFIXES = ["image/", "video/", "text/"];
const ALLOWED_ATTACHMENT_MIME = new Set([
  "application/pdf",
  "application/zip",
  "application/json",
  "application/octet-stream",
]);

interface DeviceInfo {
  manufacturer?: string;
  model?: string;
  androidRelease?: string;
  sdkInt?: number;
  appVersion?: string;
}

interface AttachmentInput {
  filename: string;
  contentType: string;
  dataBase64: string;
  decodedBytes: number;
}

// ---------------------------------------------------------------------------
// 响应工具：成功 { ok:true, ... }，失败统一 { ok:false, error, message }
// ---------------------------------------------------------------------------

function corsHeaders(env: Env): Record<string, string> {
  return {
    "Access-Control-Allow-Origin": env.ALLOWED_ORIGIN?.trim() || "*",
    "Access-Control-Allow-Methods": "GET, POST, PUT, OPTIONS",
    "Access-Control-Allow-Headers": "Content-Type, Authorization",
    "Access-Control-Max-Age": "86400",
  };
}

function jsonResponse(
  env: Env,
  status: number,
  body: Record<string, unknown>,
  extraHeaders: Record<string, string> = {},
): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: {
      "Content-Type": "application/json; charset=utf-8",
      ...corsHeaders(env),
      ...extraHeaders,
    },
  });
}

function errorResponse(
  env: Env,
  status: number,
  error: string,
  message: string,
): Response {
  return jsonResponse(env, status, { ok: false, error, message });
}

// ---------------------------------------------------------------------------
// 输入校验小工具
// ---------------------------------------------------------------------------

function asTrimmedString(value: unknown, maxChars: number): string | null {
  if (typeof value !== "string") return null;
  const trimmed = value.trim();
  if (trimmed.length > maxChars) return null;
  return trimmed;
}

/** 可选字符串：缺省/空 -> ""；类型不对或超长 -> null（表示校验失败）。 */
function optionalString(value: unknown, maxChars: number): string | null {
  if (value === undefined || value === null) return "";
  return asTrimmedString(value, maxChars);
}

function parseDeviceInfo(value: unknown): DeviceInfo | null {
  if (value === undefined || value === null) return {};
  if (typeof value !== "object" || Array.isArray(value)) return null;
  const raw = value as Record<string, unknown>;
  const manufacturer = optionalString(raw.manufacturer, 100);
  const model = optionalString(raw.model, 100);
  const androidRelease = optionalString(raw.androidRelease, 50);
  const appVersion = optionalString(raw.appVersion, MAX_VERSION_CHARS);
  if (
    manufacturer === null ||
    model === null ||
    androidRelease === null ||
    appVersion === null
  ) {
    return null;
  }
  let sdkInt: number | undefined;
  if (raw.sdkInt !== undefined && raw.sdkInt !== null) {
    if (
      typeof raw.sdkInt !== "number" ||
      !Number.isInteger(raw.sdkInt) ||
      raw.sdkInt < 0 ||
      raw.sdkInt > 10_000
    ) {
      return null;
    }
    sdkInt = raw.sdkInt;
  }
  return {
    manufacturer: manufacturer || undefined,
    model: model || undefined,
    androidRelease: androidRelease || undefined,
    sdkInt,
    appVersion: appVersion || undefined,
  };
}

/** 邮件正文里的设备段：结构化字段优先，退回 device 字符串。 */
function deviceLines(device: string, info: DeviceInfo): string[] {
  const lines: string[] = [];
  const model = [info.manufacturer, info.model].filter(Boolean).join(" ");
  if (model) lines.push(`手机型号：${model}`);
  if (info.androidRelease || info.sdkInt !== undefined) {
    const sdk = info.sdkInt !== undefined ? `（SDK ${info.sdkInt}）` : "";
    lines.push(`安卓版本：Android ${info.androidRelease ?? ""}${sdk}`.trim());
  }
  if (info.appVersion) lines.push(`App 版本：${info.appVersion}`);
  if (lines.length === 0 && device) lines.push(`设备：${device}`);
  else if (device && device !== model) lines.push(`设备（客户端上报）：${device}`);
  return lines;
}

function sanitizeFilename(name: string): string {
  // 去掉路径与控制字符，邮件附件名只留 basename。
  const base = name.split(/[\\/]/).pop() ?? "attachment";
  const cleaned = base.replace(/[\u0000-\u001f\u007f"]/g, "").trim();
  return (cleaned || "attachment").slice(0, 120);
}

function parseAttachments(
  value: unknown,
): { attachments: AttachmentInput[] } | { error: string; message: string } {
  if (value === undefined || value === null) return { attachments: [] };
  if (!Array.isArray(value)) {
    return { error: "invalid_attachments", message: "附件格式不对" };
  }
  if (value.length > MAX_ATTACHMENTS) {
    return {
      error: "too_many_attachments",
      message: `附件最多 ${MAX_ATTACHMENTS} 个`,
    };
  }
  const attachments: AttachmentInput[] = [];
  let total = 0;
  for (const item of value) {
    if (typeof item !== "object" || item === null || Array.isArray(item)) {
      return { error: "invalid_attachments", message: "附件格式不对" };
    }
    const raw = item as Record<string, unknown>;
    const filename = asTrimmedString(raw.filename, 200);
    const contentType = asTrimmedString(raw.contentType, 100)?.toLowerCase();
    const dataBase64 = typeof raw.dataBase64 === "string" ? raw.dataBase64 : null;
    if (!filename || !contentType || dataBase64 === null) {
      return { error: "invalid_attachments", message: "附件缺文件名/类型/内容" };
    }
    const mimeOk =
      ALLOWED_ATTACHMENT_MIME.has(contentType) ||
      ALLOWED_ATTACHMENT_MIME_PREFIXES.some((p) => contentType.startsWith(p));
    if (!mimeOk) {
      return {
        error: "attachment_type_not_allowed",
        message: `不支持的附件类型：${contentType}`,
      };
    }
    const compact = dataBase64.replace(/\s+/g, "");
    if (compact.length === 0 || !/^[A-Za-z0-9+/]+={0,2}$/.test(compact)) {
      return { error: "invalid_attachments", message: "附件内容不是合法的 base64" };
    }
    const padding = compact.endsWith("==") ? 2 : compact.endsWith("=") ? 1 : 0;
    const decodedBytes = Math.floor((compact.length * 3) / 4) - padding;
    if (decodedBytes <= 0 || decodedBytes > MAX_ATTACHMENT_BYTES) {
      return {
        error: "attachment_too_large",
        message: `单个附件不能超过 ${MAX_ATTACHMENT_BYTES / 1024 / 1024}MB`,
      };
    }
    total += decodedBytes;
    if (total > MAX_ATTACHMENTS_TOTAL_BYTES) {
      return {
        error: "attachments_too_large",
        message: `附件总大小不能超过 ${MAX_ATTACHMENTS_TOTAL_BYTES / 1024 / 1024}MB`,
      };
    }
    attachments.push({
      filename: sanitizeFilename(filename),
      contentType,
      dataBase64: compact,
      decodedBytes,
    });
  }
  return { attachments };
}

/** 读取 JSON 请求体，带大小上限。返回 null 表示已生成错误响应。 */
async function readJsonBody(
  request: Request,
  env: Env,
): Promise<{ body: Record<string, unknown> } | { response: Response }> {
  const contentLength = Number(request.headers.get("content-length") ?? "0");
  if (contentLength > MAX_BODY_BYTES) {
    return {
      response: errorResponse(env, 413, "payload_too_large", "提交内容太大了"),
    };
  }
  const text = await request.text();
  if (new TextEncoder().encode(text).length > MAX_BODY_BYTES) {
    return {
      response: errorResponse(env, 413, "payload_too_large", "提交内容太大了"),
    };
  }
  let parsed: unknown;
  try {
    parsed = JSON.parse(text);
  } catch {
    return {
      response: errorResponse(env, 400, "invalid_json", "请求不是合法的 JSON"),
    };
  }
  if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
    return {
      response: errorResponse(env, 400, "invalid_json", "请求体必须是 JSON 对象"),
    };
  }
  return { body: parsed as Record<string, unknown> };
}

/**
 * 蜜罐：正常客户端永远发空字符串。填了值的多半是机器人表单填充，
 * 直接假装成功丢弃，不发邮件、也不暴露被识破。
 */
function isHoneypotTripped(body: Record<string, unknown>): boolean {
  const trap = body.website;
  return typeof trap === "string" && trap.trim().length > 0;
}

// ---------------------------------------------------------------------------
// 限流：KV 计数优先；没绑 KV 时退回 isolate 内存计数。
// 内存降级的局限：每个 Worker isolate 一份计数、重启即清零、多机房不共享，
// 只能挡住最粗暴的刷量，正式部署请绑 KV。KV 本身是最终一致，计数在
// 高并发下也可能少算——这是防滥用不是计费，够用。
// ---------------------------------------------------------------------------

const memoryRateLimit = new Map<string, { count: number; windowStart: number }>();

async function checkRateLimit(
  env: Env,
  bucket: string,
  ip: string,
  limit: number,
): Promise<boolean> {
  const windowId = Math.floor(Date.now() / 1000 / RATE_LIMIT_WINDOW_SECONDS);
  const key = `rl:${bucket}:${ip}:${windowId}`;
  if (env.FEEDBACK_KV) {
    const current = Number((await env.FEEDBACK_KV.get(key)) ?? "0");
    if (current >= limit) return false;
    await env.FEEDBACK_KV.put(key, String(current + 1), {
      expirationTtl: RATE_LIMIT_WINDOW_SECONDS * 2,
    });
    return true;
  }
  const now = Date.now();
  const entry = memoryRateLimit.get(key);
  if (!entry || now - entry.windowStart >= RATE_LIMIT_WINDOW_SECONDS * 1000) {
    // 顺手清掉过期键，避免 Map 无限长。
    for (const [k, v] of memoryRateLimit) {
      if (now - v.windowStart >= RATE_LIMIT_WINDOW_SECONDS * 1000) {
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

function clientIp(request: Request): string {
  return (
    request.headers.get("cf-connecting-ip") ??
    request.headers.get("x-forwarded-for")?.split(",")[0]?.trim() ??
    "unknown"
  );
}

// ---------------------------------------------------------------------------
// 发邮件（Resend）
// ---------------------------------------------------------------------------

type MailResult =
  | { ok: true }
  | { ok: false; status: number; error: string; message: string };

async function sendMail(
  env: Env,
  subject: string,
  text: string,
  attachments: AttachmentInput[] = [],
): Promise<MailResult> {
  const apiKey = env.RESEND_API_KEY?.trim();
  const from = env.MAIL_FROM?.trim();
  if (!apiKey || !from) {
    return {
      ok: false,
      status: 503,
      error: "mail_not_configured",
      message: "邮件服务还没配置好，请先用邮件直接发送",
    };
  }
  const to = env.MAIL_TO?.trim() || DEFAULT_MAIL_TO;
  const payload: Record<string, unknown> = {
    from,
    to: [to],
    // 主题去掉换行，防邮件头注入。
    subject: subject.replace(/[\r\n]+/g, " ").slice(0, 200),
    text,
  };
  if (attachments.length > 0) {
    payload.attachments = attachments.map((a) => ({
      filename: a.filename,
      content: a.dataBase64,
      content_type: a.contentType,
    }));
  }
  let response: Response;
  try {
    response = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        Authorization: `Bearer ${apiKey}`,
        "Content-Type": "application/json",
      },
      body: JSON.stringify(payload),
    });
  } catch (err) {
    console.error("Resend request failed", err);
    return {
      ok: false,
      status: 502,
      error: "mail_send_failed",
      message: "邮件发送失败，请稍后再试或用邮件直接发送",
    };
  }
  if (!response.ok) {
    // 只记状态码，不把上游响应体透传给客户端（可能含账号细节）。
    console.error("Resend rejected mail, status", response.status);
    return {
      ok: false,
      status: 502,
      error: "mail_send_failed",
      message: "邮件发送失败，请稍后再试或用邮件直接发送",
    };
  }
  return { ok: true };
}

// ---------------------------------------------------------------------------
// 路由处理
// ---------------------------------------------------------------------------

async function handleFeedback(request: Request, env: Env): Promise<Response> {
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
    return errorResponse(env, 400, "invalid_feedback", "标题和内容不能为空（或太长了）");
  }
  if (version === null || device === null || contact === null || log === null) {
    return errorResponse(env, 400, "invalid_feedback", "某个字段太长了");
  }
  if (deviceInfo === null) {
    return errorResponse(env, 400, "invalid_feedback", "设备信息格式不对");
  }
  const parsedAttachments = parseAttachments(body.attachments);
  if ("error" in parsedAttachments) {
    return errorResponse(env, 400, parsedAttachments.error, parsedAttachments.message);
  }

  const allowed = await checkRateLimit(
    env,
    "feedback",
    clientIp(request),
    RATE_LIMIT_FEEDBACK,
  );
  if (!allowed) {
    return errorResponse(env, 429, "rate_limited", "提交太频繁了，过一会儿再试");
  }

  const lines = [
    `标题：${title}`,
    "",
    "内容：",
    content,
    "",
    "—— 自动识别的设备信息 ——",
    ...deviceLines(device, deviceInfo),
  ];
  if (version && !deviceInfo.appVersion) lines.push(`App 版本：${version}`);
  if (contact) lines.push(`联系方式：${contact}`);
  if (log) lines.push("", "—— 日志 ——", log);
  if (parsedAttachments.attachments.length > 0) {
    lines.push(
      "",
      `附件：${parsedAttachments.attachments.map((a) => a.filename).join("、")}`,
    );
  }

  const ts = Date.now();
  let stored = false;
  if (env.FEEDBACK_KV) {
    await env.FEEDBACK_KV.put(`feedback:${ts}`, JSON.stringify({title,content,version,device,contact,log,deviceInfo,attachments:parsedAttachments.attachments.map(a=>({filename:a.filename,contentType:a.contentType,decodedBytes:a.decodedBytes})),receivedAt:new Date(ts).toISOString()}));
    stored = true;
  }
  let mailed = false;
  if (env.RESEND_API_KEY?.trim()) {
    const mail = await sendMail(env, `[Pinely 反馈] ${title}`, lines.join("\n"), parsedAttachments.attachments);
    mailed = mail.ok;
    if (!mail.ok && !stored) return errorResponse(env, mail.status, mail.error, mail.message);
  }
  if (!stored && !mailed) return errorResponse(env,503,"mail_not_configured","邮件服务还没配置好，请先用邮件直接发送");
  return jsonResponse(env, 200, { ok: true, stored, mailed });
}

interface StoredAlipayCode {
  code: string;
  note: string;
  updatedAt: string | null;
}

async function readAlipayCode(env: Env): Promise<StoredAlipayCode | null> {
  if (env.FEEDBACK_KV) {
    const raw = await env.FEEDBACK_KV.get(ALIPAY_KV_KEY);
    if (raw) {
      try {
        const parsed = JSON.parse(raw) as Partial<StoredAlipayCode>;
        if (typeof parsed.code === "string" && parsed.code.trim()) {
          return {
            code: parsed.code,
            note: typeof parsed.note === "string" ? parsed.note : "",
            updatedAt:
              typeof parsed.updatedAt === "string" ? parsed.updatedAt : null,
          };
        }
      } catch {
        // KV 里存的不是 JSON 时按纯文本口令处理，方便手动在控制台填。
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

async function handleGetAlipayCode(env: Env): Promise<Response> {
  const stored = await readAlipayCode(env);
  if (!stored) {
    return jsonResponse(env,200,{ok:true,code:"",note:"作者还没设置当前口令",updatedAt:null});
  }
  return jsonResponse(
    env,
    200,
    { ok: true, code: stored.code, note: stored.note, updatedAt: stored.updatedAt },
    // 口令本来就是公开下发的，允许边缘缓存 60 秒；管理员改完口令
    // 最多晚 60 秒在客户端生效，换取少打 KV。
    { "Cache-Control": "public, max-age=60" },
  );
}

async function handleReportAlipayCode(
  request: Request,
  env: Env,
): Promise<Response> {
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
    return errorResponse(env, 400, "invalid_code", "口令不能为空（或太长了）");
  }
  if (note === null || version === null || device === null || deviceInfo === null) {
    return errorResponse(env, 400, "invalid_code", "某个字段太长了或格式不对");
  }

  const allowed = await checkRateLimit(
    env,
    "alipay-report",
    clientIp(request),
    RATE_LIMIT_REPORT,
  );
  if (!allowed) {
    return errorResponse(env, 429, "rate_limited", "提交太频繁了，过一会儿再试");
  }

  const lines = [
    `支付宝红包口令：${code}`,
    `备注：${note || "（无）"}`,
    "",
    "—— 自动识别的设备信息 ——",
    ...deviceLines(device, deviceInfo),
  ];
  if (version && !deviceInfo.appVersion) lines.push(`App 版本：${version}`);

  const ts = Date.now();
  let stored = false;
  if (env.FEEDBACK_KV) { await env.FEEDBACK_KV.put(`alipay-report:${ts}`, JSON.stringify({code,note,version,device,deviceInfo,receivedAt:new Date(ts).toISOString()})); stored=true; }
  let mailed=false;
  if (env.RESEND_API_KEY?.trim()) { const mail=await sendMail(env,"Pinely 支付宝红包口令赞赏",lines.join("\n")); mailed=mail.ok; if(!mail.ok&&!stored) return errorResponse(env,mail.status,mail.error,mail.message); }
  if(!stored&&!mailed) return errorResponse(env,503,"mail_not_configured","邮件服务还没配置好，请先用邮件直接发送");
  return jsonResponse(env,200,{ok:true,stored,mailed});
}

/** 常量时间比较：先各自 SHA-256 再逐字节比，避免长度/前缀时序泄漏。 */
async function tokensEqual(a: string, b: string): Promise<boolean> {
  const encoder = new TextEncoder();
  const [digestA, digestB] = await Promise.all([
    crypto.subtle.digest("SHA-256", encoder.encode(a)),
    crypto.subtle.digest("SHA-256", encoder.encode(b)),
  ]);
  const bytesA = new Uint8Array(digestA);
  const bytesB = new Uint8Array(digestB);
  let diff = 0;
  for (let i = 0; i < bytesA.length; i++) diff |= bytesA[i] ^ bytesB[i];
  return diff === 0;
}

async function handlePutAlipayCode(
  request: Request,
  env: Env,
): Promise<Response> {
  const adminToken = env.ADMIN_TOKEN?.trim();
  if (!adminToken) {
    return errorResponse(
      env,
      503,
      "admin_not_configured",
      "管理员令牌还没配置，不能改口令",
    );
  }
  const auth = request.headers.get("authorization") ?? "";
  const presented = auth.startsWith("Bearer ") ? auth.slice("Bearer ".length) : "";
  if (!presented || !(await tokensEqual(presented, adminToken))) {
    return errorResponse(env, 401, "unauthorized", "管理员令牌不对");
  }
  if (!env.FEEDBACK_KV) {
    return errorResponse(
      env,
      503,
      "kv_not_configured",
      "没绑 KV，口令没法持久化；请先绑 FEEDBACK_KV 再改口令",
    );
  }
  const parsed = await readJsonBody(request, env);
  if ("response" in parsed) return parsed.response;
  const code = asTrimmedString(parsed.body.code, MAX_CODE_CHARS);
  const note = optionalString(parsed.body.note, MAX_NOTE_CHARS);
  if (!code || note === null) {
    return errorResponse(env, 400, "invalid_code", "口令不能为空（或备注太长了）");
  }
  const stored: StoredAlipayCode = {
    code,
    note,
    updatedAt: new Date().toISOString(),
  };
  await env.FEEDBACK_KV.put(ALIPAY_KV_KEY, JSON.stringify(stored));
  return jsonResponse(env, 200, { ok: true, ...stored });
}

export default {
  async fetch(request: Request, env: Env): Promise<Response> {
    const url = new URL(request.url);
    const path = url.pathname.replace(/\/+$/, "") || "/";

    if (request.method === "OPTIONS") {
      return new Response(null, { status: 204, headers: corsHeaders(env) });
    }

    try {
      if (path === "/") {
        if (request.method !== "GET") {
          return errorResponse(env, 405, "method_not_allowed", "这个接口只支持 GET");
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
            "PUT /alipay-code",
          ],
        });
      }
      if (path === "/feedback") {
        if (request.method !== "POST") {
          return errorResponse(env, 405, "method_not_allowed", "这个接口只支持 POST");
        }
        return await handleFeedback(request, env);
      }
      if (path === "/alipay-code") {
        if (request.method === "GET") return await handleGetAlipayCode(env);
        if (request.method === "PUT") return await handlePutAlipayCode(request, env);
        return errorResponse(env, 405, "method_not_allowed", "这个接口只支持 GET / PUT");
      }
      if (path === "/alipay-code/report") {
        if (request.method !== "POST") {
          return errorResponse(env, 405, "method_not_allowed", "这个接口只支持 POST");
        }
        return await handleReportAlipayCode(request, env);
      }
      return errorResponse(env, 404, "not_found", "没有这个接口");
    } catch (err) {
      console.error("Unhandled error", err);
      return errorResponse(env, 500, "internal_error", "服务器开小差了，请稍后再试");
    }
  },
};

# Pinely 反馈 / 赞赏后端（Cloudflare Worker）

给安卓端「反馈 Bug」和「支持 / 赞赏」用的自建后端，替代原来的 FormSubmit 中继。
反馈和用户提交的支付宝口令都会转发成邮件，发到 **zzh3012723276@gmail.com**；
当前支付宝口令文案由后端下发，改口令不用发版。

> 本目录只是代码，**尚未部署**。部署需要账号持有者按下面步骤操作。

## 接口一览

所有响应都是 JSON。成功 `{ "ok": true, ... }`，失败统一
`{ "ok": false, "error": "<错误码>", "message": "<人话提示>" }`。

| 接口 | 说明 |
| --- | --- |
| `GET /` | 健康检查，含 `mailConfigured` / `kvConfigured` 两个布尔状态（不泄漏任何密钥） |
| `POST /feedback` | 提交 Bug 反馈，转发邮件到收件箱 |
| `GET /alipay-code` | 取当前支付宝口令 `{ code, note, updatedAt }`，带 `Cache-Control: public, max-age=60` |
| `POST /alipay-code/report` | 用户提交口令上报，转发邮件到收件箱 |
| `PUT /alipay-code` | 管理员改口令（`Authorization: Bearer <ADMIN_TOKEN>`），写 KV |

### POST /feedback

```json
{
  "title": "播放页闪退",
  "content": "点开某首歌就闪退，步骤是……",
  "version": "0.1.1-Beta2",
  "device": "Xiaomi 23113RKC6C",
  "deviceInfo": {
    "manufacturer": "Xiaomi",
    "model": "23113RKC6C",
    "androidRelease": "15",
    "sdkInt": 35,
    "appVersion": "0.1.1-Beta2"
  },
  "contact": "QQ 123456（选填）",
  "log": "可选的日志文本",
  "attachments": [
    { "filename": "screenshot.png", "contentType": "image/png", "dataBase64": "..." }
  ],
  "website": ""
}
```

- `title` / `content` 必填；`version` / `device` / `deviceInfo` 由安卓端自动识别
  （厂商 + 型号、安卓版本 + SDK、App 版本），用户不用手填，邮件正文会带上这些字段。
- `website` 是蜜罐字段，正常客户端永远发空字符串；填了值会被静默丢弃（假装成功）。
- 限额：标题 ≤120 字、内容 ≤10000 字、日志 ≤20000 字；附件 ≤6 个、单个解码后
  ≤2MB、总和 ≤5MB，类型限图片/视频/文本/PDF/ZIP/JSON/octet-stream；
  整个请求体 ≤8MB。超限返回 400/413 及对应错误码。
- 限流：同一 IP 每小时最多 10 次反馈（KV 计数；没绑 KV 时退回 Worker 内存计数，
  不跨机房、重启清零，只能挡粗暴刷量）。超限返回 429 `rate_limited`。

### GET /alipay-code

口令优先读 KV（key `alipay_code`，存 `{code, note, updatedAt}` JSON；
在 Cloudflare 控制台手动填纯文本也能识别），KV 没有时用环境变量
`ALIPAY_CODE` / `ALIPAY_NOTE` 兜底。都没配时返回 404
`alipay_code_not_configured`，安卓端会显示本地兜底文案。

### POST /alipay-code/report

```json
{ "code": "用户输入的口令", "note": "备注（选填）", "version": "...", "device": "...", "deviceInfo": { "...": "..." }, "website": "" }
```

限流同反馈（每小时每 IP 10 次）。邮件主题「Pinely 支付宝红包口令赞赏」。

### PUT /alipay-code（管理员）

```bash
curl -X PUT https://pinely-feedback.<你的子域>.workers.dev/alipay-code \
  -H "Authorization: Bearer <ADMIN_TOKEN>" \
  -H "Content-Type: application/json" \
  -d '{"code":"新的口令文案","note":"备注（选填）"}'
```

没配 `ADMIN_TOKEN` 返回 503 `admin_not_configured`；令牌不对 401；
没绑 KV 返回 503 `kv_not_configured`（口令没法持久化）。
改完最多 60 秒后客户端取到新值（GET 带 60 秒缓存头）。

## 邮件发送

走 [Resend](https://resend.com) API。没配 `RESEND_API_KEY` 或 `MAIL_FROM` 时，
发邮件的接口返回 503 `mail_not_configured`，**不会假装成功**——安卓端收到后
会提示用户改走 mailto 直接发邮件兜底（同样发到 zzh3012723276@gmail.com）。
代码里留了 MailChannels 备选方案的注释（需域名 SPF/DKIM + Domain Lockdown，
且其免费政策已多次变动，未启用）。

## 部署需要你提供什么

1. **Cloudflare 账号**（已有）+ 本机装 Node.js，然后 `npx wrangler login` 登录。
2. **KV namespace**：创建后把 id 填进 `wrangler.toml`。
3. **Resend 账号 + API key**：在 resend.com 注册，创建 API key（只显示一次）。
4. **发信域名验证**：在 Resend 里添加你自己的域名，按提示在 DNS 加
   DKIM / SPF 记录，等验证通过后 `MAIL_FROM` 才能用该域名下的地址
   （如 `Pinely <feedback@你的域名>`）。
   - 没域名时的临时方案：Resend 测试发信地址 `onboarding@resend.dev`
     只能发给你 Resend 账号本人的邮箱。也就是说，如果 Resend 账号就是用
     zzh3012723276@gmail.com 注册的，`MAIL_FROM=onboarding@resend.dev` 时
     邮件正好能发到收件箱，可以先跑通；但发信人显示的是 Resend 的测试地址，
     且规则以 Resend 控制台当时说明为准，正式用还是建议绑自己的域名。
5. **ADMIN_TOKEN**：自己生成一串随机字符（例如 `openssl rand -hex 32`），
   用作改口令的 Bearer 令牌，妥善保存，不要提交进仓库。

### 环境变量清单

| 变量 | 类型 | 必填 | 说明 |
| --- | --- | --- | --- |
| `RESEND_API_KEY` | secret | 是 | Resend API key |
| `MAIL_FROM` | var 或 secret | 是 | 发信地址，如 `Pinely <feedback@你的域名>` |
| `MAIL_TO` | var | 否 | 收件人，默认 `zzh3012723276@gmail.com`（已写在 wrangler.toml） |
| `ADMIN_TOKEN` | secret | 改口令时必填 | 管理员令牌 |
| `ALIPAY_CODE` | var 或 secret | 否 | 口令兜底文案（KV 优先） |
| `ALIPAY_NOTE` | var | 否 | 口令兜底备注 |
| `ALLOWED_ORIGIN` | var | 否 | CORS 允许源，默认 `*` |
| `FEEDBACK_KV` | KV 绑定 | 强烈建议 | 存口令 + 限流计数 |

密钥一律走 `wrangler secret put`，不要写进 `wrangler.toml` 或代码。

## 部署命令

```bash
cd backend/feedback-worker
npm install

# 1) 登录 Cloudflare（浏览器里批准）
npx wrangler login

# 2) 创建 KV namespace，把输出的 id / preview id 填进 wrangler.toml
npx wrangler kv namespace create FEEDBACK_KV
npx wrangler kv namespace create FEEDBACK_KV --preview

# 3) 设置密钥（会提示粘贴值，不要把值写进命令历史以外的文件）
npx wrangler secret put RESEND_API_KEY
npx wrangler secret put ADMIN_TOKEN
# MAIL_FROM 可以放 wrangler.toml 的 [vars]（取消注释改成你的发信地址），
# 也可以当 secret 设置：
npx wrangler secret put MAIL_FROM

# 4) 部署
npx wrangler deploy
```

部署后地址形如 `https://pinely-feedback.<你的子域>.workers.dev`。
把安卓端 `FeedbackBackend.DEFAULT_BASE_URL` 的占位地址换成它
（或写入 SharedPreferences 的 `feedback.backendUrl`，见安卓端注释）。

本地调试：复制 `.dev.vars.example` 为 `.dev.vars` 填值后 `npm run dev`
（`.dev.vars` 已 gitignore）。注意本地调试发反馈会真的发邮件。

## 部署后自检（curl 示例）

```bash
BASE=https://pinely-feedback.<你的子域>.workers.dev

# 健康检查：mailConfigured / kvConfigured 应为 true
curl $BASE/

# 取当前口令（没设置过会返回 404 alipay_code_not_configured）
curl $BASE/alipay-code

# 设置口令（管理员）
curl -X PUT $BASE/alipay-code \
  -H "Authorization: Bearer <ADMIN_TOKEN>" \
  -H "Content-Type: application/json" \
  -d '{"code":"口令文案","note":""}'

# 发一条测试反馈（会真的发一封邮件到收件箱）
curl -X POST $BASE/feedback \
  -H "Content-Type: application/json" \
  -d '{"title":"部署自检","content":"测试","version":"test","device":"curl"}'
```

## 安全与局限

- 接口本身无用户鉴权（反馈/上报本来就是匿名提交），防滥用靠蜜罐 + IP 限流 +
  长度/附件限额。真被刷量时可在 Cloudflare 控制台给该 Worker 加 WAF/限流规则，
  或把 `ALLOWED_ORIGIN` 收紧（对原生 App 无效，只影响浏览器）。
- KV 是最终一致：限流计数高并发下可能少算，改口令后个别机房可能晚几秒看到新值
  （外加 GET 的 60 秒缓存）。
- 附件以 base64 随 JSON 上传并直接转发为邮件附件，后端不落盘存储；
  日志里只记上游状态码，不记反馈内容。
- Resend / Workers 免费额度以两家官网当时政策为准；反馈量级下一般够用，
  但不要把「免费」当长期保证。

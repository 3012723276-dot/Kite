# Pinely 反馈后端部署清单（照单执行版）

> 状态（2026-12-26 本地核查）：代码可部署，未部署。
> `npm install` 成功（51 包），`npm run typecheck` 通过，
> `npx wrangler deploy --dry-run` 打包成功（20.49 KiB / gzip 5.79 KiB，wrangler 4.177.0）。
> 本文件只写步骤，不含任何密钥真值。密钥绝不写进仓库任何文件
> （含本文件、wrangler.toml、聊天记录），只进 Cloudflare secret / 密码管理器。

接口与字段说明见同目录 `README.md`，本文件只管「怎么上线」。

---

## 0. 还缺什么（部署前先确认，缺一不可的标 ★）

| # | 缺项 | 说明 / 决策点 |
| --- | --- | --- |
| ★1 | Cloudflare 账号登录 | 已有账号（登录信息存 Secure Vault，浏览器登录用）。首次用 Workers 可能要先选一个 `workers.dev` 子域（账号级，只选一次，选完地址形如 `pinely-feedback.<子域>.workers.dev`）。免费计划够用，不需要绑卡（以控制台当时提示为准）。 |
| ★2 | Resend 账号 + API key | **目前未知是否已注册。** 没有就去 resend.com 注册（见 §2 路线选择，注册邮箱决定测试方案能不能用）、验证邮箱、在 API Keys 页创建 key（权限选 Sending access 即可），key 只显示一次，立刻存密码管理器。 |
| ★3 | 发信身份二选一 | A. 自有域名（正式方案）：Resend 里加域名 + DNS 验证，`MAIL_FROM=Pinely <feedback@你的域名>`。前提是有一个能改 DNS 的域名（在 Cloudflare 托管的最省事）。B. 测试方案：`MAIL_FROM=onboarding@resend.dev`，前提见 §2。**先问用户有没有域名、愿不愿意先用测试方案跑通，再动手。** |
| ★4 | KV namespace | 还没创建。`wrangler.toml` 里 `id` / `preview_id` 都是占位符 `REPLACE_WITH_KV_*`，不换掉真实部署会失败。创建步骤 §3。 |
| ★5 | `ADMIN_TOKEN` | 还没生成。`openssl rand -hex 32` 生成，只存 Cloudflare secret + 密码管理器，不入仓、不发聊天。丢了只能重新生成再 `secret put` 覆盖（旧令牌随即失效）。 |
| 6 | 当前支付宝口令文案 | 部署本身不需要；但不设置的话 `GET /alipay-code` 返回 404，安卓显示本地兜底。部署后用 PUT 写入（§6），文案要问用户要现行口令，不要自己编。 |
| 7 | 安卓发版 | 后端上线后还要改安卓常量并重新构建安装才生效（§7）。已装的旧 APK 不会自动好。 |

不需要的东西：服务器、数据库（KV 够）、付费计划、自定义域名（workers.dev 地址可直接用）。

---

## 1. 选路线

- **路线 A（推荐）：本机 wrangler CLI。** 配置全在 `wrangler.toml`，可复现，
  以后改代码一条 `npx wrangler deploy`。需要能跑命令的环境 + `wrangler login`
  浏览器批准一次。
- **路线 B：纯 Cloudflare 控制台。** 适合只有浏览器、跑不了 CLI 的场合。
  代码要贴打包后的 JS（§5B），变量/KV 绑定在控制台手点。
  缺点：以后每次更新代码都要重新打包粘贴，且控制台手改的普通变量
  可能被日后一次 wrangler 部署覆盖（secret 不会被覆盖）。

两条路线最终产物一致：Worker 名 `pinely-feedback`、KV 绑定名 `FEEDBACK_KV`、
变量见 §4 表。**绑定名和变量名一个字母都不能改**，代码按这些名字读。

---

## 2. 先定发信方案（决定 MAIL_FROM 和 Resend 注册邮箱）

### 方案 B（测试，先跑通）：onboarding@resend.dev

- 前提：Resend 账号**必须用收件箱本人邮箱 `zzh3012723276@gmail.com` 注册**。
  Resend 的测试发信地址 `onboarding@resend.dev` 只能发给账号本人的邮箱，
  而本后端收件人 `MAIL_TO` 正好就是这个邮箱，所以能跑通。
  若 Resend 账号是别的邮箱注册的，这个方案发不出去（Resend 会拒绝），
  只能走方案 A，或换邮箱重注册。
- `MAIL_FROM` 填 `onboarding@resend.dev`（可带显示名：`Pinely <onboarding@resend.dev>`）。
- 局限：发件人显示的是 Resend 测试地址；只能发给自己（本场景够用）；
  限额/规则以 Resend 控制台当时说明为准，可能变化。正式长期用建议转方案 A，
  转换只需改 `MAIL_FROM` 一个变量，不用改代码。

### 方案 A（正式）：自有域名

1. resend.com → Domains → Add Domain，填域名（建议用子域如 `mail.你的域名`
   或直接根域名，按 Resend 提示）。
2. Resend 给出一组 DNS 记录（DKIM TXT、SPF 相关的 MX/TXT 等，照抄）。
   域名在 Cloudflare 托管的：Cloudflare 控制台 → 该域名 → DNS → Records，
   逐条 Add record，Proxy status 选 **DNS only**（灰云）。不在 Cloudflare 的
   去域名注册商/DNS 服务商处加。
3. 回 Resend 点 Verify，等状态变 Verified（DNS 生效可能要等几分钟到几小时）。
4. `MAIL_FROM` 填 `Pinely <feedback@你的域名>`（@ 后必须是已验证域名）。

> 顺序提醒：域名验证可能耗时。可以先用方案 B 把整条链跑通、安卓先好起来，
> 域名验证好了再切 `MAIL_FROM`。但注册 Resend 时邮箱别选错（见方案 B 前提）。

### Resend API key

resend.com → API Keys → Create API Key → 权限 Sending access（不要给 Full access，
没必要）→ 复制 `re_` 开头的 key，存密码管理器。它只显示一次，
丢了只能删掉重建。key 只进 Cloudflare secret（§4），不进任何文件。

---

## 3. 创建 KV namespace

### 路线 A（wrangler）

```bash
cd backend/feedback-worker
npm install
npx wrangler login          # 浏览器里登录 Cloudflare 并批准
npx wrangler kv namespace create FEEDBACK_KV
npx wrangler kv namespace create FEEDBACK_KV --preview
```

- 每条命令输出一个 namespace id。若命令询问是否自动把绑定写进配置文件，
  **选 No**（`wrangler.toml` 里已有绑定段，自动写会重复），手动把两个 id
  分别填进 `wrangler.toml` 的 `id =` 和 `preview_id =`，替换掉
  `REPLACE_WITH_KV_NAMESPACE_ID` / `REPLACE_WITH_KV_PREVIEW_NAMESPACE_ID`。
- KV id 不是密钥，可以提交进仓库。
- preview 那个只给 `wrangler dev` 远程预览用；实在不想建，也可以删掉
  `preview_id` 那一行，但不要留着占位符。

### 路线 B（控制台）

Cloudflare 控制台 → Workers & Pages → KV → Create namespace，
名字填 `pinely-feedback`（名字随意，绑定名才重要）→ 创建后记下 namespace ID。
preview 的再建一个 `pinely-feedback-preview`（或跳过，见上）。
绑定动作在 §5B 创建 Worker 后做。

---

## 4. 环境变量 / secret 一览（名字照抄）

| 变量 | 放哪 | 必填 | 值 |
| --- | --- | --- | --- |
| `RESEND_API_KEY` | **secret** | ★ | Resend API key（`re_…`） |
| `ADMIN_TOKEN` | **secret** | ★（改口令要用） | `openssl rand -hex 32` 生成 |
| `MAIL_FROM` | var 或 secret | ★ | §2 二选一的结果 |
| `MAIL_TO` | var | 已配 | `zzh3012723276@gmail.com`（已写在 wrangler.toml，控制台路线需手加） |
| `ALLOWED_ORIGIN` | var | 已配 | `*`（已写在 wrangler.toml，控制台路线需手加；可省，代码默认 `*`） |
| `ALIPAY_CODE` / `ALIPAY_NOTE` | var | 否 | 口令兜底；平时用 PUT 写 KV，不用配这个 |
| `FEEDBACK_KV` | KV 绑定 | ★ | §3 建的 namespace |

注意：

- `MAIL_FROM` 二选一放法，**只选一处**：放 `wrangler.toml` 的 `[vars]`
  （取消注释改成真值，非敏感、可入仓、部署可复现，推荐）；
  或当 secret 用 `wrangler secret put MAIL_FROM`。
  不要一处放测试地址、另一处放正式地址，排查时分不清谁生效。
- secret 用 `wrangler secret put` 时在提示处粘贴值，不要把值写进命令行参数
  （会进 shell 历史），更不要写进文件。
- 没配 `RESEND_API_KEY` 或 `MAIL_FROM` 时发信接口返回 503
  `mail_not_configured`（不假装成功），安卓会提示 mailto 兜底——
  这是预期行为，不是 bug。

---

## 5A. 部署（路线 A：wrangler）

顺序：先部署一版，再放 secret（secret put 需要 Worker 已存在时最稳；
每次 secret put 会自动生成新版本生效，不用再 deploy）。

```bash
cd backend/feedback-worker
# 前置：§3 已把 KV id 填进 wrangler.toml；MAIL_FROM 若放 [vars] 也已改好
npx wrangler deploy
# 输出里记下地址：https://pinely-feedback.<子域>.workers.dev

# 生成管理员令牌（输出只进密码管理器和下一步粘贴，不进文件/聊天）
openssl rand -hex 32

npx wrangler secret put RESEND_API_KEY   # 粘贴 Resend key
npx wrangler secret put ADMIN_TOKEN      # 粘贴上一步生成的值
# MAIL_FROM 若选 secret 放法再执行这条；已放 [vars] 的跳过
npx wrangler secret put MAIL_FROM
```

之后改代码重新上线：`npx wrangler deploy`（secret 保留，不用重放）。

## 5B. 部署（路线 B：纯控制台）

1. 本机先打包出单文件 JS（不部署，只打包）：
   ```bash
   cd backend/feedback-worker && npm install
   npx wrangler deploy --dry-run --outdir dist
   ```
   产物是 `dist/index.js`（`dist/` 不要提交进仓库）。
2. Cloudflare 控制台 → Workers & Pages → Create application → Create Worker，
   名字填 `pinely-feedback` → Deploy（先上线默认 Hello World）。
   若提示选 workers.dev 子域，在这里选（账号级，只选一次）。
3. 进该 Worker → Edit code，把编辑器内容全选替换为 `dist/index.js` 全文 → Deploy。
4. 该 Worker → Settings → Bindings → Add → KV namespace：
   Variable name 填 `FEEDBACK_KV`，选 §3 建的 namespace → 保存/部署。
5. Settings → Variables and Secrets，逐个 Add：
   - `RESEND_API_KEY`：类型选 **Secret**，值粘贴 Resend key。
   - `ADMIN_TOKEN`：类型选 **Secret**，值粘贴 `openssl rand -hex 32` 的输出。
   - `MAIL_FROM`：Text 或 Secret 均可，值按 §2。
   - `MAIL_TO`：Text，`zzh3012723276@gmail.com`。
   - `ALLOWED_ORIGIN`：Text，`*`（可省）。
   每加一个保存一次（会触发新版本部署）。
6. Worker 概览页记下地址 `https://pinely-feedback.<子域>.workers.dev`。

> 控制台路线更新代码时重复第 1、3 步；绑定和变量不用重设。

---

## 6. 部署后自检（按顺序，①②不发邮件，③④会真发）

```bash
BASE=https://pinely-feedback.<子域>.workers.dev

# ① 健康检查：期望 {"ok":true,...,"mailConfigured":true,"kvConfigured":true}
curl $BASE/
# mailConfigured=false → RESEND_API_KEY 或 MAIL_FROM 没生效，回 §4/§5 查
# kvConfigured=false   → KV 绑定名不对或没绑，回 §3/§5 查

# ② 取口令：没设置过返回 404 alipay_code_not_configured 是正常的
curl $BASE/alipay-code

# ③ 设置当前口令（文案问用户要现行口令；令牌从密码管理器取，别写进脚本文件）
curl -X PUT $BASE/alipay-code \
  -H "Authorization: Bearer <ADMIN_TOKEN>" \
  -H "Content-Type: application/json" \
  -d '{"code":"<现行口令文案>","note":""}'
# 期望 {"ok":true,...}；401=令牌不对，503 admin_not_configured=没放 ADMIN_TOKEN，
# 503 kv_not_configured=KV 没绑。设置后重跑 ② 应能取到（最多等 60 秒缓存）。

# ④ 发一条测试反馈（会真发一封邮件到 zzh3012723276@gmail.com，先跟用户打招呼）
curl -X POST $BASE/feedback \
  -H "Content-Type: application/json" \
  -d '{"title":"部署自检","content":"后端部署测试","version":"test","device":"curl"}'
# 期望 {"ok":true}，且收件箱收到主题 [Pinely 反馈] 部署自检 的邮件（查垃圾箱）。
# 503 mail_not_configured=邮件变量没配齐；502 mail_send_failed=Resend 拒绝，
# 常见原因：MAIL_FROM 域名没验证 / onboarding 地址但收件人不是账号本人 / key 错。
# 排查去 Cloudflare 控制台该 Worker → Logs 看上游状态码（代码只记状态码）。
```

可选再测口令上报（也会真发邮件，主题「Pinely 支付宝红包口令赞赏」）：

```bash
curl -X POST $BASE/alipay-code/report \
  -H "Content-Type: application/json" \
  -d '{"code":"自检口令","note":"部署测试","version":"test","device":"curl"}'
```

限流提醒：同一 IP 每小时反馈/上报各 10 次，自检别刷太多次，超了返回 429。

---

## 7. 安卓端改地址（后端上线后）

文件：`android/app/src/main/java/dev/yuxinqiao/kumone/data/FeedbackBackend.kt`
第 36 行：

```kotlin
const val DEFAULT_BASE_URL = "https://pinely-feedback.example.workers.dev"
```

改成部署得到的真实地址（不带末尾斜杠、不带路径）：

```kotlin
const val DEFAULT_BASE_URL = "https://pinely-feedback.<子域>.workers.dev"
```

- 这是编译期常量：**改完必须重新构建 APK 并安装**才生效，
  已装的旧包仍是占位地址（客户端识别占位域名直接报 `backend_not_deployed`
  走 mailto 兜底，这就是现在提交失败的原因）。
- SharedPreferences 覆盖方式（理论上有，现阶段用不上）：
  `baseUrl()` 优先读 SharedPreferences 文件 `pinely-feedback` 的
  key `feedback.backendUrl`，写入入口是 `FeedbackBackend.setBackendUrl(context, url)`。
  但目前**没有任何调用方、设置页也没有改地址的 UI**（故意不给用户改），
  所以靠它给已装用户下发地址不现实；要走这条路得先加远程配置调用代码，
  同样要发版。结论：直接改常量 + 重新构建。
- 改完真机验证：设置页提交一条反馈应成功且收件箱收到邮件；
  支持页应能取到当前支付宝口令；口令上报应收到邮件。

---

## 8. 收尾清单

- [ ] `wrangler.toml` 里 KV id 已换真值（可入仓）；`MAIL_FROM` 若放 [vars] 已改真值
- [ ] 仓库里没有任何密钥真值（`git diff` 自查一遍；`.dev.vars` / `.env` 已 gitignore）
- [ ] `ADMIN_TOKEN`、Resend key 已存密码管理器
- [ ] §6 ①–④ 全过，收件箱收到自检邮件
- [ ] 安卓 `DEFAULT_BASE_URL` 已改真实地址并重新构建、真机验证
- [ ] 若先用的 onboarding 测试方案：记一笔待办，日后绑域名切 `MAIL_FROM`
- [ ] 部署/发布动作等用户明确发话再做（内部测试包与正式发布分开）

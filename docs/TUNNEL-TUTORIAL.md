# Tunnel tutorial / 隧道教學

standby-cua listens on `127.0.0.1:18766` on your Windows PC. To reach it
from an agent on another machine without a public IP or port forwarding,
put a Cloudflare Tunnel in front of it. There are two options:

| | Quick Tunnel | Named Tunnel + Cloudflare Access |
|---|---|---|
| Account / domain | None | Cloudflare account + a domain on Cloudflare DNS |
| URL | Temporary `https://<random>.trycloudflare.com`, changes when the tunnel restarts | Stable, e.g. `https://cua.example.com` |
| Extra auth | None — pairing token + owner approval still apply | Cloudflare Access (your email, agent service token) + pairing token + owner approval |
| Good for | Trying it out | Daily use |

In this tutorial `example.com` is a placeholder. Replace it with your own
domain. Never paste a real tunnel token, service-token secret, pairing
code, or agent token into a public page, an issue, or a git commit.

First start asks Try vs Long-term and marks the choice down; Copy prompt auto-starts it and is blocked without a real URL — see [FIRST-START.md](FIRST-START.md).

---

# English

## Before you start

1. Install standby-cua (EXE or MSI). The installer has no token fields;
   installation succeeds with nothing to fill in.
2. After installation, open the standby-cua GUI. On first run it shows a
   setup wizard. The GUI follows your Windows display language (English /
   Chinese) and uses a black-and-white theme.
3. standby-cua is locked by default. A tunnel only makes the endpoint
   reachable; it does not approve any agent. Approval always happens in
   the popup on your PC (or in chat with your agent), where you see the
   agent name and purpose and choose a duration (30 minutes, 2 hours,
   8 hours, or forever). You can change or revoke approvals later in
   settings.

## Option A: Quick Tunnel (trial, no account)

1. In the GUI setup wizard, choose the Quick Tunnel option and start it.
2. The wizard shows a temporary URL such as
   `https://<random>.trycloudflare.com`. Copy it. This URL changes every
   time the tunnel restarts, so do not hard-code it anywhere permanent.
3. Pair your agent (see "Pair your agent" below), using this URL as the
   base address. No Cloudflare Access headers are needed for a Quick
   Tunnel.
4. When you are done testing, stop the Quick Tunnel in the GUI. Anyone
   who has the URL can reach the pairing and MCP endpoints, so do not
   share it publicly, even though pairing and approval still gate access.

## Option B: Named Tunnel + Cloudflare Access (stable)

### 1. Cloudflare account and domain

1. Create a Cloudflare account at <https://dash.cloudflare.com/sign-up>
   if you do not have one.
2. Add your domain to Cloudflare (dashboard → **Add a site**) and follow
   the instructions to change the domain's nameservers at your registrar
   to the two Cloudflare nameservers shown.
3. Wait until the domain shows as **Active** in Cloudflare. DNS for the
   domain is now managed in Cloudflare → your domain → **DNS**.

### No domain? Free domain: cc.cd or dpdns.org (side by side)

A Named Tunnel needs a domain whose DNS you control on Cloudflare.
Quick Tunnel needs none, but its URL changes on every restart: standby-cua
shows the current URL in the GUI, sends a Windows notification when it
changes, and tells connected agents (pairing response, `session_status`,
MCP `initialize` instructions) that it may change. The GUI also suggests
a long-term Named Tunnel on every start until one is set up.

Both free options below are public-suffix domains: the name you register
(e.g. `yourname.cc.cd`) can be delegated by nameserver (NS) to Cloudflare
and added there as its own zone on the Free plan. Pick either; they are
equivalent for standby-cua. Free domains usually need periodic free
renewal and can be reclaimed if abused - check the provider's terms and
expiry in its console. standby-cua does not run its own subdomain service.

**Option 1: cc.cd via DNSHE**

1. Go to <https://dnshe.com> (console: <https://my.dnshe.com>), sign up
   (email verification code; avoid VPN if registration is rejected).
2. Open **Free Domains -> Register now**, choose suffix **cc.cd**, enter
   your prefix, confirm registration of `yourname.cc.cd`.
3. In Cloudflare, **Add a domain**, enter `yourname.cc.cd`, choose the
   **Free** plan; Cloudflare shows two nameservers.
4. Back in the DNSHE console, open the domain's DNS server / nameserver
   settings, replace the entries with Cloudflare's two nameservers
   (one per line, force-replace if offered), and save.
5. In Cloudflare click **I've updated my nameservers** and wait until the
   zone shows **Active**. Then continue at "2. Open Zero Trust" below,
   using e.g. hostname `cua.yourname.cc.cd`.

**Option 2: dpdns.org via DigitalPlat**

1. Go to <https://domain.digitalplat.org>, register/sign in at the
   dashboard <https://dash.domain.digitalplat.org> (GitHub sign-in is
   offered and can speed verification).
2. Register a domain: enter your label, choose suffix **.dpdns.org**,
   check availability, and complete checkout/registration of
   `yourname.dpdns.org`.
3. In Cloudflare, **Add a domain**, enter `yourname.dpdns.org`, choose
   the **Free** plan; Cloudflare shows two nameservers.
4. In the DigitalPlat dashboard, open the domain's **Nameservers** tab,
   set NS1/NS2 to Cloudflare's two nameservers (leave extras empty),
   and click **Update nameservers**.
5. Wait for propagation (minutes to 48 hours) until Cloudflare shows the
   zone **Active**. Then continue at "2. Open Zero Trust" below, using
   e.g. hostname `cua.yourname.dpdns.org`.

### Video tutorial

TODO: video link slot reserved. A real screen recording (install ->
pairing -> tunnel -> approve -> lock) is pending; no placeholder/fake
video is published. Text steps above are the current tutorial.

### 2. Open Zero Trust

1. In the Cloudflare dashboard, open **Zero Trust** from the left menu.
2. If this is your first time, complete the short Zero Trust setup
   (choose a team name; the free plan is enough for personal use).

### 3. Create the tunnel

1. Go to **Zero Trust → Networks → Tunnels**.
2. Click **Create a tunnel** and choose **Cloudflared** as the connector
   type.
3. Name the tunnel, for example `standby-cua`, and save.
4. Cloudflare shows an install command containing a tunnel token. Copy
   **only the tunnel token** (the long string after `--token`).
5. Paste the tunnel token into the standby-cua GUI setup wizard on your
   PC and continue. The token goes in the GUI wizard, not in the
   installer. Do not put it in chat, a screenshot, or a git repository —
   anyone with this token can run a connector for your tunnel.

### 4. Add the public hostname

1. Still in the tunnel setup (or later: **Networks → Tunnels →** your
   tunnel **→ Public Hostname → Add a public hostname**), add:
   - **Subdomain:** `cua`
   - **Domain:** `example.com` (your domain)
   - **Path:** leave empty
   - **Service type:** `HTTP`
   - **Service URL:** `127.0.0.1:18766`
2. Save. Cloudflare creates the DNS record for `cua.example.com`
   automatically. The full origin address is therefore
   `http://127.0.0.1:18766` on your PC, reachable from outside only as
   `https://cua.example.com` through the tunnel.

### 5. Protect the hostname with Cloudflare Access

First create a service token for your agent:

1. Go to **Zero Trust → Access → Service tokens** (in some dashboard
   versions: **Access → Service Auth → Service tokens**).
2. Click **Create service token**, name it, for example
   `standby-cua-agent`, and create it.
3. Copy the **Client ID** and **Client Secret**. The secret is shown
   once. Store both in your agent's secret store, not in a committed
   config file.

Then create the Access application:

1. Go to **Zero Trust → Access → Applications → Add an application →
   Self-hosted**.
2. Name it, for example `standby-cua`, and set the application domain to
   `cua.example.com`.
3. Add an **Allow** policy for yourself: include **Emails** and enter
   your own email address. This lets you open the hostname in a browser
   and sign in with a one-time code sent to that email.
4. Add a second policy with action **Service Auth**: include
   **Service Token** and select the `standby-cua-agent` service token you
   created. This lets your agent connect with headers instead of an
   email login.
5. Save the application.

### 6. Pair your agent

Pairing is the same for Quick and Named tunnels; only the base URL and
the Access headers differ.

1. In the standby-cua GUI, choose **Add agent**. The GUI shows a 6-digit
   one-time pairing code. It expires after 10 minutes and becomes
   invalid after 5 wrong attempts.
2. Give the code to the agent you want to pair, through a channel only
   that agent can read. Do not post it publicly.
3. The agent exchanges the code for its own permanent per-agent token:

   ```http
   POST https://cua.example.com/pair
   Content-Type: application/json
   CF-Access-Client-Id: <service-token-client-id>
   CF-Access-Client-Secret: <service-token-client-secret>

   {"code": "<6-digit-code>", "agent_name": "<agent-name>"}
   ```

   For a Quick Tunnel, use `https://<random>.trycloudflare.com/pair` and
   omit the two `CF-Access-*` headers.
4. The response contains that agent's token. The agent must store it in
   its secret store and never echo it back in chat or commit it. Each
   agent gets its own token, so you can revoke one agent in the GUI
   settings without affecting the others.
5. After pairing, the agent connects to the MCP endpoint with these
   headers on every request:

   ```http
   POST https://cua.example.com/mcp
   X-CUA-Token: <per-agent-token>
   CF-Access-Client-Id: <service-token-client-id>
   CF-Access-Client-Secret: <service-token-client-secret>
   ```

   The pairing token identifies the agent; it does not unlock the PC.
   The agent still calls `session_request` with its `agent_name` and a
   `purpose`, and waits for your approval.

### 7. Autostart

1. In the GUI wizard (or later in GUI settings), enable autostart so
   standby-cua and the named tunnel start when you log on to Windows.
2. standby-cua starts locked. Autostart does not approve any agent.
3. A named tunnel reconnects to the same hostname after a restart, so
   `https://cua.example.com` stays valid. A Quick Tunnel gets a new URL
   each time it starts.

### 8. Verify it works

1. On the PC, open `http://127.0.0.1:18766/health` in a browser. You
   should get a small health response showing the version and approval
   state.
2. From another device, open `https://cua.example.com/health`. With
   Access enabled you should first see the Cloudflare Access login page
   (or a redirect to it) — that means Access is protecting the hostname.
   An unauthenticated request should not return MCP data.
3. Sign in with your email to confirm the Allow policy works.
4. Have your agent pair (step 6) and call `session_status`, then
   `session_request` with its name and purpose. Confirm the approval
   popup appears on your PC showing that name and purpose, and that
   nothing is visible or controllable before you approve.

### Security warnings and rotation

- **Never expose port 18766 directly.** No port forwarding, no public
  bind address. The tunnel dials out from your PC; nothing should listen
  for inbound connections from the internet.
- There are three different secrets; do not confuse them:
  - the **tunnel token** (runs the connector; entered in the GUI wizard),
  - the **Access service-token secret** (lets the agent pass Access;
    stored in the agent's secret store),
  - the **per-agent token** (issued by pairing; stored in that agent's
    secret store).
- Access and pairing are not approval. Even a correctly paired agent
  sees and controls nothing until you approve its session, and
  administrator actions still need separate per-target approval plus
  UAC.
- If the tunnel token leaks: in **Zero Trust → Networks → Tunnels**,
  refresh/rotate the tunnel token, then paste the new token into the GUI
  wizard. The old token stops working.
- If the service-token secret leaks: delete or rotate the service token
  under **Access → Service tokens**, create a new one, update the Access
  Service Auth policy if needed, and update the agent's secret store.
- If an agent token leaks, or you no longer use an agent: revoke that
  agent in the standby-cua GUI settings and pair again if needed. Other
  agents keep their own tokens.
- If a pairing code is exposed before use, do not use it; let it expire
  (10 minutes) and generate a fresh code with **Add agent**.
- Keep your Cloudflare account itself protected (strong password and
  two-factor authentication): whoever controls the account controls the
  tunnel and Access policies.

### Troubleshooting

- **Error 1033 / tunnel not connected:** the connector is not running.
  Check that standby-cua is running on the PC and the tunnel shows as
  healthy under **Networks → Tunnels**.
- **Error 502:** the tunnel is up but nothing answered at
  `127.0.0.1:18766`. Check standby-cua is running and the public
  hostname points to `HTTP` / `127.0.0.1:18766`.
- **Access 403 for the agent:** the Service Auth policy is missing, the
  wrong service token is selected, or the `CF-Access-Client-Id` /
  `CF-Access-Client-Secret` headers are wrong.
- **Pairing code rejected:** it may have expired (10 minutes), been used
  already, or been invalidated by 5 wrong attempts. Generate a new code
  with **Add agent**.
- **Quick Tunnel URL stopped working:** it changed when the tunnel
  restarted. Copy the new URL from the GUI, or set up a Named Tunnel
  for a stable hostname.

---

# 中文

## 開始之前

1. 安裝 standby-cua（EXE 或 MSI）。安裝程式沒有任何 token 欄位，
   不用填任何東西也能安裝成功。
2. 安裝後打開 standby-cua GUI。第一次執行會顯示設定精靈。GUI 會跟隨
   Windows 顯示語言（英文／中文），並使用黑白主題。
3. standby-cua 預設鎖定。隧道只是讓端點可以被連到，不等於批准任何
   agent。批准永遠在你電腦上的彈出視窗（或與 agent 的聊天）中進行：
   你會看到 agent 名稱和用途，並選擇批准時長（30 分鐘、2 小時、
   8 小時或永久）。之後也可以在設定中更改或撤銷批准。

## 方案 A：Quick Tunnel（試用，免帳號）

1. 在 GUI 設定精靈中選擇 Quick Tunnel 並啟動。
2. 精靈會顯示一個臨時 URL，例如
   `https://<random>.trycloudflare.com`。把它複製下來。隧道每次重啟
   URL 都會改變，不要把它寫死在任何長期設定中。
3. 按下文「配對你的 agent」的步驟配對，以這個 URL 為基礎地址。
   Quick Tunnel 不需要 Cloudflare Access 標頭。
4. 測試完畢後，在 GUI 中停止 Quick Tunnel。任何拿到 URL 的人都能連到
   配對和 MCP 端點，所以不要公開分享，即使配對和批准仍然會把關。

## 方案 B：Named Tunnel + Cloudflare Access（穩定）

### 1. Cloudflare 帳號和域名

1. 如果還沒有帳號，先在 <https://dash.cloudflare.com/sign-up>
   建立 Cloudflare 帳號。
2. 把你的域名加入 Cloudflare（控制台 → **Add a site**），並按指示在
   域名註冊商處把 nameserver 改為 Cloudflare 顯示的兩個。
3. 等域名在 Cloudflare 中顯示為 **Active**。之後域名的 DNS 在
   Cloudflare → 你的域名 → **DNS** 中管理。

### 沒有域名？免費域名：cc.cd 或 dpdns.org（並列）

Named Tunnel 需要一個由你在 Cloudflare 控制 DNS 的域名。Quick Tunnel
不用域名，但 URL 每次重啟會變：standby-cua 會在 GUI 顯示目前 URL、
變更時發 Windows 通知，並在配對回應、`session_status`、MCP
`initialize` 說明中告訴 agent URL 可能改變。未設定 Named Tunnel 前，
GUI 每次啟動都會建議改用長期 Named Tunnel。

以下兩個免費選項都是公開後綴域名：你註冊的名字（例如
`yourname.cc.cd`）可把 NS 委派到 Cloudflare，在 Cloudflare 以 Free
plan 作為獨立 zone 加入。任選其一，對 standby-cua 效果相同。免費域名
通常要定期免費續期，濫用可能被回收，請在控制台確認條款和到期日。
standby-cua 不自建子域名服務。

**選項 1：cc.cd（DNSHE）**

1. 到 <https://dnshe.com>（控制台 <https://my.dnshe.com>）註冊
   （電郵驗證碼；註冊被拒時避免使用 VPN）。
2. 開 **Free Domains -> Register now**，選後綴 **cc.cd**，輸入前綴，
   確認註冊 `yourname.cc.cd`。
3. 在 Cloudflare **Add a domain** 輸入 `yourname.cc.cd`，選 **Free**
   plan；Cloudflare 會顯示兩個 nameserver。
4. 回 DNSHE 控制台，開該域名的 DNS server／nameserver 設定，換成
   Cloudflare 的兩個 nameserver（每行一個，如有 force-replace 請勾選），保存。
5. 在 Cloudflare 按 **I've updated my nameservers**，等 zone 顯示
   **Active**。然後續下面「2. 打開 Zero Trust」，hostname 例如
   `cua.yourname.cc.cd`。

**選項 2：dpdns.org（DigitalPlat）**

1. 到 <https://domain.digitalplat.org>，在控制台
   <https://dash.domain.digitalplat.org> 註冊／登入（可用 GitHub
   登入，驗證較快）。
2. 註冊域名：輸入名稱、選後綴 **.dpdns.org**、查可用性，完成
   `yourname.dpdns.org` 註冊。
3. 在 Cloudflare **Add a domain** 輸入 `yourname.dpdns.org`，選
   **Free** plan；Cloudflare 會顯示兩個 nameserver。
4. 在 DigitalPlat 控制台開該域名 **Nameservers** 分頁，NS1/NS2 填
   Cloudflare 的兩個 nameserver（其餘留空），按 **Update nameservers**。
5. 等傳播（數分鐘至 48 小時）至 Cloudflare zone 顯示 **Active**。
   然後續下面「2. 打開 Zero Trust」，hostname 例如
   `cua.yourname.dpdns.org`。

### 影片教學

TODO：影片連結位置預留。真實錄影（安裝 -> 配對 -> tunnel -> 批准 ->
鎖定）待完成；不發布假影片。目前以以上圖文步驟為準。

### 2. 打開 Zero Trust

1. 在 Cloudflare 控制台左側選單打開 **Zero Trust**。
2. 如果是第一次使用，完成簡短的 Zero Trust 設定（選一個 team
   名稱；個人使用免費方案已經足夠）。

### 3. 建立隧道

1. 前往 **Zero Trust → Networks → Tunnels**。
2. 點擊 **Create a tunnel**，連接器類型選 **Cloudflared**。
3. 為隧道命名，例如 `standby-cua`，然後儲存。
4. Cloudflare 會顯示一條包含 tunnel token 的安裝指令。只複製
   **tunnel token**（`--token` 後面的長字串）。
5. 把 tunnel token 貼到你電腦上 standby-cua GUI 的設定精靈中並繼續。
   Token 是填在 GUI 精靈裡，不是填在安裝程式裡。不要把它放進聊天、
   截圖或 git 儲存庫——任何拿到這個 token 的人都能為你的隧道運行
   連接器。

### 4. 加入 public hostname

1. 在隧道設定中（或之後在 **Networks → Tunnels →** 你的隧道
   **→ Public Hostname → Add a public hostname**）加入：
   - **Subdomain：** `cua`
   - **Domain：** `example.com`（你的域名）
   - **Path：** 留空
   - **Service type：** `HTTP`
   - **Service URL：** `127.0.0.1:18766`
2. 儲存。Cloudflare 會自動建立 `cua.example.com` 的 DNS 記錄。
   也就是說，你電腦上的來源地址是 `http://127.0.0.1:18766`，
   外部只能經隧道以 `https://cua.example.com` 連到。

### 5. 用 Cloudflare Access 保護 hostname

先為 agent 建立 service token：

1. 前往 **Zero Trust → Access → Service tokens**（某些控制台版本在
   **Access → Service Auth → Service tokens**）。
2. 點擊 **Create service token**，命名為例如 `standby-cua-agent`，
   然後建立。
3. 複製 **Client ID** 和 **Client Secret**。Secret 只顯示一次。
   兩者都存放在 agent 的 secret store，不要放進會提交的設定檔。

然後建立 Access 應用程式：

1. 前往 **Zero Trust → Access → Applications → Add an application →
   Self-hosted**。
2. 命名為例如 `standby-cua`，應用程式域名填 `cua.example.com`。
3. 加入一條給你自己的 **Allow** 政策：include 選 **Emails**，
   填入你自己的電郵地址。這樣你可以用瀏覽器打開 hostname，
   並用寄到該電郵的一次性驗證碼登入。
4. 再加入第二條政策，action 選 **Service Auth**：include 選
   **Service Token**，並選擇剛建立的 `standby-cua-agent`
   service token。這樣 agent 可以用標頭連接，不需要電郵登入。
5. 儲存應用程式。

### 6. 配對你的 agent

Quick Tunnel 和 Named Tunnel 的配對方式相同，只是基礎 URL 和
Access 標頭不同。

1. 在 standby-cua GUI 中選 **Add agent**。GUI 會顯示一個 6 位數
   一次性配對碼。它在 10 分鐘後過期，輸入錯誤 5 次後失效。
2. 透過只有該 agent 能讀到的渠道把配對碼給它。不要公開發布。
3. Agent 用配對碼換取它自己的永久 per-agent token：

   ```http
   POST https://cua.example.com/pair
   Content-Type: application/json
   CF-Access-Client-Id: <service-token-client-id>
   CF-Access-Client-Secret: <service-token-client-secret>

   {"code": "<6-digit-code>", "agent_name": "<agent-name>"}
   ```

   如果用 Quick Tunnel，改用
   `https://<random>.trycloudflare.com/pair`，並省略兩個
   `CF-Access-*` 標頭。
4. 回應中包含該 agent 的 token。Agent 必須把它存放在自己的 secret
   store，不要在聊天中回貼，也不要提交到 git。每個 agent 有自己的
   token，你可以在 GUI 設定中撤銷某個 agent，不影響其他 agent。
5. 配對後，agent 每次連接 MCP 端點都要帶這些標頭：

   ```http
   POST https://cua.example.com/mcp
   X-CUA-Token: <per-agent-token>
   CF-Access-Client-Id: <service-token-client-id>
   CF-Access-Client-Secret: <service-token-client-secret>
   ```

   配對 token 只是識別 agent 身份，不會解鎖電腦。Agent 仍要以
   `agent_name` 和 `purpose` 呼叫 `session_request`，等待你批准。

### 7. 開機自動啟動

1. 在 GUI 精靈中（或之後在 GUI 設定中）啟用自動啟動，讓
   standby-cua 和 named tunnel 在你登入 Windows 時啟動。
2. standby-cua 啟動時是鎖定的。自動啟動不等於批准任何 agent。
3. Named tunnel 重啟後會連回同一個 hostname，所以
   `https://cua.example.com` 保持有效。Quick Tunnel 每次啟動都會
   得到新 URL。

### 8. 驗證是否正常

1. 在電腦上用瀏覽器打開 `http://127.0.0.1:18766/health`，應該看到
   一個小的健康狀態回應，顯示版本和批准狀態。
2. 在另一台裝置打開 `https://cua.example.com/health`。啟用了 Access
   時，你應該先看到 Cloudflare Access 登入頁（或被重定向到該頁）——
   這表示 Access 正在保護 hostname。未驗證的請求不應返回 MCP 資料。
3. 用你的電郵登入，確認 Allow 政策有效。
4. 讓 agent 完成配對（步驟 6），呼叫 `session_status`，再以名稱和
   用途呼叫 `session_request`。確認電腦上出現批准彈出視窗，顯示該
   名稱和用途，而且在你批准之前 agent 看不到也控制不了任何東西。

### 安全警告和輪換

- **永遠不要直接暴露 18766 埠。**不要做 port forwarding，不要綁定
  公開地址。隧道是從你電腦向外連出的；不應有任何東西監聽來自
  網際網路的入站連接。
- 有三種不同的 secret，不要混淆：
  - **tunnel token**（運行連接器；在 GUI 精靈中填入）；
  - **Access service-token secret**（讓 agent 通過 Access；存放在
    agent 的 secret store）；
  - **per-agent token**（配對時發出；存放在該 agent 的 secret
    store）。
- Access 和配對都不等於批准。即使 agent 已正確配對，在你批准它的
  session 之前，它也看不到、控制不了任何東西；管理員操作仍需要
  逐個目標批准加 UAC。
- 如果 tunnel token 洩漏：在 **Zero Trust → Networks → Tunnels**
  中刷新／輪換 tunnel token，然後把新 token 貼到 GUI 精靈。舊 token
  隨即失效。
- 如果 service-token secret 洩漏：在 **Access → Service tokens**
  中刪除或輪換該 service token，建立新的，如有需要更新 Access 的
  Service Auth 政策，並更新 agent 的 secret store。
- 如果某個 agent 的 token 洩漏，或你不再使用某個 agent：在
  standby-cua GUI 設定中撤銷該 agent，需要時重新配對。其他 agent
  的 token 不受影響。
- 如果配對碼在使用前已暴露，不要使用它；等它過期（10 分鐘）後，
  用 **Add agent** 產生新的配對碼。
- 保護好 Cloudflare 帳號本身（強密碼和雙重驗證）：控制帳號的人
  就能控制隧道和 Access 政策。

### 疑難排解

- **錯誤 1033／隧道未連接：**連接器沒有運行。檢查 standby-cua
  是否在電腦上運行，以及隧道在 **Networks → Tunnels** 中是否顯示
  健康。
- **錯誤 502：**隧道已連接，但 `127.0.0.1:18766` 沒有回應。檢查
  standby-cua 是否運行，以及 public hostname 是否指向 `HTTP` /
  `127.0.0.1:18766`。
- **Agent 收到 Access 403：**Service Auth 政策缺失、選錯了 service
  token，或 `CF-Access-Client-Id` / `CF-Access-Client-Secret`
  標頭不正確。
- **配對碼被拒絕：**可能已過期（10 分鐘）、已被使用，或因輸入錯誤
  5 次而失效。用 **Add agent** 產生新配對碼。
- **Quick Tunnel URL 失效：**隧道重啟後 URL 改變了。從 GUI 複製新
  URL，或設定 Named Tunnel 使用穩定 hostname。

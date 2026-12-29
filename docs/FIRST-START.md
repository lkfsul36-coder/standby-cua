# First start: Try or Long-term tunnel?

On first start standby-cua shows a guide page and asks you to choose how
your agent reaches this PC. Your choice is **marked down**
(`config.json`: `tunnelChoice` + `firstRunDone`) and can be changed later
in the Tunnel tab / setup wizard.

| | Try it — Quick Tunnel | Long-term — Named Tunnel + Access |
|---|---|---|
| Account / domain | None | Cloudflare account + your domain (free cc.cd / dpdns.org work) |
| URL | Temporary `https://<random>.trycloudflare.com`, changes on restart | Stable, e.g. `https://cua.your-domain.com` |
| Best for | Testing now | Everyday use |
| Extra auth | Pairing token + owner approval | Cloudflare Access **plus** pairing token + owner approval |

## Copy prompt is blocked without a real URL

**Copy prompt never copies a placeholder** (no `YOUR-TUNNEL-URL`). If no
tunnel URL is ready yet, pressing Copy prompt:

1. auto-starts your marked-down choice (Quick Tunnel starts immediately;
   Named Tunnel asks for hostname + token first),
2. waits for the real URL, and only then copies
   `pairing code + real URL + connection/control instructions`,
3. otherwise warns you and copies **nothing**.

The same guard applies to Copy MCP config and Copy MCP URL.

Full setup steps: [TUNNEL-TUTORIAL.md](TUNNEL-TUTORIAL.md).
Connecting an agent: [CONNECT-MUSE.md](CONNECT-MUSE.md).

---

# 首次啟動：試用還是長期 tunnel？

首次啟動時 standby-cua 會顯示引導頁，讓你選擇 agent 如何連到這台電腦。
選擇會被**記錄下來**（`config.json` 的 `tunnelChoice` + `firstRunDone`），
之後可在 Tunnel 分頁／設定精靈更改。

- **試用 — Quick Tunnel**：免帳號免域名，立即有臨時 URL，重啟會變。
- **長期 — Named Tunnel + Access**：你域名上的穩定 URL（免費
  cc.cd／dpdns.org 可用），適合日常使用。

**未有真實 URL 時，Copy prompt 會被阻止**，絕不複製 placeholder。
按下時會先自動啟動你記錄的選擇，等真實 URL 就緒才複製
「配對碼 + 真實 URL + 連接／控制說明」；否則警告並不複製任何東西。
Copy MCP config／Copy MCP URL 同樣受此保護。

## Phone approval: Telegram (optional)

First guide also offers Telegram approval with your own bot (@BotFather): Settings → Telegram phone approval. See [TELEGRAM.md](TELEGRAM.md).

# Telegram phone approval (your own bot)

Approve Guide / Control / Deny from your phone. No public/shared bot:
you create your own, the token stays on your PC (`telegram.json`, never
shown in the GUI again or sent anywhere except api.telegram.org), and
only your chat ID can approve. Default is still No; PC popup still works.

## Setup (2 minutes)

1. In Telegram, talk to **@BotFather** → `/newbot` → pick a name/username.
   Copy the bot token.
2. Open your new bot and send it any message (e.g. `hi`) so it can reply.
3. Get your chat ID: open
   `https://api.telegram.org/bot<YOUR_TOKEN>/getUpdates` in a browser and
   read `message.chat.id`. (Or ask @userinfobot.)
4. In standby-cua: **Settings → Telegram phone approval** → paste bot
   token + chat ID → Save. Or CLI: `standby-cua telegram <token> <chat-id>`.
5. Restart standby-cua so polling starts.

## How it works

When an agent pairs or calls `session_request`, your bot sends:
agent name, purpose, and buttons **Guide (AI points)** / **Control** /
**Deny**. Tapping Guide/Control approves for 2 hours; Deny locks.
Callbacks from any other chat ID are ignored. Every decision is in the
audit log. Remove it any time in Settings.

Never share your bot token — anyone with it can message as your bot
(but still cannot approve unless they are your chat ID).

---

# Telegram 手機批准（自己的 Bot）

用手機批准 Guide／Control／Deny。沒有公共 Bot：你自己建立，
token 只留在你的電腦（`telegram.json`，GUI 不再顯示，只送往
api.telegram.org），只有你的 chat ID 可以批准。預設仍是 No；
電腦彈窗照常可用。

1. Telegram 找 **@BotFather** → `/newbot` → 複製 bot token。
2. 打開你的 bot，隨便傳一句話。
3. 開 `https://api.telegram.org/bot<TOKEN>/getUpdates` 讀
   `message.chat.id`，或問 @userinfobot。
4. standby-cua **Settings → Telegram phone approval** 貼上 token +
   chat ID → Save；或 CLI `standby-cua telegram <token> <chat-id>`。
5. 重啟 standby-cua 開始輪詢。

agent 配對或請求時，bot 會傳 agent 名、目的和
**Guide／Control／Deny** 按鈕；Guide/Control 批准 2 小時。
其他 chat ID 的點擊會被忽略，決定會寫入 audit log。
不要分享 bot token。

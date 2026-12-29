# standby-cua

<p align="center"><img src="assets/logo.svg" alt="standby-cua logo" width="128"></p>

### 你的 agent 待命。你的电脑在你点头之前一直锁着。

**Windows / Linux / macOS 待命式 computer-use MCP** —— AI agent 随时可连，
但在你在屏幕上批准（通知＋托盘图标＋声音，点击查看，默认**否**）或在聊天
批准之前，看不到也控制不了任何东西。批准弹窗显示 agent 名称和用途，你选择
时长：30 分钟、2 小时、8 小时或永久。批准后为完整非管理员权限；管理员
Windows 上 standby-cua **不会弹出 cmd/控制台窗口**：服务器、GUI、托盘和 tunnel 都隐藏启动（`launch-hidden.vbs`），日志写到安装目录（`server.log`、`gui-error.log`、`tunnel.log`），只有启动失败才弹消息框。
权限逐个目标、一次性，仍要过 UAC。

当前版本 **v0.3.1**（beta，AI 辅助开发；Windows/macOS 实机测试待完成，
Linux 已通过 protocol 测试）。**三个平台安装都不需要管理员权限。**

## 安装 → 配对 → 批准

```mermaid
flowchart LR
    A["1. 安装<br/>EXE/MSI 或脚本<br/>免管理员、无 token 栏"] --> B["2. 配对<br/>GUI 新增 agent<br/>6 位一次性配对码"]
    B --> C["3. 批准<br/>弹窗选 Guide 或 Control<br/>默认否，你定时长"]
    C --> D["Agent 工作<br/>橙色 cursor＋边框<br/>随时 Lock"]
```

## 两种模式：Guide 与 Control

逐个 agent 分开，批准弹窗选择（默认否），GUI 设置随时切换。

- **Guide only（只指路）**——AI 指、你自己按。只有 guide overlay＋截图；
  点击/打字/shell/写文件/管理员在服务端封锁。
- **Control（控制）**——批准后完整桌面（橙色 AI cursor＋橙色边框）。

## 为什么用 standby-cua？

其他项目显示 agent computer-use 的需求；standby-cua 的角度不同：你现有的
agent、远程、待命、未批准什么都不跑。亮点：登录自动待命且默认锁定；
逐次批准；免管理员安装（Windows 原生 Tauri/Rust 应用（无 PowerShell），Linux/macOS Python 3
标准库）；MCP over HTTP，出站隧道友好（无公网 IP）；Guide 模式与完整控制
同一会话切换。40 个工具。

## 快速开始

1. 从 Releases 下载 `standby-cua_<version>_x64-setup.exe`（或 `_x64_en-US.msi`）安装。安装程序没有
   token 栏位，不填也能装。
2. 打开 GUI，首次向导设置自动启动、隧道、新增第一个 agent。
3. 向导选**新增 agent**，得到 6 位一次性配对码（10 分钟过期，错 5 次失效）。
   agent 用 `POST /pair` 换自己的永久 token，之后以 `X-CUA-Token` 连接。
   配对只是识别身份，不解锁。
4. agent 以 `session_request` 说明名称和用途 → 你屏幕弹窗 → 你批准并选
   时长。在此之前电脑一直锁着。

## 一行安装（今天可用，免管理员/sudo）

```sh
# Linux
git clone https://github.com/lkfsul36-coder/standby-cua && cd standby-cua && ./install-linux.sh
# macOS
git clone https://github.com/lkfsul36-coder/standby-cua && cd standby-cua && ./install-macos.sh
```

Windows 用 Releases 的 EXE/MSI。winget/Homebrew 清单只是
[`packaging/`](packaging/README.md) 里的草稿，尚未提交/发布，
`winget install` / `brew install` 目前还不能用。

## 远程访问：Quick 与 Named 隧道

Quick Tunnel 无需账号域名，URL 每次运行改变；Named Tunnel＋Cloudflare
Access 有固定域名（推荐长期）。无域名可用免费 cc.cd / dpdns.org，教程
中英双语：[docs/TUNNEL-TUTORIAL.md](docs/TUNNEL-TUTORIAL.md)。**不要直接
暴露端口，也不要公开你的个人隧道 URL。**

## Guide 模式：AI 指、你按

`guide_show` 在你屏幕画逐步指引：橙色边框、橙色 AI cursor、目标彩色框＋
标签、步骤卡（步骤、原因、Help / Do this step / Next / Close）。你自己
按，按入框内或 Next 完成一步；危险步骤锁定，必须你自己按。控制时同样有
橙色边框＋cursor，锁定/撤销/过期即消失。

## 批准模型

- 待命：登录自动启动，默认锁定；批准弹窗像游戏好友邀请滑入，倒数自动拒绝。
- 队列：多 agent 时一个控制桌面，其他 FIFO 等待（只读/截图/shell），可插队（5 秒冷却）。
- 剪贴板默认只有控制中的 agent 可用，可在设置更改。
- 危险 shell 指令需额外批准（可滚动清单、可全部批准、逐 agent 不再询问可撤销）。
- 管理员逐个目标一次性：弹窗显示确切 target＋reason，默认否，UAC 仍要你按。
- 密码自己打。审计为本地纯文字 log，保留 30 天，不存截图。
- 设置 > General > Reduce animations 可减少动画（尊重系统减少动态效果）。

## 平台支持

| 能力 | Windows | Linux | macOS |
|---|---|---|---|
| 配对、批准、队列、审计 | ✅ GUI 弹窗 | ✅ 对话框/聊天/CLI | ✅ 原生对话框/聊天/CLI |
| Shell/文件/进程/剪贴板 | ✅ | ✅ | ✅ |
| 截图 | ✅ | ✅ | ✅ |
| 鼠标/键盘 | ✅ | ✅ X11（Wayland 输入未支持） | 键盘 ✅，鼠标需 cliclick |
| UIA、逐目标管理员 | ✅ | ❌ 明确不支持 | ❌ 明确不支持 |
| 免管理员安装 | ✅ EXE+MSI per-user | ✅ per-user 脚本 | ✅ per-user 脚本 |

## 常见问题

**安全吗？agent 会偷看吗？** 默认锁定，未批准看不到也控制不了；Guide-only
不能点击/打字/shell；Control 有橙色 cursor＋边框＋一键 Lock 的浮动 pill；
审计只存本地文字。Beta 且未签名——核对 SHA256、读源码、首次当测试。
**怎样撤销？** 托盘/GUI Revoke 立即锁定；GUI 设置撤销 agent token 或改
模式/时长；卸载会问保留还是删除设置。
**隐私？** 默认无遥测；服务只绑 127.0.0.1，只经你自己的隧道＋Access 访问。
**SmartScreen 警告？** 安装程序未签名：先核对 Release 页 SHA256，再
More info → Run anyway。
**配对码被拒？** 10 分钟过期、只能用一次、错 5 次失效，在 GUI 重新生成。

## 注册表 / Glama

Glama 已上架：https://glama.ai/mcp/servers/lkfsul36-coder/standby-cua
Smithery / MCP Registry 准备就绪（`server.json`、`.mcpb` 构建脚本），
待 bundle 附到 release 后发布，见 [docs/REGISTRIES.md](docs/REGISTRIES.md)。

## 许可证

MIT —— 见 [LICENSE](LICENSE)。English: [README.md](README.md)

# Security

standby-cua gives an approved agent full non-admin control of a Windows PC.
Treat approval like handing someone your unlocked laptop.

This is a beta, AI-assisted project (v0.2.12); Windows on-device testing is
still pending. Review the code and start with a read-only task before
trusting it with anything important.

## Model

- **Default locked.** Connecting, pairing, and tunnel access never unlock
  the PC by themselves. Every session needs owner approval: a popup on
  the PC (default No) or chat approval, showing the agent name and
  purpose. The owner chooses the duration (30 minutes, 2 hours, 8 hours,
  or forever) and can change or revoke approvals in settings at any time.
- **Pairing codes.** Adding an agent in the GUI shows a 6-digit one-time
  pairing code. It expires after 10 minutes, works once, and becomes
  invalid after 5 wrong attempts. The agent exchanges it at `POST /pair`
  `{code, agent_name}` for its own permanent per-agent token.
- **Per-agent tokens.** Each agent has its own token, sent as the
  `X-CUA-Token` header. Tokens are stored hashed at rest on the PC, so
  reading the local config does not reveal a usable token. Revoking an
  agent in settings (with confirmation) invalidates only that agent's token; agent names are self-reported, duplicates auto-numbered, and owner-editable, so identity rests on the token, not the name; other agents
  are unaffected. There is no shared token to type into the installer.
- **Queue and clipboard.** Only one approved agent controls the desktop
  at a time; others wait in a FIFO queue with read-only / screenshot /
  shell access. The owner can queue-jump an agent (5-second cooldown).
  Clipboard access is limited to the controlling agent by default and
  can be changed in settings.
- **Dangerous shell commands** require extra approval beyond session
  approval: a scrollable list shows the commands, with an approve-all
  option. A per-agent "don't ask again" choice is permanent until the
  owner revokes it in settings — grant it only to agents you trust.
- **Admin is never standing.** Administrator actions need per-target,
  one-time approval of the exact target and reason (default No, 5-second
  cooldown by default), producing a single-use grant (10-minute expiry,
  hash-bound), and UAC still asks the owner. Elevation attempts inside
  the normal shell are blocked.
- **Network exposure.** The server binds to localhost (`127.0.0.1:18766`)
  by default. For remote access use a Cloudflare Tunnel — Quick Tunnel
  for trials, or a Named Tunnel with Cloudflare Access (owner email
  policy + agent service-token policy) for a stable hostname; see
  [docs/TUNNEL-TUTORIAL.md](docs/TUNNEL-TUTORIAL.md). Never port-forward
  or expose the port directly. Tunnel and Access checks are in addition
  to pairing and approval, not replacements for them.
- **Audit.** Tool calls are recorded in a text-only audit log kept for
  30 days. Typed text is logged by length only; shell commands are
  logged in full. Review the log after sessions you did not watch.

## Rules for users

- Give a pairing code only to the agent you intend to pair, and only
  while you are setting it up. If a code is exposed before use, let it
  expire and generate a fresh one.
- Never commit or share per-agent tokens, the Cloudflare tunnel token,
  Access service-token secrets, approval state files, or audit logs.
  Agents should keep their token in a secret store, not in a committed
  config file.
- Only approve sessions you initiated; check the agent name and purpose
  on the session popup and the exact target + reason on admin and
  dangerous-command popups. Prefer the shortest approval duration that
  fits the task; "forever" and "don't ask again" are standing trust.
- Type passwords yourself; do not let the agent screenshot password
  screens.
- If an agent token may have leaked, revoke that agent in settings and
  pair again. If a tunnel token or service-token secret may have
  leaked, rotate it in the Cloudflare dashboard (steps in the tunnel
  tutorial).
- The EXE/MSI installers are unsigned, so SmartScreen may warn. Compare
  the installer's SHA256 with the hash published on the release page
  before running it.

## Reporting

Open a GitHub issue without including tokens, pairing codes, logs with
personal data, or screenshots of private content. For sensitive reports,
contact the maintainer privately first.

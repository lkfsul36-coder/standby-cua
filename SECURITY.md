# Security

standby-cua gives an approved agent full non-admin control of a Windows PC.
Treat approval like handing someone your unlocked laptop.

## Model
- Default locked; every session needs owner approval (PC popup default No, or chat approval), 2h expiry, revocable.
- Token header required; bind localhost by default; put it behind a tunnel with access control, never expose directly.
- Admin is never standing: per-target one-time grant (10 min, hash-bound, single use) plus UAC.
- Audit log records tool calls (typed text by length only; shell commands in full). Review it.

## Rules for users
- Never commit or share `token.txt`, `CUA_TOKEN`, `approved*.txt`, `admin-*.json`, or logs.
- Only approve sessions you initiated; check the exact target+reason on admin popups.
- Type passwords yourself; do not let the agent screenshot password screens.
- Rotate the token if it may have leaked; revoke sessions when done.

## Reporting
Open a GitHub issue without including tokens, logs with personal data, or screenshots of private content. For sensitive reports, contact the maintainer privately first.

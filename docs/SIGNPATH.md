# SignPath Foundation application

Status: preparing application (not yet approved; releases unsigned until then).

## Eligibility
- MIT license, no commercial dual-licensing, no proprietary components
- Actively maintained, already released (EXE/MSI on GitHub Releases)
- Functionality documented in README; Code signing policy in README
- Builds automated from source on GitHub Actions; own binaries only
- Note for reviewers: approval-gated remote control for the owner only.
  Locked by default, on-screen approval (default No), Guide/Control modes,
  per-target admin approval, audit log. Not a hacking/intrusion tool:
  no vulnerability exploitation, no security bypass; pairing token +
  owner approval required before any screen/input access.

## Form answers (copy into OSSRequestForm-v4.xlsx)
See docs/signpath-form.md. Email completed form to oss-support@signpath.org.

## After approval
1. Enable MFA on GitHub and SignPath for all team members.
2. Create SignPath organization/project/signing policy; add secrets
   SIGNPATH_API_TOKEN and variables for org/project/policy slugs.
3. Enable .github/workflows/signpath.yml (gated: runs only when
   vars.SIGNPATH_ENABLED == 'true'); approve each signing request manually.
4. Publisher will show "SignPath Foundation".

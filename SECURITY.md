# Reporting a security issue

[Report a vulnerability privately on GitHub](https://github.com/quiddance/aven/security/advisories/new). Sign in and use **Report a vulnerability** under Aven’s **Security** tab. If you’re unsure whether a problem is sensitive, start there.

Use this channel for issues such as a website reading another site’s data, a locked Private Space exposing tabs, a VPN connection leaking traffic or an update bypassing verification. Keep the details out of public issues, pull requests and Discord while maintainers investigate.

## What to include

- Your Aven version and build number, or the commit for a local build, plus your operating system and version.
- The smallest set of steps that shows the problem, including any required settings, extensions or permissions.
- What you expected, what happened and who could be affected. Describe any action another user would have to take.
- If relevant, whether you also saw the problem in another browser. You can report it without investigating the upstream cause.

Use a disposable profile with test data. Only test systems and accounts you control or have permission to test. Remove cookies, tokens, personal URLs and identifying information from examples. Leave out full profiles, workspace backups and raw crash dumps.

## What happens next

Maintainers use the private report to ask follow-up questions, discuss a fix and coordinate disclosure. Please agree on timing there before sharing details publicly. Tell us if you prefer to remain anonymous in any public acknowledgment.

Aven is in development. Reports against current `main` are especially useful. If you found a problem on an older build, include its exact version even if you can’t retest it. There is no published backport schedule.

For ordinary bugs, use the [public bug form](https://github.com/quiddance/aven/issues/new?template=bug_report.yml).

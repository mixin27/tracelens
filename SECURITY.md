# Security and privacy policy

tracelens runs inside applications that handle user data. **We treat any leak
of application data as a security vulnerability.** This includes bind values,
row contents, unsanitized SQL literals, database paths, credentials or raw
error text appearing in a buffer, export file, VM service response, timeline
event, log or metrics output.

## Supported versions

tracelens is pre-alpha. Only the latest commit on `main` is supported.

## Reporting a vulnerability

Please **do not open a public issue** for a leak or vulnerability.

Report it privately through GitHub's
[private vulnerability reporting](https://docs.github.com/en/code-security/security-advisories/guidance-on-reporting-and-writing-information-about-vulnerabilities/privately-reporting-a-security-vulnerability)
on this repository ("Security" tab → "Report a vulnerability"). If that is not
available, email **kyawzayartun.contact@gmail.com** with "tracelens security" in
the subject.

Please include:

- tracelens version or commit, Dart/Flutter version and driver (Drift/sqflite)
- a minimal reproduction using **synthetic data only**
- where the data appeared (export file, DevTools, logs, ...)

We aim to acknowledge reports within 7 days.

## Design commitments

- Capture is off by default and refuses to start in release/product builds.
- SQL is sanitized at capture time. Raw SQL is never kept for later redaction.
- No network transport ships in any tracelens package.
- The VM service bridge is read-only. It never executes SQL or exposes file paths.

# Contributing to Muro

Issues and pull requests are welcome, in English or French.

## Before you write code

Open an issue first for anything larger than a fix, so we can agree on the approach. If your idea shows a new kind of data, a plugin is usually the right place for it.

## Guidelines

- The code, its comments and its on-screen text are written in French. Wrap any text people see in `L("…")` and add its English version to `Sources/AtelierDashboard/Resources/en.strings`. A test fails if one is missing. If you don't write French, write the text in English in your pull request and we'll adapt it.
- Add a test for each behaviour you change. Tests must never contact a real server, account or device.
- Never put a real address, token or name in code, tests or screenshots.
- A change to a built-in widget raises its version: `python3 Scripts/monter-version.py`.

## Sign your commits

Muro uses the [Developer Certificate of Origin](https://developercertificate.org). Add a sign-off line to each commit with `git commit -s`. It certifies that you have the right to contribute the code. You contribute it under the Apache License 2.0, and it may ship in the app, which is under the Elastic License 2.0.

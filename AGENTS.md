# Repository guidance

## Project overview

This repository contains a single program: `mh2maildir`, a standalone Perl
script that recursively converts MH-format mailboxes into Maildir-format
mailboxes. `README.md` documents the supported invocation and behavior.

The script depends on Perl's `File::Copy`, `Date::Parse`, and `Sys::Hostname`
modules. There is no build step. Automated regression tests live in `t/`.

## Working conventions

- Keep changes compatible with the existing standalone Perl-script design.
- Preserve source messages: conversion should copy mail and must not delete or
  rewrite the MH input.
- Preserve Maildir semantics, including `tmp`, `new`, and `cur` directories,
  message timestamps, and alphabetically ordered status flags.
- `Mail/` is read-only private user data and MUST NEVER BE MODIFIED. Do not
  create, edit, rename, move, or delete anything within it. Do not run any
  command that could write metadata or content there.
- Do not display or add the contents of `Mail/` to Git.
- The worktree may contain user changes. In particular, do not revert the
  executable-bit change on `mh2maildir` without explicit direction.
- Never use the real `Mail/` tree for validation. Use a temporary fixture and
  destination under `/tmp` instead.

## Validation

After changing the script or tests, run the syntax check and the full
regression suite from the repository root.

```sh
perl -c mh2maildir
prove -r t/
```

For behavioral changes, create a minimal temporary MH directory containing
numbered message files, run the converter with an explicit temporary Maildir
destination, and inspect the resulting folder structure, filenames, flags,
contents, permissions, and timestamps. Include nested folders when changing
recursive traversal or folder-name handling.

## Key files

- `mh2maildir`: complete converter implementation and CLI entry point.
- `README.md`: user-facing overview, examples, and feature list.

# mh2mail

A standalone Perl converter from plain MH, Claws Mail or Sylpheed to
Thunderbird mboxrd or Dovecot-compatible Maildir. Source messages are never
rewritten or deleted. Both targets share validation, warning, logging and
retry behavior.

## Usage

1. Stop source changes and choose a fresh destination outside the source and
   any live mail profile. Source/destination overlap is rejected.
2. Run the conversion. Completed folders are published incrementally.

```sh
# Thunderbird is the default target; plain-mh is the default input mode.
./mh2mail --mode=claws SOURCE EXPORT

# Maildir now requires an explicit target and destination.
./mh2mail --target=maildir --mode=sylpheed SOURCE MAILDIR

# After manually repairing failed source messages:
./mh2mail --retry SOURCE EXPORT
```

`--mode` accepts `plain-mh`, `sylpheed` or `claws`. `--target` accepts
`thunderbird` or `maildir`. An explicit destination is required for both.
`--help` lists the options. Retry restores the saved input mode and target;
explicit options must match the saved settings.

**Compatibility change:** older versions defaulted to Maildir and allowed an
omitted destination. Use `--target=maildir SOURCE DESTINATION` now.

3. Read the logs below. Repair failed source files manually, then run
   `--retry` with the same source and destination. Repeat until resolved.

4. The files are ready in `EXPORT/mailboxes`. For Thunderbird, copy only `EXPORT/mailboxes/` into its **mbox-based Local
   Folders**, with Thunderbird closed. Do not import `.conversion/` or the
   logs. For Maildir, use the output mailbox directories under DESTINATION.

Keep the export unchanged until retries finish. Opening it in a mail client,
compacting mboxes, moving Maildir messages or changing keyword mappings can
invalidate recovery state. Do not run mail delivery against the destination.
A destination lock excludes concurrent converter runs.

## Message validation and logs

These rules apply to **both output formats and all input modes**:

| Input or event | Result |
| --- | --- |
| Exactly zero bytes | Skip and warn; create no output message or new failure/review entry. |
| Valid headers with an empty body | Convert and list the source path in `empty-bodies.log`. |
| Malformed headers, unreadable source, source read error | Log the failure and continue with other messages. |
| Missing/unparseable delivery timestamp | Warn and use the source modification time. |
| Missing/invalid selected mark file or missing mark record | Warn and use plain-MH metadata for the affected folder/message. |
| Symlink or directory cycle | Skip with a warning; never follow it. |
| Output, log, traversal or recovery error | Stop with a fatal error and retain recoverable state. |

LF, CRLF and classic Mac CR line endings are accepted. Header continuation
lines require a preceding field. Field names must contain printable ASCII
excluding spaces and colon; a colon separates name from value. Optional
headers may be absent and values may contain non-ASCII bytes. A complete
header-only message ending at EOF is accepted as an empty body. Whitespace
in the body counts as body content. Classification uses content, not filenames.

Logs are private files directly under DESTINATION:

- `conversion.log`: starts with the command and arguments, then records
  progress, warnings and errors. Later invocations append their command lines.
- `conversion-failures.log`: JSON Lines with exact source-relative `path` and
  `reason`, at most one pending entry per message.
- `empty-bodies.log`: JSON Lines with source-relative paths of successfully
  exported messages with no body. These entries are for review, not retry.

JSON paths represent filesystem **bytes** using ASCII JSON escapes: bytes
above 127 are encoded as `\u00XX`. This is reversible for non-UTF-8 filenames
as well as tabs and newlines. Do not edit the queue or change its path encoding.
The logs contain no message headers or bodies. Paths in console diagnostics
are JSON-quoted to keep control characters unambiguous.

Counts report attempted, converted, skipped, failed, empty bodies, input bytes
and remaining failures. Empty bodies are a subset of converted. Per-run counts
exclude work already committed by an earlier invocation; `remaining` describes
the export's outstanding queue. Progress is printed every 1,000 attempts and
at each folder completion.

Exit codes: **0** completed without pending failures; **1** completed with
pending message failures; **2** usage or fatal error. Warnings alone do not
make a successful run fail.

## Retry, resume and storage safety

A repeated full command resumes an interrupted conversion from unfinished
folders. It skips completed folders. A full run over a completed export is
refused; use `--retry` for its pending failures, or a fresh destination for a
new export. The source must remain unchanged during an interrupted full pass.

`--retry` requires a completed pass and its failure log. It validates the whole
queue before processing anything, retries only committed failures, and removes
successes from the queue. Repeating it cannot duplicate a successful message.
An empty queue is a successful no-op. A failed message that becomes zero bytes
is warned about and skipped **but remains pending**. Missing retry sources
remain failures; unsafe queue paths or symlinks are rejected.

Private `.conversion/` state records source/destination identity, mode, target,
folder mapping, committed output identities and per-folder outcomes. Keep it
with the export. Do not delete a transaction journal after an error.

Folder transactions stage output on the destination filesystem. Maildir files
are published through `tmp` into `new`/`cur` without overwriting existing mail.
Mbox retries stage only the new records and append them; they do not copy the
old mbox. A durable commit decision coordinates output, keyword mappings and
logs. On restart, unfinished appends are verified against their staged bytes
before rollback; committed transactions finish publication exactly once.
Unexpected changes to recorded output halt recovery.

Fresh destinations must be empty, except that Maildir can reuse metadata-only
mailboxes containing `dovecot-keywords`, `dovecot-uidlist` and empty `tmp/new/cur`
directories. Existing messages and unrelated files are refused.

Memory is bounded by the active folder's compact mark table and fixed-size I/O
buffers. Directory entries, message inventories and retry queues are streamed
or staged on disk. Each source message is opened once and spooled privately;
large headers, body lines and runs of `>` do not require whole-message RAM.
Allow disk space for the current folder's staged output plus one message's
working copies. No scale benchmark has been performed.

## Thunderbird output

Extensionless mboxes live under `DESTINATION/mailboxes/`; nested folders use
`.sbd` directories. `work/projects/42` becomes a record in
`mailboxes/work.sbd/projects`. Empty folders retain empty mboxes. Messages
immediately under SOURCE go into `MH Root`.

Folder mapping is deterministic and saved for retries. Unsafe bytes and
reserved suffixes such as `.sbd`/`.msf` are escaped. Names containing uppercase
or non-ASCII characters retain their readable text and receive a stable suffix
to prevent case/normalization collisions. Invalid UTF-8 bytes are escaped.
Thunderbird builds its own `.msf` indexes.

The writer uses mboxrd quoting: each body line matching `^>*From ` gets one
additional `>`. It normalizes line endings to LF, replaces stale Mozilla
status headers, retains existing keywords, and removes stale `Content-Length`.
MIME content is not decoded or re-encoded. Missing final newlines and record
separators are supplied. Original Date and Received headers are retained.
Envelope dates use the latest recognized Received timestamp, or source mtime,
and locale-independent English UTC formatting. Native per-message received
and sent dates still depend on the original headers; an envelope timestamp
alone does not guarantee a received-date column value.

| MH state | Thunderbird representation |
| --- | --- |
| Read | `0x0001` |
| Replied | `0x0002` |
| Marked/starred | `0x0004` |
| Forwarded | `0x1000` |
| Deleted | Visible in a mirrored `Recovered Deleted` hierarchy, never expunged (`0x0008`). Empty mirror folders are retained too. |
| Claws spam | `$Junk` and `mh2mail-junk` keywords. |

Native junk scoring is **not restored** by rebuilding indexes from those
keywords. The durable fallback is the `mh2mail-junk` tag. To display it as a
named tag, set the string preference `mailnews.tags.mh2mail-junk.tag` to
`Imported Junk` in Thunderbird's Config Editor; optionally set
`mailnews.tags.mh2mail-junk.color` to a color such as `#FF9900`.
This does not train or set Thunderbird's native junk classifier.

Locked, watch-thread, ignore-thread and persistent new-mail notifications are
not exported. New and read state remain independent; read/unread is preserved.

The storage layout and flags follow Mozilla's
[mbox implementation](https://raw.githubusercontent.com/mozilla/releases-comm-central/master/mailnews/local/src/nsMsgBrkMBoxStore.cpp),
[message flags](https://raw.githubusercontent.com/mozilla/releases-comm-central/master/mailnews/base/public/nsMsgMessageFlags.idl),
and [folder-storage documentation](https://source-docs.thunderbird.net/en/latest/backend/folder_storage.html).

## Maildir output

Accepted messages are copied byte-for-byte, including their original line
endings. The existing flat modified UTF-7 folder naming is preserved, with
`tmp`, `new` and `cur` in each mailbox. Files are mode `0600`; new directories
are `0700`. Message timestamps are applied to destination files.

| Message state | Maildir filename flag |
| --- | --- |
| Marked/starred | `F` |
| Forwarded | `P` |
| Replied | `R` |
| Read/seen | `S` |
| Deleted | `T` |

Flags are alphabetically ordered. Claws spam uses the Dovecot `$Junk` keyword:
reuse a case-insensitive existing mapping, or assign the lowest unused index
0–25 and corresponding flag `a`–`z`. Unrelated mappings are retained. Malformed,
conflicting or exhausted mappings are fatal. Keyword publication is atomic;
when present, `dovecot-uidlist` is exclusively locked while handling the mapping.

Version-2 Sylpheed and Claws mark files support both byte orders. Plain-MH
mode ignores both mark files. It infers read, replied and deleted state from
headers and filenames; `1` and `,1` stay distinct even with a shared mark record.

## Requirements and tests

There is no build step. Use Perl with `Date::Parse` plus the standard modules
`Sys::Hostname`, `JSON::PP`, `Digest::SHA`, `Encode`, `IO::Handle`, `File::Path`,
`File::Basename`, `Cwd`, `Fcntl`, `Getopt::Long`, `Errno` and `POSIX`. Recovery
requires a Unix filesystem supporting hard links, atomic rename, file/directory
sync and advisory locks. Converter and test fixtures run locally, not in a
live mail profile.

```sh
perl -c mh2mail
prove -r t/

# Optional native Thunderbird check; Python standard library only:
python3 t/thunderbird-integration.py
```

Regression tests include source preservation, both targets, input modes,
empty/malformed messages, all three line endings, long-line escaping,
metadata, nested/colliding folder names, repair cycles, simulated interruptions,
real output write failures, invalid queues and external edits. Local
`test-data` examples are tested when available without embedding their contents
in test code. All runtime fixtures and destinations are under `/tmp`.

The optional integration test launches Thunderbird headlessly with a disposable
profile under `/tmp`, checks rebuilt indexes and compaction, and leaves its
results there for inspection. It never opens the user's profile.

## Background and license

Originally written in 2004 after evaluating MH-to-Maildir converters, based on
Robin Slomkowski's `mh2Maildir`. Released under the GPL 2.0 license.

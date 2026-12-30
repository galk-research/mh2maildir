# MH to Thunderbird mboxrd conversion

Extend the standalone Perl script with a streaming Thunderbird writer and
shared validation and recovery for both Maildir and Thunderbird mboxrd.
Use Thunderbird as the default target, as specified below. Support plain MH, Claws and Sylpheed without an
intermediate Maildir conversion. This plan covers implementation and
functional testing. Benchmarking is out of scope.

## Implementation status

Implemented on `feature/thunderbird-export`; changes are not yet committed.
Both targets now share validation, logs, counts, retries and folder transactions.
`README.md` documents the executable interface and recovery workflow.

Implementation details resolved during acceptance testing:

- Source files are opened once and privately spooled; header parsing and body
  transformation use bounded pieces. Maildir retains original bytes; mbox
  normalizes LF, CRLF and classic Mac CR to LF. Staging uses destination disk
  space, including the current folder's new records, rather than whole-message RAM.
- Case/normalization-sensitive folder names receive deterministic suffixes;
  unsafe bytes and reserved suffixes are escaped. Empty recovered-deleted
  mirror folders are retained, which keeps parent mappings stable for retries.
- Recovery uses per-folder JSON Lines inventories, immutable staged files,
  exclusive hard-link publication for new output, atomic replacement of state,
  and a durable dirty-log marker. Retired journals can be cleaned after a crash
  without losing the need to rebuild public logs.
- Thunderbird 153.9.0 acceptance checks passed for initial import, index rebuild,
  compaction and a second rebuild: folders, counts, bodies, MIME attachments,
  dates, flags and recovered deleted messages survive. `$Junk` survives as a
  keyword but does not restore native junk scoring; `mh2mail-junk` is the
  documented custom-tag fallback. Received dates still depend on original
  headers; envelope time alone is not promised as the received-date column.

Regression validation includes the local `test-data` examples, both output
formats, all input modes, endian variants, partial source reads, fatal disk
write failures, unsafe queues, external edits and crash/retry recovery. Runtime
fixtures, destinations and Thunderbird profiles are all under `/tmp`. Synthetic
fixture generators are indexed by `test/synthetic/README.md`. No benchmarks
were run and the private `Mail/` tree was not inspected or modified.

## 1. Conversion workflow

1. Users choose an MH folder root and a fresh export destination folder
   outside the source and any live Thunderbird profile.
2. Run a full conversion. The input format is specified via "--mode" flag, and can be `plain-mh` or `sylpheed` or `claws`
   as appropriate. Default input mode remains `plain-mh`.  
   The output format is specified via "--target" flag, and can be `maildir` or `thunderbird`.
   The default output format is `thunderbird`.

   An example conversion command is:

   ```sh
   mh2mail --mode=claws --target=thunderbird  SOURCE DESTINATION
   ```

3. All warnings and error messages are logged in `DESTINATION/conversion.log`. The first line of `conversion.log` will copy the command line, so that the flags and SOURCE and DESTINATION are recorded.
   Review `DESTINATION/conversion-failures.log`. The user will manually repair failed
   messages at their original MH paths. The converter never modifies MH
   files. Review `DESTINATION/empty-bodies.log` separately. Those messages
   have already been exported.

4. Retry with the same source, destination and input mode. Repeat as needed.

   ```sh
   mh2mail --retry SOURCE DESTINATION
   ```

   The "--mode" and "--target" do not need to be specified again on retry, as they are saved in `DESTINATION/.conversion/`. The failure log supplies
   the retry queue; the saved manifest supplies the input mode and target.
   Explicit flags on retry must agree with the saved settings.

5. After checking counts and resolving failures, report the destination as
   ready. For Thunderbird output, instruct the user to copy only
   `DESTINATION/mailboxes/` into Thunderbird's mbox-based Local Folders.
   For Maildir output, report the converted Maildir location. Keep either
   export unchanged and outside live mail clients until retries finish.
  
Require an explicit destination. Reject overlapping source
and destination trees, concurrent writers.
Preserve Maildir layout, metadata and byte-for-byte copying of accepted
messages. The explicit destination requirement, new default target, and shared
validation policy intentionally change the old invocation and error behavior.
Document `--target=maildir SOURCE DESTINATION` for Maildir users.
Update `--help` and `README.md` with the workflow, log locations and recovery
instructions.

## 2. Separate MH reading from output

1. Split `convert_dir()` into traversal, metadata lookup and output operations.
   Keep the code in one Perl executable. Give each writer operations to
   open a folder, write a message and finish the folder. Place message
   classification, warnings, failure/review logs and outcome counts in the
   shared input/conversion layer, before either writer publishes a message.
   Both writers must support discarding partial output after a source failure.
2. Share header parsing between `find_time()` and `find_all()`. Return the
   original relative path, message number, timestamp and independent states
   for new, read, marked, replied, forwarded, deleted and spam. Preserve
   plain MH inference, including comma-prefixed filenames and `Replied:`.
3. Retain `read_mark_file()` version-2 parsing, both byte orders, mode
   selection and existing folder-level and message-level fallbacks. Store
   compact integer flags by message number and decode on demand. Keep
   `1` and `,1` distinct even when they share a mark record. A missing or
   invalid mark file warrants a warning and fallback, not a message failure.
4. Keep Maildir naming, modified UTF-7, `tmp/new/cur`, sorted flags,
   Dovecot keywords, collision handling, permissions and per-file timestamps
   in the Maildir writer. Preserve existing regression coverage for accepted
   messages; update expectations that conflict with the shared error policy.
5. MH messages may have unix,dos/windows, or mac end-of-line terminations. 
   Make sure to accept all versions.

### Streaming and incremental processing

Design for 100,000 messages, including a single large folder. Iterate
`readdir` incrementally. Avoid the current `@entries` and `@messages`
collections in both output paths. Process one folder at a time, closing
its files and releasing its mark table before descending into children.
Use a second directory pass for subfolders if needed. Skip symlinks and
never follow a directory cycle.  Issue a warning on skipped symlinks and detected directory cycles.

Open each numbered MH file once in raw mode. Parse the header block, spill
large headers to a private temporary file if necessary, and stream the body
in bounded chunks. Carry line-start and escape state across chunk boundaries,
including long runs of `>`. Avoid MIME decoding and whole-message buffering.
Keep each output mbox open for the folder. Memory should depend primarily on
the active mark table and I/O buffers.

Report periodic progress by folder, messages and bytes. Publish completed
folders incrementally. A repeated full invocation on an interrupted export
resumes at the first unfinished folder using saved completion records.
Skip completed folders. Rebuild uncommitted work from the unchanged source.
Refuse a fresh full run over a completed export or unrelated files.
`--retry` is only for a completed pass with logged failures. Importing
arbitrary new or changed mail into completed folders is outside this plan.

## 3. Write Thunderbird mailboxes

### Folder mapping

Use one extensionless mbox per folder and a sibling `.sbd` directory for
children. For example, an MH message at `work/projects/42` goes into
`mailboxes/work.sbd/projects`. Create `mailboxes/work` even when the
parent has no messages. Preserve empty leaf folders as zero-length mboxes.
Use a dedicated `MH Root` mailbox for numbered files directly under SOURCE.

Preserve readable Unicode names where supported. Escape reserved names,
unsafe characters and suffixes such as `.sbd` or `.msf`. Detect collisions
including case-only differences and conflicts with generated folders.
Disambiguate deterministically and save the mapping for retries. Let
Thunderbird build its own `.msf` indexes.

### Message framing

1. Write a Thunderbird-style `From -` envelope line with a locale-independent
   English timestamp derived from the existing delivery-time inference,
   falling back to the source mtime. Preserve original `Date:` and
   `Received:` headers. An mbox has no per-message filesystem mtime.
2. Emit one set of `X-Mozilla-Status`, `X-Mozilla-Status2` and
   `X-Mozilla-Keys` headers. Replace stale copies and their continuations
   only in the header block. Preserve unrelated keywords where possible.
   Do not use `Content-Length` for framing or retain a stale byte count.
3. Copy the remaining headers and body without re-encoding MIME parts.
   For every body line matching `^>*From `, prepend exactly one `>`.
   Thus `From ` becomes `>From ` and `>From ` becomes `>>From `.
   Leave `From:` unchanged.
4. Handle LF and CRLF, missing final newlines and existing trailing blank
   lines. Supply the required record terminator and separator without
   stripping body data. Verify boundaries against Thunderbird's reader.

### Metadata policy

| MH state | Thunderbird export |
| --- | --- |
| Read | Set `0x0001`. Clear it for unread. |
| Replied | Set `0x0002`. |
| Marked or starred | Set `0x0004`. |
| Forwarded | Set `0x1000`. |
| New | Preserve independent read status. Do not promise persistent new-mail notifications. |
| Deleted | Keep visible under a dedicated `Recovered Deleted` hierarchy mirroring the source. Never set the expunged bit `0x0008`. |
| Claws spam | Test `$Junk` in `X-Mozilla-Keys` after rebuilding indexes. If native classification does not survive, preserve a documented keyword and explain how to register a matching tag. |

Combine flags with bitwise OR. Write four hexadecimal digits for status
and eight for status2, initially `00000000` for the states above. A read,
starred and forwarded message gets `1005`. Document unsupported states.

## 4. Classify messages and record outcomes

Apply these rules identically to **both Maildir and Thunderbird mboxrd**,
for all input modes, during full runs and retries. Check actual input bytes
before publishing a Maildir file or adding any mbox headers or separators.
Output format must never determine whether a source message is empty,
malformed, failed, or eligible for the empty-body review log.

| Input or event | Action | Record |
| --- | --- | --- |
| Completely empty file, exactly 0 bytes | Skip it and warn on stderr with its MH path. | Count as skipped and record the warning in `conversion.log`. Create no new failure/review entry. On retry, retain the existing failure. |
| Valid headers and zero body bytes | Export normally. | Add the MH path to `empty-bodies.log` after successful writing. |
| Valid headers and nonempty body | Export normally, including whitespace-only bodies. | Count as converted. |
| Unreadable message, malformed headers or source read failure | Discard partial output (Maildir temporary file or mbox record), warn and continue with the next file. | Add path and reason to `conversion-failures.log`. |
| Destination write, flush, close, log, traversal or recovery failure | Stop with a fatal error and retain recovery information. | Never classify a storage failure as a bad MH message. |

Accept folded headers, non-ASCII values and missing optional fields. Accept
EOF after a complete sequence of valid header fields as an empty body,
supplying the missing separator only when framing mbox output. Maildir
copies accepted source bytes unchanged. Treat an orphan continuation, a malformed
field name, a non-header line before the separator or no valid header fields
as a structural failure. A missing or unparseable date alone is recoverable.
Measure body length before adding framing bytes. Do not classify a read
error as EOF. Warn on missing or unparseable delivery timestamps when using
source mtime. Record warnings for metadata fallback, skipped symlinks and
cycles in both output formats; these alone are not message failures.

### Logs and reporting

- For both formats, keep all logs directly in DESTINATION, outside
  `mailboxes/` and outside individual Maildir `tmp/new/cur` directories. Create
  private directories with mode `0700` and files with mode `0600`.
- The general `conversion.log` will have a first line that copies the command line including flags and all information.
  The rest of the lines will simply be a copy of the conversion tool output to the screen.
- For `conversion-failures.log` and the empty bodies log use one JSON object per line with a source-relative `path` including the
  exact filename and all parent folders. Include a concise `reason` for
  failures. Use reversible escaping for tabs, newlines and non-UTF-8 path
  bytes. Never log message headers or bodies.
- Example failure entry

  ```json
  {"path":"work/projects/,42","reason":"orphan header continuation"}
  ```

- Keep at most one entry per exact path in each log. A successful retry
  with an empty body moves the path from the failure log to the review log.
  Never retry an entry just because it appears in the review log.
- Report attempted, converted, skipped, failed and remaining counts. Empty
  bodies are a subset of converted messages. Report totals and per-folder
  counts. Use exit code 0 for completion with no outstanding failures,
  1 for outstanding message failures and 2 for usage or fatal errors.

## 5. Retry and interruption safety

Keep private state in `DESTINATION/.conversion/`. Record canonical source
and destination paths, input mode, target destination format, folder mapping, committed mbox sizes or Maildir message identities, and run
status. Persist the selected input mode and target for flag-free retries. Hold an exclusive destination lock for each run.
Refuse mismatches, unexpected mailbox changes and unsafe paths before
writing. Never create or update state inside SOURCE. 

1. **Read the queue.** Validate `conversion-failures.log` before processing
   any entries. Reject invalid records, absolute paths, traversal components,
   symlinks and non-message filenames. Deduplicate by exact relative path.
   An empty queue is a successful no-op. A missing log is an error.
2. **Retry only listed files.** Group by source folder using temporary
   on-disk lists if needed. Reload the selected mark file and re-read each
   repaired message. Resolve its target with the saved mapping and deletion
   policy. Do not rescan or reconvert successful messages.
3. **Write successful retries using the selected writer.** For mbox, open
   the existing target at its end. Create a missing target only if the
   manifest confirms it was never created. Save the offset before each
   record and roll back partial bytes after a source failure. For Maildir,
   stage the message privately in `tmp`, preserving the selected flags,
   timestamp, permissions and Dovecot keywords, then publish atomically into
   `new` or `cur` without overwriting any existing file. Discard staged
   files on source failure. Abort if cleanup or rollback fails. Persist
   the exact source-to-output identity so a recovered retry cannot publish
   the same successful message twice. Preserve all previously committed mail.
4. **Refresh both logs.** Remove successes from the pending queue and retain
   unresolved entries with updated reasons, including missing files. If a
   previously failed file is now zero bytes, warn and skip it. Keep its
   existing failure pending so an accidental truncation cannot silently
   resolve it. A repeat retry must never duplicate a committed message.
5. **Commit recoverably.** Use the folder transaction below to keep converted
   mail, logs and completion records consistent across interruptions.

### Folder transaction

Use the same commit-decision and log-publication protocol for both writers,
with output-specific staging and rollback.

**Thunderbird mboxrd:** Before changing a folder, durably journal the original lengths and existence
of every affected mbox, including recovered-deleted destinations. Stage
the folder's log changes and completion record separately. For full runs,
write new mailboxes to private temporary files on the same filesystem.
For retries, append to the existing files without copying entire mailboxes.

**Maildir:** Journal newly staged message files and their intended final
paths, plus any Dovecot keyword-map changes and folder creations. Stage files
on the destination filesystem with private permissions. Publish messages
without overwriting existing paths; record file identity so recovery can
recognize files already published by this transaction. For an uncommitted
transaction, remove only its own staged files. For a committed transaction,
finish publishing messages, keyword changes and logs exactly once. Never
remove or rewrite previously committed messages. Reject unexpected external
changes rather than guessing which files belong to the transaction.

Flush and sync output data and staged state before recording the commit
decision. Publish new files and state with atomic renames and sync affected
directories. Keep the journal until publication finishes. On restart under
the lock, roll back an uncommitted mbox append to the recorded length or
discard uncommitted Maildir staging, or finish
publishing a committed transaction exactly once. Verify file identity and
expected sizes before recovery. Stop if external edits make recovery unsafe.

Keep committed per-folder log fragments so the two structured public logs can be
rebuilt by streaming and atomic replacement after a pass or interruption.
Recover pending transactions before reading the retry queue. Never truncate
the only copy of the queue at startup.

## 6. Implementation and acceptance checks

1. Refactor shared MH metadata and retain Maildir coverage for accepted messages. Add CLI tests
   for output selection, explicit destinations and rejected combinations.
2. Add the streaming writer and nested folder fixtures for all three modes.
   Cover Unicode names, collisions, empty folders, root messages, `1` and
   `,1`, both mark byte orders and malformed or missing mark records.
3. Test message boundaries, escaping across buffer boundaries, LF and CRLF,
   MIME attachments, missing final newlines, timestamps, flags, permissions,
   empty bodies and exact zero-byte skips. Run shared classification, warning,
   log, count and exit-code cases for both targets and all three input modes.
   Verify original MH bytes and mtimes remain unchanged. Use numbered copies
   of `test-data` examples under `/tmp`: the zero-byte example must be skipped
   with a warning and no output message; malformed headers must fail without
   stopping later messages. Classify by contents, not fixture filenames.
   `t/error-examples.t` now enforces the shared classification policy for
   these examples in both targets and all input modes.
4. Exercise the full repair cycle with synthetic files. Fail two messages,
   fix one, retry, verify the original mbox prefix is byte-identical and
   only one new record appears. Retry again unchanged, fix the second to
   have an empty body, and verify both logs and counts. Inject interruptions
   before and after commit, partial reads, disk errors and invalid log paths.
   Repeat the repair cycle for Maildir: existing messages remain byte-identical,
   each repaired source produces exactly one new message, and interrupted or
   repeated retries create no duplicates. Check both targets retain a failed
   entry if its source becomes zero bytes. Assert storage failures are fatal
   rather than logged as malformed source messages.
5. After script or test changes, run `perl -c mh2mail` and `prove -r t/`
   from the repository root. Inspect a nested temporary conversion and
   verify the export in a disposable Thunderbird profile before and after
   Repair Folder and compaction. Check counts, bodies, attachments, dates,
   folder names, flags, junk handling and recovered deleted messages.
6. Maintain the synthetic fixture catalog under `test/synthetic`; fixture
   generators live beside their assertions in `t/`. Create all runtime source
   fixtures, destinations and test profiles under `/tmp`.

Never use the repository's private `Mail/` tree for development or validation.

## Thunderbird references

- [Mozilla's mboxrd escaping discussion](https://bugzilla.mozilla.org/show_bug.cgi?id=1719121)
- [Local mbox folder layout](https://raw.githubusercontent.com/mozilla/releases-comm-central/master/mailnews/local/src/nsMsgBrkMBoxStore.cpp)
- [Message flag definitions](https://raw.githubusercontent.com/mozilla/releases-comm-central/master/mailnews/base/public/nsMsgMessageFlags.idl)
- [Folder storage and expunged messages](https://source-docs.thunderbird.net/en/latest/backend/folder_storage.html)

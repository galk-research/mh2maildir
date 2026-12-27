# Known bugs

Keep each report here after it is fixed. Change its status from **Open** to
**Resolved** and record the commit that fixed it.

## 1. Plain MH conversion crashes on the first message

**Resolved** in `9a06900`.

As reported in `CLAWS-SUMMARY.md`, converting a numbered message without a
usable mark file failed with `Can't use string ("5") as a HASH ref`.
`find_all()` returned a hash in scalar context. It now returns a hash
reference, so plain MH conversion and metadata fallback can copy the message.

## 2. Messages named `1` and `,1` can overwrite each other

**Open** in `9a06900`.

In Sylpheed or Claws mode, put two different messages named `1` and `,1` in
one folder, give them the same timestamp, and supply a mark record for
message 1. Both files use the same record and produce the same Maildir
filename. The converter reports two messages, but the second copy overwrites
the first. Both source files remain intact.

The destination should contain both messages under distinct names, with
their original contents, timestamps, and converted flags.

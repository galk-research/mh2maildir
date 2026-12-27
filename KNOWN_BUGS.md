# Known bugs

Keep each report here after it is fixed. Change its status from **Open** to
**Resolved** and record the commit that fixed it.

## 1. Plain MH conversion crashed on the first message

**Resolved** in `9a06900`.

As reported in `CLAWS-SUMMARY.md`, converting a numbered message without a
usable mark file failed with `Can't use string ("5") as a HASH ref`.
`find_all()` returned a hash in scalar context. It now returns a hash
reference, so plain MH conversion and metadata fallback can copy the message.

## 2. Messages named `1` and `,1` could overwrite each other

**Resolved** in `ec7638d`.

In `9a06900`, Sylpheed and Claws modes used the same mark record for `1`
and `,1` in a folder. When their timestamps also matched, both messages
received the same Maildir filename. The converter reported two messages,
but the second copy overwrote the first. Both source files remained intact.

The converter now creates each destination file exclusively. If the name
is taken, it retries with a numeric suffix before the Maildir flags. Both
copies retain their contents, timestamps, and flags.

Run `prove t/filename-collision.t` to check both modes.

# Known bugs

Keep each report here after it is fixed. Change its status from **Open** to
**Resolved** and record the commit that fixed it.

## 1. Plain MH conversion crashed on the first message: **Resolved** in `9a06900`.

In `f039d77`, converting an MH folder containing a numbered file such as
`1` and no `.sylpheed_mark` crashed before copying the first message.
Folders containing only `.claws_mark` hit the same fallback because the
converter recognized only the Sylpheed filename.

The fallback inferred message state from the filename and headers.
`convert_dir()` assigned `$info = find_all($src_dir, $file)`, so Perl
evaluated `return %info` in scalar context. On the affected Perl version,
the five-key hash yielded the number `5`. Reading `$info->{"new"}` to choose
between `new/` and `cur/` then failed at line 257 with
`Can't use string ("5") as a HASH ref while "strict refs" in use`.

`find_all()` now uses `return \%info` to give the caller the same kind of
hash reference it receives from the mark reader. Plain MH conversion and
metadata fallback can both use that record to copy the message.

Run `prove t/plain-mh-fallback.t` to check plain MH conversion without
metadata and fallback when a Claws mark file lacks a message record.

## 2. Messages named `1` and `,1` could overwrite each other: **Resolved** in `ec7638d`.

In `9a06900`, Sylpheed and Claws modes used the same mark record for `1`
and `,1` in a folder. When their timestamps also matched, both messages
received the same Maildir filename. The converter reported two messages,
but the second copy overwrote the first. Both source files remained intact.

The converter now creates each destination file exclusively. If the name
is taken, it retries with a numeric suffix before the Maildir flags. Both
copies retain their contents, timestamps, and flags.

Run `prove t/filename-collision.t` to check both modes.

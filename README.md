# mh2maildir

`mh2maildir` is a standalone Perl script that recursively copies an
MH-format mailbox tree into Maildir-format mailboxes. It preserves folder
names, message contents, timestamps, and supported message states. Source
messages are copied; they are not deleted or rewritten.

The script handles several variant MH origins:
- plain MH
- [Sylpheed mail](https://sylpheed.sraoss.jp/en/index.html)
- [Claws mail](https://www.claws-mail.org)

The output Maildir is formatted to be compatible with Dovecot.
See http://www.courier-mta.org/maildir.html for the format of the file names.


## Usage

```text
mh2maildir [--mode=MODE] SOURCE [DESTINATION]
mh2maildir --help
```

`SOURCE` is the root of the MH mailbox tree. `DESTINATION` is the Maildir
root and defaults to `$HOME/Maildir`.

The available modes are:

- `plain-mh` — ignore `.sylpheed_mark` and `.claws_mark` files and infer
  message state from MH filenames and headers. This is the default.
- `sylpheed` — read `.sylpheed_mark` files and ignore `.claws_mark` files.
- `claws` — read `.claws_mark` files and ignore `.sylpheed_mark` files.

Examples:

```sh
# Plain MH conversion into $HOME/Maildir
mh2maildir /path/to/MH

# Plain MH conversion into an explicit destination
mh2maildir /path/to/MH /path/to/Maildir

# Preserve Sylpheed metadata
mh2maildir --mode=sylpheed /path/to/MH /path/to/Maildir

# Preserve Claws Mail metadata, including forwarded and spam state
mh2maildir --mode=claws /path/to/MH /path/to/Maildir
```

Run `mh2maildir --help` for a summary. Unknown options or modes, a missing
source, and extra positional arguments are reported as errors.

## Metadata and flags

Sylpheed mode reads `.sylpheed_mark`; Claws mode reads `.claws_mark`. Both
read the version-2 binary mark format and support little- and big-endian mark
files.

Supported metadata is translated to Maildir filename flags:

| Message state | Maildir flag |
| --- | --- |
| Marked or starred | `F` |
| Forwarded | `P` |
| Replied | `R` |
| Read or seen | `S` |
| Deleted or trashed | `T` |

Forwarded state is preserved in both Sylpheed and Claws modes. Maildir flags
are written in ASCII/alphabetical order.

If the selected mark file is absent, empty, unsupported, or truncated, the
script prints a warning and uses plain-MH inference for that folder. If a
valid mark file lacks an entry for one message, only that message falls back
to plain-MH inference. Metadata files belonging to other modes are ignored.

## Claws spam and Dovecot `$Junk`

Portable Maildir has no standard single-character spam flag. In `claws`
mode, `mh2maildir` preserves the Claws spam state as the standard IMAP
`$Junk` keyword using Dovecot's Maildir keyword extension.

For an output mailbox containing spam messages, the script:

- reuses an existing case-insensitive `$Junk` entry in `dovecot-keywords`;
- otherwise assigns `$Junk` the lowest unused keyword index from 0 through
  25;
- records the keyword on spam messages with the corresponding lowercase
  Maildir flag from `a` through `z`;
- preserves unrelated keyword mappings; and
- writes a changed keyword file with mode `0600` through an atomic rename.

If `dovecot-uidlist` exists, the script takes an exclusive lock while
handling the keyword mapping. Malformed or conflicting mappings, duplicate
keywords at different indices, and exhaustion of all 26 keyword slots are
reported as fatal errors rather than overwritten.

This `$Junk` representation is specific to Dovecot-compatible Maildir
readers. Claws locked, watch-thread, and ignore-thread states do not have
portable Maildir equivalents and are not converted.

## Conversion safety

Back up the source mailbox before conversion. Stop Dovecot, Claws or
Sylpheed, mail delivery, and any other process that could change the source
or destination while conversion is running. This is particularly important
in Claws mode because `dovecot-keywords` must not be updated concurrently.

The converter creates Maildir `tmp`, `new`, and `cur` directories as needed.
Messages are copied with mode `0600`, and their detected timestamps are
applied to the destination files.

## Background

The script was originally written in 2004 after evaluating earlier
MH-to-Maildir converters. It was based on Robin Slomkowski's `mh2Maildir` and
added recursive folder conversion, folder-name handling, metadata support,
and timestamp preservation.

## License

This script is released under the GPL 2.0 license.

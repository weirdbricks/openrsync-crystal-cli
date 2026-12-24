# openrsync-crystal-cli

The `rsync`-style command for the [openrsync][openrsync] Crystal port. It parses
the command line, decides which end is remote, and drives
[`openrsync-crystal-core`][core]'s sender or receiver over
[`openrsync-crystal-ssh`][ssh].

Everything below argv belongs to the other shards: the protocol, the remote
`rsync --server` command line and its quoting are the core's, and the ssh
invocation is the ssh shard's. This shard owns the switches, the `host:path`
grammar, the direction, and the exit status.

It is **not** an official openrsync project, and it is **not** a complete
`rsync`: it speaks protocols 27 to 33, remote-shell mode only, and the default
is stock rsync 3.5.0's, 32. Individual switches have their own floor — `-z`,
the attribute switches and `--inc-recursive` need 30, `--prune-empty-dirs` needs
29 — which the default meets; a lower `--protocol` that was named is refused
instead.

## Status

Phase 1b of the openrsync-crystal plan (the workspace's `OPENRSYNC_PLAN.md`): push and pull against stock
`rsync` on a real machine over ssh. The suite checks both directions against a
stock `rsync --server` through a stand-in that joins the remote words with
spaces and hands them to a shell, which is what ssh does with a remote command;
the opt-in real-host spec does the same over a real ssh session.

```sh
openrsync-crystal-cli -a ~/src/ example.org:/srv/dest      # push
openrsync-crystal-cli -a example.org:/srv/src/ ~/backup    # pull
openrsync-crystal-cli -a -e 'ssh -p 2222 -i ~/.ssh/id' ...  # ssh's own options
```

The remote end is `[user@]host:path`; `host:` alone is the login directory, and
a single remote operand is listed instead of copied. A `:path` operand takes the
host of the operand before it. `-e` is one word, split on spaces and
tabs into ssh's argv exactly as the core splits it, so the shell has to quote
it: `-e 'ssh -p 2222'`. Everything else about ssh (`~/.ssh/config`, agents,
`ProxyJump`) comes from ssh's own configuration.

### Protocol version

The default is 32, the version stock rsync 3.5.0 announces. `--protocol=28` to
`--protocol=33` asks for a newer one; the transfer settles on the lower of what
the two ends announce, so a peer older than the request simply gets its own
version. A number outside that range is refused before anything is spawned,
because nothing here knows those layouts. rsync's own `--protocol` accepts
anything down to 20; this port is narrower because it is a client of exactly
those versions.

### The connection itself

Three switches decide what the connection looks like rather than what moves over
it.

`-s`/`--secluded-args` (rsync's `--protect-args`) stops the remote command line
where rsync stops it: the peer is told the switches and `-s`, and everything
that would have followed — the value options, the full stop and the paths —
travels over the connection instead, as NUL-terminated words written before the
version banner. No login shell ever sees those words, so nothing is quoted and a
path holding a space arrives as one word. Measured against stock rsync 3.5.0: a
push hands its peer `rsync --server -slogDtpre.iLsfxCIvu` and then writes
`rsync\0.\0<dest>\0\0` on the connection, and this port writes the same list
(its letter is a word of its own — `rsync --server … -t -s` — which a stock
server reads the same way). The words are the core's
`ServerArgs.protected_arguments`; the transport writes them. One without the
other leaves a peer waiting for arguments that never arrive, which is why the
flag goes to the transport rather than being kept here.

`--inc-recursive` asks for the file list to arrive in chunks during the transfer
(rsync's `i` capability). The letter travels in the protocol-30 capability
string, so a named `--inc-recursive` is refused by name before anything is
spawned when a lower `--protocol` was named. It is on by default, and a default
request a lower `--protocol` cannot carry is dropped quietly. (Stock
rsync 3.5.0 drops the letter silently below 30 — measured: the same command line
runs, exits 0 and writes no `i` — which leaves the caller with a transfer that
is not the one they asked for.) What a run really asks for is the core's own
`ServerArgs.asks_for_inc_recurse?`, which disarms the letter for a delete timing
that cannot take a list arriving mid-transfer (`--delete-before`,
`--delete-after` and a bare `--delete`), for `--prune-empty-dirs`,
`--delay-updates` and `--append-verify` (each needs the whole list in hand), for
`--list-only`, and for a run with no `-r` to walk. The peer's command line and
the session that reads or writes the chunks are both built from that one answer,
which is what keeps one side from reading a chunked stream as a single list. The
CLI never re-derives it. `--no-inc-recursive` asks for the single list every
other run here carries.

`--checksum-choice=NAME` (rsync's `--cc=NAME`) names one strong digest for both
ends: `xxh128`, `xxh3`, `xxh64`, `md5` or `md4`, which is rsync's own menu.
`xxhash` is rsync's alias for `xxh64`, and `auto` means "let the name lists
pick", which is the state a run with no name is already in — rsync writes
nothing on the peer's command line for it. A name outside that menu is refused
by name, and so is rsync's two-digest form (`--cc=xxh64,md5`, which names the
transfer digest and the `--checksum` digest apart), because this port has one
digest for both. A named digest travels on the peer's command line — stock rsync
writes `--checksum-choice=xxh64` there, this port writes `--checksum-choice
xxh64`, and a stock server reads both (measured) — so neither end writes a name
list, and the digest is honoured at every protocol this port speaks: stock rsync
3.5.0 uses a named digest at 27 as well (measured), where an eight-byte `xxh64`
that the peer did not agree on would have desynchronised the list.

### List shape

`-d`/`--dirs` lists a directory the command line names without walking below
it, and `-r` takes precedence over it, as rsync's manual says. `-m` /
`--prune-empty-dirs` asks for a directory that ends up with nothing below it to
be left out, which is the reading side's decision. `--list-only` prints the
transfer instead of making it, on this side, and creates nothing: the wire it
speaks is the one a transfer that asks for no file speaks. `-C` /
`--cvs-exclude` expands the CVS ignore list — `*.o`, `*~`, `#*#`, `core` and a
per-directory `.cvsignore` — on the side that holds the tree being sent, and
the `C` letter asks the peer for the same. `--force` lets a receiving side
delete a directory it has to replace, and travels to a receiving peer only.

`--prune-empty-dirs` needs protocol 29, which is the first version whose peer
accepts the option on its own command line; the switch needs 29, and a caller
that named a lower `--protocol` is refused by name. `--use-qsort` is refused by name too: rsync 3.5.0 removed it (it answers
"unknown option" and exits 1), and the order of a list is the protocol's here
whatever a caller asks.

### How a received file is written

`--fsync` flushes every written file to the disk before it is renamed into
place, `--preallocate` reserves the destination's eventual length before the
bytes arrive, and `--open-noatime` opens files without moving their access
time. The first two belong to the side that writes a file, so a push asks its
peer for them and a pull asks for neither; the third travels both ways, because
a sender opens its sources too. `--max-alloc=SIZE` caps one allocation made
from a length the peer named (default one gibibyte, `0` for no limit) and
travels in the spelling it was given, which is rsync's own rule: only a value
that differs from the default goes onto the peer's command line. Its grammar
and its refusals are the core's `SizeArg`, which is rsync's.

### Where a replaced or unfinished copy lives

`--partial-dir=DIR` keeps the part of a file an interrupted transfer got through
in `DIR` instead of at the destination's own name, and the next run looks there
for a basis; naming one implies `--partial`. `--backup-dir=DIR` (and `-b`) keeps
what a replaced or removed name was in `DIR`, and a relative `DIR` is resolved
against the destination's own directory, which is where `dest/.backup/name`
comes from. `--inplace` writes into the destination itself, so the name keeps the
inode it had instead of being replaced by a rename.

`--partial-dir=.` and `--backup-dir=.` (and an empty value) name the
destination's own directory, which is not a directory at all but the scheme
rsync already has: `--partial` for the first, an in-place `name<suffix>` for the
second. The first is folded into the plain flag; the second needs a
`--suffix`, because its default suffix is empty and the copy would land on the
name it replaces — rsync refuses that pair (measured, exit 1), and so does this.
An in-place write with a `--partial-dir` is refused by name as well, before
anything is spawned.

### A source that is not there

`--ignore-missing-args` makes a named source that does not exist silence rather
than an error, and `--delete-missing-args` takes it a step further: the missing
name becomes a deletion request at the destination. Both were measured against
stock rsync 3.5.0: without a switch the transfer is partial (exit 23) and
everything else moves; with the first the name is dropped and the run succeeds;
with the second the sink's own copy of the name is removed; and a command line
whose every source is missing moves nothing, spawns nothing and exits 0.

A push's sources are this machine's paths, so the CLI answers the first switch
itself: the name is gone before the list is built, because the only way the core
can say "this name is missing" on the wire is mode 0, which is the *deletion*
request a stock receiver refuses unless it was told `--delete-missing-args`. A
pull's sources belong to the peer, so the switch is passed to it and it drops the
name itself.

### Reports and logging

`--out-format=FORMAT` shapes the line a receiving side prints for each item, and
naming it asks for those lines: `-i` is not needed beside it. `--log-file=FILE`
writes the same lines to a file instead, in `--log-file-format`'s shape
(`%i %n%L` when that was not named) — the two formats are separate, which is
rsync's own split. A format holding an escape this port cannot fill (`%i %n %L
%l %M %o %p %t %B %%` are the ones it can) is refused by name at parse time,
where stock rsync drops the escape and prints less than was asked for.

Both are the *receiving* side's report, so a pull prints them and a push
refuses them: `-i`, `--out-format` and `--log-file` on a push are each answered
by name, because a remote receiver's report has no channel back into this
process at protocol 27. The refusal comes before anything is spawned, so the
peer is never told about a report this side could not have shown.

### What it does not do

- **rsync daemon mode** (`rsync://`, `host::module`) is refused by name.
- **Local to local** has no peer: the core is a client, so both ends local is
  refused rather than emulated.
- **Compression** is `zstd`, `lz4` (when liblz4 is installed), `zlibx` or the
  legacy `zlib`: from protocol 30 `-z` asks the peer to compress and lets the
  name lists pick the method (zstd preferred); below 30 `-z` is the legacy
  `zlib` stream, as stock rsync sends it. `--compress-choice` accepts any of
  those or `none`. `--compress-level` and `--skip-compress` are passed
  through the way rsync passes them; a level with no `-z` turns compression on
  by itself, as rsync's does.
- **`-i` on a push** is refused: itemizing is the receiving side's report, and
  this side has no way to print a remote receiver's one. `--out-format` and
  `--log-file` are refused there too, for the same reason. Re-checked since the
  wire grew its peer-message buffer: a stock receiver's `MSG_INFO` frames are
  now kept (`Wire#peer_messages`, bounded and truncated), but no role reads
  them, so `-i` on a push would still print nothing. Turning those frames back
  into the lines they were is a feature of its own.
- **`--address` and `--port`** are not implemented; they are unknown options
  rather than silently ignored ones. ACLs, xattrs, `--out-format` and the log
  file are carried, and described under "Attributes and logging" below.
- **`--use-qsort`** is refused by name: rsync 3.5.0 removed the switch (it
  answers "unknown option" and exits 1), and the order of a list is the
  protocol's here whatever a caller asks.
- **`--iconv`** is refused by name rather than as an unknown option: filename
  conversion renumbers the arrival-order index space, which this port does not
  carry, and it buys nothing on its own. No charset is ever put on the peer's
  command line, so a stock server's `CF_SYMLINK_ICONV` flag only ever stays
  inert. Convert the names on either end instead.
- **Human-readable sizes** (`-h` in rsync) do not exist here: `-h` prints the
  usage, as openrsync's does.
- **Long-option abbreviations** (`--del` for `--delete`) only work where they
  are aliases; there is no prefix matching.

## Attributes

`-X`/`--xattrs` carries extended attributes, `-A`/`--acls` carries access
control lists, and a doubled `-X` (`-XX`) is rsync's copy-all mode, which sends
rsync's own `user.rsync.%` names as ordinary data as well. `--fake-super` keeps
the owner, mode and device a receiver may not apply in `user.rsync.%stat`
instead, and a sending side describes that stored stat in place of the file's
own. The ACL half of `--fake-super` is not implemented by the core, so a
fake-super receiver applies an ACL through `-A`'s ordinary path and stores none.

Both attribute switches need protocol 30, which is the version that spells an
attribute block with byte-reduced integers. `-X` and `-A` therefore need 30,
which the default announcement meets, and a caller that named a lower one is
refused before anything is spawned — rsync itself fails later,
mid-handshake, with a protocol error.

An attribute name can be filtered with rsync's `x` rule modifier:
`--filter='-x user.skip'` keeps that name out of the transfer. One such rule
switches the *whole* namespace policy over to the caller, exactly as rsync's
manual describes, so the rules are then the only answer to what travels. Only a
name that is not `system.*` may be removed from the sink, which is this port's
own rule: a file system's own attribute is not `-X`'s to take away.

## Exit status

| Status | Meaning |
|---|---|
| 0 | everything asked for moved |
| 1 | the command line does not parse (or `-z`, daemon forms, local-to-local) |
| 2 | the protocol failed (core `Error`) |
| 3 | a replay script beside a batch file (`FILE.sh`) could not be opened |
| 23 | the receiving side could not move everything |
| 255 | ssh itself failed; ssh's reason is in the message |
| other | the peer's own exit status, passed through unchanged |

## Usage

Options are openrsync's names; `--help` lists the ones this command implements.
`--stats`, `--progress` and `-i` print through the streams the caller passes in,
which is how the specs assert on them.

`--files-from` takes rsync's three shapes. `FILE` is read here, at transfer
time, including `-` for standard input; `:FILE` is the shortcut for the far end
of the transfer, and `HOST:FILE` is that end spelled out. A list on the far end
is opened *there* and never read here: the path travels on the peer's command
line, a push's peer forwards the names back to this side's sender, and a pull's
peer builds its list from them. A `HOST:` prefix has to name this transfer's far
end — rsync's own rule, refused before anything is spawned — and the daemon
forms (`rsync://`, `host::module`), a remote `-` and a control byte are refused
by name.

## Requirements

Crystal >= 1.21.0, `ssh` on `PATH`, and stock `rsync` on the *remote* host. The
test suite spawns a local stock `rsync --server` as the reference peer, so it
must be on `PATH` here too. Dependencies are pinned by `shard.lock`.

## Commands

```sh
shards install                       # once per clone
make -C lib/ameba                    # builds lib/ameba/bin/ameba, once
crystal run spec/all_spec.cr         # the whole suite (minitest, not std Spec)
lib/ameba/bin/ameba --no-color       # lint: must be fully clean
crystal tool format --check src spec # format gate
shards build                         # bin/openrsync-crystal-cli
```

`spec/all_spec.cr` is the single entry point: minitest runs from an `at_exit`
hook, so a new spec file must be added to that glom.

The real-host check runs only when a host is named:

```sh
OPENRSYNC_SSH_HOST=root@example.org OPENRSYNC_SSH_PORT=2222 \
  OPENRSYNC_SSH_IDENTITY=/path/to/key OPENRSYNC_SSH_PATH=/tmp \
  crystal run spec/all_spec.cr
```

Without a remote machine, the ssh shard's `spec/support/local_sshd.sh` starts a
throwaway sshd with stock `rsync` in a container on `127.0.0.1` and prints the
exports above; it is a real ssh session, so a real login shell does the word
splitting the in-suite stand-in imitates.

## Quality gates

Every commit must have ameba fully clean (no exclusions, no inline
`# ameba:disable`) and be compiler-warning-free, deprecations included. A
pre-commit hook enforces both. Enable it once per clone:

```sh
git config core.hooksPath .githooks
```

## Attribution

ISC; see `LICENSE` and `NOTICE`. The switch table, the `host:path` grammar and
the direction rule follow openrsync's `main.c` (`rsync_getopt()` and
`fargs_parse()`), from [kristapsdz/openrsync][openrsync].

[core]: https://github.com/weirdbricks/openrsync-crystal-core
[ssh]: https://github.com/weirdbricks/openrsync-crystal-ssh
[openrsync]: https://github.com/kristapsdz/openrsync

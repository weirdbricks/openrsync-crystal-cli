# AGENTS.md

Guidance for AI agents working in this repository.

## What this project is

`openrsync-crystal-cli` is the rsync-style command for the openrsync Crystal port.
It parses argv, decides which end is remote and which role that makes us, and
drives [`openrsync-crystal-core`][core]'s sender or receiver over
[`openrsync-crystal-ssh`][ssh]. It is one shard of a larger workspace; the plan
lives at `../OPENRSYNC_PLAN.md` and is the source of truth for phases, gates and
scope.

## Hard rules

- **Argv only.** The protocol, the file list, the checksums and the remote
  `rsync --server` command line and its quoting live in the core. The `ssh`
  invocation - its program, `-p`/`-l`/`-i`/`-o` words and stderr handling - lives
  in the ssh shard. Nothing here may build either of them; this shard maps
  switches onto the core's `Options` and the ssh shard's `Options`, and picks
  the direction.
- **The core's `Options` is the vocabulary.** A new switch is a new key in
  `Command::SHORT`/`LONG` and, if it is more than one `Options` field, a body in
  `Command::SETTERS`. Do not add flags by hand somewhere else, and do not
  invent option semantics the core does not implement - refuse them.
- **Refuse, do not silently ignore.** An unimplemented rsync switch is an
  unknown-option error, not a no-op. `-z`, daemon forms (`rsync://`,
  `host::module`), both-ends-remote, mixed remote and local sources, and a push
  below protocol 29 with `-i` all have explicit refusals.
- **No local-to-local.** The core is a client: both roles expect a real peer
  that reads the rule list and writes the closing stats, so two of our halves
  cannot talk to each other. Both ends local is refused by name.
- **No `# ameba:disable`, no exclusions.** The hook enforces this.
- **Exit statuses are rsync's.** 0 ok, 1 syntax, 2 protocol, 23 partial, 255
  ssh, anything else passed through from the peer. Keep them in `CLI`.

## Commands

The suite spawns stock `rsync` as the reference peer, so it must be on `PATH`.

```sh
shards install                             # once per clone
make -C lib/ameba                          # builds lib/ameba/bin/ameba, once
crystal run spec/all_spec.cr               # full suite (minitest fork)
crystal run spec/all_spec.cr -- --seed 42  # reproduce a random order
lib/ameba/bin/ameba --no-color             # must be fully clean
crystal tool format --check src spec
shards build                               # bin/openrsync-crystal-cli
```

Tests use `weirdbricks/minitest.cr` (`v1.8.2-weirdbricks.1`, bumped together
with krikri), **not** std `Spec`. minitest registers tests in-process and runs
them from an `at_exit` hook, so a new spec file has to be required from
`spec/all_spec.cr`.

`CLI.run(words, output, diagnostics)` takes both streams, so a spec captures
them with `IO::Memory` and never touches a real terminal.

The real-host check is opt-in:

```sh
OPENRSYNC_SSH_HOST=root@example.org OPENRSYNC_SSH_PORT=2222 \
  OPENRSYNC_SSH_IDENTITY=/path/to/key OPENRSYNC_SSH_PATH=/tmp \
  crystal run spec/all_spec.cr
```

When no remote host is at hand, the ssh shard's
`openrsync-crystal-ssh/spec/support/local_sshd.sh` starts stock rsync and an
sshd in a container on `127.0.0.1` and prints the exports to run the spec with.

## The connection switches

Three options change the connection rather than the transfer, and all three are
carried by the core and the ssh transport now. `Command` parses them, `Transfer`
hands them to `SshTransport.connect`, and nothing here builds a word list or a
capability string of its own.

- **`-s`/`--secluded-args`/`--protect-args`** sets `Command#protect_args?`, which
  `Transfer` passes to the transport as `protect_args:`. The transport stops the
  remote command line at the letter (`ServerArgs.build(protect_args:)`) and
  writes the words it took off that line
  (`ServerArgs.protected_arguments` → `Handshake.client(arguments:)`), so the
  flag and the list travel together and a peer is never told `-s` without them.
  `--no-secluded-args` clears the flag.
- **`--inc-recursive`** is on by default, as stock rsync has it. `Command` holds
  the request (`inc_recurse_requested?`) and whether the switch was named
  (`inc_recurse_named?`). `finish` settles `Command#inc_recurse?` from the
  protocol alone: a named `--inc-recursive` below 30 is refused by name at parse
  time, and a default request below 30 is dropped silently. The direction is the
  transport's: it narrows the request with the core's
  `ServerArgs.asks_for_inc_recurse?` (through the ssh shard's
  `Command.asks_inc_recurse?`) and builds both the letter and
  `Session.new(inc_recurse_requested:)` from that answer. **Never re-derive
  it**: two answers to that question is one side reading a chunked stream as a
  single list. `--no-inc-recursive` clears the request.
- **`--checksum-choice=NAME`/`--cc=NAME`** sets `Command#checksum_choice`, which
  goes into `Options` as well as to the session. The names are rsync's menu
  (`xxh128 xxh3 xxh64 md5 md4`, `Command::CHECKSUM_CHOICES`) read through the
  core's `Checksum::Algorithm.parse`, so `xxhash` works and `auto` means the
  name lists, as it does for rsync. A name outside the menu, and rsync's
  two-digest form (`--cc=xxh64,md5`), are refused by name: this port has one
  digest for both a transfer and `--checksum`.

Measured against stock rsync 3.5.0 through the `-e` stand-in (`spec/spec_helper`
`peer_argv` and `peer_wire`), and pinned in `spec/connection_interop_spec.cr`
and `spec/checksum_interop_spec.cr`:

| command | stock rsync 3.5.0 | this port |
|---|---|---|
| `-a -s` push | `rsync --server -slogDtpre.iLsfxCIvu`, then `rsync\0.\0<dest>\0\0` on the connection | `rsync --server … -t -s`, then the same word list |
| `-a -s` pull | `rsync --server --sender -slogDtpre.iLsfxCIvu`, then `rsync\0.\0<src>/\0\0` | `rsync --server --sender … -t -s`, then the same word list |
| `-a --delete` (announces 32, asks for the chunked list) | `--server -logDtpre.iLsfxCIvu --delete .` | `--server --delete-during -g -l -o -p -D -r -t -e.ifxCv .` (same `i`; see below) |
| `-a --protocol=27` | no letter, exit 0 | no letter, exit 0 (the default request is dropped quietly) |
| `-a --inc-recursive --protocol=27` | letter dropped silently, exit 0 | refused by name, exit 1, nothing spawned |
| `-a --checksum-choice=xxh64` | `--checksum-choice=xxh64` | `--checksum-choice xxh64` (a stock server reads both) |
| `-a --cc=auto` | nothing written | nothing written |

A `--secluded-args` run escapes nothing, because no login shell sees the words;
a run without it shell-quotes a remote path that holds a space instead. Both
were measured.

## The refusal list, re-checked

Every refusal kept here was re-checked against the core and the transport after
both grew the connection options. None was dropped: the three that had been
waiting on the transport are carried above, and the rest still hold.

- `-i` on a push below protocol 29 stays refused by name: the change flags
  travel from 29, so a lower protocol has no report to print (see below).
- `--iconv` stays refused: the core still does not carry name conversion and
  never puts a charset on the peer's command line.
- `--use-qsort` stays refused: rsync 3.5.0 answers "unknown option" (measured
  again), and the list order is the protocol's.
- The parse-time refusals the core also makes (`--inplace` beside
  `--partial-dir`, `--fake-super` beside `-XX`, an empty `--suffix` for
  `--backup-dir=.`, a `--files-from` host prefix that is not the transfer's,
  `--compress-choice=lz4` without liblz4) stay where they are: they answer
  before anything is spawned, which is earlier than the core can.
- Daemon forms, both-ends-remote, mixed remote and local sources, the `--protocol`
  range and the per-switch protocol floors are unchanged.

## Gates

`git config core.hooksPath .githooks` enables the pre-commit hook: ameba over
the whole repo plus a warning-free `crystal build --no-codegen` of
`src/openrsync_crystal.cr` and `spec/all_spec.cr`. No exclusions, no inline
`# ameba:disable`, deprecations included. The hook is bash; Crystal is used for
everything else.

CI (`.github/workflows/ci.yml`) runs the same format, ameba and warnings checks
in a `quick` job and the whole suite in one `specs` job. The hook's `ENTRIES`
and the workflow's warnings list must stay the same.

## How the suite reaches a remote end

`spec/transfer_spec.cr` runs a stand-in program through `-e`: it takes the host
in `$1`, shifts it away and hands the remaining words to `/bin/sh -c`, which is
what ssh does with a remote command. The stand-in also lets the specs run a
stock `rsync --server` locally, so push, pull, quoting, rules and
`--files-from` are all checked without a network. `spec/real_ssh_spec.cr` does
the same over a real ssh session when a host is named, and compares trees by
path and content only, because a real host may disagree about permissions.

Two helpers in `spec/spec_helper.cr` reach the connection itself:

- `peer_argv` points the stand-in at a log file, so a spec can read back the
  remote command line the peer was handed.
- `peer_wire` uses `WIRE_STAND_IN`, which reads exactly as many bytes off the
  connection as the spec's expected word list is long, keeps them, and then puts
  them back in front of the rest of the stream (`{ cat "$WIRE"; cat; } | …`). The
  peer therefore still sees a whole connection and the transfer still happens,
  so one run asserts both what travelled before the version banner and that the
  run worked.

## Deliberate divergences from the C

- **`-h` is the usage only on its own.** Alone it prints the usage, as
  openrsync's does; among other words it is rsync's `--human-readable`
  (`Command#human_level`): each one goes a level up from commas, to units of
  1000 and then of 1024, and `--no-h` goes to plain digits. The switch changes
  nothing sent to the peer.
- **A push's item lines come from the sender.** The receiving peer sends its
  change flags after each request from protocol 29, and the core's sender turns
  them into the line stock's client prints (`<f+++++++++`, `cd+++++++++`,
  `hf`, `cL`, `*deleting`). `-i`, `--out-format` and `--log-file` take those
  lines on a push, and `-ii` names the unchanged names too. Below protocol 29
  the peer sends no change flags, and stock prints `?` placeholders for them;
  this port refuses a push that asks for item lines and names a lower protocol,
  by name, rather than print them. A format this port cannot fill is refused at parse
  time as well, where stock rsync drops the escape.
- **A named `--inc-recursive` below protocol 30 is refused, not dropped.** The
  `i` letter travels in the protocol-30 capability string, so a request made at
  27 can only be honoured by ignoring it. Stock rsync 3.5.0 ignores it silently
  (measured: the same command line runs, exits 0 and writes no `i`); this port
  gives a caller that named a lower `--protocol` a usage error before anything
  is spawned, because a transfer that is not the one asked for is worse than a
  refusal. The default request is not a named one, so it is dropped quietly
  there, as stock drops it.
- **The default protocol is 32, stock 3.5.0's announcement, and it is the CLI's
  own constant** (`Command::DEFAULT_PROTOCOL`), not the core's
  `Session::DEFAULT_PROTOCOL`. A peer that announces less settles the transfer
  lower; a stock server at 27 (through the stand-in with `--protocol=27`) moves
  the same tree on push and pull. Two spellings differ from stock because the
  core writes the command line: an untimed `--delete` is `--delete-during` (the
  timing stock settles it to) and the `-e` letters are the core's own set.
- **`--checksum-choice` is written as two words on the peer's command line.**
  Stock rsync 3.5.0 writes `--checksum-choice=xxh64`; this port's builder writes
  `--checksum-choice xxh64`, the form rsync's own `server_options()` uses for a
  value that must not be read as a path. A stock server reads both (measured),
  and the digest is honoured at every protocol this port speaks.
- **`--cc=auto` writes nothing, and `--cc=xxh64,md5` is refused.** The first is
  rsync's "let the name lists pick", which is the state a run with no name is
  already in. The second names the transfer digest and the `--checksum` digest
  apart, and this port has one digest for both, so it is refused by name rather
  than half-honoured.
- **`-m` needs protocol 29, whichever end prunes.** A stock rsync 3.5.0
  receiver refuses `--prune-empty-dirs` on its own command line below 29, and
  the version is one number for both ends here, so a `-m` pull that named
  `--protocol=27` is refused even though rsync would let it run its own pruning
  locally. The alternative was a direction-dependent floor, and the direction is
  not known while argv is being read.
- **A directory option that names the destination's own directory is settled
  here.** `--partial-dir=.` is rsync's spelling of "beside the destination",
  which is the plain `--partial`-flag; `--backup-dir=.` (or an empty value) is
  the in-place `name<suffix>` scheme, which needs a `--suffix` because its
  default is empty and the copy would land on the name it replaces. Both were
  measured off stock rsync 3.5.0, which refuses the second pair with
  "--suffix cannot be empty when --backup-dir is the same as the dest dir" and
  exits 1. `--inplace` against a `--partial-dir` is refused here too, so the
  caller gets exit 1 rather than the core's protocol status.
- **`--ignore-missing-args` on a push is answered by the CLI.** A push's
  sources are this machine's paths, and the core's only way to name a missing
  one on the wire is an entry of mode 0 — which is `--delete-missing-args`'s
  deletion request, refused by a stock receiver that was not told to expect it.
  So the name is dropped from the operand list before the list is built (with
  the core's own rule: `lstat`, so a dangling link stays), and a command line
  whose every source is missing spawns nothing and exits 0, as rsync does. A
  name whose parent directory is missing is kept: rsync cannot enter that
  directory, which is exit 23 even with the switch (measured). A pull's sources
  are the peer's and are left to it.
- **A `--files-from` list this side opens is read by the CLI.** The core takes
  the parsed names; which file they came from is argv's business. A list on the
  *far end* (`:FILE`, `HOST:FILE`) is the opposite: the peer opens it, so the
  CLI hands over a `FilesFrom::Source` and no names at all, and the prefix is
  checked against the transfer's far end here — before anything is spawned —
  because only this side knows which end that is.
- **A signal during connection setup exits at once.** INT, TERM and HUP stop a
  transfer that has a role to stop (`Sender#stop`, `Receiver#stop`) and exit
  20 as stock does, with the partial file kept or removed as the core does. A
  signal before the role exists terminates ssh through the transport the ssh
  shard hands out before the handshake (`on_transport:`), so the handshake
  ends and the ssh child is reaped; the run still exits 20.
- **`-e` is one word here too.** The shell has to quote it, exactly as
  openrsync expects, because the core splits it the same way.
- **`-X` and `-A` need protocol 30**, and `-z` does too, for the reasons above
  and below. An attribute block is written with the byte-reduced integers 30
  added, which the default announcement carries; a caller that named a lower
  `--protocol` is refused by name before anything is spawned, where rsync fails
  mid-handshake with a protocol error (measured: `rsync -a -X --protocol=27`
  exits 2 after the server started).
- **`-z` below protocol 30 is the legacy `zlib` stream, not a refusal.** Below
  30 nothing is negotiated: the method is the command line's (a bare `-z` is
  `zlib`, `--compress-choice=` names its own), which is what stock does at 27,
  28 and 29 (measured: `-rz` at 27 is `zlib`, byte-for-byte the same stream as
  `--compress-choice=zlib` at 30; the named zstd, lz4, zlibx and zlib all run).
  `--compress-level` and `--skip-compress` pass through as above.
- **One remote operand lists, and `:path` takes the host beside it.** A single
  operand is listed with `--list-only` set. Stock sends no `--list-only` to the
  peer for a bare operand and this port does; the lines printed are stock's byte
  for byte either way (measured, recursive or not). `host:` is the
  login directory and goes on the wire as `.`, for a pull and for a push. A
  `:path` takes the host the first remote operand names, as stock reads it, and
  when no operand names a host it is refused before anything is spawned: the core
  refuses an empty host before it builds the command, where stock hands ssh an
  empty host (exit 255 on a real ssh; through the stand-in it lists). A single
  local operand is refused by name, where stock would list it locally. A trailing
  `:path` after a `host:` source is refused as both ends remote, where stock reads
  it as one more source (measured).
- **Negations are accepted for switches this port lacks, as "off".** The
  `--no-` forms stock accepts for a switch this port does not have
  (`--no-write-devices`, `--no-msgs2stderr`, `--no-N`, and
  `--no-iconv` although the switch is declined) change nothing, because off is
  what this port does already. Stock sends `--no-msgs2stderr` to its peer; this
  port does not, which the peer does not act on by default.
- **Batch files (`--write-batch`, `--only-write-batch`, `--read-batch`).** A
  recording is the core's `Batch`: the ssh transport builds the session with
  `recording:` when the options record, which pins the digest and the zlib
  stream a replay can read. `--read-batch` replays with no peer (`Transfer#replay`,
  through the core's `Batch::Reader`, session and `Receiver`) and takes one
  destination; a single operand is a destination, not a listing. Measured against stock 3.5.0 both ways, with and
  without `-z`, for a push and a pull: a batch from either client replays to the
  source's tree with either client. A missing batch is exit 11 with stock's
  words. `--only-write-batch` on a push goes to the core, which names the option
  to the peer and keeps the file data out of its stream. Refused by name:
  `--read-batch` with a source. The replay builds its receiver directly so the
  caller's item lines, progress and log take the same hooks a live pull's do,
  and `-i` prints the replay's item lines as stock does. A signal during a replay
  exits 20 at once, leaving whatever the replay had written.
- **The replay script `FILE.sh` (`--write-batch` and `--only-write-batch`).** `BatchScript` (`batch_script.cr`) writes it from the argument words as
  given, before anything is spawned: the program's own name as the first word
  (`BatchScript.client`, `PROGRAM_NAME` unless a spec sets it), each word
  quoted for `sh`, the batch switch replaced by `--read-batch` in place, the
  source operands dropped, and the destination with its host taken off. The
  filter switches (`--filter`, `-f`, `--exclude`, `--include`, `--exclude-from`,
  `--include-from`) are dropped with their values, and their rules, as the rule
  list holds them after clears and merges, go in a here-document read by
  `--filter='._-'`. `-F`, `-C` and a cluster such as `-avf` stay as they are, as
  stock keeps them. A new script is 0700 and an existing one keeps its mode. It
  is written before the transfer, so one that cannot be opened is exit 3 with
  stock's words and nothing else is written; a failed transfer leaves it behind,
  as stock does. A dry run writes no batch and no script. Measured against
  stock 3.5.0 with the same command lines (the spec compares the text, apart from
  the first word), and replayed by this port: the script runs the port's own
  binary, and it replays the tree.
  Differences from stock: a `--filter=-C` or `:C` rule is written as the CVS
  names it expands to, where stock writes `-C `; a rule that names only the
  sender or the receiver (`-s`, `-r`) is written in the core's spelling (`Px` for
  `-xr`), because the core keeps no record of those letters, and under
  `--delete-excluded` an exclude is written `- x` where stock writes `-s x`
  (the replays agree); with `-0` the rules are still one to a line, where stock
  ends each with a NUL and its own replay then deletes files the rules protect
  (measured with `-0 --delete --exclude-from`); a rule with a
  newline in it is refused before anything is written, where stock
  writes a truncated script first; and a batch name with a control byte is
  refused by the core's name check before the script is considered. The
  script's `${1:-…}` is unquoted, as stock writes it, so a directory given as
  `$1` with a blank or a glob character is split by `sh`.
- **`--stop-after`, `--time-limit` and `--stop-at` are kept.** The first two are
  the same deadline in whole minutes, read as stock reads them (the integer
  part, so `1.5` is one minute, and a value under one minute is refused, `0`
  included). `--stop-at` is local time and must be in the future. When the
  deadline comes the run stops the way a signal stops it, prints stock's
  `stopping at requested limit`, and exits 30. The port reads `--stop-at` in the
  one form stock's sscanf takes in the usual case; looser spellings are refused.
  A doubled `-U` (`-UU`) is accepted and also sets `--open-noatime`, as stock's
  parser settles it.
- **`--info` takes stock's words.** NAME, NAME2, DEL, FLIST, STATS, PROGRESS,
  NONE and ALL are honoured on the side that prints the report; the levels of
  the other words are kept, and the words stock forwards reach the peer (a push
  sends all but FLIST, PROGRESS and REMOVE; a pull only the sender-side ones).
  `--info=HELP` prints stock's table and exits 0. An unknown word is refused as
  stock refuses it. `--out-format` and `--log-file-format` also fill `%b`, `%U`
  and `%G` (bytes stock counts for a transferred regular file, and the owner
  and group ids) through a small reopen of the pinned core's log format.
- **The remaining output differences from stock are closed.** `-vv` prints the
  `opening connection using:` line from the transport's own command; a dry
  run's `--log-file` records the local-change lines (directories, links and
  attribute-only names) stock records while leaving transferred data and
  deletions out; `send_files failed to open` names the absolute path stock
  prints; and a pull holds its skipped and deleted names ahead of the names it
  moves, as stock prints them. A pull into a destination it creates also prints
  the `./` item line stock prints. These reopenings live in
  `src/openrsync_crystal/compat.cr` until the core carries them directly.
- **`--remove-source-files` is the session's `generator_messages`.** The ssh
  transport builds the session with `generator_messages` when the options
  remove sources, which is what frames a client's writes the way stock's
  client frames them. Measured against stock rsync 3.5.0 both ways: a push or a
  pull removes each source that landed (and one already up to date, the
  modern spelling), keeps the directories, removes nothing under `-n`, and
  keeps a source it could not read, with status 23.
- **`--remove-sent-files` is the other value of the same option, not an alias.**
  `Command` reads both words into `removal` (1 for `--remove-source-files`, 2
  for `--remove-sent-files`), and the word named last wins, as stock reads them
  (measured in both orders, for a push and a pull). The value 2 removes only
  what really landed: a source the sink already held (same bytes and stamp)
  is kept, where the modern spelling removes it. Neither word has a `--no-`
  form, which stock refuses as an unknown option.
- **`--timeout=N` is stock's I/O deadline on both ends.** The peer's command
  line carries `--timeout=N` (a nonzero value only, as stock sends it), and this
  side's reads of the peer wait N seconds, the handshake included. A stalled
  peer ends the run at N with stock's two lines and status 30. Measured against
  stock 3.5.0 with a stand-in that never answers (N = 2, both directions). A
  client keeps a stock peer alive through its own quiet phase, as stock's client
  does: when a pull's basis checksum scan (`BlkSet.build_file`) has written
  nothing for half the deadline, an empty data frame is sent (stock's frame,
  `00 00 00 07` at protocol 32, measured on its client's wire). With `--timeout=1`
  and a 300 MB basis, the pull fails at the stock sender without the frame and
  passes with it. Below protocol 30 writes are raw, so no frame is sent there.
  The push side's own quiet stretches are not given a keep-alive: its delta scan
  writes its tokens as it goes.
- **`--chmod=SPEC` is applied by the two ends, never sent.** Stock rsync does
  not put `--chmod` on the peer's command line (measured), so the core edits the
  list: the sender where it builds each chunk, the receiver where it reads each
  mode. Specs are read as stock reads them, and each `--chmod` option is checked
  on its own and applied in order. One measured quirk is not copied: with `o=ts`
  in one piece stock leaves the sticky bit as it was, and this port sets it.
- **`-M`/`--remote-option` goes on the peer's command line as given.** Each word
  is shell-quoted as one word, and nothing in this port reads it, so a word the
  peer refuses (`--foo`) fails the run as it does under stock.
- **Refused by name, as stock refuses or would do nothing useful here.**
  `--crtimes`/`-N` (creation times are not carried; stock's own build without
  them refuses the same way, measured), `--copy-devices` and `--write-devices`
  (no device contents are copied or written), and the daemon options `--address`,
  `--port`, `--sockopts`, `--early-input`, `--no-motd` and `--password-file`
  (stock takes most of them for a plain transfer and refuses `--password-file`
  outside a daemon; this port makes no daemon connection). `--copy-as` is not
  examined here and stays "unknown option".
- **Client-only switches, taken and not sent.** `--blocking-io`, `--outbuf=N|L|B`,
  `--compress-threads=N` and `--stderr=errors` change nothing this port writes:
  stock does not send them to the peer (measured), and the data a peer decodes is
  the same. A value outside the stock set is refused. `--stderr=all` and
  `--stderr=client` are refused by name, since they would send more to stderr
  than this port does.
- **Refused by name, though stock takes them.** `--trust-sender` (it would skip
  the name checks this port keeps on every list), `--insecure-links` (this port
  keeps its checks), `--old-args` (stock then leaves a remote path unquoted, so
  `host:a b` is two names to the far shell, measured; this port always quotes),
  and `--confine-root` (it confines a transfer to a path this port does not
  confine). Stock accepts `--old-args` with a `--no-old-args` before or after
  it (measured, exit 0); this port refuses `--old-args` whichever comes first.
- **`--no-old-args` is taken and changes nothing**, because this port always
  quotes a remote path. Stock sends nothing to the peer for it (measured).
- **`--debug` is taken for the forms that ask for no output.** An item that is
  empty, `NONE` at any level, or a word of rsync's `--debug` list at level 0
  (case does not matter, `ALL0` works) is accepted, and `ALL0` or `NONE` after
  a word takes it back out, as stock does. Any item that prints debug output
  (`ALL`, `FLIST`, `FLIST2`) is refused by name, and so is a word stock does
  not know. This port writes no debug log, so `HELP` prints a placeholder
  (`Usage::DEBUG_TEXT`) where stock prints its table; like stock's, it exits 0
  without reading the words after it.
- **`--munge-links` is the receiving side's, as stock's is.** A pull writes each
  symlink target with `/rsyncd-munged/` in front (measured: `ok -> t` lands as
  `/rsyncd-munged/t`). A push changes nothing, since stock never sends the option
  to the peer. The `--safe-links` check runs on the peer's own target, before the
  prefix.
- **`-y` needs protocol 29 and `-U` needs 28, refused before a peer is spawned.**
  Stock fails in the handshake (exit 2) or mid-list (exit 22) at a lower named
  protocol; this port answers with exit 1 first, as it does for `-X`.
- **`--protocol` takes only what the core speaks (27..33).** rsync accepts
  anything down to 20 and leaves older layouts to code this port does not have;
  a number outside the range is refused before ssh is spawned and exits 2, as
  stock's protocol incompatibility does (measured at 19), not 1.
  The default is 32 (see above).

- **`-v` and `-vv` print what stock's client prints, with these left out.** The
  names a run moves, the `deleting`, list-header, `created directory`,
  `skipping directory` and `skipping non-regular file` lines, the closing
  summary (with ` (DRY RUN)`), the `opening connection using:` line at `-vv`,
  and at `-vv` the `is uptodate` names, the delta line and the `total:` totals
  all follow stock. Left out: everything `-vvv` adds (not measured). `-q`
  silences all of it, as stock's does, but not the log file. Known order
  differences from stock remain for a pull whose generator and data phases
  interleave names across chunks; the common skip/deletion ordering and the
  created destination's `./` line follow stock.

[core]: https://github.com/weirdbricks/openrsync-crystal-core
[ssh]: https://github.com/weirdbricks/openrsync-crystal-ssh

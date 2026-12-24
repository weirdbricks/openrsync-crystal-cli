module OpenRsyncCrystal
  # The usage text, in openrsync's shape: the switches this command implements,
  # named the way openrsync names them.
  module Usage
    extend self

    TEXT = <<-TEXT
      usage: openrsync-crystal-cli [options] source ... directory

      The remote end is `[user@]host:path`; it is reached with ssh, which is
      `-e` and `--contimeout`'s business. A remote directory is a push and a
      remote source is a pull, and a single remote operand is listed. `host:`
      is the remote login directory. rsync daemon mode (`rsync://`,
      `host::module`) is not supported.

      \t[--archive, -a]                  same as -rlptgoD
      \t[--acls, -A] [--xattrs, -X] [--fake-super]
      \t[--append] [--append-verify] [--atimes, -U] [--delay-updates]
      \t[--executability, -E] [--fuzzy, -y] [--mkpath] [--modify-window=num, -@ num]
      \t[--usermap=old:new] [--groupmap=old:new] [--chown=user:group] [--super]
      \t[--info=flags] [-F] [-FF]
      \t[--backup, -b]
      \t[--backup-dir=dir]
      \t[--block-size=size, -B size]
      \t[--bwlimit=limit]
      \t[--chmod=spec]
      \t[--checksum, -c] [--checksum-choice=method, --cc method] [--checksum-seed=num]
      \t[--remote-option=opt, -M opt]
      \t[--compress, -z] [--compress-choice=method] [--compress-level=num]
      \t[--skip-compress=list]
      \t[--compare-dest=dir] [--copy-dest=dir] [--link-dest=dir]
      \t[--contimeout=seconds] [--timeout=seconds]
      \t[--stop-after=mins, --time-limit=mins] [--stop-at=y-m-dTh:m]
      \t[--blocking-io] [--outbuf=N|L|B] [--compress-threads=num]
      \t[--stderr=errors]
      \t[--copy-dirlinks, -k]
      \t[--copy-links, -L]
      \t[--copy-unsafe-links]
      \t[--cvs-exclude, -C]
      \t[--delete] [--del] [--delete-before] [--delete-during]
      \t[--delete-delay] [--delete-after] [--delete-excluded]
      \t[--devices] [--specials] [-D]
      \t[--dirs, -d] [--prune-empty-dirs, -m] [--list-only]
      \t[--dry-run, -n]
      \t[--exclude=pattern] [--exclude-from=file]
      \t[--fsync] [--preallocate] [--open-noatime]
      \t[--filter=rule, -f rule] [--include=pattern] [--include-from=file]
      \t[--files-from=[host:]file]
      \t[--force]
      \t[--from0, -0]
      \t[--group, -g]
      \t[--hard-links, -H]
      \t[--ignore-errors] [--ignore-existing] [--ignore-non-existing]
      \t[--ignore-missing-args] [--delete-missing-args]
      \t[--ignore-times, -I]
      \t[--ipv4, -4] [--ipv6, -6]
      \t[--itemize-changes, -i]
      \t[--keep-dirlinks, -K]
      \t[--links, -l]
      \t[--log-file=file] [--log-file-format=format]
      \t[--out-format=format]
      \t[--max-alloc=size] [--max-delete=count] [--max-size=size] [--min-size=size]
      \t[--no-implied-dirs] [--numeric-ids]
      \t[--one-file-system, -x]
      \t[--omit-dir-times, -O] [--omit-link-times, -J]
      \t[--owner, -o] [--perms, -p]
      \t[--partial] [--partial-dir=dir] [--inplace]
      \t[--progress]
      \t[--protocol=version]
      \t[--quiet, -q] [--verbose, -v]
      \t[--relative, -R]
      \t[--recursive, -r] [--inc-recursive]
      \t[--rsh=program, -e program]
      \t[--rsync-path=program]
      \t[--safe-links] [--secluded-args, -s] [--size-only] [--sparse, -S]
      \t[--stats] [--progress, -P]
      \t[--suffix=suffix] [--temp-dir=dir, -T dir]
      \t[--times, -t] [--update, -u] [--whole-file, -W]
      \t[--help] [--human-readable, -h] [--version, -V]
      \t[--no-times] [--no-perms] [--no-links] [--no-group] [--no-owner]
      \t[--no-devices] [--no-specials] [--no-recursive] [--no-relative]
      \t[--no-dirs] [--no-prune-empty-dirs] [--no-force] [--no-open-noatime]
      \t[--no-whole-file] [--no-partial] [--no-inc-recursive] [--no-secluded-args]

      Compression is `zstd`, `lz4` (when liblz4 is installed), `zlibx` or the
      legacy `zlib`. rsync daemon mode is not implemented.
      `--protocol` takes one of #{Core::Session::SUPPORTED_MIN}..#{Core::Session::SUPPORTED_MAX}
      and the two ends settle on the lower of their announcements; without it
      this side announces #{Command::DEFAULT_PROTOCOL}, as stock rsync does.

      `--iconv` is refused by name rather than read: this port declines name
      conversion deliberately and never sends the peer's charset, so nothing
      crosses the wire that a stock peer would have to convert.

      `-X` and `-A` carry extended attributes and access control lists, and a
      doubled `-X` is rsync's copy-all mode. Both need protocol 30 or higher,
      and a named lower `--protocol` is refused.

      `-M`/`--remote-option` adds its word to the peer's command line, in the
      order given, and each word reaches the peer as one word whatever it holds.

      `--checksum-choice` takes one of #{Command::CHECKSUM_CHOICES.join(", ")},
      rsync's own menu, and puts it on the peer's command line: both ends then
      skip the protocol-30 name lists and use that digest.

      `--secluded-args`/`-s` stops the remote command line right after the
      switches and sends the rest of it — the value options, the full stop and
      the paths — over the connection instead, so a name with a space or a
      shell character arrives as it is. `--inc-recursive` asks for the file
      list to arrive in chunks during the transfer, which is the default; it
      needs `--protocol` 30 or higher, and a named lower one is refused. Its
      `--no-` form asks for the single list every other run carries.
      TEXT

    # What `--debug=HELP` prints: a placeholder for stock's table of words, which
    # would promise output this port does not write.
    DEBUG_TEXT = <<-TEXT
      openrsync-crystal-cli has no --debug output yet.

      Accepted, and silent:
      NONE       Silence all --debug options (same as ALL0)
      WORD0      Silence one of rsync's --debug words, such as FLIST0
      HELP       Output this help message

      Any other rsync --debug word asks for output and is refused.
      TEXT

    def text : String
      TEXT
    end
  end
end

module OpenRsyncCrystal
  # The command line, parsed into everything a transfer needs and nothing
  # about how it runs.
  #
  # The switches are openrsync's (`main.c`'s `rsync_shopts`/`lopts` and the
  # switch bodies of `rsync_getopt()`), mapped onto the core's `Options`, its
  # `Rules` and the ssh shard's `Options`. Parsing never touches the network or
  # a peer, so a bad command line is refused before anything is spawned; only a
  # `--files-from` list is read late, at transfer time, which is how rsync
  # treats it too.
  #
  # `-h` on its own prints the usage, as openrsync does; among other words it is
  # rsync's `--human-readable`, which changes how `--stats`, `--progress` and the
  # summary write a number and nothing the peer is told.
  # `--help` is the usage spelled out.
  class Command
    # The keys that take a value, attached (`-B1024`, `--exclude=*.tmp`) or in
    # the next word (`-B 1024`, `--exclude *.tmp`).
    VALUE_KEYS = {
      :rsh, :filter, :exclude, :include, :exclude_from, :include_from,
      :files_from, :block_size, :temp_dir, :max_delete, :max_size, :min_size,
      :bwlimit, :rsync_path, :backup_dir, :suffix, :contimeout, :compare_dest,
      :copy_dest, :link_dest, :protocol, :compress_choice, :compress_level,
      :skip_compress, :max_alloc, :out_format, :log_file, :log_file_format,
      :partial_dir, :checksum_choice, :checksum_seed, :stop_after, :stop_at,
      :outbuf, :compress_threads, :stderr,
      :modify_window, :info, :debug,
      :usermap, :groupmap, :chown, :chmod, :remote_option,
      :timeout, :write_batch, :only_write_batch, :read_batch,
    }

    # The keys that are exactly one switch in the options record, so their name
    # is the record's field name and `finish` reads them straight across. A
    # `--no-...` form writes the same key with false.
    FLAG_KEYS = {
      :recursive, :preserve_links, :preserve_perms, :preserve_times,
      :preserve_gids, :preserve_uids, :devices, :specials, :noimpdirs,
      :relative, :whole_file, :sparse, :checksum, :hard_links, :update,
      :ignore_times, :size_only, :safe_links, :copy_links, :copy_dirlinks,
      :copy_unsafe_links, :keep_dirlinks, :ignore_existing,
      :ignore_non_existing, :ignore_errors, :force_delete, :del_excl,
      :partial, :backup, :bit8, :from0, :omit_dir_times, :omit_link_times,
      :acls, :fake_super, :dirs, :prune_empty, :list_only, :munge_links,
      :fsync, :preallocate, :open_noatime,
      :ignore_missing_args, :delete_missing_args, :inplace,
      :executability, :delay_updates, :mkpath, :super_user,
    }

    # rsync switches this port declines on purpose, with the reason. Each is a
    # real rsync option, so "unknown option" would be the wrong answer: the
    # port has decided not to have it, and a caller is owed that decision
    # rather than a spelling complaint.
    DAEMON_ONLY = "it is for an rsync daemon connection, and this port reaches a " \
                  "host over ssh only"

    DECLINED = {
      "iconv" => "this port declines it deliberately and the peer's own charset " \
                 "is never sent; convert the names on either end instead",
      # Measured: rsync 3.5.0 removed the switch — `rsync --use-qsort` answers
      # "unknown option" and exits 1 — and the list's order is the protocol's
      # rather than the sort implementation's in any case, so there is nothing
      # to ask for.
      # Measured: stock 3.5.0 built without creation times answers `--crtimes`
      # and `-N` with "This rsync does not support --crtimes (-N)" and exits 1.
      "crtimes"      => "this port neither reads nor writes creation times",
      "copy-devices" => "it copies a device's contents into a regular file, which " \
                        "this port does not do",
      "write-devices" => "it writes a transfer into a device file, which this port " \
                         "does not do",
      # Daemon options: stock takes them for a plain transfer and ignores them,
      # and `--password-file` is refused by stock outside a daemon (measured). This
      # port makes no daemon connection, so each one would do nothing it asks.
      "address"       => DAEMON_ONLY,
      "port"          => DAEMON_ONLY,
      "sockopts"      => DAEMON_ONLY,
      "early-input"   => DAEMON_ONLY,
      "no-motd"       => DAEMON_ONLY,
      "password-file" => DAEMON_ONLY,
      "trust-sender"  => "trusting the sender's list would skip the name checks " \
                        "this port keeps on every list, so the switch is refused " \
                        "rather than taken",
      "insecure-links" => "it switches off checks on links, which this port keeps",
      "old-args"       => "it leaves a remote path unquoted for the far shell to split, " \
                    "and this port always quotes one",
      "confine-root" => "it confines the transfer to a path this port does not " \
                        "confine, so it is refused rather than ignored",
      "use-qsort" => "stock rsync 3.5.0 has no such option (measured: it answers " \
                     "\"unknown option\" and exits 1), and this port always sorts a " \
                     "list the way the protocol compares it",
    }

    # The short switches, from openrsync's `rsync_shopts`.
    SHORT = {
      '0' => :from0,
      '4' => :ipv4,
      '6' => :ipv6,
      '8' => :bit8,
      'a' => :archive,
      'b' => :backup,
      'B' => :block_size,
      'c' => :checksum,
      'C' => :cvs,
      'A' => :acls,
      'd' => :dirs,
      'D' => :devices_specials,
      'e' => :rsh,
      'E' => :executability,
      'f' => :filter,
      'F' => :filter_merge,
      'g' => :preserve_gids,
      'h' => :human_readable,
      'H' => :hard_links,
      'i' => :itemize,
      'I' => :ignore_times,
      'J' => :omit_link_times,
      'k' => :copy_dirlinks,
      'K' => :keep_dirlinks,
      'l' => :preserve_links,
      'L' => :copy_links,
      'm' => :prune_empty,
      'n' => :dry_run,
      'O' => :omit_dir_times,
      'o' => :preserve_uids,
      'p' => :preserve_perms,
      'P' => :partial_progress,
      'q' => :quiet,
      'r' => :recursive,
      'R' => :relative,
      's' => :secluded_args,
      'S' => :sparse,
      't' => :preserve_times,
      'T' => :temp_dir,
      'U' => :atimes,
      'u' => :update,
      'v' => :verbose,
      'V' => :version,
      'W' => :whole_file,
      'x' => :one_file_system,
      'X' => :xattrs,
      'y' => :fuzzy,
      'z' => :compress,
      '@' => :modify_window,
      'M' => :remote_option,
    }

    # The long switches and, for each, the key and whether it turns a flag on
    # or off. Every `--no-...` openrsync accepts is here rather than derived,
    # because `--no-implied-dirs` is not the negation of anything: it asks for
    # the opposite of the default.
    LONG = {
      "8-bit-output"        => {:bit8, true},
      "acls"                => {:acls, true},
      "archive"             => {:archive, true},
      "backup"              => {:backup, true},
      "backup-dir"          => {:backup_dir, true},
      "block-size"          => {:block_size, true},
      "bwlimit"             => {:bwlimit, true},
      "cc"                  => {:checksum_choice, true},
      "checksum"            => {:checksum, true},
      "checksum-choice"     => {:checksum_choice, true},
      "checksum-seed"       => {:checksum_seed, true},
      "remote-option"       => {:remote_option, true},
      "compare-dest"        => {:compare_dest, true},
      "compress"            => {:compress, true},
      "compress-choice"     => {:compress_choice, true},
      "compress-level"      => {:compress_level, true},
      "contimeout"          => {:contimeout, true},
      "i-d"                 => {:noimpdirs, false},
      "i-r"                 => {:inc_recursive, true},
      "copy-dest"           => {:copy_dest, true},
      "copy-dirlinks"       => {:copy_dirlinks, true},
      "copy-links"          => {:copy_links, true},
      "copy-unsafe-links"   => {:copy_unsafe_links, true},
      "cvs-exclude"         => {:cvs, true},
      "del"                 => {:delete_unspecified, true},
      "delete"              => {:delete_unspecified, true},
      "delete-after"        => {:delete_after, true},
      "delete-before"       => {:delete_before, true},
      "delete-delay"        => {:delete_delay, true},
      "delete-during"       => {:delete_during, true},
      "delete-excluded"     => {:del_excl, true},
      "devices"             => {:devices, true},
      "debug"               => {:debug, true},
      "dirs"                => {:dirs, true},
      "dry-run"             => {:dry_run, true},
      "exclude"             => {:exclude, true},
      "exclude-from"        => {:exclude_from, true},
      "existing"            => {:ignore_non_existing, true},
      "fake-super"          => {:fake_super, true},
      "munge-links"         => {:munge_links, true},
      "files-from"          => {:files_from, true},
      "filter"              => {:filter, true},
      "force"               => {:force_delete, true},
      "from0"               => {:from0, true},
      "fsync"               => {:fsync, true},
      "group"               => {:preserve_gids, true},
      "hard-links"          => {:hard_links, true},
      "human-readable"      => {:human_readable, true},
      "help"                => {:help, true},
      "implied-dirs"        => {:noimpdirs, false},
      "delete-missing-args" => {:delete_missing_args, true},
      "ignore-errors"       => {:ignore_errors, true},
      "ignore-existing"     => {:ignore_existing, true},
      "ignore-missing-args" => {:ignore_missing_args, true},
      "ignore-non-existing" => {:ignore_non_existing, true},
      "ignore-times"        => {:ignore_times, true},
      "include"             => {:include, true},
      "include-from"        => {:include_from, true},
      "itemize-changes"     => {:itemize, true},
      "ipv4"                => {:ipv4, true},
      "inplace"             => {:inplace, true},
      "inc-recursive"       => {:inc_recursive, true},
      "ipv6"                => {:ipv6, true},
      "keep-dirlinks"       => {:keep_dirlinks, true},
      "link-dest"           => {:link_dest, true},
      "links"               => {:preserve_links, true},
      "log-file"            => {:log_file, true},
      "log-file-format"     => {:log_file_format, true},
      "log-format"          => {:out_format, true},
      "list-only"           => {:list_only, true},
      "max-alloc"           => {:max_alloc, true},
      "max-delete"          => {:max_delete, true},
      "max-size"            => {:max_size, true},
      "min-size"            => {:min_size, true},
      "old-d"               => {:dirs, true},
      "old-dirs"            => {:dirs, true},
      "omit-dir-times"      => {:omit_dir_times, true},
      "omit-link-times"     => {:omit_link_times, true},
      "no-A"                => {:acls, false},
      "no-D"                => {:devices_specials, false},
      "no-H"                => {:hard_links, false},
      "no-N"                => {:absent_off, false},
      "no-S"                => {:sparse, false},
      "no-U"                => {:atimes, false},
      "no-atimes"           => {:atimes, false},
      "no-X"                => {:xattrs, false},
      "no-backup"           => {:backup, false},
      "no-bwlimit"          => {:bwlimit, false},
      "no-c"                => {:checksum, false},
      "no-checksum"         => {:checksum, false},
      "no-compress"         => {:compress, false},
      "no-contimeout"       => {:contimeout, false},
      "no-d"                => {:dirs, false},
      "no-from0"            => {:from0, false},
      "no-g"                => {:preserve_gids, false},
      "no-hard-links"       => {:hard_links, false},
      "no-i"                => {:itemize, false},
      "no-i-d"              => {:noimpdirs, true},
      "no-i-r"              => {:inc_recursive, false},
      "no-iconv"            => {:absent_off, false},
      "no-inplace"          => {:inplace, false},
      "no-itemize-changes"  => {:itemize, false},
      "no-l"                => {:preserve_links, false},
      "no-m"                => {:prune_empty, false},
      "no-msgs2stderr"      => {:absent_off, false},
      "no-old-args"         => {:absent_off, false},
      "no-numeric-ids"      => {:numeric_ids, false},
      "no-o"                => {:preserve_uids, false},
      "no-one-file-system"  => {:one_file_system, false},
      "no-p"                => {:preserve_perms, false},
      "no-progress"         => {:progress, false},
      "no-s"                => {:secluded_args, false},
      "blocking-io"         => {:absent_off, true},
      "outbuf"              => {:outbuf, true},
      "compress-threads"    => {:compress_threads, true},
      "stderr"              => {:stderr, true},
      "no-sparse"           => {:sparse, false},
      "no-super"            => {:super_user, false},
      "no-t"                => {:preserve_times, false},
      "no-timeout"          => {:timeout, false},
      "no-v"                => {:verbose, false},
      "no-verbose"          => {:verbose, false},
      "no-write-devices"    => {:absent_off, false},
      "no-x"                => {:one_file_system, false},
      "no-z"                => {:compress, false},
      "append"              => {:append, true},
      "append-verify"       => {:append_verify, true},
      "atimes"              => {:atimes, true},
      "chmod"               => {:chmod, true},
      "chown"               => {:chown, true},
      "delay-updates"       => {:delay_updates, true},
      "executability"       => {:executability, true},
      "fuzzy"               => {:fuzzy, true},
      "groupmap"            => {:groupmap, true},
      "info"                => {:info, true},
      "mkpath"              => {:mkpath, true},
      "modify-window"       => {:modify_window, true},
      "no-append"           => {:append, false},
      "no-delay-updates"    => {:delay_updates, false},
      "no-fuzzy"            => {:fuzzy, false},
      "no-mkpath"           => {:mkpath, false},
      "no-y"                => {:fuzzy, false},
      "super"               => {:super_user, true},
      "usermap"             => {:usermap, true},
      "no-J"                => {:omit_link_times, false},
      "no-O"                => {:omit_dir_times, false},
      "no-acls"             => {:acls, false},
      "no-R"                => {:relative, false},
      "no-W"                => {:whole_file, false},
      "no-devices"          => {:devices, false},
      "no-dirs"             => {:dirs, false},
      "no-force"            => {:force_delete, false},
      "no-group"            => {:preserve_gids, false},
      "no-h"                => {:human_readable, false},
      "no-human-readable"   => {:human_readable, false},
      "no-implied-dirs"     => {:noimpdirs, true},
      "no-links"            => {:preserve_links, false},
      "no-omit-dir-times"   => {:omit_dir_times, false},
      "no-omit-link-times"  => {:omit_link_times, false},
      "no-open-noatime"     => {:open_noatime, false},
      "no-owner"            => {:preserve_uids, false},
      "no-partial"          => {:partial, false},
      "no-inc-recursive"    => {:inc_recursive, false},
      "no-prune-empty-dirs" => {:prune_empty, false},
      "no-secluded-args"    => {:secluded_args, false},
      "no-perms"            => {:preserve_perms, false},
      "no-r"                => {:recursive, false},
      "no-recursive"        => {:recursive, false},
      "no-relative"         => {:relative, false},
      "no-specials"         => {:specials, false},
      "no-times"            => {:preserve_times, false},
      "no-whole-file"       => {:whole_file, false},
      "no-xattrs"           => {:xattrs, false},
      "numeric-ids"         => {:numeric_ids, true},
      "one-file-system"     => {:one_file_system, true},
      "open-noatime"        => {:open_noatime, true},
      "out-format"          => {:out_format, true},
      "owner"               => {:preserve_uids, true},
      "partial"             => {:partial, true},
      "partial-dir"         => {:partial_dir, true},
      "perms"               => {:preserve_perms, true},
      "preallocate"         => {:preallocate, true},
      "progress"            => {:progress, true},
      "protect-args"        => {:secluded_args, true},
      "prune-empty-dirs"    => {:prune_empty, true},
      "protocol"            => {:protocol, true},
      "quiet"               => {:quiet, true},
      "recursive"           => {:recursive, true},
      "relative"            => {:relative, true},
      "remove-source-files" => {:remove_source_files, true},
      "remove-sent-files"   => {:remove_sent_files, true},
      "write-batch"         => {:write_batch, true},
      "only-write-batch"    => {:only_write_batch, true},
      "read-batch"          => {:read_batch, true},
      "rsh"                 => {:rsh, true},
      "rsync-path"          => {:rsync_path, true},
      "safe-links"          => {:safe_links, true},
      "secluded-args"       => {:secluded_args, true},
      "size-only"           => {:size_only, true},
      "skip-compress"       => {:skip_compress, true},
      "sparse"              => {:sparse, true},
      "specials"            => {:specials, true},
      "stats"               => {:stats, true},
      "suffix"              => {:suffix, true},
      "temp-dir"            => {:temp_dir, true},
      "time-limit"          => {:stop_after, true},
      "stop-after"          => {:stop_after, true},
      "stop-at"             => {:stop_at, true},
      "timeout"             => {:timeout, true},
      "times"               => {:preserve_times, true},
      "update"              => {:update, true},
      "verbose"             => {:verbose, true},
      "version"             => {:version, true},
      "whole-file"          => {:whole_file, true},
      "xattrs"              => {:xattrs, true},
      "zc"                  => {:compress_choice, true},
      "zl"                  => {:compress_level, true},
    }

    # The switches that are more than one flag: `-a` and `-D` each set several,
    # `-x` counts, the delete family picks a mode, and the value keys store what
    # they were given. Each body reads like openrsync's `case` arm.
    SETTERS = {
      archive: ->(command : Command, on : Bool, _value : String?) {
        %i[recursive preserve_links preserve_perms preserve_times preserve_gids
          preserve_uids devices specials].each { |key| command.flags[key] = on }
        nil
      },
      devices_specials: ->(command : Command, on : Bool, _value : String?) {
        command.flags[:devices] = on
        command.flags[:specials] = on
        nil
      },
      # `--no-x` takes the count back to zero, as stock does (`-xx --no-x` carries
      # no `x`), rather than taking one level off.
      one_file_system: ->(command : Command, on : Bool, _value : String?) {
        command.filesystem_count = on ? command.filesystem_count + 1 : 0
        nil
      },
      delete_unspecified: ->(command : Command, _on : Bool, _value : String?) {
        command.delete_mode = Core::DeleteMode::Unspecified
        nil
      },
      delete_before: ->(command : Command, _on : Bool, _value : String?) {
        command.delete_mode = Core::DeleteMode::Before
        nil
      },
      delete_during: ->(command : Command, _on : Bool, _value : String?) {
        command.delete_mode = Core::DeleteMode::During
        nil
      },
      delete_delay: ->(command : Command, _on : Bool, _value : String?) {
        command.delete_mode = Core::DeleteMode::Delay
        nil
      },
      delete_after: ->(command : Command, _on : Bool, _value : String?) {
        command.delete_mode = Core::DeleteMode::After
        nil
      },
      dry_run: ->(command : Command, on : Bool, _value : String?) {
        command.dry_run = on ? Core::DryRun::Full : Core::DryRun::Disabled
        nil
      },
      numeric_ids: ->(command : Command, on : Bool, _value : String?) {
        command.numeric_ids = on ? Core::NumericIds::Full : Core::NumericIds::Off
        nil
      },
      ipv4: ->(command : Command, on : Bool, _value : String?) {
        command.ipf = on ? 4 : 0
        nil
      },
      ipv6: ->(command : Command, on : Bool, _value : String?) {
        command.ipf = on ? 6 : 0
        nil
      },
      # `-h` counts from the default level, commas: one more is units of 1000,
      # two are units of 1024, and `--no-h` drops the commas (measured).
      human_readable: ->(command : Command, on : Bool, _value : String?) {
        level = on ? command.human_level.value + 1 : 0
        command.human_level = Core::HumanLevel.from_value(Math.min(level, 3))
        nil
      },
      itemize: ->(command : Command, on : Bool, _value : String?) {
        # A second `-i` is `-ii`: the unchanged names are itemized as well.
        command.itemize_all = command.itemize?
        command.itemize = on
        nil
      },
      stats: ->(command : Command, on : Bool, _value : String?) {
        command.stats = on
        nil
      },
      progress: ->(command : Command, on : Bool, _value : String?) {
        command.progress = on
        nil
      },
      # `--partial-dir=.` is rsync's own spelling of "beside the destination",
      # which is what a bare `--partial` already means: rsync writes the plain
      # flag onto its peer's command line for it (measured), so the directory is
      # folded away here rather than sent as a name that resolves to the
      # destination's own directory.
      partial_dir: ->(command : Command, _on : Bool, value : String?) {
        directory = Command.directory("--partial-dir", value)
        command.partial_dir = directory
        command.flags[:partial] = true if directory.nil?
        nil
      },
      partial_progress: ->(command : Command, on : Bool, _value : String?) {
        command.flags[:partial] = on
        command.progress = on
        nil
      },
      quiet: ->(command : Command, _on : Bool, _value : String?) {
        command.verbose = -1
        nil
      },
      # `--no-verbose` takes the count back to zero (`-vvv --no-v` sends no `-v`),
      # and a quiet run stays quiet.
      verbose: ->(command : Command, on : Bool, _value : String?) {
        command.verbose = on ? command.verbose + 1 : 0 unless command.verbose.negative?
        nil
      },
      help: ->(command : Command, _on : Bool, _value : String?) {
        command.help = true
        nil
      },
      version: ->(command : Command, _on : Bool, _value : String?) {
        command.version = true
        nil
      },
      cvs: ->(command : Command, on : Bool, _value : String?) {
        command.flags[:cvs_exclude] = on
        nil
      },
      # `-X` is counted, not flagged: rsync's second `-X` is the copy-all mode,
      # which carries rsync's own attribute names as data as well. A `--no-X`
      # spelling resets the count instead of decrementing it, because rsync's
      # `--no-xattrs` means "not at all".
      xattrs: ->(command : Command, on : Bool, _value : String?) {
        command.xattrs_count = on ? command.xattrs_count + 1 : 0
        nil
      },
      # `--no-z` also drops a method named before it, as stock does (measured:
      # `--compress-choice=zlib --no-z` sends no compression at all).
      compress: ->(command : Command, on : Bool, _value : String?) {
        command.flags[:compress] = on
        command.compress_choice = nil unless on
        nil
      },
      compress_choice: ->(command : Command, _on : Bool, value : String?) {
        command.compress_choice = Command.compression(value)
        nil
      },
      compress_level: ->(command : Command, _on : Bool, value : String?) {
        command.compress_level = Command.level("--compress-level", value)
        nil
      },
      skip_compress: ->(command : Command, _on : Bool, value : String?) {
        command.skip_compress = value
        nil
      },
      # The two formats are read here rather than deeper in, because a format
      # this port cannot fill is the caller's command line: stock rsync 3.5.0
      # takes an unknown escape quietly and drops it, which would silently print
      # less than was asked for, so this side refuses the word by name instead.
      out_format: ->(command : Command, _on : Bool, value : String?) {
        command.out_format = Command.format("--out-format", value)
        nil
      },
      log_file_format: ->(command : Command, _on : Bool, value : String?) {
        command.log_format = Command.format("--log-file-format", value)
        nil
      },
      # The log file's name is a path this side opens, so an empty one names no
      # file at all. The name a *peer* sends is checked where it is opened.
      log_file: ->(command : Command, _on : Bool, value : String?) {
        command.log_file = Command.log_name(value)
        nil
      },
      rsh: ->(command : Command, _on : Bool, value : String?) { command.rsh(value); nil },
      # `--secluded-args` is one of the few switches whose whole effect is on the
      # connection, so all three spellings (`-s`, `--secluded-args`,
      # `--protect-args`) land on one flag and `--no-secluded-args` clears it. The
      # flag is handed to the ssh shard's transport, which writes the word list
      # the command line gave up (`Command.protected_arguments`,
      # `Handshake.client(arguments:)`); a run that asked for it without the
      # transport half would leave its peer waiting for arguments that never
      # arrive, which is why the two are passed together (`Transfer`).
      secluded_args: ->(command : Command, on : Bool, _value : String?) {
        command.protect_args = on
        nil
      },
      # `--inc-recursive` is a request, not a decision: what a run really asks
      # for is the core's own answer to whether its options can carry a chunked
      # list (`ServerArgs.asks_for_inc_recurse?`), taken once in `finish` and
      # handed to the transport so the letter and the session agree.
      inc_recursive: ->(command : Command, on : Bool, _value : String?) {
        command.inc_recurse_requested = on
        command.inc_recurse_named = true
        nil
      },
      # `--checksum-choice` names one digest for both ends, which is why it
      # travels on the peer's command line and neither side sends a name list.
      checksum_choice: ->(command : Command, _on : Bool, value : String?) {
        command.checksum_choice = Command.checksum(value)
        nil
      },
      # `-M`/`--remote-option=OPT` adds OPT to the command line the peer is
      # started with, in the order given (`-M` is stock's own spelling).
      remote_option: ->(command : Command, _on : Bool, value : String?) {
        command.remote_options << value.to_s
        nil
      },
      # `--checksum-seed=N` is the seed both ends mix into their checksums. It
      # travels to the peer's command line, which then sends it back as its own.
      checksum_seed: ->(command : Command, _on : Bool, value : String?) {
        command.checksum_seed = Command.checksum_seed(value)
        nil
      },
      filter: ->(command : Command, _on : Bool, value : String?) {
        command.rules.add(value.to_s, Core::RuleType::None, delimiter: command.rule_delimiter)
        nil
      },
      exclude: ->(command : Command, _on : Bool, value : String?) {
        command.rules.add(value.to_s, Core::RuleType::Exclude, delimiter: command.rule_delimiter)
        nil
      },
      include: ->(command : Command, _on : Bool, value : String?) {
        command.rules.add(value.to_s, Core::RuleType::Include, delimiter: command.rule_delimiter)
        nil
      },
      exclude_from: ->(command : Command, _on : Bool, value : String?) {
        command.rules.add_file(value.to_s, Core::RuleType::Exclude,
          delimiter: command.rule_delimiter)
        nil
      },
      include_from: ->(command : Command, _on : Bool, value : String?) {
        command.rules.add_file(value.to_s, Core::RuleType::Include,
          delimiter: command.rule_delimiter)
        nil
      },
      # `--files-from=[HOST:]FILE` is three shapes in one option: a file this
      # side opens, `-` for standard input, and a file the far end opens. Which
      # one it is is argv's business, and the core's `FilesFrom` reads the
      # grammar — a daemon URL, a daemon module, a remote `-` and a control byte
      # are all refused there, and all of them are the caller's command line.
      files_from: ->(command : Command, _on : Bool, value : String?) {
        command.files_from = Command.name_list(value)
        nil
      },
      block_size: ->(command : Command, _on : Bool, value : String?) {
        command.block_size = Command.block_size_arg(value)
        nil
      },
      # `--bwlimit` is KiB per second unless a suffix says otherwise, and rsync
      # refuses a rate under 512 bytes a second (`0` is no limit).
      # `--no-bwlimit` is the unset state, which is no limit.
      bwlimit: ->(command : Command, on : Bool, value : String?) {
        command.bwlimit = on ? Command.size("bwlimit", value, 'K', BWLIMIT_MIN) : 0_i64
        nil
      },
      max_size: ->(command : Command, _on : Bool, value : String?) {
        command.max_size = Command.size("max-size", value)
        nil
      },
      min_size: ->(command : Command, _on : Bool, value : String?) {
        command.min_size = Command.size("min-size", value)
        nil
      },
      # `--max-alloc` is rsync's ceiling on one allocation made from a length a
      # peer named. The spelling the caller used is kept beside the resolved
      # number, because rsync forwards the spelling to the peer and only when
      # the two ends would otherwise disagree; the core's `SizeArg` is what
      # reads it, so the grammar and the refusals are the same on both sides.
      max_alloc: ->(command : Command, _on : Bool, value : String?) {
        command.max_alloc_arg = value
        command.max_alloc = Command.allocation(value)
        nil
      },
      max_delete: ->(command : Command, _on : Bool, value : String?) {
        command.max_delete = Command.max_delete(value)
        nil
      },
      temp_dir: ->(command : Command, _on : Bool, value : String?) {
        command.temp_dir = value
        nil
      },
      rsync_path: ->(command : Command, _on : Bool, value : String?) {
        command.remote_program = value
        nil
      },
      # `--backup-dir` is the *receiving* side's, and a value that resolves to
      # the destination's own directory is rsync's in-place scheme rather than a
      # directory at all: it moves the name beside itself instead of into a tree.
      # `finish` is where the two spellings are settled, because the suffix that
      # scheme defaults to is what decides whether the pair can mean anything.
      backup_dir: ->(command : Command, _on : Bool, value : String?) {
        directory = Command.directory("--backup-dir", value)
        command.backup_dir = directory
        command.backup_dir_in_place = directory.nil?
        nil
      },
      suffix: ->(command : Command, _on : Bool, value : String?) {
        command.backup_suffix = value
        nil
      },
      contimeout: ->(command : Command, on : Bool, value : String?) {
        command.connect_timeout = on ? Command.count("--contimeout", value).to_i32 : nil
        nil
      },
      # `--stop-after=MINS` and `--time-limit=MINS` are the same deadline, which
      # the transfer keeps (see `Command#deadline`).
      stop_after: ->(command : Command, _on : Bool, value : String?) {
        command.stop_after = Command.minutes(value)
        nil
      },
      # `--stop-at=y-m-dTh:m` is an absolute deadline in local time.
      stop_at: ->(command : Command, _on : Bool, value : String?) {
        command.stop_at = Command.stop_at(value)
        nil
      },
      # Switches that change nothing this port writes, which stock accepts: a
      # negation (off is what this port does already), and `--blocking-io`,
      # which only says how the remote shell's I/O is blocked.
      absent_off: ->(_command : Command, _on : Bool, _value : String?) { nil },
      # `--outbuf` says how stdout is buffered. The lines this port prints are the
      # same whichever way it is buffered, so only the stock modes are taken.
      outbuf: ->(_command : Command, _on : Bool, value : String?) {
        unless %w[N L B].includes?(value.to_s)
          raise UsageError.new("--outbuf=#{value} is refused: use N, L or B")
        end
        nil
      },
      # The three batch switches name a file this side writes or reads. The name
      # is checked the way the core checks it, and refused by name when it is not
      # one this port holds.
      write_batch: ->(command : Command, _on : Bool, value : String?) {
        command.write_batch = Command.batch_name("--write-batch", value)
        nil
      },
      only_write_batch: ->(command : Command, _on : Bool, value : String?) {
        command.only_write_batch = Command.batch_name("--only-write-batch", value)
        nil
      },
      read_batch: ->(command : Command, _on : Bool, value : String?) {
        command.read_batch = Command.batch_name("--read-batch", value)
        nil
      },
      # `--timeout` is the I/O deadline on the peer's reads of this side, and 0
      # (`--no-timeout`) is none.
      timeout: ->(command : Command, on : Bool, value : String?) {
        seconds = on ? Command.count("--timeout", value) : 0_i64
        raise UsageError.new("--timeout=#{value} is too large") if seconds > Int32::MAX
        command.timeout = seconds.to_i32
        nil
      },
      # `--compress-threads` sets how many threads compress one stream. The data
      # a peer decodes is the same on one thread, so the count is only checked.
      compress_threads: ->(_command : Command, _on : Bool, value : String?) {
        Command.count("--compress-threads", value)
        nil
      },
      # `--stderr` says which messages reach stderr. This port sends its errors
      # there and nothing else, which is the `errors` mode; the other two would
      # send more than it does, so they are refused by name.
      stderr: ->(_command : Command, _on : Bool, value : String?) {
        unless value.to_s == "errors"
          raise UsageError.new("--stderr=#{value} is refused: this port sends only " \
                               "its errors to stderr, which is --stderr=errors")
        end
        nil
      },
      protocol: ->(command : Command, _on : Bool, value : String?) {
        command.protocol = Command.protocol_version(value)
        nil
      },
      compare_dest: ->(command : Command, _on : Bool, value : String?) {
        command.basedir(value, Core::BaseMode::Compare, "--compare-dest")
        nil
      },
      copy_dest: ->(command : Command, _on : Bool, value : String?) {
        command.basedir(value, Core::BaseMode::Copy, "--copy-dest")
        nil
      },
      link_dest: ->(command : Command, _on : Bool, value : String?) {
        command.basedir(value, Core::BaseMode::Link, "--link-dest")
        nil
      },
      # `-U` counts like `-X`: one carries access times, the second also opens
      # files without updating their access time, and `--no-U` clears the count
      # while leaving the explicit noatime flag alone, as stock's parser does.
      atimes: ->(command : Command, on : Bool, _value : String?) {
        command.note_atimes if on
        command.clear_atimes unless on
        nil
      },
      # `-y` counts as well: the second one adds the alternate basis directories,
      # and `--no-y` takes the count back to nothing.
      fuzzy: ->(command : Command, on : Bool, _value : String?) {
        command.fuzzy_count = on ? command.fuzzy_count + 1 : 0
        nil
      },
      # `-F` is `--filter='dir-merge /.rsync-filter'`, and the second `-F` adds
      # the exclude of that file's name after it (`add_filter_merge`).
      filter_merge: ->(command : Command, _on : Bool, _value : String?) {
        command.add_filter_merge
        nil
      },
      # `--append` and `--append-verify` are one mode with two strengths, and the
      # last word wins, as stock reads them (measured: `--append-verify --append`
      # sends one `--append`).
      append: ->(command : Command, on : Bool, _value : String?) {
        command.append_mode = on ? Core::AppendMode::Append : Core::AppendMode::Off
        nil
      },
      append_verify: ->(command : Command, _on : Bool, _value : String?) {
        command.append_mode = Core::AppendMode::Verify
        nil
      },
      modify_window: ->(command : Command, _on : Bool, value : String?) {
        command.modify_window = Command.level("--modify-window", value)
        nil
      },
      usermap: ->(command : Command, _on : Bool, value : String?) {
        command.id_map(:usermap, value)
        nil
      },
      groupmap: ->(command : Command, _on : Bool, value : String?) {
        command.id_map(:groupmap, value)
        nil
      },
      chown: ->(command : Command, _on : Bool, value : String?) {
        command.chown(value)
        nil
      },
      # `--chmod` may be given more than once, and the edits apply in the order
      # they were named (each one is read on its own, as stock reads it).
      chmod: ->(command : Command, _on : Bool, value : String?) {
        command.chmod_spec = Command.chmod(value, command.chmod_spec)
        nil
      },
      info: ->(command : Command, _on : Bool, value : String?) {
        command.read_info(value.to_s)
        nil
      },
      debug: ->(command : Command, _on : Bool, value : String?) {
        command.read_debug(value.to_s)
        nil
      },
      # Stock reads the two as one value, 1 for `--remove-source-files` and 2 for
      # `--remove-sent-files`, and the word named last wins (measured in both
      # orders). Neither has a `--no-` form, so `on` is always true here.
      remove_source_files: ->(command : Command, _on : Bool, _value : String?) {
        command.removal = 1
        nil
      },
      remove_sent_files: ->(command : Command, _on : Bool, _value : String?) {
        command.removal = 2
        nil
      },
    }

    # What the transfer will do, built once every word is read.
    getter options : Core::Options = Core::Options.new

    # The rules, in the order they were named: the order is the semantics.
    getter rules : Core::Rules = Core::Rules.new

    # How ssh is invoked, from `-e`: the program and the words after it.
    property ssh : SshOptions = SshOptions.new

    # `--files-from`, split into the end that opens the list and the path it
    # opens, or nil when no list was named. `-` is standard input, and a
    # `[HOST:]FILE` prefix names the far end.
    property files_from : Core::FilesFrom::Source? = nil

    # The path the list lives at, whichever end opens it, or nil.
    def files_from_path : String?
      @files_from.try(&.path)
    end

    # `-v` minus a `-q`, in openrsync's spelling: a level below zero asks the
    # peer for `-q`, and once `-q` was given a later `-v` cannot raise it back.
    property verbose : Int32 = 0

    # What this side prints when the transfer ends, and how.
    property? stats : Bool = false
    property? progress : Bool = false
    property? itemize : Bool = false

    # How `--stats`, `--progress` and the summary write a number.
    property human_level : Core::HumanLevel = Core::HumanLevel::Grouped
    property? itemize_all : Bool = false

    # `-h`/`--help` and `-V`/`--version`, which stop before any transfer.
    property? help : Bool = false
    property? version : Bool = false

    # `--debug=HELP`, which prints its text and reads no further word.
    property? debug_help : Bool = false

    # The operands, in the order given: sources and then the sink.
    getter operands : Array(String) = [] of String

    # The plain switches, by the options record's own field names.
    getter flags : Hash(Symbol, Bool) = Hash(Symbol, Bool).new(false)

    # The plain switches a caller named by hand, as opposed to the ones `-a`
    # turns on. `--files-from` changes what three of them mean unless the
    # caller named them (`settle_list_switches`).
    @named : Set(Symbol) = Set(Symbol).new

    # The values that are not plain switches, kept until `finish` builds the
    # record out of all of them.
    property delete_mode : Core::DeleteMode = Core::DeleteMode::None
    property dry_run : Core::DryRun = Core::DryRun::Disabled
    property numeric_ids : Core::NumericIds = Core::NumericIds::Off
    property ipf : Int32 = 0
    property filesystem_count : Int32 = 0
    property block_size : Int64 = 0_i64
    property bwlimit : Int64 = 0_i64
    property max_size : Int64 = -1_i64
    property min_size : Int64 = -1_i64
    property max_delete : Int64? = nil

    # `--max-alloc`'s resolved ceiling, in bytes, with 0 for rsync's "no limit",
    # and the spelling the caller used for it. The peer's command line carries
    # the spelling, so both ends read the same grammar.
    property max_alloc : Int64 = Core::Session::DEFAULT_MAX_ALLOC
    property max_alloc_arg : String? = nil
    property temp_dir : String? = nil
    property remote_program : String? = nil
    property backup_dir : String? = nil

    # Whether `--backup-dir` named the destination's own directory (`.` or an
    # empty word), which is rsync's in-place backup scheme rather than a
    # directory. `finish` settles it with the suffix it defaults to.
    property? backup_dir_in_place : Bool = false

    # `--inplace`: write a received file into the destination itself. It
    # contradicts `--partial-dir`, whose whole point is a copy built elsewhere;
    # the core refuses the pair and so does the parser, before anything runs.
    property? inplace : Bool = false

    # `--partial-dir`: where a receiving side keeps the part of a file an
    # interrupted transfer got through. Naming one implies `--partial`; a
    # directory that is the destination's own is folded into the plain flag.
    property partial_dir : String? = nil
    property backup_suffix : String? = nil
    property connect_timeout : Int32? = nil

    # `--timeout=N` in seconds, or 0 for none: the I/O deadline this side applies
    # to the peer's stream, and the one the peer is told on its command line.
    property timeout : Int32 = 0

    # `--write-batch=FILE` and `--only-write-batch=FILE` record the transfer into
    # FILE; `--read-batch=FILE` replays such a file into the destination.
    property write_batch : String? = nil
    property only_write_batch : String? = nil
    property read_batch : String? = nil

    # The protocol this side announces when no `--protocol` is named: the one
    # stock rsync 3.5.0 announces, so a default run puts the same command line
    # and capability string on the wire as stock does. The core's own default
    # (`Session::DEFAULT_PROTOCOL`) is the core's choice for its callers and is
    # not this command's.
    DEFAULT_PROTOCOL = 32

    # The protocol this side announces, and so the ceiling the handshake
    # negotiates under. A switch whose floor is above a named lower version is
    # refused (`settle_floor`); nothing raises the default any more.
    property protocol : Int32 = DEFAULT_PROTOCOL

    # The compression method asked for by name, if any. `nil` means `-z` alone,
    # where the name lists decide.
    property compress_choice : Core::Compression? = nil

    # The level asked for with `--compress-level`, or nil when none was named.
    # rsync forwards any number it is given and lets the library clamp it, so
    # no range is imposed here.
    property compress_level : Int32? = nil

    # `--skip-compress`, the suffix list rsync gives the sending side.
    property skip_compress : String? = nil

    # `--secluded-args`/`-s`/`--protect-args`: stop the remote command line where
    # rsync stops it and send the rest of it over the connection instead. The
    # words themselves are the core's (`Command.protected_arguments`), written by
    # the ssh transport; the flag is all argv has to carry, and `Transfer` hands
    # it to the transport so the letter and the list cannot come apart.
    property? protect_args : Bool = false

    # Whether the run asks for a chunked file list. On by default, as stock
    # rsync has it; `--no-inc-recursive` clears it and `--inc-recursive` sets it.
    # A default request is dropped silently when the protocol cannot carry it,
    # and a named one is refused there (`settle_protocol`).
    property? inc_recurse_requested : Bool = true

    # Whether `--inc-recursive` or `--no-inc-recursive` was given. Only a named
    # request is held to a protocol floor; the default one is not.
    property? inc_recurse_named : Bool = false

    # The request handed to the transport: the caller's, when the protocol can
    # carry it, settled in `finish`. The transport narrows it with the direction
    # (the core's `ServerArgs.asks_for_inc_recurse?`), and the peer's command line
    # and the session are both built from that one answer.
    getter? inc_recurse : Bool = false

    # The `--chmod` edits, read in the order they were named, or nil for none.
    property chmod_spec : Core::ChmodSpec? = nil

    # The digest `--checksum-choice`/`--cc` named, if any. `nil` means the two
    # ends trade name lists; a name means both skip them and use it.
    property checksum_choice : Core::Checksum::Algorithm? = nil

    # The whole-minute limit `--stop-after` or `--time-limit` named, or nil.
    property stop_after : Int64? = nil

    # The absolute deadline `--stop-at` named, or nil.
    property stop_at : Time? = nil

    # The moment the run must stop, from whichever deadline is named (the earlier
    # one when both are), counted from now: the transfer calls this as it starts.
    def deadline : Time?
      after = @stop_after.try { |minutes| Time.local + minutes.minutes }
      return @stop_at unless after
      return after unless stop = @stop_at

      after < stop ? after : stop
    end

    # The seed `--checksum-seed` named, or nil for none.
    property checksum_seed : Int32? = nil

    # The words `-M`/`--remote-option` named, in order, for the peer's command line.
    property remote_options : Array(String) = [] of String

    # `--out-format`, the shape of the line a receiving side prints per item,
    # and `--log-file`/`--log-file-format`, the file it writes those lines to
    # instead. Both formats are read at parse time; see `Command.format`.
    property out_format : String? = nil
    property log_file : String? = nil
    property log_format : String? = nil

    # How many times `-X`/`--xattrs` was given: one carries extended
    # attributes, and rsync's second one is the copy-all mode that carries
    # rsync's own attribute names as data as well. The count is what says which
    # of the two the options record gets.
    property xattrs_count : Int32 = 0

    # `-U` and `--atimes` count, and so does `-y`/`--fuzzy`: the count is what
    # the options record gets, and `--no-U`/`--no-y` take it back to nothing.
    property atimes_count : Int32 = 0
    property fuzzy_count : Int32 = 0

    # The active `--info` levels, by their uppercase names. `NONE` clears the
    # table and `ALL` fills it, so a later word can switch one back off; the
    # table is what the options record receives as its `--info` value.
    getter info_levels : Hash(String, Int32) = {} of String => Int32
    @info_named : Bool = false

    # Whether `--info=HELP` was named, which prints the table and ends the run.
    property? info_help : Bool = false

    # `--append` and `--append-verify`, as one mode, and `--modify-window`, which
    # is nil when no window was named.
    property append_mode : Core::AppendMode = Core::AppendMode::Off
    property modify_window : Int32? = nil

    # `--usermap`, `--groupmap` and `--chown`, as the specs the record takes. A
    # `--chown` user or group part is the matching map with `*` as its name, and
    # the flags say which map a `--chown` set, because a conflict names it.
    @usermap : String? = nil
    @groupmap : String? = nil
    @chown_user : Bool = false
    @chown_group : Bool = false

    # How many `-F` were given: one reads `.rsync-filter` files, two also keep
    # those files out of the transfer.
    @filter_merges : Int32 = 0

    # The `--debug` words that still ask for output, in the order named. A word
    # at level 0 takes its own name back out, and `NONE` or `ALL0` takes them all
    # back, as stock's levels do; see `read_debug`.
    @debug_on : Array(String) = [] of String

    # `--remove-source-files` (1) or `--remove-sent-files` (2), the last one named.
    property removal : Int32 = 0

    @basedir : Array(String) = [] of String
    @base_mode : Core::BaseMode = Core::BaseMode::Off
    @rsh_program : String = "ssh"
    @rsh_words : Array(String) = [] of String

    def self.parse(words : Array(String)) : Command
      command = new
      command.parse(words)
      command
    end

    # Reads every word. A word after `--`, the bare `-` (standard input) and
    # anything that does not start with a dash are operands.
    def parse(words : Array(String)) : Nil
      if words == ["-h"]
        @help = true
        return finish
      end

      index = 0
      operands_only = false
      while index < words.size
        word = words[index]
        index += 1

        if operands_only
          @operands << word
        elsif word == "--"
          operands_only = true
        elsif word == "-" || !word.starts_with?('-')
          @operands << word
        elsif word.starts_with?("--")
          index = parse_long(word, words, index)
        else
          index = parse_short(word, words, index)
        end
        return if debug_help?
      end

      finish
    end

    # A long switch, `--name` or `--name=value`. A value key takes the next
    # word when the value is not attached, the way getopt_long does.
    private def parse_long(word : String, words : Array(String), index : Int32) : Int32
      body = word[2..]
      if equals = body.index('=')
        name = body[0...equals]
        inline = body[(equals + 1)..]
      else
        name = body
        inline = nil
      end

      # A switch the port declined is answered by name before the table is
      # consulted, so `--iconv`, `--iconv=-` and `--iconv=<set>` all say the
      # same thing instead of one of them becoming a value complaint.
      if reason = DECLINED[name]?
        raise UsageError.new("--#{name} is refused: #{reason}")
      end

      spec = LONG[name]?
      raise UsageError.new("unknown option --#{name}") if spec.nil?

      key, on = spec
      # A negated value option (`--no-bwlimit`) takes no value: it is the unset state.
      value =
        if VALUE_KEYS.includes?(key) && on
          if inline
            inline
          else
            raise UsageError.new("--#{name} needs a value") if index >= words.size
            words[index].tap { index += 1 }
          end
        else
          raise UsageError.new("--#{name} takes no value") if inline
          nil
        end

      apply(key, value, on)
      index
    end

    # A cluster of short switches, `-av`, `-B1024`, `-e program`. The first
    # value key ends the cluster: the rest of the word is its value, or the next
    # word is when there is no rest.
    private def parse_short(word : String, words : Array(String), index : Int32) : Int32
      position = 1
      while position < word.size
        char = word[position]
        position += 1
        if char == 'N'
          raise UsageError.new("-N is refused: #{DECLINED["crtimes"]}")
        end
        key = SHORT[char]?
        raise UsageError.new("unknown option -#{char}") if key.nil?

        unless VALUE_KEYS.includes?(key)
          apply(key, nil, true)
          next
        end

        value =
          if position < word.size
            word[position..].tap { position = word.size }
          else
            raise UsageError.new("-#{char} needs a value") if index >= words.size
            words[index].tap { index += 1 }
          end
        apply(key, value, true)
      end
      index
    end

    # A plain switch is one hash entry; everything else is a setter, so a bad
    # key is a bug here rather than a silently ignored word.
    private def apply(key : Symbol, value : String?, on : Bool) : Nil
      if FLAG_KEYS.includes?(key)
        @flags[key] = on
        @named << key
        return
      end

      setter = SETTERS[key]?
      raise UsageError.new("unhandled option #{key}") if setter.nil?
      setter.call(self, on, value)
    end

    # Builds the pieces that only make sense once every word is read: the
    # options record, the ssh record from `-e` and `--contimeout`, and the CVS
    # rules, which openrsync adds after the loop so they come after every other
    # rule.
    private def finish : Nil
      settle_backup_dir
      settle_backup_suffix
      settle_inplace
      settle_list_switches

      @options = Core::Options.new(
        rsync_path: @remote_program,
        ssh_prog: nil,
        temp_dir: @temp_dir,
        backup_dir: @backup_dir,
        backup_suffix: @backup_suffix,
        basedir: @basedir,
        alt_base_mode: @base_mode,
        del: @delete_mode,
        dry_run: @dry_run,
        numeric_ids: @numeric_ids,
        ipf: @ipf,
        one_file_system: @filesystem_count,
        max_size: @max_size,
        min_size: @min_size,
        max_delete: @max_delete,
        bwlimit: @bwlimit,
        block_size: @block_size,
        backup_suffix_given: !@backup_suffix.nil?,
        backup: @flags[:backup],
        bit8: @flags[:bit8],
        checksum: @flags[:checksum],
        compress: compression?,
        compress_choice: @compress_choice,
        compress_level: @compress_level,
        checksum_choice: @checksum_choice,
        checksum_seed: @checksum_seed,
        remote_options: @remote_options,
        skip_compress: @skip_compress,
        copy_dirlinks: @flags[:copy_dirlinks],
        copy_links: @flags[:copy_links],
        copy_unsafe_links: @flags[:copy_unsafe_links],
        del_excl: @flags[:del_excl],
        devices: @flags[:devices],
        cvs_exclude: @flags[:cvs_exclude],
        dirs: @flags[:dirs],
        nodirs: @named.includes?(:dirs) && !@flags[:dirs],
        prune_empty: @flags[:prune_empty],
        # One operand is a listing, as stock rsync reads it, which is the
        # list-only run too.
        list_only: @flags[:list_only] || (@operands.size == 1 && @read_batch.nil?),
        fsync: @flags[:fsync],
        inplace: @flags[:inplace],
        partial_dir: @partial_dir,
        ignore_missing_args: @flags[:ignore_missing_args],
        delete_missing_args: @flags[:delete_missing_args],
        preallocate: @flags[:preallocate],
        open_noatime: @flags[:open_noatime],
        max_alloc: @max_alloc,
        max_alloc_arg: @max_alloc_arg,
        out_format: @out_format,
        itemize_all: @itemize_all,
        verbose: @verbose,
        info: info_option_value,
        log_file: @log_file,
        log_format: @log_format,
        force_delete: @flags[:force_delete],
        from0: @flags[:from0],
        append: @append_mode,
        atimes: @atimes_count,
        delay_updates: @flags[:delay_updates],
        executability: @flags[:executability],
        fuzzy: @fuzzy_count,
        mkpath: @flags[:mkpath],
        modify_window: @modify_window,
        super_user: @flags[:super_user],
        usermap: @usermap,
        groupmap: @groupmap,
        files_from: !@files_from.nil?,
        # Only a list the *far end* opens is named in the record: a list this
        # side read is already in hand, and naming its file would put
        # `--files-from PATH` on the peer's command line, where the peer would
        # read a file this side has already consumed.
        files_from_source: @files_from.try { |list| list.remote? ? list : nil },
        hard_links: @flags[:hard_links],
        ignore_errors: @flags[:ignore_errors],
        ignore_existing: @flags[:ignore_existing],
        ignore_non_existing: @flags[:ignore_non_existing],
        ignore_times: @flags[:ignore_times],
        keep_dirlinks: @flags[:keep_dirlinks],
        noimpdirs: @flags[:noimpdirs],
        omit_dir_times: @flags[:omit_dir_times],
        omit_link_times: @flags[:omit_link_times],
        partial: @flags[:partial],
        preserve_gids: @flags[:preserve_gids],
        preserve_links: @flags[:preserve_links],
        preserve_perms: @flags[:preserve_perms],
        preserve_times: @flags[:preserve_times],
        preserve_uids: @flags[:preserve_uids],
        recursive: @flags[:recursive],
        relative: @flags[:relative],
        safe_links: @flags[:safe_links],
        size_only: @flags[:size_only],
        sparse: @flags[:sparse],
        specials: @flags[:specials],
        update: @flags[:update],
        whole_file: @flags[:whole_file],
        xattrs: @xattrs_count.positive?,
        copy_all_xattrs: @xattrs_count > 1,
        acls: @flags[:acls],
        fake_super: @flags[:fake_super],
        remove_source_files: @removal,
        timeout: @timeout,
        write_batch: recorded(@write_batch),
        only_write_batch: recorded(@only_write_batch),
        read_batch: @read_batch,
        munge_links: @flags[:munge_links],
        chmod: @chmod_spec,
      )

      # The one combination of the attribute switches that cannot mean
      # anything: the doubled `-X` copies rsync's own metadata names as data,
      # and `--fake-super` keeps metadata in exactly those names. Stock rsync
      # 3.5.0 refuses the pair ("--fake-super conflicts with -XX", exit 1), and
      # so does the core, so the caller is told here — before a peer is
      # spawned.
      if @xattrs_count > 1 && @flags[:fake_super]
        raise UsageError.new(
          "--fake-super conflicts with -XX: one keeps metadata in attributes, " \
          "the other copies attributes as data")
      end

      if @flags[:super_user] && @flags[:fake_super]
        raise UsageError.new(
          "--super and --fake-super describe opposite receiving sides: one applies " \
          "privileged metadata, the other keeps it in attributes")
      end
      raise UsageError.new(debug_refusal) unless @debug_on.empty?

      settle_core_refusals
      settle_protocol
      settle_inc_recurse

      @ssh = SshOptions.new(program: @rsh_program, extra_args: @rsh_words,
        connect_timeout: @connect_timeout)
    end

    # A batch name the run records to. A dry run records nothing, as stock's
    # does: no batch file and no replay script.
    private def recorded(name : String?) : String?
      @dry_run.disabled? ? name : nil
    end

    # The combinations the core refuses for an option set (`--append` beside
    # `--whole-file`, `--partial-dir` or `--delay-updates`, and a map spec that
    # does not parse), answered here before a peer is spawned. The core's own
    # refusal is the same, but only once a session exists.
    private def settle_core_refusals : Nil
      @options.refuse_inplace_conflicts!
      @options.refuse_batch_conflicts!
      @options.validate_id_maps!
    rescue ex : Core::Error
      raise UsageError.new(ex.message.to_s)
    end

    # `-F`: `dir-merge /.rsync-filter`, and the second one adds the exclude of
    # that file's name after it, as stock reads it. The merge is added once: a
    # second `-F` adds only the exclude, as stock's rule list has it. Named here,
    # in order, so the rules keep the order they were given in.
    def add_filter_merge : Nil
      @filter_merges += 1
      if @filter_merges == 1
        rules.add("dir-merge /.rsync-filter", Core::RuleType::None,
          delimiter: rule_delimiter)
      elsif @filter_merges == 2
        rules.add("exclude .rsync-filter", Core::RuleType::None,
          delimiter: rule_delimiter)
      end
    end

    # `--usermap` and `--groupmap` take one spec each, and a `--chown` beside the
    # same kind of map is refused by name, in either order (measured on stock).
    def id_map(kind : Symbol, value : String?) : Nil
      if kind == :usermap
        raise UsageError.new("--usermap conflicts with prior --chown.") if @chown_user
        raise UsageError.new("You can only specify --usermap once.") unless @usermap.nil?

        @usermap = value.to_s
      else
        raise UsageError.new("--groupmap conflicts with prior --chown.") if @chown_group
        raise UsageError.new("You can only specify --groupmap once.") unless @groupmap.nil?

        @groupmap = value.to_s
      end
    end

    # `--chown=USER:GROUP` is `--usermap=*:USER` and `--groupmap=*:GROUP`, and
    # either part may be left out (`--chown=USER` names no group); a part that is
    # empty names nothing (measured on stock).
    def chown(value : String?) : Nil
      user, _, group = value.to_s.partition(':')
      unless user.empty?
        raise UsageError.new("--chown conflicts with prior --usermap.") if @usermap && !@chown_user
        raise UsageError.new("You can only specify a user-affecting --chown once.") if @chown_user

        @chown_user = true
        @usermap = "*:#{user}"
      end
      return if group.empty?

      raise UsageError.new("--chown conflicts with prior --groupmap.") if @groupmap && !@chown_group
      raise UsageError.new("You can only specify a group-affecting --chown once.") if @chown_group

      @chown_group = true
      @groupmap = "*:#{group}"
    end

    # `-U`/`--atimes` counts, and the second occurrence also asks for
    # `--open-noatime`, as stock's own parser does.
    def note_atimes : Nil
      @atimes_count += 1
      @flags[:open_noatime] = true if @atimes_count > 1
    end

    # `--no-U`/`--no-atimes` takes the count back to nothing and leaves an
    # explicit `--open-noatime` alone.
    def clear_atimes : Nil
      @atimes_count = 0
    end

    # `--info`: the words stock reads, NAME with an optional level. Every word
    # is taken: the names this port can print (NAME, DEL, FLIST, STATS,
    # PROGRESS, NONE, ALL) are honoured, and the rest set a level that the core
    # carries for a peer or a future report. A word at level 0 asks for nothing.
    # Unknown words and malformed words are refused as stock refuses them.
    INFO_NAMES = %w[ALL BACKUP COPY DEL FLIST HELP MISC MOUNT NAME NONE NONREG
      PROGRESS REMOVE SKIP STATS SYMSAFE]

    def read_info(value : String) : Nil
      value.split(',').each do |word|
        next if word.empty?

        name = word.match(/\A[A-Za-z]*/).try(&.[0]).to_s
        digits = word[name.size..]
        unless INFO_NAMES.includes?(name.upcase) && digits.matches?(/\A\d*\z/)
          raise UsageError.new("Unknown --info item: #{name.inspect}")
        end

        @info_named = true
        level = digits.empty? ? 1 : digits.to_i
        apply_info(name.upcase, level, word)
      end
    end

    private def apply_info(name : String, level : Int32, _word : String) : Nil
      case name
      when "HELP"
        @info_help = true
      when "NONE"
        silence_info
      when "ALL"
        if level.zero?
          silence_info
        else
          @info_levels["ALL"] = level
          @stats = true
          @progress = true
        end
      when "STATS"
        @stats = level > 0
        set_info_level("STATS", level)
      when "PROGRESS"
        @progress = level > 0
        set_info_level("PROGRESS", level)
      else
        set_info_level(name, level)
      end
    end

    private def set_info_level(name : String, level : Int32) : Nil
      if level > 0
        @info_levels[name] = level
      else
        @info_levels.delete(name)
      end
    end

    private def silence_info : Nil
      @info_levels.clear
      @stats = false
      @progress = false
    end

    # The `--info=` words in effect, as the options record carries them: one
    # word per active name, with its level when above one.
    private def info_option_value : String?
      return @info_levels.map { |name, level| level == 1 ? name : "#{name}#{level}" }.join(',') unless @info_levels.empty?
      return "NONE" if @info_named

      nil
    end

    # The access-time level of `--info`, which decides whether names are printed.
    def info_name_level : Int32
      Math.max(@info_levels.fetch("NAME", 0), @info_levels.fetch("ALL", 0))
    end

    # The file-list level of `--info`, which decides whether the list header is
    # printed.
    def info_flist_level : Int32
      Math.max(@info_levels.fetch("FLIST", 0), @info_levels.fetch("ALL", 0))
    end

    # Whether `--info=DEL` (or ALL) asks for deletion lines.
    def info_deletion_level : Int32
      Math.max(@info_levels.fetch("DEL", 0), @info_levels.fetch("ALL", 0))
    end

    # Whether only deletion lines were asked for, so a deletion line uses
    # stock's plain `deleting NAME` words instead of an itemized format.
    def info_deletion_only? : Bool
      return false unless info_deletion_level.positive?
      return false if itemize? || !out_format.nil? || verbose.positive?
      return false unless info_name_level.zero? && info_flist_level.zero?

      true
    end

    # `--debug`: the words stock reads, NAME with an optional level, comma
    # separated. An item asks for nothing when it is empty, when it is `NONE`
    # (at any level, as stock silences everything with it), or when it is a word
    # at level 0. Any other word prints debug output this port does not write,
    # so it is refused, once no later item has silenced it. `HELP` stops
    # the parse, and `CLI` prints `Usage::DEBUG_TEXT`. Stock refuses a word it does
    # not know with `Unknown --debug item`.
    DEBUG_WORDS = %w[ACL BACKUP BIND CHDIR CONNECT CMD DEL DELTASUM DUP EXIT
      FILTER FLIST FUZZY GENR HASH HLINK ICONV IO NSTR OWN PROTO RECV SEND TIME
      ALL NONE HELP]

    def read_debug(value : String)
      value.split(',').each do |word|
        next if word.empty?

        name = word.match(/\A[A-Za-z]*/).try(&.[0]).to_s.upcase
        digits = word[name.size..]
        unless DEBUG_WORDS.includes?(name) && digits.matches?(/\A\d*\z/)
          raise UsageError.new("Unknown --debug item: #{word.inspect}")
        end
        # Stock prints its table here, at any level, and exits 0 before it reads
        # another item or word (measured).
        return @debug_help = true if name == "HELP"

        level_zero = !digits.empty? && digits.matches?(/\A0*\z/)
        if name == "NONE" || (name == "ALL" && level_zero)
          @debug_on.clear
        elsif level_zero
          @debug_on.delete(name)
        else
          @debug_on << name unless @debug_on.includes?(name)
        end
      end
    end

    private def debug_refusal : String
      "--debug=#{@debug_on.first.downcase} asks for debug output, which this port " \
      "does not write: only NONE, or a level of 0, is honoured"
    end

    # A `--backup-dir` that names the destination's own directory is rsync's
    # in-place backup scheme, not a directory: a replaced name becomes
    # `name<suffix>` beside itself. rsync settles it while parsing, and refuses
    # the pair whose suffix is empty, because that copy would land on the name it
    # replaces ("--suffix cannot be empty when --backup-dir is the same as the
    # dest dir", measured, exit 1).
    private def settle_backup_dir : Nil
      return unless @backup_dir_in_place

      suffix = @backup_suffix
      if suffix.nil? || suffix.empty?
        raise UsageError.new(
          "--suffix cannot be empty when --backup-dir is the same as the dest dir")
      end

      @backup_dir = nil
      @flags[:backup] = true
    end

    # A backup beside the file it replaces needs a suffix, or the copy would
    # land on the name itself. Stock refuses it by name and exits 1, with or
    # without `--backup` (measured); the core refuses it only later.
    private def settle_backup_suffix : Nil
      return unless @backup_dir.nil? && @backup_suffix.try(&.empty?)

      raise UsageError.new("--suffix cannot be empty without a --backup-dir")
    end

    # `--files-from` makes the list the thing that is walked: names are taken
    # relative to the source (`-R`), a listed directory is an entry rather than
    # a tree (`-d`), and `-a`'s recursion does not apply. Each of the three
    # gives way to the same switch named by hand, as stock rsync's own parser
    # settles them: `-r` (or `--recursive`) still walks a listed directory,
    # `--no-R` still flattens the names and `--no-dirs` still skips the entry.
    # The order of the switches on the command line does not matter (measured).
    private def settle_list_switches : Nil
      return if @files_from.nil?

      @flags[:relative] = true unless @named.includes?(:relative)
      @flags[:dirs] = true unless @named.includes?(:dirs)
      @flags[:recursive] = false unless @named.includes?(:recursive)
    end

    # `--inplace` writes into the destination itself, so a `--partial-dir` — a
    # copy built elsewhere and kept when the transfer stops — contradicts it.
    # rsync refuses the pair by name and exits 1, and the core refuses it too,
    # but only once a peer is being talked to; the parser answers first.
    private def settle_inplace : Nil
      return if @partial_dir.nil? || !@flags[:inplace]

      raise UsageError.new("--inplace cannot be used with --partial-dir")
    end

    # Whether this run carries metadata in a block that protocol 30's
    # byte-reduced integers spell, which is what both attribute switches need.
    def attributes? : Bool
      !@xattrs_count.zero? || @flags[:acls]
    end

    # The version every switch this run carries has a floor for, checked once:
    # the default is above all of them, so a run that named a lower `--protocol`
    # is told rather than silently overruled.
    #
    # An extended attribute or an ACL block only exists in the byte-reduced form
    # 30 added. Compression has no floor: below 30 the method is the command
    # line's own (a bare `-z` is the legacy `zlib` stream), as it is for stock.
    # rsync itself discovers the attribute half later, mid-handshake, and fails
    # with a protocol error (measured: `-X --protocol=27` exits 2 after the
    # server started); here the version is known at parse time, so the caller
    # is answered before anything is spawned.
    private def settle_protocol : Nil
      # `--prune-empty-dirs` is only readable from protocol 29, and it is the
      # peer that says so: a stock rsync 3.5.0 receiver answers the option's
      # own command line with "--prune-empty-dirs requires protocol 29 or
      # higher (negotiated 27)" and exits 2. The version is one number for the
      # whole transfer here, so the floor applies whichever end prunes.
      if @flags[:prune_empty]
        settle_floor(29, "cannot prune empty directories",
          "--prune-empty-dirs needs a peer at protocol 29 or higher")
      end
      # A chunked file list is asked for by the `i` letter of the protocol-30
      # capability string, so there is no version below 30 that could carry the
      # request or the chunks. A named `--inc-recursive` is answered by name here,
      # before anything is spawned, when a lower `--protocol` was given. (Stock
      # rsync 3.5.0 instead drops the letter silently there, which leaves the
      # caller with a transfer that is not the one they asked for.) The default
      # request has no floor: `settle_inc_recurse` drops it below 30 quietly.
      if @inc_recurse_named && @inc_recurse_requested
        settle_floor(30, "cannot carry a chunked file list",
          "--inc-recursive needs a peer at protocol 30 or higher")
      end
      # A fuzzy basis is looked for among the peer's own names, which only a
      # protocol-29 list carries (measured: stock refuses `-y` at 27 and 28).
      if @fuzzy_count.positive?
        settle_floor(29, "cannot look for a fuzzy basis",
          "--fuzzy needs a peer at protocol 29 or higher")
      end
      # An access time is a field of every entry, and below 28 the flag word that
      # carries it is one byte with no bit for a repeated time (measured: stock
      # fails mid-list at 27, after the server started).
      if @atimes_count.positive?
        settle_floor(28, "cannot carry access times",
          "--atimes needs a peer at protocol 28 or higher")
      end
      return unless attributes?

      settle_floor(30, "cannot carry #{attribute_switches}",
        "an attribute block is written with the byte-reduced form protocol 30 added")
    end

    # Whether this run's report or log has item lines in it: `-i`, a log file, or
    # an `--out-format` that names the change (`%i`).
    def item_lines? : Bool
      return true if itemize? || !log_file.nil?

      format = out_format
      return false unless format

      Core::LogFile::Format.parse(format, "--out-format").has?('i')
    end

    # One switch's protocol floor. The default is above every floor, so a floor
    # only ever refuses a version the caller named.
    private def settle_floor(floor : Int32, effect : String, reason : String) : Nil
      return if @protocol >= floor

      raise UsageError.new("--protocol=#{@protocol} #{effect}: #{reason}")
    end

    # Whether this run asks the peer for a chunked file list at the protocol it
    # announces. A named request below 30 was refused in `settle_protocol`, so
    # what arrives here is a request the protocol can carry, or the default one
    # that a lower protocol simply does not make.
    #
    # Only the protocol half is settled here, because the rest of the answer is
    # the core's (`ServerArgs.asks_for_inc_recurse?`, which ports rsync's
    # `set_allow_inc_recurse()`) and depends on the direction, which this side
    # has not classified yet. The transport narrows the request with the mode it
    # is given (`Command.asks_inc_recurse?`), and what it settles is what the
    # peer's command line and the session are built from. Nothing here
    # re-derives that answer.
    private def settle_inc_recurse : Nil
      @inc_recurse = @inc_recurse_requested &&
                     @protocol >= OpenRsyncCrystalSsh::Command::INC_RECURSE_PROTOCOL
    end

    # The attribute switches this run asks for, as a diagnostic names them.
    private def attribute_switches : String
      return "-A and -X" if @flags[:acls] && @xattrs_count.positive?

      @flags[:acls] ? "-A" : "-X"
    end

    # `-e`, split on runs of spaces and tabs into one argv element each, the
    # way the core splits the same string: no shell quoting, so a word with a
    # space has to come through a wrapper script rather than here.
    # Public because the setters table calls it: a proc cannot call a private
    # method of the instance it is given.
    def rsh(value : String?) : Nil
      words = value.to_s.split(/[ \t]+/).reject(&.empty?)
      raise UsageError.new("-e needs a remote shell command") if words.empty?

      @rsh_program = words.first
      @rsh_words = words[1..]
    end

    # `--xxx-dest` directories share one `Options#basedir`, so mixing the
    # families would silently change what the earlier ones meant.
    def basedir(value : String?, mode : Core::BaseMode, name : String) : Nil
      if @base_mode != Core::BaseMode::Off && @base_mode != mode
        raise UsageError.new("#{name} cannot be combined with another --xxx-dest family")
      end

      @basedir << value.to_s
      @base_mode = mode
    end

    # The delimiter a rule line was read with, which is `-0`'s state at that
    # point on the command line, as openrsync reads it.
    def rule_delimiter : Char
      @flags[:from0] ? '\0' : '\n'
    end

    # `-B`, which rsync 3.5.0 refuses above 128 KiB at parse time whatever
    # `--protocol` says (measured: `-B129K` with `--protocol=27` is refused by
    # the reference with exit 1), so the ceiling is the protocol-30 one here.
    # The core's own check would answer above 512 MiB with the protocol's
    # ceiling and exit 2, which is not what the reference does.
    def self.block_size_arg(value : String?) : Int64
      bytes = size("block-size", value)
      ceiling = Core::BlockBuilder.max_block_size(30).to_i64
      if bytes > ceiling
        raise UsageError.new("--block-size=#{value} is too large " \
                             "(max: #{Core::BlockBuilder.max_block_size_text(30)})")
      end

      bytes
    end

    # The smallest `--bwlimit` rate rsync accepts, in bytes a second, from its
    # own `parse_size_arg()` call for the option.
    BWLIMIT_MIN = 512_i64

    # A size option's value in bytes, read through the core's `SizeArg` so the
    # grammar (`1.5m`, `1KB`, `1KiB`, `1K-1`) and its refusals are the ones the
    # peer reads. `default_suffix` is the unit a bare number is in, and `min` is
    # the smallest value accepted (0 is always accepted). Its refusals are the
    # caller's command line, so they surface as one.
    def self.size(option : String, value : String?, default_suffix : Char = 'b',
                  min : Int64 = 0_i64) : Int64
      Core::SizeArg.parse_size(value.to_s, option, min, default_suffix)
    rescue ex : Core::Error
      raise UsageError.new(ex.message.to_s)
    end

    # A directory option's value: the path, or nil when it names the
    # destination's own directory (`.` or an empty word), plus the checks a path
    # this side will spell on a peer's command line has to pass. A control byte
    # would be read by the remote login shell as a separator rather than as part
    # of a name.
    def self.directory(option : String, value : String?) : String?
      text = value.to_s
      text.to_slice.each_with_index do |byte, index|
        next unless byte < 0x20 || byte == 0x7f

        code = byte.to_s(16).rjust(2, '0')
        raise UsageError.new(
          "#{option} holds a control byte (0x#{code}) at offset #{index}: #{text.inspect}")
      end

      return if text.empty? || text == "."

      text
    end

    # An `--out-format` or `--log-file-format` format. The core's `LogFile`
    # knows which escapes this port can fill, and a format holding another one
    # is refused rather than expanded into a line that says something else; the
    # refusal names the option and the escape.
    def self.format(option : String, value : String?) : String
      text = value.to_s
      Core::LogFile::Format.parse(text, option)
      text
    rescue ex : Core::Error
      raise UsageError.new(ex.message.to_s)
    end

    # `--log-file`'s name, which this side opens for writing. An empty word
    # names no file, and a control byte would reach the open as something other
    # than a path.
    def self.log_name(value : String?) : String
      text = value.to_s
      raise UsageError.new("--log-file needs a file name") if text.empty?

      text.to_slice.each_with_index do |byte, index|
        next unless byte < 0x20 || byte == 0x7f

        code = byte.to_s(16).rjust(2, '0')
        raise UsageError.new(
          "--log-file holds a control byte (0x#{code}) at offset #{index}: #{text.inspect}")
      end

      text
    end

    # One `--files-from` argument, split into the end that opens the list and
    # the path. The grammar and its refusals are the core's `FilesFrom`, so the
    # two sides of a transfer cannot disagree about what an argument means; its
    # refusals are the caller's command line, so they surface as one.
    def self.name_list(value : String?) : Core::FilesFrom::Source
      Core::FilesFrom.parse_argument(value.to_s)
    rescue ex : Core::Error
      raise UsageError.new(ex.message.to_s)
    end

    # `--max-alloc`: rsync's own grammar and its own refusals, read through the
    # core's `SizeArg` so the two sides of a transfer cannot disagree about what
    # a value means. Its refusals are the caller's command line, so they surface
    # as one.
    def self.allocation(value : String?) : Int64
      Core::SizeArg.parse_max_alloc(value.to_s)
    rescue ex : Core::Error
      raise UsageError.new(ex.message.to_s)
    end

    # `--stop-after` and `--time-limit` take a number of whole minutes. Stock
    # reads the front of the value the way `atoi` does, so `1.5` and `5x` are
    # one and five minutes, and anything under one minute is refused under the
    # `--stop-after` name for both (measured: `0`, `0.5`, `-3`, `abc` and
    # `--time-limit=0` all exit 1).
    def self.minutes(value : String?) : Int64
      text = value.to_s
      number = text.lstrip.match(/\A[+-]?\d+/).try(&.[0].to_i64?)
      if number.nil? || number < 1
        raise UsageError.new("invalid --stop-after value: #{text}")
      end

      number
    end

    # `--stop-at=y-m-dTh:m`, read as stock reads it: in local time, and it must
    # still be ahead of now (measured: a past time is refused with exit 1).
    def self.stop_at(value : String?) : Time
      text = value.to_s
      match = text.match(/\A(\d{4})-(\d{1,2})-(\d{1,2})T(\d{1,2}):(\d{1,2})\z/)
      raise UsageError.new("invalid --stop-at format: #{text}") unless match

      parts = match.captures.map(&.to_s.to_i)
      moment = begin
        Time.local(parts[0], parts[1], parts[2], parts[3], parts[4])
      rescue ArgumentError
        raise UsageError.new("invalid --stop-at format: #{text}")
      end
      raise UsageError.new("--stop-at time is not in the future: #{text}") unless moment > Time.local

      moment
    end

    # `--checksum-seed` takes any 32-bit number, a negative one or one with a
    # leading sign or spaces included, which stock reads and forwards as the bare
    # number (measured: -1, +5 and " 5" are taken, 5x, abc and 99999999999 are
    # refused with exit 1).
    def self.checksum_seed(value : String?) : Int32
      text = value.to_s
      number = text.lstrip.to_i64?
      raise UsageError.new("--checksum-seed=#{text}: invalid numeric value") if number.nil?
      unless Int32::MIN <= number <= Int32::MAX
        raise UsageError.new("--checksum-seed=#{text}: number too large or too small")
      end

      number.to_i32
    end

    # `--max-delete` takes any whole number. A negative one is not an error to
    # rsync: it is a limit of nothing, so every deletion is held back and the run
    # reports the limit like any other (measured: exit 25, nothing removed).
    def self.max_delete(value : String?) : Int64
      text = value.to_s
      number = text.to_i64?
      raise UsageError.new("--max-delete: #{text.inspect} is not a number") if number.nil?

      number
    end

    # A batch file's name, as the core checks it. The name is the caller's, and
    # the core's own message (a control byte, an empty name) is the reason.
    def self.batch_name(option : String, value : String?) : String
      name = value.to_s
      Core::Batch.validate_name!(name)
      name
    rescue error : Core::Error
      raise UsageError.new("#{option}: #{error.message}")
    end

    # A plain count, `--max-delete` and `--contimeout` being counts of things
    # rather than sizes.
    def self.count(option : String, value : String?) : Int64
      text = value.to_s
      number = text.to_i64?
      raise UsageError.new("#{option}: #{text.inspect} is not a number") if number.nil?
      raise UsageError.new("#{option}: #{text.inspect} is negative") if number < 0

      number
    end

    # Whether this command compresses: `-z`, a method named by
    # `--compress-choice`, or only a level, which rsync turns into compression
    # by itself.
    def compression? : Bool
      @flags[:compress] || !@compress_choice.nil? || !@compress_level.nil?
    end

    # The method `--compress-choice` names. rsync knows `zstd`, `lz4`, `zlibx`,
    # `zlib` and `none`, and so does this port; `lz4` is refused only when the
    # shared library it needs is not installed, which is where rsync's own
    # build decides the same thing.
    def self.compression(value : String?) : Core::Compression?
      case value.to_s.downcase
      when "zstd"  then Core::Compression::Zstd
      when "zlibx" then Core::Compression::Zlibx
      when "zlib"  then Core::Compression::Zlib
      when "none"  then nil
      when "lz4"
        unless Core::Lz4.available?
          raise UsageError.new(
            "--compress-choice=lz4 needs liblz4, which is not installed on this host")
        end

        Core::Compression::Lz4
      else
        raise UsageError.new(
          "--compress-choice: #{value.to_s.inspect} is not a method rsync knows " \
          "(zstd, lz4, zlibx, zlib, none)")
      end
    end

    # The digests `--checksum-choice` takes, which is rsync's own menu in rsync's
    # own order (`Session::CHECKSUM_MENU`): the two ends settle on the first name
    # the peer also offers, so the order is the protocol and the names are the
    # ones this port can compute.
    CHECKSUM_CHOICES = %w[xxh128 xxh3 xxh64 md5 md4]

    # The digest `--checksum-choice=NAME` (or `--cc=NAME`) names.
    #
    # A name this port has no digest for is refused here rather than replaced by
    # the protocol default: the peer would then verify bytes against a digest
    # this side never computed. The names are rsync's menu, read through the
    # core's own parser so the two sides of a transfer cannot disagree about a
    # spelling; `xxhash` is rsync's alias for `xxh64` and the core knows it too.
    #
    # `auto` is rsync's spelling of "let the name lists pick", which is the state
    # a run with no name is already in — rsync writes nothing for it on the
    # peer's command line (measured), and neither does this.
    #
    # The comma form (`--cc=xxh64,md5`) names the transfer digest and the
    # `--checksum` digest apart. This port has one digest for both, so the pair is
    # refused by name instead of being half-honoured.
    def self.checksum(value : String?) : Core::Checksum::Algorithm?
      text = value.to_s
      if algorithm = Core::Checksum::Algorithm.parse(text)
        return algorithm
      end
      return if text.downcase == "auto"

      if text.includes?(',')
        raise UsageError.new(
          "--checksum-choice: #{text.inspect} names two digests, and this port has " \
          "one for both a transfer and --checksum")
      end

      raise UsageError.new(
        "--checksum-choice: #{text.inspect} is not a digest this port has " \
        "(#{CHECKSUM_CHOICES.join(", ")})")
    end

    # One `--chmod=SPEC`, read as the core reads it, and appended to the edits
    # named before it. A spec stock refuses is refused with its own words, here
    # as the command line's error.
    def self.chmod(value : String?, prior : Core::ChmodSpec?) : Core::ChmodSpec
      spec = Core::ChmodSpec.parse(value.to_s)
      prior ? prior + spec : spec
    rescue ex : Core::Error
      raise UsageError.new(ex.message.to_s)
    end

    # `--compress-level=N`. Every 32-bit number is accepted, the way rsync's
    # own parser accepts one and leaves the clamping to the library; only a
    # word that is not a number is refused.
    def self.level(option : String, value : String?) : Int32
      text = value.to_s
      level = text.to_i32?
      raise UsageError.new("#{option}: #{text.inspect} is not a number") if level.nil?

      level
    end

    # `--protocol=N`. rsync itself accepts anything down to 20 and leaves the
    # negotiation to the peers; this port speaks a smaller range, and a version
    # outside it is refused here rather than deeper in the core, so the caller
    # is told before anything is spawned.
    def self.protocol_version(value : String?) : Int32
      text = value.to_s
      version = text.to_i32?
      if version.nil? || !text.matches?(/\A\d+\z/)
        raise UsageError.new("--protocol: #{text.inspect} is not a number")
      end

      unless Core::Session::SUPPORTED_MIN <= version <= Core::Session::SUPPORTED_MAX
        raise ProtocolRangeError.new(
          "--protocol: #{version} is not one this port speaks " \
          "(#{Core::Session::SUPPORTED_MIN}..#{Core::Session::SUPPORTED_MAX})")
      end

      version
    end
  end
end

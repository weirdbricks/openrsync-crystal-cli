require "./spec_helper"

class CommandTest < Minitest::Test
  def test_a_flagless_command_line_sets_nothing
    command = Command.parse(%w[src/ example.org:/dest])

    options = command.options
    refute options.recursive
    refute options.preserve_links
    refute options.preserve_perms
    refute options.preserve_times
    refute options.checksum
    assert_equal 0, command.verbose
    refute command.stats?
    refute command.progress?
    refute command.itemize?
    assert_equal ["src/", "example.org:/dest"], command.operands
  end

  # `-a` is openrsync's expansion, which keeps `-g` and `-o` in it.
  def test_archive_expands_to_the_openrsync_set
    options = Command.parse(%w[-a src/ dest]).options

    assert options.recursive
    assert options.preserve_links
    assert options.preserve_perms
    assert options.preserve_times
    assert options.preserve_gids
    assert options.preserve_uids
    assert options.devices
    assert options.specials
    refute options.hard_links
  end

  # The negations exist so a later word can take back what `-a` set.
  def test_a_negation_undoes_an_earlier_flag
    options = Command.parse(%w[-a --no-perms --no-owner src/ dest]).options

    assert options.recursive
    refute options.preserve_perms
    refute options.preserve_uids
  end

  def test_short_switches_cluster
    command = Command.parse(%w[-avv src/ dest])

    assert command.options.recursive
    assert command.options.preserve_links
    assert_equal 2, command.verbose
  end

  def test_quiet_is_a_negative_verbose
    assert_equal(-1, Command.parse(%w[-q src/ dest]).verbose)
  end

  # `-q` suppresses non-error messages, so a later `-v` cannot raise the level
  # back, whichever order the words came in.
  def test_quiet_wins_over_a_later_verbose
    assert_equal(-1, Command.parse(%w[-vv -q src/ dest]).verbose)
    assert_equal(-1, Command.parse(%w[-q -vv src/ dest]).verbose)
  end

  # A size past what Int64 can hold is refused rather than wrapped or raised
  # through as a crash.
  def test_an_oversized_size_is_refused
    error = assert_raises(UsageError) { Command.parse(%w[--max-size=99999999p src/ dest]) }

    assert_includes error.message.to_s, "too large"
  end

  # `--contimeout` is the ssh session's timeout, not the core's.
  def test_contimeout_reaches_the_ssh_record
    command = Command.parse(%w[--contimeout=30 src/ dest])

    assert_equal 30, command.ssh.connect_timeout
  end

  def test_a_bad_contimeout_is_refused
    assert_raises(UsageError) { Command.parse(%w[--contimeout=later src/ dest]) }
  end

  def test_a_counted_flag_counts
    assert_equal 2, Command.parse(%w[-x -x src/ dest]).options.one_file_system
  end

  # `-e` is one word that is split into ssh's argv, which is why the shell has
  # to quote it for us; runs of spaces and tabs are one separator.
  def test_the_remote_shell_command_is_split_into_words
    command = Command.parse(["-e", "ssh -p\t2222  -C", "src/", "dest"])

    assert_equal "ssh", command.ssh.program
    assert_equal ["-p", "2222", "-C"], command.ssh.extra_args
  end

  def test_the_remote_shell_defaults_to_ssh
    assert_equal "ssh", Command.parse(%w[src/ dest]).ssh.program
  end

  def test_an_empty_remote_shell_command_is_refused
    assert_raises(UsageError) { Command.parse(["-e", "   ", "src/", "dest"]) }
  end

  def test_a_value_can_be_attached_to_a_short_switch
    assert_equal 1024_i64, Command.parse(%w[-B1024 src/ dest]).options.block_size
  end

  def test_a_value_can_be_the_next_word
    assert_equal 1024_i64, Command.parse(%w[-B 1024 src/ dest]).options.block_size
  end

  def test_sizes_take_rsync_suffixes
    options = Command.parse(%w[--max-size=2k --min-size=1M src/ dest]).options

    assert_equal 2048_i64, options.max_size
    assert_equal 1_048_576_i64, options.min_size
  end

  def test_a_fractional_rate_is_a_rate
    assert_equal 1_572_864_i64, Command.parse(%w[--bwlimit=1.5m src/ dest]).options.bwlimit
  end

  def test_a_bad_size_is_refused
    error = assert_raises(UsageError) { Command.parse(%w[--max-size=wide src/ dest]) }

    assert_includes error.message.to_s, "--max-size=wide is invalid"
  end

  # The suffix grammar is the core's `SizeArg`: `KB` is a thousand, `KiB` and
  # a bare `K` are 1024, and `+1`/`-1` adjust by one byte.
  def test_size_suffixes_follow_rsync
    options = Command.parse(%w[--max-size=1KB --min-size=1K-1 src/ dest]).options

    assert_equal 1000_i64, options.max_size
    assert_equal 1023_i64, options.min_size
    assert_equal 2048_i64, Command.parse(%w[--max-size=2KiB src/ dest]).options.max_size
  end

  # `--bwlimit` is KiB a second unless a suffix says otherwise; `0` is no limit,
  # and a rate under 512 bytes a second is refused as rsync refuses it.
  def test_bwlimit_is_kib_unless_a_suffix_says_otherwise
    assert_equal 1_024_000_i64, Command.parse(%w[--bwlimit=1000 src/ dest]).options.bwlimit
    assert_equal 1_000_000_i64, Command.parse(%w[--bwlimit=1MB src/ dest]).options.bwlimit
    assert_equal 0_i64, Command.parse(%w[--bwlimit=0 src/ dest]).options.bwlimit
  end

  def test_a_bwlimit_under_512_bytes_is_refused
    error = assert_raises(UsageError) { Command.parse(%w[--bwlimit=1b src/ dest]) }

    assert_includes error.message.to_s, "--bwlimit=1b is too small"
  end

  # `-B` is refused above 128 KiB whatever `--protocol` says, as rsync refuses
  # it at parse time (measured, exit 1).
  def test_a_block_size_above_128_kib_is_refused
    error = assert_raises(UsageError) { Command.parse(%w[-B 129K src/ dest]) }

    assert_includes error.message.to_s, "--block-size=129K is too large (max: 128.00K)"
    assert_equal 131_072_i64, Command.parse(%w[-B 128K src/ dest]).options.block_size
  end

  def test_max_delete_is_a_count
    assert_equal 5_i64, Command.parse(%w[--max-delete=5 src/ dest]).options.max_delete
  end

  # A negative limit is accepted, not refused: it holds back every deletion,
  # as stock does (it was refused here before issue 7).
  def test_a_negative_max_delete_is_a_limit_of_nothing
    assert_equal(-1_i64, Command.parse(%w[--max-delete=-1 src/ dest]).options.max_delete)
  end

  def test_a_max_delete_that_is_not_a_number_is_refused
    assert_raises(UsageError) { Command.parse(%w[--max-delete=many src/ dest]) }
  end

  def test_an_exclude_pattern_becomes_a_rule
    command = Command.parse(%w[--exclude=*.tmp src/ dest])

    assert_equal 1, command.rules.rules.size
    assert_equal Core::RuleType::Exclude, command.rules.rules.first.type
  end

  def test_an_include_pattern_becomes_a_rule
    command = Command.parse(%w[--include=*.keep src/ dest])

    assert_equal Core::RuleType::Include, command.rules.rules.first.type
  end

  def test_a_filter_rule_is_a_rule_line
    command = Command.parse(["-f", "- sub/deep/", "src/", "dest"])

    assert_equal Core::RuleType::Exclude, command.rules.rules.first.type
    assert_equal "sub/deep", command.rules.rules.first.pattern
  end

  def test_a_missing_rule_file_is_refused
    assert_raises(Core::FilterError) do
      Command.parse(["--exclude-from", "/nonexistent/rules", "src/", "dest"])
    end
  end

  # `-C` is an option field the core's own roles expand — the side that holds
  # the tree being sent adds the ignore list — so the parser keeps only the
  # rules the caller named and the peer hears the `C` letter.
  def test_cvs_exclude_is_an_option_rather_than_a_rule
    command = Command.parse(%w[-C --exclude=*.tmp src/ dest])

    assert command.options.cvs_exclude
    assert_equal 1, command.rules.rules.size
    assert_equal "*.tmp", command.rules.rules.first.pattern
  end

  def test_files_from_names_the_file_and_the_switch
    command = Command.parse(["--files-from=list.txt", "src/", "dest"])

    assert_equal "list.txt", command.files_from_path
    assert command.options.files_from
  end

  def test_files_from_without_a_list_is_nothing
    assert_nil Command.parse(%w[src/ dest]).files_from_path
  end

  def test_partial_and_progress_come_together
    command = Command.parse(%w[-P src/ dest])

    assert command.options.partial
    assert command.progress?
  end

  def test_itemize_and_stats_are_the_reports_this_side_asks_for
    command = Command.parse(%w[-i --stats src/ dest])

    assert command.itemize?
    assert command.stats?
  end

  def test_each_delete_timing_sets_its_mode
    assert_equal Core::DeleteMode::Unspecified, Command.parse(%w[--delete src/ dest]).options.del
    assert_equal Core::DeleteMode::Before, Command.parse(%w[--delete-before src/ dest]).options.del
    assert_equal Core::DeleteMode::During, Command.parse(%w[--delete-during src/ dest]).options.del
    assert_equal Core::DeleteMode::Delay, Command.parse(%w[--delete-delay src/ dest]).options.del
    assert_equal Core::DeleteMode::After, Command.parse(%w[--delete-after src/ dest]).options.del
  end

  def test_numeric_ids_is_the_full_mode
    assert_equal Core::NumericIds::Full, Command.parse(%w[--numeric-ids src/ dest]).options.numeric_ids
  end

  def test_dry_run_sends_no_file_at_all
    assert_equal Core::DryRun::Full, Command.parse(%w[-n src/ dest]).options.dry_run
  end

  def test_a_suffix_remembers_that_it_was_named
    options = Command.parse(%w[--suffix=.old src/ dest]).options

    assert_equal ".old", options.backup_suffix
    assert options.backup_suffix_given
  end

  def test_base_directories_share_one_family
    options = Command.parse(["--link-dest=/a", "--link-dest=/b", "src/", "dest"]).options

    assert_equal Core::BaseMode::Link, options.alt_base_mode
    assert_equal ["/a", "/b"], options.basedir
  end

  def test_two_base_families_cannot_be_mixed
    error = assert_raises(UsageError) do
      Command.parse(["--compare-dest=/a", "--link-dest=/b", "src/", "dest"])
    end

    assert_includes error.message.to_s, "cannot be combined"
  end

  # `-z` asks for the bytes to be compressed. The method is zlibx, negotiated
  # over the protocol-30 name lists, which the default announcement (32) carries.
  def test_compression_turns_on_at_the_default_protocol
    command = Command.parse(%w[-z src/ dest])

    assert command.options.compress
    assert command.compression?
    assert_equal 32, command.protocol
  end

  def test_a_named_protocol_is_not_raised_by_compression
    command = Command.parse(%w[-z --protocol=31 src/ dest])

    assert_equal 31, command.protocol
  end

  # Below protocol 30 nothing is negotiated: `-z` is the legacy `zlib` stream
  # and a named method is the one it names, so a named lower protocol is kept.
  def test_compression_below_protocol_30_is_kept_when_the_protocol_was_named
    command = Command.parse(%w[-z --protocol=27 src/ dest])

    assert command.compression?
    assert_equal 27, command.protocol
    assert_equal 28, Command.parse(%w[--compress-choice=zstd --protocol=28 src/ dest]).protocol
  end

  def test_every_method_rsync_knows_can_be_named
    assert Command.parse(%w[--compress-choice=zlibx src/ dest]).options.compress
    assert Command.parse(%w[--compress-choice=zstd src/ dest]).options.compress
    assert Command.parse(%w[--compress-choice=zlib src/ dest]).options.compress
    refute Command.parse(%w[--compress-choice=none src/ dest]).options.compress
  end

  # lz4 is only accepted when the shared library it needs is installed, which
  # is the same condition the negotiation uses to offer it.
  def test_the_lz4_method_is_accepted_when_the_library_is_there
    if Core::Lz4.available?
      assert Command.parse(%w[--compress-choice=lz4 src/ dest]).options.compress
    else
      error = assert_raises(UsageError) { Command.parse(%w[--compress-choice=lz4 src/ dest]) }

      assert_includes error.message.to_s, "liblz4"
    end
  end

  def test_an_unknown_compression_method_is_refused
    error = assert_raises(UsageError) { Command.parse(%w[--compress-choice=brotli src/ dest]) }

    assert_includes error.message.to_s, "not a method rsync knows"
  end

  # `--compress-level` is a number rsync passes straight to the library, so
  # any 32-bit value is accepted and only a non-number is refused. A number by
  # itself turns compression on, exactly as rsync's parser does.
  def test_a_compress_level_is_read_and_turns_compression_on
    command = Command.parse(%w[--compress-level=9 src/ dest])

    assert_equal 9, command.compress_level
    assert command.compression?
    assert command.options.compress
    assert_equal 32, command.protocol
  end

  def test_a_negative_compress_level_is_kept_for_the_library_to_clamp
    assert_equal(-1, Command.parse(%w[--compress-level=-1 src/ dest]).compress_level)
  end

  def test_a_word_that_is_not_a_compress_level_is_refused
    error = assert_raises(UsageError) { Command.parse(%w[--compress-level=high src/ dest]) }

    assert_includes error.message.to_s, "not a number"
  end

  # `--skip-compress` is a list, passed through untouched like rsync's.
  def test_a_skip_compress_list_is_kept
    command = Command.parse(%w[-z --skip-compress=gz/jpg src/ dest])

    assert_equal "gz/jpg", command.skip_compress
    assert_equal "gz/jpg", command.options.skip_compress
  end

  # `--protocol` picks the version this side announces; the default is the one
  # stock rsync 3.5.0 announces, and every version the core speaks is accepted.
  def test_the_default_protocol_is_stock_rsyncs
    assert_equal 32, Command.parse(%w[src/ dest]).protocol
  end

  def test_a_protocol_is_read_from_the_option
    assert_equal 30, Command.parse(%w[--protocol=30 src/ dest]).protocol
    assert_equal 33, Command.parse(%w[--protocol 33 src/ dest]).protocol
  end

  def test_an_out_of_range_protocol_is_refused_before_anything_runs
    error = assert_raises(UsageError) { Command.parse(%w[--protocol=26 src/ dest]) }

    assert_includes error.message.to_s, "not one this port speaks"
  end

  def test_a_protocol_that_is_not_a_number_is_refused
    error = assert_raises(UsageError) { Command.parse(%w[--protocol=newest src/ dest]) }

    assert_includes error.message.to_s, "not a number"
  end

  def test_an_unknown_short_switch_is_refused
    error = assert_raises(UsageError) { Command.parse(%w[-Q src/ dest]) }

    assert_includes error.message.to_s, "unknown option -Q"
  end

  def test_an_unknown_long_switch_is_refused
    error = assert_raises(UsageError) { Command.parse(%w[--frobnicate src/ dest]) }

    assert_includes error.message.to_s, "unknown option --frobnicate"
  end

  # `--iconv` is a real rsync switch this port declines on purpose, so every
  # spelling of it is answered by name rather than as an unknown option: name
  # conversion is the arrival-order index space, and the peer's charset never
  # goes over the wire.
  def test_iconv_is_refused_by_name
    ["--iconv", "--iconv=-", "--iconv=UTF-8", "--iconv=utf8/latin1"].each do |word|
      error = assert_raises(UsageError) { Command.parse([word, "src/", "dest"]) }

      assert_includes error.message.to_s, "--iconv is refused"
      assert_includes error.message.to_s, "declines it deliberately"
      assert_includes error.message.to_s, "the peer's own charset is never sent"
    end
  end

  def test_a_switch_that_takes_no_value_refuses_one
    error = assert_raises(UsageError) { Command.parse(%w[--recursive=yes src/ dest]) }

    assert_includes error.message.to_s, "takes no value"
  end

  def test_a_missing_value_at_the_end_is_refused
    error = assert_raises(UsageError) { Command.parse(%w[src/ dest --exclude]) }

    assert_includes error.message.to_s, "needs a value"
  end

  # Everything after `--` is an operand, even when it looks like a switch: a
  # destination is allowed to begin with a dash, and ssh is the one that has to
  # be told so.
  def test_the_double_dash_ends_the_switches
    command = Command.parse(%w[-a -- -weird dest])

    assert command.options.recursive
    assert_equal ["-weird", "dest"], command.operands
  end

  def test_help_and_version_stop_before_any_transfer
    assert Command.parse(%w[--help]).help?
    assert Command.parse(%w[-V]).version?
  end

  # `-h` is the usage only when it is the one word; among others it is rsync's
  # `--human-readable`, so `-avh` is a transfer and not a usage text.
  def test_a_lone_h_is_the_usage_and_among_others_it_is_human_readable
    assert Command.parse(%w[-h]).help?
    refute Command.parse(%w[-avh src/ dest]).help?
    refute Command.parse(%w[-h src/ dest]).help?
    refute Command.parse(%w[--human-readable src/ dest]).help?
    refute Command.parse(%w[--no-h src/ dest]).help?
  end

  # Each `-h` is one level up, from commas by default, and `--no-h` starts over
  # from plain digits (measured).
  def test_the_human_readable_level_counts
    {[] of String => "grouped", ["-h"] => "decimal", ["-hh"] => "binary", ["-hhh"] => "binary",
     ["--no-h"] => "plain", ["-hh", "--no-h", "-h"] => "grouped"}.each do |words, level|
      assert_equal level, Command.parse(["-a"] + words + ["src/", "dest"]).human_level.to_s.downcase
    end
  end
end

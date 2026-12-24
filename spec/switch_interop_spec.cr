require "./spec_helper"

# The switches this port takes from stock rsync's command line, checked against
# a real stock `rsync --server` through the stand-in. Each one is asserted on
# what it does: the words the peer was handed (the switch reached the core and
# the core wrote it), or the tree and the output this side produces (the switch
# changed what happened here).
class SwitchInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # `-E` is the receiving side's when `-p` is off: a push's peer is told to
  # keep the execute bits of a file it creates, and a pull's peer sends them.
  def test_executability_reaches_a_receiving_peer
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--no-p", "-E", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_match(/ -[A-Za-z]*E/, File.read(log))
      end
    end
  end

  # `--checksum-seed` is forwarded to the peer as one word, and the seed the
  # peer sends back is what both ends then use, so the transfer still works.
  def test_checksum_seed_reaches_the_peer
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "-c", "--checksum-seed=7", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_match(/ --checksum-seed=7( |$)/, File.read(log))
      end
    end
  end

  # Stock reads the minutes from the front of the value and refuses a value
  # under one minute, under the `--stop-after` name for both spellings. A time
  # in the past is refused, and a time that is not in the form is refused.
  def test_stop_after_and_stop_at_are_parsed_as_stock_parses_them
    assert_equal 5, Command.parse(["--time-limit=5", "src/", "dest"]).stop_after
    assert_equal 1, Command.parse(["--stop-after=1.5", "src/", "dest"]).stop_after
    %w[--stop-after=0 --time-limit=0 --stop-after=-3 --stop-after=abc].each do |word|
      error = assert_raises(UsageError) { Command.parse([word, "src/", "dest"]) }
      assert_includes error.message.to_s, "invalid --stop-after value"
    end
    error = assert_raises(UsageError) do
      Command.parse(["--stop-at=2000-01-01T00:00", "src/", "dest"])
    end
    assert_includes error.message.to_s, "--stop-at time is not in the future"
    error = assert_raises(UsageError) { Command.parse(["--stop-at=bogus", "src/", "dest"]) }
    assert_includes error.message.to_s, "invalid --stop-at format"
  end

  # Stock reads a 32-bit number with an optional sign or leading spaces and
  # refuses anything else (measured: `5x`, `abc` and `99999999999` exit 1).
  def test_checksum_seed_must_be_a_32_bit_number
    assert_equal -1, Command.parse(%w[--checksum-seed=-1 src/ dest]).checksum_seed
    assert_equal 5, Command.parse(["--checksum-seed=+5", "src/", "dest"]).checksum_seed
    %w[--checksum-seed=5x --checksum-seed=abc --checksum-seed=99999999999].each do |word|
      assert_raises(UsageError) { Command.parse([word, "src/", "dest"]) }
    end
  end

  # `-M` and `--remote-option` add their words to the peer's command line, in
  # the order given, and the peer still runs the transfer.
  def test_remote_options_reach_the_peer_in_order
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "-M--debug=NONE", "--remote-option=--info=NONE", "-e", program,
           "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_match(/ --debug=NONE --info=NONE /, File.read(log))
      end
    end
  end

  # A deadline that comes while the transfer runs stops it the way stock does:
  # stock's line, the timeout status (30), and a partial transfer. The
  # `--stop-after` minutes are the same deadline; a sub-minute one is set on the
  # command directly so the spec does not wait a minute.
  def test_a_deadline_stops_a_transfer_that_is_running
    with_trees do |source, dest, program|
      command = Command.parse(["-a", "--bwlimit=1", "-e", program,
                               "#{source}/", "host:#{dest}"])
      command.stop_at = Time.local + 300.milliseconds
      output = IO::Memory.new
      diagnostics = IO::Memory.new

      status = OpenRsyncCrystal::Transfer.new(command, output, diagnostics).run

      assert_equal 30, status, diagnostics.to_s
      assert_includes diagnostics.to_s, "stopping at requested limit"
      assert_includes diagnostics.to_s, "timeout in data send/receive (code 30)"
    end
  end

  # `--munge-links` is the receiving side's: a pull writes every link target
  # with `/rsyncd-munged/` in front, as stock does, and a push changes nothing
  # because the peer is never told about the option.
  def test_munge_links_prefixes_the_targets_a_pull_writes
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--munge-links", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert_equal "/rsyncd-munged/hello.txt", File.readlink(File.join(dest, "hello.link"))
    end

    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--munge-links", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_equal "hello.txt", File.readlink(File.join(dest, "hello.link"))
    end
  end

  # The client-only switches that change nothing this port writes are taken,
  # and the peer is never told about them, as stock does (measured). A push
  # still completes with the tree as it was.
  def test_client_only_switches_are_taken_and_not_sent
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--blocking-io", "--outbuf=L", "--compress-threads=2",
           "--stderr=errors", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        refute_match(/blocking-io|outbuf|compress-threads|stderr/, File.read(log))
      end
    end
  end

  # The switches this port refuses by name, and the value the ones it takes
  # must have. `--old-args` changes how the far shell reads a path, so it is not
  # a no-op, and a `--no-old-args` after it does not change that. `--debug` is
  # refused when it asks for output.
  def test_refused_and_valued_switches_say_so
    %w[--trust-sender --insecure-links --confine-root=/x --debug=ALL --stderr=all
      --outbuf=x --compress-threads=x].each do |word|
      assert_raises(UsageError) { Command.parse([word, "src/", "host:dest"]) }
    end
    assert_raises(UsageError) { Command.parse(%w[--old-args src/ host:dest]) }
    assert_raises(UsageError) { Command.parse(%w[--old-args --no-old-args src/ host:dest]) }
    assert_raises(UsageError) { Command.parse(%w[--no-old-args --old-args src/ host:dest]) }
  end

  # `--no-old-args` is the default this port always keeps, so it is taken and
  # changes nothing: the peer is not told about it (as stock does, measured), and
  # a push and a pull both complete.
  def test_no_old_args_is_taken_and_not_sent
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--no-old-args", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        refute_includes File.read(log), "old-args"
      end

      FileUtils.rm_rf(dest)
      Dir.mkdir(dest)
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--no-old-args", "-e", program, "host:#{source}/", dest])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        refute_includes File.read(log), "old-args"
      end
    end
  end

  # The `--debug` forms that ask for no output are taken, and the transfer runs
  # with nothing printed, as stock prints nothing for them (measured).
  def test_debug_forms_that_ask_for_nothing_print_nothing
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-a", "--debug=NONE,FLIST0", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
      assert_equal "", output
    end
  end

  # The switches this port cannot do are refused by name before anything is
  # spawned, whichever spelling they came in (`-N` is the short form).
  def test_switches_this_port_cannot_do_are_refused_by_name
    %w[--crtimes -N --copy-devices --write-devices --address=1.2.3.4 --port=873
      --sockopts=SO_KEEPALIVE --early-input=/x --no-motd --password-file=/x].each do |word|
      error = assert_raises(UsageError) { Command.parse([word, "src/", "host:dest"]) }
      assert_includes error.message.to_s, "is refused", word
    end
  end

  # `-U` is carried by the file list in both directions, so the peer is told
  # about it whichever way the transfer runs.
  def test_atimes_travel_in_both_directions
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "-U", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_match(/ -[A-Za-z]*U/, File.read(log))
      end

      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "-U", "-e", program, "host:#{source}/", dest])

        assert_equal 0, status, diagnostics
        assert_match(/ -[A-Za-z]*U/, File.read(log))
      end
    end
  end

  # `--append` is the receiving side's. A destination that already holds the
  # start of a file keeps it and the rest arrives, and the peer is told.
  def test_append_reaches_a_push_and_completes_a_partial_file
    with_trees do |source, dest, program|
      partial = File.join(dest, "sub", "nested.txt")
      Dir.mkdir_p(File.dirname(partial))
      File.write(partial, File.read(File.join(source, "sub", "nested.txt"))[0, 200])

      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--append", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_includes File.read(log), "--append"
      end
    end
  end

  # `--append-verify` is the stronger spelling of the same mode, which stock
  # writes as a repeated `--append` on the peer's command line.
  def test_append_verify_is_written_twice
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--append-verify", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_includes File.read(log), "--append --append"
      end
    end
  end

  # `--delay-updates` is the receiving side's: it is told on a push and a pull
  # sends nothing about it.
  def test_delay_updates_reaches_a_receiving_peer
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--delay-updates", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_includes File.read(log), "--delay-updates"
      end
    end
  end

  # `--mkpath` makes the destination's missing directories, and the peer is
  # told when it receives.
  def test_mkpath_creates_the_destination_path
    with_trees do |source, dest, program|
      target = File.join(dest, "made", "here")

      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--mkpath", "-e", program, "#{source}/", "host:#{target}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, target
        assert_includes File.read(log), "--mkpath"
      end
    end
  end

  # `--super` is written for a receiving peer, which then attempts the super-user
  # work it would otherwise skip.
  def test_super_reaches_a_receiving_peer
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--super", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_includes File.read(log), "--super"
      end
    end
  end

  # `--modify-window` is one number both ends read, so the peer is told it.
  def test_modify_window_reaches_the_peer
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--modify-window=2", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_includes File.read(log), "--modify-window=2"
      end
    end
  end

  # `--usermap`, `--groupmap` and `--chown` are written for the receiving peer,
  # and `--chown=U:G` is the two maps with `*` as the name.
  def test_id_maps_reach_a_receiving_peer
    uid = LibC.geteuid.to_s
    gid = LibC.getegid.to_s
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--chown=#{uid}:#{gid}", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_includes File.read(log), "*:#{uid}"
        assert_includes File.read(log), "*:#{gid}"
      end

      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--usermap=#{uid}:#{uid}", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_includes File.read(log), "--usermap=#{uid}:#{uid}"
      end
    end
  end

  # `-F` is a filter on this side, so it changes what is sent: the `.rsync-filter`
  # file's rules apply, and a second `-F` keeps that file out too.
  def test_filter_merge_applies_the_rsync_filter_files
    with_trees do |source, dest, program|
      File.write(File.join(source, "sub", ".rsync-filter"), "- nested.txt\n")

      status, _, diagnostics = run_cli(
        ["-a", "-F", "-e", program, "#{source}/", "host:#{dest}"])
      assert_equal 0, status, diagnostics
      refute File.file?(File.join(dest, "sub", "nested.txt"))
      assert File.file?(File.join(dest, "sub", ".rsync-filter"))

      FileUtils.rm_rf(dest)
      Dir.mkdir(dest)
      status, _, diagnostics = run_cli(
        ["-a", "-FF", "-e", program, "#{source}/", "host:#{dest}"])
      assert_equal 0, status, diagnostics
      refute File.file?(File.join(dest, "sub", ".rsync-filter"))
    end
  end

  # `-y` is a basis search the peer makes, so the peer is told the letter.
  def test_fuzzy_reaches_the_peer
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "-y", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_match(/ -[A-Za-z]*y/, File.read(log))
      end
    end
  end

  # `--info=stats` prints the same report `--stats` does, on this side.
  def test_info_stats_prints_the_stats_report
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-a", "--info=stats", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_includes output, "Number of files:"
    end
  end
end

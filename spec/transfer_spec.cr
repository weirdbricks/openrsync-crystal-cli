require "./spec_helper"

# The command end to end, with a stand-in for ssh that joins the remote words
# with spaces and hands them to a shell -- exactly what ssh does with a remote
# command. The peer is stock rsync, so a passing spec means the protocol
# survived the round trip, and nothing here needs a network.
class TransferTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # An older copy of the nested file at the destination, changed in its first
  # line, so a transfer matches most of it.
  private def seed_older_copy(dest : String) : Nil
    target = File.join(dest, "sub", "nested.txt")
    Dir.mkdir_p(File.dirname(target))
    File.write(target, "changed line\n" + "nested line\n" * 63)
    old = Time.unix(1_600_000_000)
    File.utime(old, old, target)
  end

  def test_a_push_reaches_stock_rsync_through_the_remote_shell
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  def test_a_pull_reaches_stock_rsync_through_the_remote_shell
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  # `--protocol` has to reach the handshake, not just the parser: at 31 stock
  # rsync's newer list and channel forms are in play, so a green run means the
  # option really changed the transfer. Only 31 is asked for because the suite
  # pins rsync 3.5, which announces 32.
  def test_a_push_at_a_newer_protocol_still_interoperates
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--protocol=31", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  def test_a_pull_at_a_newer_protocol_still_interoperates
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--protocol=31", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  # `-z` raises the protocol to 30 on its own, so the name lists are negotiated
  # and the token stream is deflated; stock rsync is the reference both ways.
  def test_a_compressed_push_reaches_stock_rsync
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "-z", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  def test_a_compressed_pull_reaches_stock_rsync
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "-z", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  # Below protocol 30 nothing is negotiated: `-z` is the legacy `zlib` stream,
  # which both ends write with no name list. Both directions at 27, 28 and 29,
  # with an older copy of a nested file at the destination so matched data
  # reaches the compressor's dictionary on both ends.
  def test_a_compressed_transfer_below_protocol_30_reaches_stock_rsync
    [27, 28, 29].each do |protocol|
      with_trees do |source, dest, program|
        seed_older_copy(dest)
        status, _, diagnostics = run_cli(
          ["-a", "-z", "--protocol=#{protocol}", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
      end

      with_trees do |source, dest, program|
        seed_older_copy(dest)
        status, _, diagnostics = run_cli(
          ["-a", "-z", "--protocol=#{protocol}", "-e", program, "host:#{source}/", dest])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
      end
    end
  end

  # A named method below protocol 30 is the one the command line gave, as it is
  # above: stock rsync at 27, 28 and 29 writes the method `--compress-choice` names.
  def test_a_named_method_below_protocol_30_reaches_stock_rsync
    [{27, "zstd"}, {28, "zlibx"}, {29, "zlib"}].each do |protocol, method|
      with_trees do |source, dest, program|
        seed_older_copy(dest)
        status, _, diagnostics = run_cli(
          ["-a", "--compress-choice=#{method}", "--protocol=#{protocol}", "-e", program,
           "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
      end
    end
  end

  def test_a_named_zlibx_method_compresses_too
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--compress-choice=zlibx", "-e", program,
         "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  def test_a_compressed_push_with_the_zstd_method_reaches_stock_rsync
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--compress-choice=zstd", "-e", program,
         "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  def test_a_compressed_pull_with_the_zstd_method_reaches_stock_rsync
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--compress-choice=zstd", "-e", program,
         "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  # The other two methods reach stock rsync through the CLI as well, and so do
  # the level and the suffix list: the first two name a stream, the second two
  # ride along with it.
  def test_the_legacy_zlib_method_reaches_stock_rsync
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--compress-choice=zlib", "-e", program,
         "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  def test_an_lz4_push_reaches_stock_rsync_when_the_library_is_there
    skip "liblz4 is not installed" unless Core::Lz4.available?

    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--compress-choice=lz4", "-e", program,
         "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  def test_a_compress_level_reaches_stock_rsync
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "-z", "--compress-level=9", "-e", program,
         "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  # A zlib level of zero is "no compression" on both ends, so the flag pair
  # still moves the tree unchanged.
  def test_a_zero_compress_level_still_moves_the_tree
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "-z", "--compress-level=0", "-e", program,
         "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  def test_a_skip_compress_list_reaches_a_sending_peer
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "-z", "--skip-compress=gz/jpg", "-e", program,
         "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  # Stock's answer to a version it cannot speak is a protocol incompatibility
  # (measured at 19: exit 2), so the refusal exits 2 rather than 1.
  def test_a_protocol_outside_the_range_is_a_protocol_error
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--protocol=99", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 2, status
      assert_includes diagnostics, "not one this port speaks"
    end
  end

  # The remote path is a remote word, so a space in it survives only because
  # the core quoted it before the stand-in's shell split the command.
  def test_a_remote_path_with_a_space_survives_the_split
    with_trees do |source, dest, program|
      spaced = "#{dest} with space"
      status, _, diagnostics = run_cli(
        ["-a", "-e", program, "#{source}/", "host:#{spaced}"])

      assert_equal 0, status, diagnostics
      assert_same_tree source, spaced
    end
  end

  def test_an_exclusion_keeps_a_file_out_of_the_list
    with_trees do |source, dest, program|
      File.write(File.join(source, "skip.tmp"), "junk\n")
      status, _, diagnostics = run_cli(
        ["-a", "--exclude=*.tmp", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "hello.txt"))
      refute File.exists?(File.join(dest, "skip.tmp"))
    end
  end

  def test_files_from_sends_only_the_names_it_lists
    with_trees do |source, dest, program|
      list = File.join(File.dirname(source), "list.txt")
      File.write(list, "hello.txt\n")

      status, _, diagnostics = run_cli(
        ["-a", "--files-from=#{list}", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "hello.txt"))
      refute File.exists?(File.join(dest, "sub"))
    end
  end

  def test_itemize_reports_the_receiving_side_of_a_pull
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-a", "-i", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert_includes output, "hello.txt"
      assert_match(/^>f/, output)
    end
  end

  def test_stats_reports_what_moved
    with_trees do |source, dest, program|
      status, output, _ = run_cli(
        ["-a", "--stats", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status
      assert_includes output, "Number of files:"
      assert_includes output, "sent "
    end
  end

  # A peer that ran and then failed is its own status, not ours to rewrite:
  # 255 is ssh's own failure and everything else is the remote's answer.
  def test_a_peer_status_is_passed_through
    with_trees do |source, dest, _|
      failing = script(File.dirname(source), "#!/bin/sh\nexit 7\n")

      status, _, _ = run_cli(["-a", "-e", failing, "#{source}/", "host:#{dest}"])

      assert_equal 7, status
    end
  end

  # A peer that died before the session produced nothing to report, so no
  # stats are printed even when they were asked for.
  def test_stats_are_silent_when_the_peer_died
    with_trees do |source, dest, _|
      failing = script(File.dirname(source), "#!/bin/sh\nexit 7\n")

      status, output, _ = run_cli(
        ["-a", "--stats", "-e", failing, "#{source}/", "host:#{dest}"])

      assert_equal 7, status
      assert_empty output
    end
  end

  def test_an_ssh_style_failure_keeps_its_255
    with_trees do |source, dest, _|
      refusing = script(File.dirname(source),
        "#!/bin/sh\necho 'Permission denied (publickey).' >&2\nexit 255\n")

      status, _, diagnostics = run_cli(
        ["-a", "-e", refusing, "#{source}/", "host:#{dest}"])

      assert_equal 255, status
      assert_includes diagnostics, "Permission denied"
    end
  end
end

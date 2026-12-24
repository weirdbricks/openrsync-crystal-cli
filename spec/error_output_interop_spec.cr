require "./spec_helper"

# What a failed transfer says on stderr, against a real stock `rsync --server`.
# Each error is printed once: the peer's own lines arrive either on its stderr
# (protocol 29 and up, shown as ssh passes them) or on the wire (below 29, kept
# by the core and printed here), and the closing line is printed once at the
# end, as stock prints it.
class ErrorOutputInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  CLOSING = "openrsync-crystal-cli error: some files/attrs were not transferred " \
            "(see previous errors) (code 23)"

  # The default protocol sends the peer's error on the wire.
  def test_a_pull_error_from_the_peer_is_printed_once_on_the_wire
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "-e", program, "host:#{source}/gone.txt", dest])

      assert_equal 23, status, diagnostics
      assert_equal 1, diagnostics.scan("link_stat").size, diagnostics
      assert_includes diagnostics, "rsync: [sender] link_stat"
      assert_equal 1, diagnostics.scan(CLOSING).size, diagnostics
    end
  end

  # From protocol 29 the same line comes on the peer's stderr, which the
  # transport already passes through, so it must not be printed a second time.
  def test_a_pull_error_from_the_peer_is_printed_once_on_its_stderr
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--protocol=29", "-e", program, "host:#{source}/gone.txt", dest])

      assert_equal 23, status, diagnostics
      assert_equal 1, diagnostics.scan("link_stat").size, diagnostics
      assert_equal 1, diagnostics.scan(CLOSING).size, diagnostics
    end
  end

  # `-q` silences what is not an error, and an error is still printed.
  def test_quiet_still_prints_the_peer_error
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "-q", "-e", program, "host:#{source}/gone.txt", dest])

      assert_equal 23, status, diagnostics
      assert_equal 1, diagnostics.scan("link_stat").size, diagnostics
    end
  end

  # A rule file named on the command line that cannot be read is stock's
  # RERR_FILEIO, and it is a run's failure rather than a command-line one, so
  # no "Try" line follows it.
  def test_an_unreadable_exclude_file_exits_11_without_a_try_line
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--exclude-from=#{source}/nope", "-e", program, "host:#{source}/", dest])

      assert_equal 11, status, diagnostics
      refute_includes diagnostics, "Try "
    end
  end

  # A filter rule that does not parse is a syntax error, as stock says (exit 1).
  def test_a_bad_filter_rule_exits_1
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--filter=zz zz", "-e", program, "host:#{source}/", dest])

      assert_equal 1, status, diagnostics
      assert_includes diagnostics, "no rule command"
    end
  end

  # An unreadable file on this side is a push's error, printed by the sender
  # itself once and not again through the wire.
  def test_a_push_error_on_this_side_is_printed_once
    skip "a root user reads an unreadable file" if LibC.getuid == 0

    with_trees do |source, dest, program|
      unreadable = File.join(source, "hello.txt")
      File.chmod(unreadable, 0o000)
      begin
        status, _, diagnostics = run_cli(
          ["-a", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 23, status, diagnostics
        assert_equal 1, diagnostics.scan("send_files failed to open").size, diagnostics
        assert_equal 1, diagnostics.scan(CLOSING).size, diagnostics
      ensure
        File.chmod(unreadable, 0o644)
      end
    end
  end

  # A push names each source it could not find or enter, in stock's words.
  def test_a_push_names_a_source_that_is_not_there
    {"gone" => %(link_stat ), "no/such" => %(change_dir ), "gone/" => %(change_dir )}.each do |name, call|
      with_trees do |source, dest, program|
        args = call.starts_with?("change") ? ["--ignore-missing-args"] : [] of String
        status, _, diagnostics = run_cli(
          args + ["-r", "-e", program, "#{source}/hello.txt", "#{source}/#{name}", "host:#{dest}"])

        assert_equal 23, status, diagnostics
        assert_equal 1, diagnostics.scan("[sender] #{call}").size, diagnostics
        assert File.exists?(File.join(dest, "hello.txt"))
      end
    end
  end

  # `--no-dirs` leaves a listed directory out of a push, and says so on stdout.
  def test_a_push_says_which_listed_directory_it_skips
    with_trees do |source, dest, program|
      list = File.join(File.dirname(source), "names")
      File.write(list, "sub\n")
      status, output, _ = run_cli(
        ["--no-dirs", "--files-from=#{list}", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status
      assert_includes output, "skipping directory sub"
      refute File.exists?(File.join(dest, "sub"))
    end
  end
end

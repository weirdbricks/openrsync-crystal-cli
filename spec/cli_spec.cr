require "./spec_helper"

# What the command does with a command line it cannot run. Every one of these
# is refused before a single byte reaches a peer, which is why they cost
# nothing to test here.
class CLITest < Minitest::Test
  include CLIHelpers

  def test_help_goes_to_stdout_and_succeeds
    status, output, diagnostics = run_cli(%w[--help])

    assert_equal 0, status
    assert_includes output, "usage: openrsync-crystal-cli"
    assert_empty diagnostics
  end

  # Stock prints its table and exits 0 before it reads another word; a word
  # before it that does not parse is still an error (measured).
  def test_debug_help_prints_a_placeholder_and_succeeds
    [%w[--debug=HELP], %w[--debug=help0], %w[--debug=FLIST2 --debug=HELP --frobnicate]].each do |words|
      status, output, diagnostics = run_cli(words)

      assert_equal 0, status
      assert_includes output, "no --debug output yet"
      assert_empty diagnostics
    end

    status, output, _ = run_cli(["--debug=BOGUS,HELP"])
    assert_equal 1, status
    assert_empty output
  end

  # The range and the default are both named, because `--protocol` can move
  # within the range and a caller reading `--version` should see what it may
  # ask for without running `--help`.
  def test_version_names_the_protocol
    status, output, _ = run_cli(%w[--version])

    assert_equal 0, status
    assert_includes output, "openrsync-crystal-cli 0.2.0"
    assert_includes output, "protocol 27..33"
    assert_includes output, "default 32"
  end

  def test_an_unknown_switch_is_a_syntax_error
    status, _, diagnostics = run_cli(%w[--frobnicate src/ dest])

    assert_equal 1, status
    assert_includes diagnostics, "unknown option --frobnicate"
  end

  # A bare `host:path` on both sides has no peer in the middle; the core is a
  # client, so there is nothing here to be the server.
  def test_two_local_ends_are_refused_for_now
    status, _, diagnostics = run_cli(%w[src/ dest])

    assert_equal 1, status
    assert_includes diagnostics, "both ends are local"
  end

  # One remote operand is a listing (`ListInteropTest`); one local operand has no
  # peer to list it, and no operand at all is a usage error.
  def test_a_single_local_operand_is_refused
    status, _, diagnostics = run_cli(%w[src/])

    assert_equal 1, status
    assert_includes diagnostics, "both ends are local"
  end

  def test_no_operand_is_refused
    status, _, diagnostics = run_cli([] of String)

    assert_equal 1, status
    assert_includes diagnostics, "a source and a destination are required"
  end

  # The status follows the class the core raised, never its words: each of
  # these is the status stock gives the same refusal.
  def test_a_core_error_takes_the_status_of_its_class
    assert_equal 4, CLI.core_status(Core::RefusedName.new("name"))
    assert_equal 11, CLI.core_status(Core::Rules::RuleFileError.new("exclude file"))
    assert_equal 1, CLI.core_status(Core::FilterError.new("zz zz"))
    assert_equal 12, CLI.core_status(Core::StreamError.new("stream"))
    assert_equal 2, CLI.core_status(Core::ProtocolError.new("peer"))
    assert_equal 2, CLI.core_status(Core::Error.new("plain"))
  end

  def test_two_remote_ends_are_refused
    status, _, diagnostics = run_cli(%w[one.org:/a two.org:/b])

    assert_equal 1, status
    assert_includes diagnostics, "both source and destination cannot be remote"
  end

  def test_a_pull_cannot_mix_remote_and_local_sources
    status, _, diagnostics = run_cli(%w[one.org:/a local/ dest])

    assert_equal 1, status
    assert_includes diagnostics, "cannot mix remote and local sources"
  end

  def test_two_hosts_in_one_command_are_refused
    status, _, diagnostics = run_cli(%w[one.org:/a two.org:/b dest])

    assert_equal 1, status
    assert_includes diagnostics, "different remote host"
  end

  # The destination is one remote word, so a daemon module form is refused by
  # name instead of being read as a path on a host called `one.org:`.
  def test_a_daemon_endpoint_is_refused
    status, _, diagnostics = run_cli(%w[src/ one.org::module])

    assert_equal 1, status
    assert_includes diagnostics, "daemon mode is not supported"
  end

  # The change flags a push's item lines come from travel from protocol 29, so
  # a push that names a lower protocol and asks for lines is refused before
  # anything is spawned.
  def test_itemize_on_a_push_below_protocol_29_is_refused
    status, _, diagnostics = run_cli(%w[-i --protocol=28 src/ one.org:/dest])

    assert_equal 1, status
    assert_includes diagnostics, "--protocol=28 cannot itemize a push"
  end

  def test_files_from_needs_exactly_one_source
    status, _, diagnostics = run_cli(%w[--files-from=list one/ two/ one.org:/dest])

    assert_equal 1, status
    assert_includes diagnostics, "needs exactly one source"
  end

  # A list this side opens is read before anything is spawned, so a missing one
  # is the command's failure: a message and rsync's exit 1, not a backtrace.
  def test_a_missing_files_from_list_is_a_message
    status, _, diagnostics = run_cli(%w[--files-from=no-such-list src/ host:dest])

    assert_equal 1, status
    assert_includes diagnostics, "openrsync-crystal-cli: "
    assert_includes diagnostics, "failed to open files-from file no-such-list: No such file or directory"
  end

  # The ssh record validates its own words, and a bad one is still the
  # caller's command line rather than a failed transfer.
  def test_a_bad_ssh_word_is_a_syntax_error
    status, _, diagnostics = run_cli(["-e", "-p 2222", "src/", "one.org:/dest"])

    assert_equal 1, status
    assert_includes diagnostics, "starts with '-'"
  end
end

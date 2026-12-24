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

  # The range and the default are both named, because `--protocol` can move
  # within the range and a caller reading `--version` should see what it may
  # ask for without running `--help`.
  def test_version_names_the_protocol
    status, output, _ = run_cli(%w[--version])

    assert_equal 0, status
    assert_includes output, "openrsync-crystal-cli 0.1.0"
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

  # `-i` is the receiving side's report and the peer has no way to send it
  # back, so a push that asked for one would silently print nothing.
  def test_itemize_on_a_push_is_refused
    status, _, diagnostics = run_cli(%w[-i src/ one.org:/dest])

    assert_equal 1, status
    assert_includes diagnostics, "itemizes the receiving side"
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
    assert_includes diagnostics, "no-such-list"
  end

  # The ssh record validates its own words, and a bad one is still the
  # caller's command line rather than a failed transfer.
  def test_a_bad_ssh_word_is_a_syntax_error
    status, _, diagnostics = run_cli(["-e", "-p 2222", "src/", "one.org:/dest"])

    assert_equal 1, status
    assert_includes diagnostics, "starts with '-'"
  end
end

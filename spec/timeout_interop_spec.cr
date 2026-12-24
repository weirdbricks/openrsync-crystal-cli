require "./spec_helper"

# `--timeout=N` against a stock `rsync --server`, and against a peer that stops
# answering. Stock 3.5.0 was measured the same way: a stalled push or pull ends
# after N seconds with its own "io timeout" line and status 30, and its command
# line carries `--timeout=N` (only a nonzero value is sent).
class TimeoutInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # A stand-in that takes the host and then never answers.
  STALL_STAND_IN = "#!/bin/sh\nshift\nexec sleep 30\n"

  # A peer that stops answering ends the run at N seconds with stock's two lines
  # and status 30, both for a pull (this side receives) and a push (this side
  # sends).
  def test_a_stalled_pull_exits_30_at_the_deadline
    with_trees(STALL_STAND_IN) do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--timeout=2", "-e", program, "host:#{source}/", dest])

      assert_equal 30, status, diagnostics
      assert_includes diagnostics, "[Receiver] io timeout after 2 seconds -- exiting"
      assert_includes diagnostics, "error: timeout in data send/receive (code 30)"
    end
  end

  def test_a_stalled_push_exits_30_at_the_deadline
    with_trees(STALL_STAND_IN) do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--timeout=2", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 30, status, diagnostics
      assert_includes diagnostics, "[sender] io timeout after 2 seconds -- exiting"
      assert_includes diagnostics, "error: timeout in data send/receive (code 30)"
    end
  end

  # The peer is told the deadline on its command line, as stock tells it.
  def test_the_peer_is_told_the_timeout
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--timeout=5", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_includes File.read(log), "--timeout=5"
      end
    end
  end

  # Zero and `--no-timeout` mean no deadline, which is what an unnamed run is,
  # so neither reaches the peer's command line.
  def test_zero_and_no_timeout_send_nothing
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--timeout=0", "-e", program, "#{source}/", "host:#{dest}"])
        assert_equal 0, status, diagnostics
        refute_includes File.read(log), "--timeout"

        File.write(log, "")
        status, _, diagnostics = run_cli(
          ["-a", "--no-timeout", "-e", program, "#{source}/", "host:#{dest}"])
        assert_equal 0, status, diagnostics
        refute_includes File.read(log), "--timeout"
      end
    end
  end

  def test_a_timeout_that_is_not_a_number_is_a_usage_error
    error = assert_raises(UsageError) { Command.parse(%w[--timeout=soon src/ dest]) }
    assert_includes error.message.to_s, "--timeout"
  end
end

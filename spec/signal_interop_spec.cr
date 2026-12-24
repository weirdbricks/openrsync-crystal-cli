require "./spec_helper"

# A run stopped by INT, TERM or HUP, against a real stock `rsync --server`. The
# peer is throttled with `--bwlimit`, so the transfer is still in progress when
# the signal comes: the spec waits until partial data is on disk, then signals
# this process the way a terminal's Ctrl-C would. Stock rsync 3.5.0 was measured
# the same way: exit 20, and the partial file kept only with `--partial`.
class SignalInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # Sends *signal* to this process once a file under *dest* holds bytes, or
  # gives up after a bounded wait so a broken run cannot hang the suite.
  private def signal_once_writing(dest : String, signal : Signal = Signal::INT) : Nil
    spawn do
      deadline = Time.instant + 20.seconds
      until partial_data?(dest) || Time.instant > deadline
        sleep 20.milliseconds
      end
      Process.signal(signal, Process.pid)
    end
  end

  private def partial_data?(dest : String) : Bool
    Dir.glob(File.join(dest, "**", "*"), match: File::MatchOptions::DotFiles).any? do |path|
      File.file?(path) && File.size(path) > 0
    end
  end

  # A few megabytes, so a throttled transfer is still writing when it is stopped.
  private def add_big_file(source : String) : Nil
    File.write(File.join(source, "big"), Random::Secure.random_bytes(4_000_000))
  end

  private def leftovers(dest : String) : Array(String)
    Dir.children(dest).reject { |name| name == "." }
  end

  def test_an_interrupted_pull_exits_20_and_keeps_nothing
    with_trees do |source, dest, program|
      add_big_file(source)
      signal_once_writing(dest)
      status, _, diagnostics = run_cli(
        ["-a", "--bwlimit=100K", "-e", program, "host:#{source}/", dest])

      assert_equal 20, status, diagnostics
      assert_equal 1, diagnostics.scan("received SIGINT, SIGTERM, or SIGHUP (code 20)").size,
        diagnostics
      refute File.exists?(File.join(dest, "big"))
      assert_empty leftovers(dest).select(&.includes?("openrsync"))
    end
  end

  # With `--partial` the bytes received so far are the destination's file, which
  # stock keeps under the name it was given.
  def test_an_interrupted_pull_keeps_the_partial_file_with_partial
    with_trees do |source, dest, program|
      add_big_file(source)
      signal_once_writing(dest)
      status, _, diagnostics = run_cli(
        ["-a", "--partial", "--bwlimit=100K", "-e", program, "host:#{source}/", dest])

      assert_equal 20, status, diagnostics
      partial = File.join(dest, "big")
      assert File.exists?(partial)
      assert File.size(partial) < 4_000_000
      assert_empty leftovers(dest).select(&.includes?("openrsync"))
    end
  end

  def test_a_terminated_push_exits_20
    with_trees do |source, dest, program|
      add_big_file(source)
      signal_once_writing(dest, Signal::TERM)
      status, _, diagnostics = run_cli(
        ["-a", "--bwlimit=100K", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 20, status, diagnostics
      refute File.exists?(File.join(dest, "big"))
    end
  end

  # The stand-in sleeps where the peer's version should come, and writes its
  # own pid where the spec can read it back.
  SLEEPING_STAND_IN = "#!/bin/sh\nshift\necho $$ > \"$OPENRSYNC_CLI_PIDFILE\"\n" \
                      "exec sleep 30\n"

  # A stop that comes before the handshake ends takes ssh with it: the run exits
  # 20 and the child is gone, where it used to be left to end by itself.
  def test_a_terminated_connect_leaves_no_ssh_child
    pid_file = File.join(Dir.tempdir, "openrsync-cli-pid-#{Random::Secure.hex(4)}")
    ENV["OPENRSYNC_CLI_PIDFILE"] = pid_file
    begin
      with_trees(SLEEPING_STAND_IN) do |source, dest, program|
        spawn do
          deadline = Time.instant + 20.seconds
          until (File.exists?(pid_file) && !File.read(pid_file).strip.empty?) ||
                Time.instant > deadline
            sleep 20.milliseconds
          end
          Process.signal(Signal::TERM, Process.pid)
        end
        status, _, diagnostics = run_cli(["-a", "-e", program, "host:#{source}/", dest])

        assert_equal 20, status, diagnostics
        pid = File.read(pid_file).strip.to_i64
        refute Process.exists?(pid)
      end
    ensure
      ENV.delete("OPENRSYNC_CLI_PIDFILE")
      File.delete(pid_file) if File.exists?(pid_file)
    end
  end
end

require "./spec_helper"

# The logging switches against a real stock `rsync --server`: what a format
# prints, what the log file holds, and the three refusals that keep a push from
# asking for a report it could not show. The peer is stock rsync through the
# same stand-in the other interop specs use.
class LoggingInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # `--out-format` shapes the line a receiving side prints per item, and naming
  # it is enough to ask for those lines: `-i` is not needed beside it.
  def test_a_pull_prints_the_format_it_was_given
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-a", "--out-format=%o %n", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert_includes output, "recv hello.txt"
      assert_same_tree source, dest
    end
  end

  # `-h` among other words is rsync's human-readable switch, so `-avh` moves
  # the same files as `-av`; the core does not format sizes in units yet, which
  # the summary shows as plain counts.
  def test_h_among_other_switches_leaves_the_transfer_running
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-avh", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  # The log file is the receiving side's, and its lines are shaped by
  # `--log-file-format` rather than by `--out-format`: that split is rsync's own.
  def test_a_pull_writes_the_log_file_in_its_own_format
    with_trees do |source, dest, program|
      log = File.join(File.dirname(source), "transfer.log")

      status, _, diagnostics = run_cli(
        ["-a", "--log-file=#{log}", "--log-file-format=%o %n", "-e", program,
         "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      text = File.read(log)
      assert_includes text, "recv hello.txt"
      assert_includes text, "hello.link"
    end
  end

  # A format this port cannot fill is refused at parse time, so nothing is
  # spawned and the sink stays exactly as it was.
  def test_a_refused_format_never_reaches_a_peer
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-a", "--out-format=%Z", "-e", program, "host:#{source}/", dest])

      assert_equal 1, status
      assert_empty output
      assert_includes diagnostics, "--out-format"
      assert_empty Dir.children(dest)
    end
  end

  # A push's reports are the remote receiver's, and the core has no channel for
  # them at protocol 27, so asking for one is refused by name rather than
  # silently printing nothing.
  def test_a_push_refuses_the_itemized_report
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "-i", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 1, status
      assert_includes diagnostics, "-i itemizes the receiving side"
      assert_empty Dir.children(dest)
    end
  end

  def test_a_push_refuses_the_out_format
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--out-format=%i %n", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 1, status
      assert_includes diagnostics, "--out-format"
      assert_includes diagnostics, "cannot send back yet"
      assert_empty Dir.children(dest)
    end
  end

  def test_a_push_refuses_the_log_file
    with_trees do |source, dest, program|
      log = File.join(File.dirname(source), "push.log")

      status, _, diagnostics = run_cli(
        ["-a", "--log-file=#{log}", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 1, status
      assert_includes diagnostics, "--log-file"
      assert_includes diagnostics, "cannot be written here yet"
      refute File.exists?(log)
      assert_empty Dir.children(dest)
    end
  end
end

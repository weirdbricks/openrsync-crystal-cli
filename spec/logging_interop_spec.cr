require "./spec_helper"

# The logging switches against a real stock `rsync --server`: what a format
# prints and what the log file holds on a pull, and a format this port cannot
# fill. A push's reports are in push_itemize_interop_spec.cr. The peer is stock
# rsync through the same stand-in the other interop specs use.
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

  # A pull's format without `%i` leaves out a file whose mode alone moved, and
  # names the directory whose mode moved (measured with stock 3.5.0).
  def test_a_pull_format_without_i_leaves_out_a_file_whose_only_change_is_its_mode
    with_trees do |source, dest, program|
      first, _, diagnostics = run_cli(["-a", "-e", program, "host:#{source}/", dest])
      assert_equal 0, first, diagnostics
      File.chmod(File.join(dest, "sub", "nested.txt"), 0o600)
      File.chmod(File.join(dest, "sub"), 0o700)

      status, output, diagnostics = run_cli(
        ["-a", "--out-format=%n", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert_equal "sub/\n", output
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

  # The log file of a pull opens with the line stock's receiver writes first and
  # closes with the byte counts line stock writes last, without `-v`.
  def test_a_pull_log_file_opens_and_closes_as_stock_does
    with_trees do |source, dest, program|
      log = File.join(File.dirname(source), "pull.log")

      status, _, diagnostics = run_cli(
        ["-a", "--log-file=#{log}", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      texts = File.read(log).lines.map(&.split("] ", 2).last.chomp)
      assert_equal "receiving file list", texts.first
      assert texts.last.starts_with?("sent "), texts.last
      assert_includes texts.last, "  total size "
      refute_includes texts.last, "bytes/sec"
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
end

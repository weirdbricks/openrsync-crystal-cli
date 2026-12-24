require "./spec_helper"

# The size switches against a real stock `rsync --server`: what a size means
# when it decides which files move, and what a rate reaches the peer as. Each
# expectation was measured off rsync 3.5.0 (`--max-size=1KB` keeps a 1000-byte
# file and drops a 1010-byte one; `--bwlimit=1000` is sent as `--bwlimit=1000`).
class SizeInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # `KB` is a thousand bytes, so a 1010-byte file is over the limit and a
  # 1000-byte one is not: the sizes are the core's, read the way rsync reads them.
  def test_max_size_in_decimal_kilobytes_keeps_the_file_at_the_limit
    with_trees do |source, dest, program|
      File.write(File.join(source, "at-limit"), "x" * 1000)
      File.write(File.join(source, "over-limit"), "x" * 1010)

      status, _, diagnostics = run_cli(
        ["-a", "--max-size=1KB", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "at-limit"))
      refute File.exists?(File.join(dest, "over-limit"))
    end
  end

  # A bare `--bwlimit` number is KiB a second, and the peer is told the same
  # number of KiB rsync would tell it.
  def test_bwlimit_reaches_the_peer_in_kib
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--bwlimit=1000", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_includes File.read(log), "--bwlimit=1000"
      end
    end
  end
end

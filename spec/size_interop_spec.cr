require "./spec_helper"

# The size switches against a real stock `rsync --server`: what a rate reaches
# the peer as. The expectation was measured off rsync 3.5.0 (`--bwlimit=1000`
# is sent as `--bwlimit=1000`).
class SizeInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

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

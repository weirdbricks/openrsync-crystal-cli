require "./spec_helper"

# `--max-delete` against a real stock `rsync --server`. Stock settles on exit 25
# when deletions were held back, after the errors (23) and the vanished files
# (24) that outrank it, and it says how many were skipped. A negative limit is a
# limit of nothing: every deletion is held back (measured at protocol 27 and 29
# in both directions).
class MaxDeleteInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # Three names the transfer does not send, so `--delete` has three deletions.
  private def add_extras(dest : String) : Nil
    %w[extra1 extra2 extra3].each { |name| File.write(File.join(dest, name), "old\n") }
  end

  private def extras_left(dest : String) : Int32
    %w[extra1 extra2 extra3].count { |name| File.exists?(File.join(dest, name)) }
  end

  def test_a_pull_held_back_by_the_limit_exits_25_and_says_so
    with_trees do |source, dest, program|
      add_extras(dest)
      status, _, diagnostics = run_cli(
        ["-a", "--delete", "--max-delete=1", "-e", program, "host:#{source}/", dest])

      assert_equal 25, status, diagnostics
      assert_equal 1, diagnostics.scan("Deletions stopped due to --max-delete limit (2 skipped)").size,
        diagnostics
      assert_equal 2, extras_left(dest)
    end
  end

  # A push's notice comes from the receiving peer: on stderr at the default
  # protocol, and on stdout below 29, where stock's client prints it (measured).
  def test_a_push_held_back_by_the_limit_exits_25_and_says_so
    {[] of String => false, ["--protocol=27"] => true}.each do |protocol, on_output|
      with_trees do |source, dest, program|
        add_extras(dest)
        status, output, diagnostics = run_cli(
          protocol + ["-a", "--delete", "--max-delete=1", "-e", program,
                      "#{source}/", "host:#{dest}"])

        assert_equal 25, status, diagnostics
        notice = "Deletions stopped due to --max-delete limit (2 skipped)"
        assert_equal on_output ? 1 : 0, output.scan(notice).size, output
        assert_equal on_output ? 0 : 1, diagnostics.scan(notice).size, diagnostics
        assert_equal 2, extras_left(dest)
      end
    end
  end

  def test_a_negative_limit_deletes_nothing_and_exits_25
    with_trees do |source, dest, program|
      add_extras(dest)
      status, _, diagnostics = run_cli(
        ["-a", "--delete", "--max-delete=-1", "-e", program, "host:#{source}/", dest])

      assert_equal 25, status, diagnostics
      assert_includes diagnostics, "(3 skipped)"
      assert_equal 3, extras_left(dest)
    end
  end

  # A name that is missing on the peer is 23, and it stops the receiving side's
  # deletions altogether (stock sets IOERR_GENERAL), so the limit is never
  # reached and nothing is reported as held back (measured).
  def test_a_missing_name_stops_deletions_and_exits_23
    with_trees do |source, dest, program|
      add_extras(dest)
      status, _, diagnostics = run_cli(
        ["-a", "--delete", "--max-delete=1", "-e", program,
         "host:#{source}/hello.txt", "host:#{source}/gone.txt", dest])

      assert_equal 23, status, diagnostics
      refute_includes diagnostics, "Deletions stopped"
      assert_equal 3, extras_left(dest)
    end
  end
end

require "./spec_helper"

# `-v` and `-vv` against a stock `rsync --server` (issue 13): the names a run
# moves, the deletions, the list's header line, the directories and specials a
# run skips, the closing summary, and what `-vv` adds. The lines are stock's
# own, measured with the same fixture; the byte counts and rates are not
# compared, because they depend on the command line each side sends.
class VerboseInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # The names of a push of the whole fixture into an empty destination, in the
  # order stock prints them at protocol 32 (with incremental recursion).
  NEW_NAMES = <<-TEXT
    empty.txt
    hello.link -> hello.txt
    hello.txt
    sub/
    sub/nested.txt
    sub/deep/
    sub/deep/more.txt
    TEXT

  # The closing summary: a blank line, the bytes each way, the total size and
  # the speedup, with ` (DRY RUN)` after the speedup for a dry run.
  private def assert_summary(output : String, note : String = "") : Nil
    pattern = /\n\nsent [\d,]+ bytes  received [\d,]+ bytes  [\d,.]+ bytes\/sec\ntotal size is [\d,]+  speedup is [\d.,]+#{Regex.escape(note)}\n\z/
    assert_match(pattern, output)
  end

  def test_v_names_each_name_a_push_sends_under_the_list_header
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-av", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert output.starts_with?("sending incremental file list\n#{NEW_NAMES}\n"), output
      assert_summary(output)
    end
  end

  def test_v_names_each_name_a_pull_receives_under_its_header
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-av", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert output.starts_with?("receiving incremental file list\n#{NEW_NAMES}\n"), output
      assert_summary(output)
    end
  end

  def test_a_dry_run_says_so_on_the_summary
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-avn", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_includes output, "hello.txt\n"
      assert_summary(output, " (DRY RUN)")
      assert_empty Dir.children(dest)
    end
  end

  def test_v_names_a_deletion_before_the_transfer
    with_trees do |source, dest, program|
      first, _, diagnostics = run_cli(["-a", "-e", program, "#{source}/", "host:#{dest}"])
      assert_equal 0, first, diagnostics
      File.write(File.join(dest, "extra.txt"), "extra\n")

      status, output, diagnostics = run_cli(
        ["-av", "--delete", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert output.starts_with?("sending incremental file list\ndeleting extra.txt\n"), output
    end
  end

  # Without `-l` a link is a non-regular file to this side, which stock names
  # with or without `-v`; `-q` silences it.
  def test_a_pull_names_a_skipped_link_with_or_without_v_and_not_under_q
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-r", "-e", program, "host:#{source}/", dest])
      assert_equal 0, status, diagnostics
      assert_includes output, "skipping non-regular file \"hello.link\"\n"

      quiet, quiet_output, diagnostics = run_cli(
        ["-rq", "-e", program, "host:#{source}/", File.join(dest, "again")])
      assert_equal 0, quiet, diagnostics
      refute_includes quiet_output, "skipping"
    end
  end

  # A directory argument that neither recursion nor `-d` walks is named, by the
  # client sender and by the remote sender of a pull, as stock names it.
  def test_a_directory_without_r_is_named_as_skipped
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-v", "-e", program, "#{source}/", "host:#{dest}"])
      assert_equal 0, status, diagnostics
      assert output.starts_with?("skipping directory .\n"), output

      status, output, diagnostics = run_cli(
        ["-v", "-e", program, "host:#{source}/", dest])
      assert_equal 0, status, diagnostics
      assert output.starts_with?("skipping directory .\n"), output
    end
  end

  # `-q` after `-v` is quiet: no names and no summary.
  def test_q_after_v_is_quiet
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-avq", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_empty output
      assert_same_tree source, dest
    end
  end

  # A pull into a destination that does not exist names that it made it.
  def test_v_names_a_directory_the_pull_creates
    with_trees do |source, dest, program|
      made = File.join(dest, "new")

      status, output, diagnostics = run_cli(
        ["-av", "-e", program, "host:#{source}/", made])

      assert_equal 0, status, diagnostics
      assert_includes output, "created directory #{made}\n"
    end
  end

  # `-vv` adds the names that did not change, as `NAME is uptodate`, the delta
  # line, and the delta totals a client sender prints at the end.
  def test_vv_says_what_is_uptodate_and_the_delta_totals
    with_trees do |source, dest, program|
      first, _, diagnostics = run_cli(["-a", "-e", program, "#{source}/", "host:#{dest}"])
      assert_equal 0, first, diagnostics

      status, output, diagnostics = run_cli(
        ["-avv", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_includes output, "sending incremental file list\ndelta-transmission enabled\n"
      assert_includes output, "hello.txt is uptodate\n"
      assert_match(/^total: matches=\d+  hash_hits=\d+  false_alarms=\d+ data=\d+$/m, output)
    end
  end
end

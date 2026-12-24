require "./spec_helper"

# A named source that is not there, against a real stock `rsync --server`. The
# four answers were measured off rsync 3.5.0 itself: an error status without a
# switch, silence with `--ignore-missing-args`, a deletion at the sink with
# `--delete-missing-args`, and nothing spawned at all when every source is
# missing.
class MissingArgsInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # Without a switch, a named source that is not there is the transfer's error:
  # rsync exits 23 with everything else moved, and so does this.
  def test_a_missing_source_is_a_partial_transfer_without_a_switch
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "-e", program, "#{source}/hello.txt", "#{source}/gone.txt",
         "host:#{dest}"])

      assert_equal 23, status, diagnostics
      assert File.exists?(File.join(dest, "hello.txt"))
      refute File.exists?(File.join(dest, "gone.txt"))
    end
  end

  # A source whose parent directory is missing is not a missing name: rsync
  # cannot enter that directory, so the switch does not make it silent, and the
  # transfer is still a partial one (exit 23, measured).
  def test_ignore_missing_args_does_not_hide_a_missing_parent_directory
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--ignore-missing-args", "-e", program,
         "#{source}/hello.txt", "#{source}/no/such", "host:#{dest}"])

      assert_equal 23, status, diagnostics
      assert File.exists?(File.join(dest, "hello.txt"))
    end
  end

  # `--ignore-missing-args` makes the same command line a success: the name is
  # dropped and everything else moves.
  def test_ignore_missing_args_drops_the_name_and_succeeds
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--ignore-missing-args", "-e", program,
         "#{source}/hello.txt", "#{source}/gone.txt", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "hello.txt"))
      refute File.exists?(File.join(dest, "gone.txt"))
    end
  end

  # A dropped name is never sent, so the peer has nothing to refuse: rsync's own
  # push hands its receiver a plain command line under this switch (measured),
  # and a receiving server refuses an entry of mode 0 it was not told to expect.
  def test_a_dropped_name_never_reaches_the_peer
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--ignore-missing-args", "-e", program,
           "#{source}/hello.txt", "#{source}/gone.txt", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        refute_includes File.read(log), "--delete-missing-args"
        refute_includes File.read(log), "gone.txt"
      end
    end
  end

  # Every source missing is the same silence: nothing is spawned, nothing is
  # moved, and the status is 0 — rsync's own answer, measured.
  def test_every_source_missing_spawns_nothing_and_succeeds
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, output, diagnostics = run_cli(
          ["-a", "--ignore-missing-args", "-e", program,
           "#{source}/gone.txt", "#{source}/also-gone.txt", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_empty output
        assert_empty File.read(log)
        assert_empty Dir.children(dest)
      end
    end
  end

  # `--delete-missing-args` sends the name as a deletion request, so the sink's
  # own copy goes and the run still succeeds.
  def test_delete_missing_args_deletes_the_sinks_copy
    with_trees do |source, dest, program|
      File.write(File.join(dest, "gone.txt"), "stale\n")

      status, _, diagnostics = run_cli(
        ["-a", "--delete-missing-args", "-e", program,
         "#{source}/hello.txt", "#{source}/gone.txt", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "hello.txt"))
      refute File.exists?(File.join(dest, "gone.txt"))
    end
  end

  # The deletion request is what the peer is told about, because it is the side
  # that carries it out.
  def test_the_deletion_request_travels_to_the_peer
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--delete-missing-args", "-e", program,
           "#{source}/hello.txt", "#{source}/gone.txt", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_includes File.read(log), "--delete-missing-args"
      end
    end
  end

  # A pull leaves the question to the peer, which is the side that can see the
  # names: it is told `--ignore-missing-args` and drops them itself.
  def test_a_pull_leaves_a_missing_name_to_the_peer
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--ignore-missing-args", "-e", program,
           "host:#{source}/hello.txt", "host:#{source}/gone.txt", dest])

        assert_equal 0, status, diagnostics
        assert File.exists?(File.join(dest, "hello.txt"))
        assert_includes File.read(log), "--ignore-missing-args"
      end
    end
  end
end

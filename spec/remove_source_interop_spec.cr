require "./spec_helper"

# `--remove-source-files` against a real stock `rsync --server`, both ways. The
# answers were measured off rsync 3.5.0 with the same stand-in: a push and a
# pull remove every source file that landed, keep the directories, remove a
# file the sink already held (the modern spelling), remove nothing under `-n`,
# and keep a source it could not read, with status 23.
class RemoveSourceInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # A push moves every file and removes each source file once it has landed;
  # the directories stay, as stock keeps the tree's shape.
  def test_push_removes_the_sources_that_landed
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--remove-source-files", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "sub", "nested.txt"))
      refute File.exists?(File.join(source, "hello.txt"))
      refute File.exists?(File.join(source, "sub", "nested.txt"))
      assert File.directory?(File.join(source, "sub"))
    end
  end

  # Below protocol 30 a pushing side writes unframed, whatever this option asks
  # a receiving side to report.
  def test_push_removes_the_sources_at_old_protocols
    [27, 29].each do |protocol|
      with_trees do |source, dest, program|
        status, _, diagnostics = run_cli(
          ["-a", "--remove-source-files", "--protocol=#{protocol}", "-e", program,
           "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert File.exists?(File.join(dest, "sub", "nested.txt"))
        refute File.exists?(File.join(source, "hello.txt"))
      end
    end
  end

  # A pull is the same rule with the remote end as the source: the peer removes
  # what the local receiver landed.
  def test_pull_removes_the_remote_sources_that_landed
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--remove-source-files", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "hello.txt"))
      refute File.exists?(File.join(source, "hello.txt"))
      refute File.exists?(File.join(source, "sub", "deep", "more.txt"))
      assert File.directory?(File.join(source, "sub", "deep"))
    end
  end

  # A dry run changes nothing, sources included.
  def test_dry_run_removes_nothing
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-an", "--remove-source-files", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(source, "hello.txt"))
      refute File.exists?(File.join(dest, "hello.txt"))
    end
  end

  # A source that is already up to date at the sink is still removed under the
  # modern spelling, as stock removes it (measured).
  def test_an_up_to_date_source_is_removed_too
    with_trees do |source, dest, program|
      File.write(File.join(dest, "hello.txt"), "hello\n")
      File.utime(Time.unix(1_600_000_000), Time.unix(1_600_000_000),
        File.join(source, "hello.txt"))
      File.utime(Time.unix(1_600_000_000), Time.unix(1_600_000_000),
        File.join(dest, "hello.txt"))

      status, _, diagnostics = run_cli(
        ["-a", "--remove-source-files", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      refute File.exists?(File.join(source, "hello.txt"))
    end
  end

  # A source that cannot be read is not transferred, so it is not removed; the
  # others still are, and the run ends 23 as a partial transfer does.
  def test_an_unreadable_source_is_kept
    with_trees do |source, dest, program|
      nested = File.join(source, "sub", "nested.txt")
      File.chmod(nested, 0o000)
      begin
        status, _, diagnostics = run_cli(
          ["-a", "--remove-source-files", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 23, status, diagnostics
        assert File.exists?(nested)
        refute File.exists?(File.join(source, "hello.txt"))
      ensure
        File.chmod(nested, 0o644) if File.exists?(nested)
      end
    end
  end

  # The peer is told the option too, so it reports what it lands.
  def test_the_peer_is_told_to_remove_source_files
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--remove-source-files", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_includes File.read(log), "--remove-source-files"
      end
    end
  end

  # `--remove-sent-files` keeps a source the sink already holds and removes one
  # that landed, on a push and on a pull (measured against stock 3.5.0): the
  # up-to-date `hello.txt` stays and the new `sub/nested.txt` is removed.
  def test_remove_sent_files_keeps_an_up_to_date_source_on_a_push
    with_trees do |source, dest, program|
      an_up_to_date_file_beside_a_new_one(source, dest)

      status, _, diagnostics = run_cli(
        ["-a", "--remove-sent-files", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(source, "hello.txt"))
      refute File.exists?(File.join(source, "sub", "nested.txt"))
      assert File.exists?(File.join(dest, "sub", "nested.txt"))
    end
  end

  def test_remove_sent_files_keeps_an_up_to_date_source_on_a_pull
    with_trees do |source, dest, program|
      an_up_to_date_file_beside_a_new_one(source, dest)

      status, _, diagnostics = run_cli(
        ["-a", "--remove-sent-files", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(source, "hello.txt"))
      refute File.exists?(File.join(source, "sub", "nested.txt"))
      assert File.exists?(File.join(dest, "sub", "nested.txt"))
    end
  end

  # The word named last decides which of the two removals runs: with
  # `--remove-sent-files` last the up-to-date source is kept, and with
  # `--remove-source-files` last it is removed too (measured both ways).
  def test_the_removal_word_named_last_wins
    with_trees do |source, dest, program|
      an_up_to_date_file_beside_a_new_one(source, dest)

      status, _, diagnostics = run_cli(
        ["-a", "--remove-source-files", "--remove-sent-files", "-e", program,
         "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(source, "hello.txt"))
      refute File.exists?(File.join(source, "sub", "nested.txt"))
    end

    with_trees do |source, dest, program|
      an_up_to_date_file_beside_a_new_one(source, dest)

      status, _, diagnostics = run_cli(
        ["-a", "--remove-sent-files", "--remove-source-files", "-e", program,
         "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      refute File.exists?(File.join(source, "hello.txt"))
      refute File.exists?(File.join(source, "sub", "nested.txt"))
    end
  end

  # `hello.txt` is already at the sink with the same bytes and stamp, so it is
  # up to date; `sub/nested.txt` is not there yet, so it is new.
  private def an_up_to_date_file_beside_a_new_one(source : String, dest : String) : Nil
    stamp = Time.unix(1_600_000_000)
    File.write(File.join(dest, "hello.txt"), "hello\n")
    File.utime(stamp, stamp, File.join(source, "hello.txt"))
    File.utime(stamp, stamp, File.join(dest, "hello.txt"))
  end
end

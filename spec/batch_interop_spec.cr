require "./spec_helper"

# Batch files against stock rsync 3.5.0, both ways. A recording written by this
# port is replayed by stock and by this port, and one written by stock is
# replayed by this port, for a push and a pull, with and without `-z`. The
# recording's own header decides how the replay runs, so no option is repeated.
class BatchInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # What stock rsync does with *words*, through the same stand-in, with its
  # status. Its output is not checked: the trees are what a batch is for.
  private def stock(words : Array(String)) : Int32
    ::Process.run("rsync", words, output: ::Process::Redirect::Close,
      error: ::Process::Redirect::Close).exit_code
  end

  # A directory beside the source, for a replay to write into.
  private def replay_dir(source : String, name : String) : String
    path = File.join(File.dirname(source), name)
    Dir.mkdir_p(path)
    path
  end

  # A push recorded by this port replays to the source's tree with either client.
  def test_a_push_batch_from_this_port_replays_in_both
    ["", "-z"].each do |compress|
      with_trees do |source, dest, program|
        batch = File.join(File.dirname(source), "ours.batch")
        status, _, diagnostics = run_cli(
          ["-a", compress, "--write-batch=#{batch}", "-e", program, "#{source}/",
           "host:#{dest}"].reject(&.empty?))
        assert_equal 0, status, diagnostics

        ours = replay_dir(source, "replay-ours")
        status, _, diagnostics = run_cli(
          ["-a", compress, "--read-batch=#{batch}", ours].reject(&.empty?))
        assert_equal 0, status, diagnostics
        assert_same_tree(source, ours)

        stock_dir = replay_dir(source, "replay-stock")
        assert_equal 0, stock(["-a", compress, "--read-batch=#{batch}", "#{stock_dir}/"].reject(&.empty?))
        assert_same_tree(source, stock_dir)
      end
    end
  end

  # A pull recorded by stock replays to the source's tree here.
  def test_a_pull_batch_from_stock_replays_here
    ["", "-z"].each do |compress|
      with_trees do |source, dest, program|
        batch = File.join(File.dirname(source), "stock.batch")
        assert_equal 0, stock(["-a", compress, "--write-batch=#{batch}", "-e", program,
                               "host:#{source}/", dest].reject(&.empty?))

        ours = replay_dir(source, "replay-ours")
        status, _, diagnostics = run_cli(
          ["-a", compress, "--read-batch=#{batch}", ours].reject(&.empty?))
        assert_equal 0, status, diagnostics
        assert_same_tree(source, ours)
      end
    end
  end

  # `--only-write-batch` records a pull and writes nothing into the destination;
  # the recording replays to the tree.
  def test_only_write_batch_on_a_pull_leaves_the_destination_empty
    with_trees do |source, dest, program|
      batch = File.join(File.dirname(source), "only.batch")
      status, _, diagnostics = run_cli(
        ["-a", "--only-write-batch=#{batch}", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert_empty Dir.children(dest)

      ours = replay_dir(source, "replay-ours")
      status, _, diagnostics = run_cli(["-a", "--read-batch=#{batch}", ours])
      assert_equal 0, status, diagnostics
      assert_same_tree(source, ours)
    end
  end

  # A push that only records is refused before anything is spawned: the core's
  # sender cannot hold its bytes back for a receiving peer.
  def test_only_write_batch_on_a_push_is_refused_before_the_peer_starts
    with_trees do |source, dest, program|
      batch = File.join(File.dirname(source), "refused.batch")
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--only-write-batch=#{batch}", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 1, status, diagnostics
        assert_includes diagnostics, "--only-write-batch cannot be used for a push"
        assert_empty File.read(log)
      end
    end
  end

  # A batch that is not there is stock's file error, with its own words.
  def test_a_missing_batch_exits_11
    with_trees do |source, dest, _|
      status, _, diagnostics = run_cli(
        ["--read-batch=#{File.join(source, "no-such.batch")}", dest])

      assert_equal 11, status, diagnostics
      assert_includes diagnostics, "Batch file"
      assert_includes diagnostics, "open error: No such file or directory (2)"
    end
  end
end

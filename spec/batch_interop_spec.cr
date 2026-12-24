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
        File.write(File.join(source, "large.txt"), "0123456789abcdef" * 2_500)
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

  # `--only-write-batch` records a push and leaves the destination as it was; the
  # recording replays to the tree with either client.
  def test_only_write_batch_on_a_push_leaves_the_destination_empty
    ["", "-z"].each do |compress|
      with_trees do |source, dest, program|
        File.write(File.join(source, "large.txt"), "0123456789abcdef" * 2_500)
        batch = File.join(File.dirname(source), "only-push.batch")
        status, _, diagnostics = run_cli(
          ["-a", compress, "--only-write-batch=#{batch}", "-e", program, "#{source}/",
           "host:#{dest}"].reject(&.empty?))

        assert_equal 0, status, diagnostics
        assert_empty Dir.children(dest)

        ours = replay_dir(source, "replay-ours")
        status, _, diagnostics = run_cli(["-a", "--read-batch=#{batch}", ours])
        assert_equal 0, status, diagnostics
        assert_same_tree(source, ours)

        stock_dir = replay_dir(source, "replay-stock")
        assert_equal 0, stock(["-a", "--read-batch=#{batch}", "#{stock_dir}/"])
        assert_same_tree(source, stock_dir)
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

  # The replay script runs `sh` with the client named first. The suite has no
  # built client to name, so the script's first word is stock `rsync` for the
  # tests that run it (the port's own first word is checked by its unit spec and
  # by hand with a built binary).
  private def with_script_client(name : String, &)
    previous = OpenRsyncCrystal::BatchScript.client
    OpenRsyncCrystal::BatchScript.client = name
    begin
      yield
    ensure
      OpenRsyncCrystal::BatchScript.client = previous
    end
  end

  # Runs a replay script with sh, into *dir*, and returns its status.
  private def replay_script(batch : String, dir : String) : Int32
    ::Process.run("sh", ["#{batch}.sh", dir], output: ::Process::Redirect::Close,
      error: ::Process::Redirect::Close).exit_code
  end

  # A push's script replays the tree, and it is 0700 beside the batch.
  def test_a_push_script_replays_the_tree
    with_trees do |source, dest, program|
      batch = File.join(File.dirname(source), "ours.batch")
      with_script_client("rsync") do
        status, _, diagnostics = run_cli(
          ["-a", "--write-batch=#{batch}", "-e", program, "#{source}/", "host:#{dest}"])
        assert_equal 0, status, diagnostics
      end

      script = "#{batch}.sh"
      assert_equal 0o700, File.info(script).permissions.value & 0o777
      ours = replay_dir(source, "replay-script")
      assert_equal 0, replay_script(batch, "#{ours}/")
      assert_same_tree(source, ours)
    end
  end

  # A pull's script replays the tree, and the destination of the recording stays
  # empty, as the batch does.
  def test_a_pull_script_replays_the_tree
    with_trees do |source, dest, program|
      batch = File.join(File.dirname(source), "pull.batch")
      with_script_client("rsync") do
        status, _, diagnostics = run_cli(
          ["-a", "--only-write-batch=#{batch}", "-e", program, "host:#{source}/", dest])
        assert_equal 0, status, diagnostics
      end

      assert_empty Dir.children(dest)
      ours = replay_dir(source, "replay-pull-script")
      assert_equal 0, replay_script(batch, "#{ours}/")
      assert_same_tree(source, ours)
    end
  end

  # Filter rules leave the command line and go into the here-document, and the
  # replay applies the tree the recording made.
  def test_filter_rules_are_replayed_from_the_here_document
    with_trees do |source, dest, program|
      batch = File.join(File.dirname(source), "filtered.batch")
      with_script_client("rsync") do
        status, _, diagnostics = run_cli(
          ["-a", "--exclude=deep", "--write-batch=#{batch}", "-e", program,
           "#{source}/", "host:#{dest}"])
        assert_equal 0, status, diagnostics
      end

      assert_includes File.read("#{batch}.sh"), "\n- deep\n#E#\n"
      ours = replay_dir(source, "replay-filtered")
      assert_equal 0, replay_script(batch, "#{ours}/")
      assert_same_tree(dest, ours)
    end
  end

  # A batch name with a quote, a space and `$` in it is read back by sh as the
  # same name, and so is a replay directory with a quote and a `$` in it. (The
  # script leaves `$1` unquoted, as stock does, so a directory given there has to
  # hold no blank.)
  def test_quotes_spaces_and_dollars_in_names_replay
    with_trees do |source, dest, program|
      File.write(File.join(source, "it's a file $x.txt"), "quoted\n")
      Dir.mkdir_p(File.join(File.dirname(source), "sp ace"))
      batch = File.join(File.dirname(source), "sp ace", "it's.batch")
      with_script_client("rsync") do
        status, _, diagnostics = run_cli(
          ["-a", "--write-batch=#{batch}", "-e", program, "#{source}/", "host:#{dest}"])
        assert_equal 0, status, diagnostics
      end

      ours = replay_dir(source, "re$play'x")
      assert_equal 0, replay_script(batch, "#{ours}/")
      assert_same_tree(source, ours)
    end
  end

  # The script's text is stock's for the same command line, apart from the first
  # word: the port names its own client there.
  def test_the_script_text_matches_stock_apart_from_the_first_word
    with_trees do |source, dest, program|
      batch = File.join(File.dirname(source), "same.batch")
      args = ["-av", "--exclude=*.o", "--write-batch=#{batch}", "-e", program,
              "#{source}/", "host:#{dest}"]
      assert_equal 0, stock(args)
      stock_text = File.read("#{batch}.sh")
      File.delete("#{batch}.sh")
      File.delete(batch)

      with_script_client("openrsync-crystal-cli") do
        status, _, diagnostics = run_cli(args)
        assert_equal 0, status, diagnostics
      end

      ours = File.read("#{batch}.sh")
      assert_equal stock_text.split(' ', 2)[1], ours.split(' ', 2)[1]
      assert_equal "'openrsync-crystal-cli'", ours.split(' ', 2)[0]
    end
  end

  # A dry run writes neither the batch nor its script.
  def test_a_dry_run_writes_no_script
    with_trees do |source, dest, program|
      batch = File.join(File.dirname(source), "dry.batch")
      status, _, diagnostics = run_cli(
        ["-a", "-n", "--write-batch=#{batch}", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      refute File.exists?(batch)
      refute File.exists?("#{batch}.sh")
    end
  end

  # A script that cannot be opened stops the run before anything is spawned, with
  # stock's status and words, and no batch is written.
  def test_an_unwritable_script_exits_3_before_the_transfer
    with_trees do |source, dest, program|
      batch = File.join(File.dirname(source), "blocked.batch")
      Dir.mkdir("#{batch}.sh")
      status, _, diagnostics = run_cli(
        ["-a", "--write-batch=#{batch}", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 3, status
      assert_includes diagnostics, "Batch file"
      assert_includes diagnostics, "open error: Is a directory (21)"
      refute File.exists?(batch)
      assert_empty Dir.children(dest)
    end
  end
end

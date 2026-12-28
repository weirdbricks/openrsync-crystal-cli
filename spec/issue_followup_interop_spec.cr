require "./spec_helper"

# The last pieces of issues 20, 21 and 22: replay item lines, the remaining
# stock switches, and the output differences still left against stock rsync.
class IssueFollowupInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # `--read-batch` with `-i` prints the itemized lines the replay applies.
  def test_read_batch_with_itemize_prints_the_items
    with_trees do |source, dest, program|
      batch = File.join(File.dirname(source), "replay.batch")
      status, _, diagnostics = run_cli(
        ["-a", "--write-batch=#{batch}", "-e", program, "#{source}/", "host:#{dest}"])
      assert_equal 0, status, diagnostics

      replay = File.join(File.dirname(source), "replay-dest")
      Dir.mkdir(replay)
      status, output, diagnostics = run_cli(["-ai", "--read-batch=#{batch}", replay])
      assert_equal 0, status, diagnostics
      assert_includes output, ">f+++++++++ hello.txt\n"
      assert_includes output, "cd+++++++++ sub/\n"
      assert_same_tree source, replay
    end
  end

  # `-UU` is stock's doubled access-time switch: the second U also opens files
  # without reading their access time.
  def test_a_doubled_atimes_switch_is_taken
    command = Command.parse(%w[-UU src/ dest])
    assert_equal 2, command.atimes_count
    assert command.options.open_noatime

    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "-UU", "-e", program, "#{source}/", "host:#{dest}"])
      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  # The stock `--info` words are accepted: NAME names each moved file, DEL names
  # each deletion, PROGRESS2 runs, and HELP prints the table and exits 0.
  def test_info_words_are_taken_and_print_what_they_can
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-r", "--info=NAME", "-e", program, "host:#{source}/", dest])
      assert_equal 0, status, diagnostics
      assert_includes output, "hello.txt\n"

      File.write(File.join(dest, "extra.txt"), "extra\n")
      status, output, diagnostics = run_cli(
        ["-r", "--delete", "--info=DEL", "-e", program, "host:#{source}/", dest])
      assert_equal 0, status, diagnostics
      assert_includes output, "deleting extra.txt\n"
      refute_includes output, "hello.txt\n"
    end

    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "--info=PROGRESS2", "-e", program, "host:#{source}/", dest])
      assert_equal 0, status, diagnostics
    end

    status, output, diagnostics = run_cli(["--info=HELP"])
    assert_equal 0, status, diagnostics
    assert_includes output, "Use OPT or OPT1 for level 1 output"
    assert_includes output, "NONE       Silence all --info options"
  end

  # `--out-format` fills `%b`, `%U` and `%G`: the bytes stock counts for a small
  # file, and the file's owner and group ids.
  def test_out_format_fills_bytes_and_owner_ids
    with_trees do |source, dest, program|
      owner = File.info(File.join(source, "hello.txt")).owner_id
      group = File.info(File.join(source, "hello.txt")).group_id
      status, output, diagnostics = run_cli(
        ["-a", "--out-format=%n|b=%b|U=%U|G=%G", "-e", program, "host:#{source}/", dest])
      assert_equal 0, status, diagnostics
      assert_includes output, "hello.txt|b=46|U=#{owner}|G=#{group}\n"
    end
  end

  # `-vv` names the connection command before the transfer output.
  def test_vv_names_the_connection_command
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-avv", "-e", program, "host:#{source}/", dest])
      assert_equal 0, status, diagnostics
      assert_match(/\Aopening connection using: #{Regex.escape(program)} .*  \(\d+ args\)\n/, output)
    end
  end

  # A pull prints its skipped names before the names it moves, as stock does.
  def test_a_pull_prints_skipped_names_before_moved_names
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-rv", "-e", program, "host:#{source}/", dest])
      assert_equal 0, status, diagnostics
      assert output.starts_with?("receiving incremental file list\nskipping non-regular file \"hello.link\"\n"),
        output
    end
  end

  # A push's dry-run log carries the local-change item lines stock records, not
  # the regular file lines a real transfer would log.
  def test_a_dry_run_log_records_local_changes
    with_trees do |source, dest, program|
      log = File.join(File.dirname(source), "dry.log")
      status, _, diagnostics = run_cli(
        ["-ai", "-n", "--log-file=#{log}", "-e", program, "#{source}/", "host:#{dest}"])
      assert_equal 0, status, diagnostics
      text = File.read(log)
      assert_includes text, "] cL+++++++++ hello.link -> hello.txt\n"
      assert_includes text, "] cd+++++++++ sub/\n"
      refute_includes text, "] <f"
    end
  end
end

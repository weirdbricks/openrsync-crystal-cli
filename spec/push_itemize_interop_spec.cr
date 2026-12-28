require "./spec_helper"

# The itemized report of a push, against a stock `rsync --server` (issue 14).
# The receiving peer says what each name's change was with the change flags it
# sends after every request, and this side prints the line the way stock's
# client does. The expected text is stock rsync 3.5.0's own, measured with the
# same fixture (`with_trees`) and the same stand-in for ssh.
class PushItemizeInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # Every name of the fixture is new to an empty destination, in the order stock
  # prints them at protocol 29 without incremental recursion.
  NEW_NAMES = <<-TEXT
    <f+++++++++ empty.txt
    cL+++++++++ hello.link -> hello.txt
    <f+++++++++ hello.txt
    cd+++++++++ sub/
    <f+++++++++ sub/nested.txt
    cd+++++++++ sub/deep/
    <f+++++++++ sub/deep/more.txt
    TEXT

  # The same names once they are in place: a name that did not change says
  # nothing unless `-ii` asks, and then it is named with blanks.
  UNCHANGED_NAMES = <<-TEXT
    .d          ./
    .f          empty.txt
    .L          hello.link -> hello.txt
    .f          hello.txt
    .d          sub/
    .f          sub/nested.txt
    .d          sub/deep/
    .f          sub/deep/more.txt
    TEXT

  # A push of the whole fixture, itemized, into an empty destination: each name
  # the peer creates is printed as a sent item.
  def test_a_push_itemizes_each_name_the_peer_creates
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-ai", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_equal "#{NEW_NAMES}\n", output
      assert_same_tree source, dest
    end
  end

  # `-ii` names the names that did not change as well, with the blanks stock
  # leaves for them.
  def test_unchanged_names_are_named_under_a_second_i
    with_trees do |source, dest, program|
      first, _, diagnostics = run_cli(["-a", "-e", program, "#{source}/", "host:#{dest}"])
      assert_equal 0, first, diagnostics

      status, output, diagnostics = run_cli(
        ["-aii", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_equal "#{UNCHANGED_NAMES}\n", output
    end
  end

  # A name whose content and permissions moved says what moved, with the peer's
  # flags: the size and time of the content, and the permissions alone.
  def test_a_changed_and_an_attribute_only_name_say_what_moved
    with_trees do |source, dest, program|
      first, _, diagnostics = run_cli(["-a", "-e", program, "#{source}/", "host:#{dest}"])
      assert_equal 0, first, diagnostics
      changed = File.join(dest, "hello.txt")
      File.write(changed, "a longer hello\n")
      File.utime(Time.utc(2001, 1, 1), Time.utc(2001, 1, 1), changed)
      File.chmod(File.join(dest, "sub", "nested.txt"), 0o600)

      status, output, diagnostics = run_cli(
        ["-ai", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_equal "<f.st...... hello.txt\n.f...p..... sub/nested.txt\n", output
    end
  end

  # A link whose time moved is `t` from protocol 30 and `T` at 29, as stock's
  # client prints it (measured at 29, 30 and 32 with a stock server).
  def test_a_moved_link_time_is_t_from_30_and_not_set_at_29
    with_trees do |source, dest, program|
      first, _, diagnostics = run_cli(["-a", "-e", program, "#{source}/", "host:#{dest}"])
      assert_equal 0, first, diagnostics
      link = File.join(dest, "hello.link")

      Process.run("touch", ["-h", "-d", "2001-01-01", link])
      status, output, diagnostics = run_cli(
        ["-ai", "--protocol=30", "-e", program, "#{source}/", "host:#{dest}"])
      assert_equal 0, status, diagnostics
      assert_equal ".L..t...... hello.link -> hello.txt\n", output

      Process.run("touch", ["-h", "-d", "2001-01-01", link])
      status, output, diagnostics = run_cli(
        ["-ai", "--protocol=29", "-e", program, "#{source}/", "host:#{dest}"])
      assert_equal 0, status, diagnostics
      assert_equal ".L..T...... hello.link -> hello.txt\n", output
    end
  end

  # Without `%i` a file is named only when its data or its link moved, and a
  # directory whenever one of its attributes did: a file whose mode alone moved
  # is left out, as stock leaves it (measured).
  def test_a_format_without_i_names_what_moved_and_a_directory_whose_attributes_did
    with_trees do |source, dest, program|
      first, _, diagnostics = run_cli(["-a", "-e", program, "#{source}/", "host:#{dest}"])
      assert_equal 0, first, diagnostics
      File.write(File.join(dest, "hello.txt"), "a longer hello\n")
      File.chmod(File.join(dest, "sub", "nested.txt"), 0o600)
      File.chmod(File.join(dest, "sub"), 0o700)

      status, output, diagnostics = run_cli(
        ["-a", "--out-format=%n", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_equal "hello.txt\nsub/\n", output
    end
  end

  # A removal is the peer's, and stock names it before the transfer it precedes.
  def test_a_deletion_is_named_before_the_transfer
    with_trees do |source, dest, program|
      first, _, diagnostics = run_cli(["-a", "-e", program, "#{source}/", "host:#{dest}"])
      assert_equal 0, first, diagnostics
      File.write(File.join(dest, "extra.txt"), "extra\n")

      status, output, diagnostics = run_cli(
        ["-ai", "--delete", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert output.starts_with?("*deleting   extra.txt\n"), output
    end
  end

  # `--out-format` shapes the same lines, and `%o` is the operation a sender
  # names: `send`.
  def test_an_out_format_names_each_name_it_sends
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-a", "--out-format=%o %n", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_includes output, "send hello.txt\n"
      assert_includes output, "send sub/nested.txt\n"
      refute_includes output, "<f"
    end
  end

  # A dry run prints what it would send and moves nothing.
  def test_a_dry_run_itemizes_and_creates_nothing
    with_trees do |source, dest, program|
      target = File.join(dest, "new")

      status, output, diagnostics = run_cli(
        ["-ani", "-e", program, "#{source}/", "host:#{target}"])

      assert_equal 0, status, diagnostics
      assert_includes output, "<f+++++++++ hello.txt\n"
      refute File.exists?(target), "a dry run made #{target}"
    end
  end

  # `-q` silences the item lines on the caller's output, and the log file still
  # takes them (stock prints nothing with `-q` and logs the same lines).
  def test_quiet_silences_the_item_lines_but_not_the_log_file
    with_trees do |source, dest, program|
      log = File.join(File.dirname(source), "quiet.log")

      status, output, diagnostics = run_cli(
        ["-aiq", "--log-file=#{log}", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_empty output
      assert_includes File.read(log), "] <f+++++++++ hello.txt\n"
    end
  end

  # A dry run's log holds the item lines stock records for the local changes
  # (a link and directories), while the lines a real transfer would log for
  # regular files are left out.
  def test_a_dry_run_log_holds_the_local_change_items_stock_records
    with_trees do |source, dest, program|
      log = File.join(File.dirname(source), "dry.log")

      status, _, diagnostics = run_cli(
        ["-ai", "-n", "--log-file=#{log}", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      texts = File.read(log).lines.map(&.split("] ", 2).last.chomp)
      assert_equal "building file list", texts.first
      assert_includes texts, "cL+++++++++ hello.link -> hello.txt"
      assert_includes texts, "cd+++++++++ sub/"
      assert_includes texts, "cd+++++++++ sub/deep/"
      refute texts.any?(&.includes?("<f"))
      assert texts.last.starts_with?("sent "), texts.last
      assert_includes texts.last, "  total size "
    end
  end

  # A hard-link follower is named by its leader, as `=> NAME` after the line.
  def test_a_hard_link_follower_names_its_leader
    with_trees do |source, dest, program|
      File.link(File.join(source, "hello.txt"), File.join(source, "hard.txt"))

      status, output, diagnostics = run_cli(
        ["-aiH", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_includes output, "hf+++++++++ hard.txt => hello.txt\n"
    end
  end

  # The same lines come out with incremental recursion, which is what stock's
  # default protocol does: the list is sent in chunks and the lines do not move.
  def test_incremental_recursion_itemizes_the_same_names
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-ai", "--protocol=31", "--inc-recursive", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_equal "#{NEW_NAMES}\n", output
    end
  end

  # The item flags travel from protocol 29, so a push that names a lower version
  # is refused by name before anything is spawned.
  def test_a_push_below_protocol_29_refuses_the_itemized_report
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-ai", "--protocol=28", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 1, status
      assert_empty output
      assert_includes diagnostics, "--protocol=28 cannot itemize a push"
      assert_empty Dir.children(dest)
    end
  end

  # The log file takes the same item lines, with the peer's own deletions, in
  # the format `--log-file-format` names.
  def test_a_push_log_file_holds_the_item_lines
    with_trees do |source, dest, program|
      log = File.join(File.dirname(source), "push.log")

      status, _, diagnostics = run_cli(
        ["-a", "--log-file=#{log}", "--log-file-format=%i %n", "-e", program,
         "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      text = File.read(log)
      assert_includes text, "] <f+++++++++ hello.txt\n"
      assert_includes text, "] cL+++++++++ hello.link\n"
    end
  end
end

require "./spec_helper"

# `--files-from` lists that live on the far end: `:FILE` (the shortcut for
# "whichever host is the far end") and `HOST:FILE`. The peer opens the file, so
# the transfer has to run with the peer's own view of it — which is exactly what
# the stand-in gives us, because it runs the server on this machine. A prefix
# naming another host is refused before anything is spawned, as rsync refuses it.
class NameListInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  def test_a_pull_reads_a_list_on_the_far_end
    with_trees do |source, dest, program|
      list = File.join(scratch_root, "list.txt")
      File.write(list, "hello.txt\n")

      status, _, diagnostics = run_cli(
        ["-a", "--files-from=:#{list}", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "hello.txt"))
      refute File.exists?(File.join(dest, "sub"))
    end
  end

  # A push's receiving peer reads the list and forwards the names back to this
  # side's sender, which is why the file travels as `--files-from PATH` in this
  # direction too.
  def test_a_push_reads_a_list_on_the_far_end
    with_trees do |source, dest, program|
      list = File.join(scratch_root, "list.txt")
      File.write(list, "hello.txt\n")

      status, _, diagnostics = run_cli(
        ["-a", "--files-from=:#{list}", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "hello.txt"))
      refute File.exists?(File.join(dest, "sub"))
    end
  end

  # A `#` line is a comment in a list this side builds, which is a push, and a
  # name in a list it forwards, which is a pull: stock does both (measured).
  def test_a_pull_forwards_a_comment_line_as_a_name
    with_trees do |source, dest, program|
      File.write(File.join(source, "# c"), "comment\n")
      list = File.join(scratch_root, "list.txt")
      File.write(list, "# c\nhello.txt\n")

      status, _, diagnostics = run_cli(
        ["-r", "--files-from=#{list}", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "# c"))
      assert File.exists?(File.join(dest, "hello.txt"))
    end
  end

  def test_a_push_drops_a_comment_line
    with_trees do |source, dest, program|
      File.write(File.join(source, "# c"), "comment\n")
      list = File.join(scratch_root, "list.txt")
      File.write(list, "# c\nhello.txt\n")

      status, _, diagnostics = run_cli(
        ["-r", "--files-from=#{list}", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      refute File.exists?(File.join(dest, "# c"))
      assert File.exists?(File.join(dest, "hello.txt"))
    end
  end

  def test_a_prefix_naming_the_transfer_host_is_accepted
    with_trees do |source, dest, program|
      list = File.join(scratch_root, "list.txt")
      File.write(list, "hello.txt\n")

      status, _, diagnostics = run_cli(
        ["-a", "--files-from=host:#{list}", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "hello.txt"))
    end
  end

  # rsync's own rule, measured: a prefix that is not the transfer's far end is a
  # syntax error (exit 1, "--files-from hostname is not the same as the transfer
  # hostname"). Nothing is spawned, so the sink stays as it was.
  def test_a_prefix_naming_another_host_is_refused
    with_trees do |source, dest, program|
      list = File.join(scratch_root, "list.txt")
      File.write(list, "hello.txt\n")

      status, _, diagnostics = run_cli(
        ["-a", "--files-from=elsewhere:#{list}", "-e", program,
         "#{source}/", "host:#{dest}"])

      assert_equal 1, status
      assert_includes diagnostics, "--files-from"
      assert_includes diagnostics, "not the transfer hostname"
      assert_empty Dir.children(dest)
    end
  end

  # The control: a list this side opens still moves only what it names, and no
  # `--files-from` word is put on the peer's command line for a push, because
  # this side already read the file.
  def test_a_local_list_is_read_here_and_never_named_to_a_pushs_peer
    with_trees do |source, dest, program|
      list = File.join(scratch_root, "list.txt")
      File.write(list, "hello.txt\n")

      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--files-from=#{list}", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert File.exists?(File.join(dest, "hello.txt"))
        refute File.exists?(File.join(dest, "sub"))
        refute_includes File.read(log), "--files-from"
      end
    end
  end

  # A pull's peer cannot read this side's file, so it is told to build the list
  # from the connection instead, and the names are forwarded NUL separated.
  def test_a_local_list_reaches_a_pulls_peer_over_the_connection
    with_trees do |source, dest, program|
      list = File.join(scratch_root, "list.txt")
      File.write(list, "hello.txt\n")

      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--files-from=#{list}", "-e", program, "host:#{source}/", dest])

        assert_equal 0, status, diagnostics
        assert File.exists?(File.join(dest, "hello.txt"))
        assert_includes File.read(log), "--files-from=-"
        assert_includes File.read(log), "--from0"
      end
    end
  end
end

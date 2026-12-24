require "./spec_helper"

# The list-shape switches against a real stock `rsync --server`: what `-d`
# lists, what `-m` prunes, what the CVS ignore list keeps out, and that a
# listing moves nothing. Each expectation was measured off rsync 3.5.0 itself,
# so a green run means this command shaped the same transfer it would have.
class ListInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # What stock rsync prints for the same words, through the same stand-in.
  private def stock_listing(words : Array(String)) : String
    output = IO::Memory.new
    ::Process.run("rsync", words, output: output, error: ::Process::Redirect::Close)
    output.to_s
  end

  # `-m` is the receiving side's: the empty directory is dropped from the list
  # rather than created and emptied.
  def test_prune_empty_dirs_leaves_no_empty_directory_behind
    with_trees do |source, dest, program|
      Dir.mkdir_p(File.join(source, "empty"))

      status, _, diagnostics = run_cli(
        ["-a", "-m", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "sub", "nested.txt"))
      refute File.exists?(File.join(dest, "empty"))
    end
  end

  # The control: without the switch the empty directory is part of the list and
  # arrives, so the run above really measured the option.
  def test_an_empty_directory_arrives_without_the_switch
    with_trees do |source, dest, program|
      Dir.mkdir_p(File.join(source, "empty"))

      status, _, diagnostics = run_cli(
        ["-a", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.directory?(File.join(dest, "empty"))
    end
  end

  # `-d` lists a directory the command line names without walking below it, so
  # the sink gets the named directory's own contents and nothing deeper. This is
  # the shape stock rsync 3.5.0 leaves for `rsync -d src/ host:dst/`: the file
  # and the two directories, with `sub` empty.
  def test_dirs_lists_one_level_and_stops
    with_trees do |source, dest, program|
      Dir.mkdir_p(File.join(source, "empty"))

      status, _, diagnostics = run_cli(
        ["-d", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "hello.txt"))
      assert File.directory?(File.join(dest, "sub"))
      assert File.directory?(File.join(dest, "empty"))
      refute File.exists?(File.join(dest, "sub", "nested.txt"))
    end
  end

  # `--files-from` lists the names it is given and nothing below them unless `-r`
  # is named: `-a` does not recurse into a listed directory (stock leaves it
  # empty), while `-r` does. The names keep their directories either way.
  def test_archive_lists_a_named_directory_without_recursing
    with_trees do |source, dest, program|
      list = File.join(File.dirname(source), "list.txt")
      File.write(list, "sub\n")

      status, _, diagnostics = run_cli(
        ["-a", "--files-from=#{list}", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.directory?(File.join(dest, "sub"))
      refute File.exists?(File.join(dest, "sub", "nested.txt"))
    end
  end

  # `--delete` needs `-r` or `-d` for the peer to scan anything, and a list
  # with neither is still a list: stock sends it and deletes nothing from it.
  def test_delete_with_a_list_and_no_recursion_is_accepted
    with_trees do |source, dest, program|
      list = File.join(File.dirname(source), "list.txt")
      File.write(list, "sub\n")
      File.write(File.join(dest, "stale.txt"), "old\n")

      status, _, diagnostics = run_cli(
        ["--delete", "--files-from=#{list}", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.directory?(File.join(dest, "sub"))
      assert File.exists?(File.join(dest, "stale.txt"))
    end
  end

  def test_recursive_files_from_keeps_the_directories_of_its_names
    with_trees do |source, dest, program|
      list = File.join(File.dirname(source), "list.txt")
      File.write(list, "hello.txt\nsub/nested.txt\n")

      status, _, diagnostics = run_cli(
        ["-r", "--files-from=#{list}", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "hello.txt"))
      assert File.exists?(File.join(dest, "sub", "nested.txt"))
      refute File.exists?(File.join(dest, "nested.txt"))
    end
  end

  # `-r` takes precedence over `-d`, as rsync's manual says, so the same command
  # line with `-a` walks the whole tree.
  def test_recursion_wins_over_dirs
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-a", "-d", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest
    end
  end

  # `-C` expands into the CVS ignore list: object files and editor backups stay
  # behind, and everything else travels. Measured against stock rsync: `*.o`,
  # `*~`, `#*#` and `core` are all on the list.
  def test_the_cvs_ignore_list_keeps_object_files_out
    with_trees do |source, dest, program|
      File.write(File.join(source, "object.o"), "obj\n")
      File.write(File.join(source, "editor.txt~"), "backup\n")
      File.write(File.join(source, "core"), "dump\n")

      status, _, diagnostics = run_cli(
        ["-a", "-C", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "hello.txt"))
      refute File.exists?(File.join(dest, "object.o"))
      refute File.exists?(File.join(dest, "editor.txt~"))
      refute File.exists?(File.join(dest, "core"))
    end
  end

  # A listing is printed on this side and moves nothing: the sink is untouched
  # in either direction, which is what makes `--list-only` a report rather than
  # a transfer.
  def test_a_pull_lists_the_transfer_and_creates_nothing
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-a", "--list-only", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert_includes output, "hello.txt"
      assert_includes output, "-rw-r--r--"
      assert_empty Dir.children(dest)
    end
  end

  # One remote operand is a listing, as stock rsync reads it, and the lines are
  # the ones stock prints for the same operand: byte for byte, recursive or not.
  def test_one_remote_operand_lists_what_stock_lists
    with_trees do |source, _dest, program|
      [["-r"], [] of String].each do |switches|
        status, output, diagnostics = run_cli(switches + ["-e", program, "host:#{source}/"])

        assert_equal 0, status, diagnostics
        assert_includes output, "hello.txt"
        assert_equal stock_listing(switches + ["-e", program, "host:#{source}/"]), output,
          switches.join(" ")
      end
    end
  end

  # `host:` alone is the remote login directory, listed and sent as `.`. The
  # stand-in runs its command in the fixture, so the login directory is that one.
  def test_a_bare_host_lists_the_login_directory
    with_trees do |source, _dest, _program|
      login = File.join(File.dirname(source), "login")
      Dir.mkdir_p(login)
      build_fixture(login)
      program = script(File.dirname(source), "#!/bin/sh\nshift\ncd \"#{login}\" && exec /bin/sh -c \"$*\"\n")

      status, output, diagnostics = run_cli(["-r", "-e", program, "host:"])

      assert_equal 0, status, diagnostics
      assert_includes output, "sub/nested.txt"
      assert_equal stock_listing(["-r", "-e", program, "host:"]), output
    end
  end

  # A `:path` after a `host:` source takes that host, so both sources come from
  # the same peer; a leading `:path` has no host to take and is refused.
  def test_a_colon_path_after_a_host_source_takes_that_host
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-r", "-e", program, "host:#{source}/hello.txt", ":#{source}/sub", dest])

      assert_equal 0, status, diagnostics
      assert File.exists?(File.join(dest, "hello.txt"))
      assert File.exists?(File.join(dest, "sub", "nested.txt"))
    end
  end

  def test_a_leading_colon_path_is_refused_before_anything_runs
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, output, diagnostics = run_cli(["-r", "-e", program, ":#{source}/", dest])

        assert_equal 1, status
        assert_empty output
        assert_includes diagnostics, "empty remote host"
        assert_empty File.read(log)
      end
    end
  end

  # A push to `host:` writes into the login directory, which is `.` on the wire.
  def test_a_push_to_a_bare_host_lands_in_the_login_directory
    with_trees do |source, _dest, _program|
      login = File.join(File.dirname(source), "login")
      Dir.mkdir_p(login)
      program = script(File.dirname(source), "#!/bin/sh\nshift\ncd \"#{login}\" && exec /bin/sh -c \"$*\"\n")

      status, _, diagnostics = run_cli(["-a", "-e", program, "#{source}/", "host:"])

      assert_equal 0, status, diagnostics
      assert_same_tree source, login
    end
  end

  def test_a_push_lists_the_transfer_and_creates_nothing
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-a", "--list-only", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_includes output, "hello.txt"
      assert_includes output, "-rw-r--r--"
      assert_empty Dir.children(dest)
    end
  end

  # `--force` is the receiving side's, so a push carries it to the peer and a
  # pull keeps it here — which is the split stock rsync 3.5.0 makes, measured on
  # the peer's own command line.
  def test_force_is_asked_of_a_receiving_peer_only
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--force", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_includes File.read(log), "--force"
      end
    end
  end

  def test_force_is_not_asked_of_a_sending_peer
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--force", "-e", program, "host:#{source}/", dest])

        assert_equal 0, status, diagnostics
        refute_includes File.read(log), "--force"
      end
    end
  end
end

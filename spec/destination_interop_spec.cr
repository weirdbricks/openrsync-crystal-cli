require "./spec_helper"

# A pull into a destination that is not there yet, against a stock `rsync
# --server` (issue 9). The destination takes the shape rsync gives it: a
# directory made for a list of more than one entry or a trailing slash, the
# name of a single file otherwise, and `--mkpath` for the missing parents.
class DestinationInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # `-r host:src/ new/` is the common shape: the new directory is made and holds
  # the whole source, with or without the trailing slash.
  def test_a_pull_into_a_new_directory_makes_it
    ["new/", "new"].each do |name|
      with_trees do |source, dest, program|
        target = File.join(dest, name)

        status, _, diagnostics = run_cli(
          ["-a", "-e", program, "host:#{source}/", target])

        assert_equal 0, status, diagnostics
        assert_same_tree source, File.join(dest, "new")
      end
    end
  end

  # A single file with no trailing slash names the file, and one with a slash
  # names a directory the file is put in.
  def test_a_pull_of_one_file_takes_a_new_name
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-t", "-e", program, "host:#{source}/hello.txt", File.join(dest, "newf")])

      assert_equal 0, status, diagnostics
      assert_equal "hello\n", File.read(File.join(dest, "newf"))
    end
  end

  def test_a_pull_of_one_file_into_a_new_slash_directory_puts_it_inside
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-t", "-e", program, "host:#{source}/hello.txt", File.join(dest, "newf/")])

      assert_equal 0, status, diagnostics
      assert_equal "hello\n", File.read(File.join(dest, "newf", "hello.txt"))
    end
  end

  # An existing file is replaced by the one file a pull brings, as rsync does
  # with the same shape.
  def test_a_pull_of_one_file_replaces_an_existing_file
    with_trees do |source, dest, program|
      existing = File.join(dest, "existing")
      File.write(existing, "old\n")

      status, _, diagnostics = run_cli(
        ["-t", "-e", program, "host:#{source}/hello.txt", existing])

      assert_equal 0, status, diagnostics
      assert_equal "hello\n", File.read(existing)
    end
  end

  # `-i` names the directory it made, as stock's client does, and nothing else
  # the transfer did not do.
  def test_an_itemized_pull_names_the_directory_it_made
    with_trees do |source, dest, program|
      target = File.join(dest, "new")

      status, output, diagnostics = run_cli(
        ["-ai", "-e", program, "host:#{source}/", target])

      assert_equal 0, status, diagnostics
      assert_includes output, "created directory #{target}"
    end
  end

  # A missing parent is the file system's refusal, and rsync's exit for it is
  # 11 (RERR_FILEIO), with nothing made.
  def test_a_missing_parent_is_refused_with_exit_11
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-r", "-e", program, "host:#{source}/", File.join(dest, "a", "b", "")])

      assert_equal 11, status
      assert_includes diagnostics, "a local file could not be reached"
      assert_empty Dir.children(dest)
    end
  end

  # `--mkpath` makes the whole destination the pull names.
  def test_mkpath_makes_a_missing_destination_on_a_pull
    with_trees do |source, dest, program|
      target = File.join(dest, "a", "b", "new")

      status, _, diagnostics = run_cli(
        ["-a", "--mkpath", "-e", program, "host:#{source}/", target])

      assert_equal 0, status, diagnostics
      assert_same_tree source, target
    end
  end

  # One file with `--mkpath` makes only the directories above the file, as
  # rsync does: the name itself is the transfer's.
  def test_mkpath_makes_only_the_parents_of_one_pulled_file
    with_trees do |source, dest, program|
      status, _, diagnostics = run_cli(
        ["-t", "--mkpath", "-e", program, "host:#{source}/hello.txt",
         File.join(dest, "a", "b", "newf")])

      assert_equal 0, status, diagnostics
      assert_equal "hello\n", File.read(File.join(dest, "a", "b", "newf"))
    end
  end
end

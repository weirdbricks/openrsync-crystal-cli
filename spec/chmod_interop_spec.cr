require "./spec_helper"

# `--chmod=SPEC` against a real stock `rsync --server` through the stand-in, in
# both directions. The reference is stock's own local copy with the same spec
# (`rsync -a --chmod`), so the two destinations are compared mode by mode.
class ChmodInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  SPEC = "F=rw,u+x,g-w,Dg+s"

  # The source has modes the spec changes: every file is set by `F=rw` and then
  # made executable for its owner, a directory gets the setgid bit, and the link
  # is left as it is. The reference is stock's copy, so the umask of the run
  # does not have to be known.
  def test_a_push_applies_the_spec_to_the_modes_it_sends
    with_trees do |source, dest, program|
      prepare_modes(source)
      reference = stock_copy(source, dest)

      status, _, diagnostics = run_cli(
        ["-a", "--chmod=#{SPEC}", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert mode_of(File.join(dest, "hello.txt")) & 0o100 != 0,
        "the spec did not reach the list the peer received"
      assert_same_tree reference, dest
    end
  end

  def test_a_pull_applies_the_spec_to_the_modes_it_receives
    with_trees do |source, dest, program|
      prepare_modes(source)
      reference = stock_copy(source, dest)

      status, _, diagnostics = run_cli(
        ["-a", "--chmod=#{SPEC}", "-e", program, "host:#{source}/", dest])

      assert_equal 0, status, diagnostics
      assert mode_of(File.join(dest, "hello.txt")) & 0o100 != 0
      assert_same_tree reference, dest
    end
  end

  # Each `--chmod` is read on its own and applies after the one before it, as
  # stock reads them: `F+x` then `F-x` leaves a file as it was (a `u+x,u-x`
  # would also strip the directory's own owner execute, which stops the run).
  def test_repeated_chmod_options_apply_in_the_order_given
    with_trees do |source, dest, program|
      prepare_modes(source)

      status, _, diagnostics = run_cli(
        ["-a", "--chmod=F+x", "--chmod=F-x", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_equal 0o644, mode_of(File.join(dest, "hello.txt"))
    end
  end

  # A spec stock refuses is refused before anything is spawned, with the words
  # stock uses for it.
  def test_an_invalid_spec_is_refused_with_stocks_words
    with_trees do |source, dest, program|
      status, output, diagnostics = run_cli(
        ["-a", "--chmod=Q", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 1, status
      assert_equal "", output
      assert_includes diagnostics, "Invalid argument passed to --chmod (Q)"
    end
  end

  # A second identical run finds every mode already as the spec gives it, so it
  # neither sends nor itemizes anything.
  def test_a_second_identical_run_itemizes_nothing
    with_trees do |source, dest, program|
      prepare_modes(source)
      args = ["-a", "-i", "--chmod=#{SPEC}", "-e", program, "#{source}/", "host:#{dest}"]

      status, _, diagnostics = run_cli(args)
      assert_equal 0, status, diagnostics

      status, output, diagnostics = run_cli(args)
      assert_equal 0, status, diagnostics
      assert_equal "", output
    end
  end

  # Stock's own copy of the same tree with the same spec, into a fresh place.
  private def stock_copy(source : String, dest : String) : String
    reference = File.join(File.dirname(dest), "reference")
    Dir.mkdir_p(reference)
    output = IO::Memory.new
    status = ::Process.run("rsync", ["-a", "--chmod=#{SPEC}", "#{source}/", "#{reference}/"],
      output: output, error: output)
    raise "stock rsync failed: #{output}" unless status.success?

    reference
  end

  private def prepare_modes(source : String) : Nil
    File.chmod(File.join(source, "hello.txt"), 0o644)
    File.chmod(File.join(source, "empty.txt"), 0o600)
    File.chmod(File.join(source, "sub"), 0o755)
    File.chmod(File.join(source, "sub", "nested.txt"), 0o664)
  end

  private def mode_of(path : String) : Int32
    File.info(path).permissions.value.to_i32 & 0o7777
  end
end

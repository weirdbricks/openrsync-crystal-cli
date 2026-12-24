require "./spec_helper"

# The two switches that name a directory somewhere else — `--partial-dir` for the
# part of an unfinished file, `--backup-dir` for what a replaced name becomes —
# plus `--inplace`, which writes into the destination itself. All three were
# settled against stock rsync 3.5.0: a directory that names the destination's own
# is a different scheme rather than a directory, and an in-place write has no
# copy to keep a part of.
class PathOptionsTest < Minitest::Test
  def test_a_flagless_line_names_no_directory
    options = Command.parse(%w[src/ dest]).options

    assert_nil options.partial_dir
    assert_nil options.backup_dir
    refute options.inplace
    refute options.partial
  end

  # "Naming one implies --partial" is rsync's rule, and the core reads the same
  # implication from the same field.
  def test_a_partial_dir_implies_partial
    options = Command.parse(%w[--partial-dir=.parts src/ dest]).options

    assert_equal ".parts", options.partial_dir
    refute options.partial
    assert options.keeps_partial?
  end

  # `--partial-dir=.` is rsync's own spelling of "beside the destination", which
  # is what a bare `--partial` means; rsync writes the plain flag onto its peer's
  # command line for it (measured), so the directory is folded away here.
  def test_a_partial_dir_of_the_destination_is_the_plain_flag
    options = Command.parse(%w[--partial-dir=. src/ dest]).options

    assert_nil options.partial_dir
    assert options.partial
  end

  def test_a_partial_dir_with_a_control_byte_is_refused
    error = assert_raises(UsageError) do
      Command.parse(["--partial-dir=.par\nts", "src/", "dest"])
    end

    assert_includes error.message.to_s, "control byte"
  end

  def test_inplace_is_a_flag
    assert Command.parse(%w[--inplace src/ dest]).options.inplace
  end

  # rsync refuses the pair by name (measured: "--inplace cannot be used with
  # --partial-dir", exit 1), and so does this, before anything is spawned.
  def test_inplace_with_a_partial_dir_is_refused
    error = assert_raises(UsageError) do
      Command.parse(%w[--inplace --partial-dir=.parts src/ dest])
    end

    assert_includes error.message.to_s, "--inplace cannot be used with --partial-dir"
  end

  def test_a_backup_dir_reaches_the_options_record
    options = Command.parse(%w[--backup-dir=.backup src/ dest]).options

    assert_equal ".backup", options.backup_dir
    refute options.backup
    assert options.backups?
  end

  # A `--backup-dir` naming the destination's own directory is rsync's in-place
  # backup scheme: the replaced name becomes `name<suffix>` beside itself, and no
  # directory is sent to the peer. Its default suffix is empty, which would land
  # the copy on the name it replaces, so rsync refuses that pair — measured:
  # "--suffix cannot be empty when --backup-dir is the same as the dest dir".
  def test_a_backup_dir_of_the_destination_is_the_in_place_scheme
    options = Command.parse(%w[--backup-dir=. --suffix=.bak src/ dest]).options

    assert_nil options.backup_dir
    assert options.backup
    assert_equal ".bak", options.backup_suffix
  end

  # Stock refuses an empty suffix without a directory whether or not `-b` is
  # there, and accepts it with one (measured).
  def test_an_empty_suffix_needs_a_backup_dir
    [["-b", "--suffix="], ["--suffix="]].each do |words|
      error = assert_raises(UsageError) { Command.parse(words + ["src/", "dest"]) }
      assert_includes error.message.to_s, "--suffix cannot be empty without a --backup-dir"
    end

    options = Command.parse(%w[-b --suffix= --backup-dir=old src/ dest]).options
    assert_equal "old", options.backup_dir
  end

  def test_a_backup_dir_of_the_destination_needs_a_suffix
    [%w[--backup-dir=. src/ dest], ["--backup-dir=", "src/", "dest"],
     ["--backup-dir=.", "--suffix=", "src/", "dest"]].each do |words|
      error = assert_raises(UsageError) { Command.parse(words) }

      assert_includes error.message.to_s, "--suffix cannot be empty"
    end
  end

  def test_a_backup_dir_with_a_control_byte_is_refused
    error = assert_raises(UsageError) do
      Command.parse(["--backup-dir=/tmp/a\nb", "src/", "dest"])
    end

    assert_includes error.message.to_s, "control byte"
  end
end

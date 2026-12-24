require "./spec_helper"

# The switches that decide what the list holds rather than what happens to a
# file: `-d`/`--dirs`, `-m`/`--prune-empty-dirs`, `--list-only`, the CVS ignore
# list and the two `--no-` forms rsync generated for them. What is checked is
# the mapping onto the core's options record and the one spelling rsync 3.5.0
# itself refuses.
class ListOptionsTest < Minitest::Test
  def test_a_flagless_line_names_no_list_shape
    options = Command.parse(%w[src/ dest]).options

    refute options.dirs
    refute options.prune_empty
    refute options.list_only
    refute options.cvs_exclude
    refute options.force_delete
  end

  def test_dirs_travels_under_both_spellings
    assert Command.parse(%w[-d src/ dest]).options.dirs
    assert Command.parse(%w[--dirs src/ dest]).options.dirs
    refute Command.parse(%w[-d --no-dirs src/ dest]).options.dirs
  end

  # `-r` wins over `-d` in the core ("--recursive takes precedence"), and the
  # builder is what drops the weaker request from the peer's command line, so
  # the parser keeps both flags as they were given.
  # `--files-from` makes the list the thing that is walked: names keep their
  # place (`--relative`), a listed directory is an entry (`--dirs`), and `-a`'s
  # recursion does not apply. An explicit `-r`, `--no-R` or `--no-dirs` still
  # wins, whichever side of `--files-from` it is on (measured against stock).
  def test_files_from_implies_relative_and_dirs_but_not_recursion
    options = Command.parse(%w[--files-from=list -a src/ dest]).options

    assert options.relative
    assert options.dirs
    refute options.recursive
  end

  def test_an_explicit_switch_beats_what_files_from_implies
    recursive = Command.parse(%w[--files-from=list -a -r src/ dest]).options
    flat = Command.parse(%w[-r --no-R --files-from=list src/ dest]).options
    unlisted = Command.parse(%w[--no-dirs --files-from=list src/ dest]).options

    assert recursive.recursive
    refute flat.relative
    refute unlisted.dirs
  end

  def test_recursion_and_dirs_are_kept_apart
    options = Command.parse(%w[-a -d src/ dest]).options

    assert options.recursive
    assert options.dirs
    assert options.walks_directories?
  end

  def test_prune_empty_dirs_travels_under_both_spellings
    assert Command.parse(%w[-m src/ dest]).options.prune_empty
    assert Command.parse(%w[--prune-empty-dirs src/ dest]).options.prune_empty
    refute Command.parse(%w[-m --no-prune-empty-dirs src/ dest]).options.prune_empty
  end

  def test_list_only_is_a_flag_of_its_own
    assert Command.parse(%w[--list-only src/ dest]).options.list_only
  end

  # `--no-list-only` is not one of the negations rsync 3.5.0 accepts (measured:
  # "unknown option"), so it stays an unknown option here too.
  def test_only_the_negations_rsync_knows_are_accepted
    error = assert_raises(UsageError) do
      Command.parse(%w[--list-only --no-list-only src/ dest])
    end

    assert_includes error.message.to_s, "unknown option --no-list-only"
  end

  def test_the_cvs_ignore_list_is_an_option
    assert Command.parse(%w[-C src/ dest]).options.cvs_exclude
    assert Command.parse(%w[--cvs-exclude src/ dest]).options.cvs_exclude
  end

  # rsync never generated a `--no-cvs-exclude` (measured: "unknown option"), so
  # neither does this port.
  def test_the_cvs_ignore_list_has_no_negation
    error = assert_raises(UsageError) do
      Command.parse(%w[-C --no-cvs-exclude src/ dest])
    end

    assert_includes error.message.to_s, "unknown option --no-cvs-exclude"
  end

  def test_force_and_its_negation
    assert Command.parse(%w[--force src/ dest]).options.force_delete
    refute Command.parse(%w[--force --no-force src/ dest]).options.force_delete
  end

  # A switch this port has no use for is answered by name with the reason
  # rather than as a spelling mistake: rsync 3.5.0 has no `--use-qsort` at all,
  # and the order of the list is the protocol's here whatever a caller asks.
  def test_use_qsort_is_refused_by_name
    error = assert_raises(UsageError) do
      Command.parse(%w[--use-qsort src/ dest])
    end

    assert_includes error.message.to_s, "--use-qsort is refused"
    assert_includes error.message.to_s, "has no such option"
    assert_includes error.message.to_s, "the way the protocol compares it"
  end

  # `--prune-empty-dirs` is only readable from protocol 29, and a stock rsync
  # 3.5.0 receiver refuses the option on its own command line below it. The
  # version is one number for the whole transfer here, so the switch raises the
  # default to that floor and a caller that named a lower one is told.
  def test_prune_empty_dirs_raises_the_default_protocol
    assert_equal 29, Command.parse(%w[-m src/ dest]).protocol
    assert_equal 31, Command.parse(%w[-m --protocol=31 src/ dest]).protocol
  end

  def test_prune_empty_dirs_below_its_floor_is_refused
    error = assert_raises(UsageError) { Command.parse(%w[-m --protocol=27 src/ dest]) }

    assert_includes error.message.to_s, "cannot prune empty directories"
    assert_includes error.message.to_s, "--prune-empty-dirs"
  end

  # The list-shape switches cluster with everything else, and a cluster keeps
  # reading after them.
  def test_the_list_shape_switches_cluster
    options = Command.parse(%w[-amC src/ dest]).options

    assert options.recursive
    assert options.prune_empty
    assert options.cvs_exclude
  end
end

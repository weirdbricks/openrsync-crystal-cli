require "./spec_helper"

# The `--no-` forms and the aliases stock rsync 3.5.0 accepts (measured on its
# peer command line and through the trees), and the ones it refuses, which stay
# unknown options. A negation sets the state the switch leaves unset, and the
# later word wins in either order, as it does in stock.
class NegationOptionsTest < Minitest::Test
  # Every short switch's negation, the long negations and the aliases stock
  # takes; each must parse without a refusal.
  def test_stock_accepted_negations_and_aliases_parse
    %w[--no-D --no-o --no-g --no-p --no-t --no-l --no-d --no-H --no-X --no-A
      --no-v --no-i --no-z --no-x --no-c --no-S --no-m --no-s --no-i-r --no-i-d
      --no-U --no-N --no-verbose --no-itemize-changes --no-compress
      --no-one-file-system --no-checksum --no-sparse --no-inplace --no-progress
      --no-numeric-ids --no-backup --no-hard-links --no-from0 --no-timeout
      --no-contimeout --no-msgs2stderr --no-iconv --no-write-devices --no-super
      --no-bwlimit --i-r --i-d --implied-dirs --old-dirs --old-d
      --omit-dir-times --omit-link-times --zc=zlib --zl=3 --log-format=%n
    ].each do |word|
      command = Command.parse([word, "src/", "dest"])
      assert command, "#{word} should parse"
    end
  end

  # The forms stock refuses stay unknown options, with the same name in the
  # message.
  def test_stock_refused_negations_stay_unknown
    %w[--no-a --no-E --no-stats --no-dry-run --no-update --no-size-only
      --no-ignore-times --no-fsync --no-max-delete].each do |word|
      error = assert_raises(UsageError) { Command.parse([word, "src/", "dest"]) }
      assert_includes error.message.to_s, "unknown option #{word}"
    end
  end

  # Later switches win, whichever order they came in.
  def test_a_later_switch_wins_over_an_earlier_negation
    assert Command.parse(%w[-a --no-o src/ dest]).options.recursive
    refute Command.parse(%w[-a --no-o src/ dest]).options.preserve_uids
    assert Command.parse(%w[--no-o -a src/ dest]).options.preserve_uids
    refute Command.parse(%w[-D --no-D src/ dest]).options.devices
    refute Command.parse(%w[-D --no-D src/ dest]).options.specials
  end

  # `--no-X` resets the count of `-X` to nothing, and `--no-x` resets `-x`.
  def test_counted_switches_are_reset_by_their_negation
    refute Command.parse(%w[-XX --no-X src/ dest]).options.xattrs
    assert Command.parse(%w[-X --no-X -X src/ dest]).options.xattrs
    refute Command.parse(%w[-X --no-X -X src/ dest]).options.copy_all_xattrs
    assert_equal 0, Command.parse(%w[-xx --no-x src/ dest]).options.one_file_system
    assert_equal 1, Command.parse(%w[-x --no-x -x src/ dest]).options.one_file_system
    assert_equal 0, Command.parse(%w[-vvv --no-v src/ dest]).verbose
    assert_equal 1, Command.parse(%w[-vv --no-v -v src/ dest]).verbose
  end

  # A quiet run stays quiet whatever `--no-v` says.
  def test_quiet_is_not_undone_by_a_negation
    assert_equal(-1, Command.parse(%w[-q --no-v src/ dest]).verbose)
  end

  # `--no-bwlimit` and `--no-contimeout` take no value and return the option to
  # the unset state.
  def test_value_options_are_unset_by_their_negation
    assert_equal 0_i64, Command.parse(%w[--bwlimit=1 --no-bwlimit src/ dest]).options.bwlimit
    assert_nil Command.parse(%w[--contimeout=5 --no-contimeout src/ dest]).ssh.connect_timeout
    error = assert_raises(UsageError) { Command.parse(%w[--no-bwlimit=5 src/ dest]) }
    assert_includes error.message.to_s, "--no-bwlimit takes no value"
  end

  # `--no-z` drops a method named before it, as stock does, and the zlib method
  # named after it is read again.
  def test_no_z_drops_a_named_method
    refute Command.parse(%w[-a --compress-choice=zlib --no-z src/ dest]).options.compress
    refute Command.parse(%w[-a --compress-choice=zlib --no-z src/ dest]).options.compression?
    assert Command.parse(%w[-a --no-z --zc=zlib src/ dest]).options.compression?
  end

  # The aliases name the switches they stand for.
  def test_aliases_set_the_switch_they_stand_for
    assert Command.parse(%w[--i-r src/ dest]).inc_recurse_requested?
    refute Command.parse(%w[--no-i-r src/ dest]).inc_recurse_requested?
    refute Command.parse(%w[--i-d src/ dest]).options.noimpdirs
    assert Command.parse(%w[--no-i-d src/ dest]).options.noimpdirs
    refute Command.parse(%w[--implied-dirs src/ dest]).options.noimpdirs
    assert Command.parse(%w[--old-dirs src/ dest]).options.dirs
    assert Command.parse(%w[--old-d src/ dest]).options.dirs
    assert Command.parse(%w[--omit-dir-times src/ dest]).options.omit_dir_times
    assert Command.parse(%w[--omit-link-times src/ dest]).options.omit_link_times
    assert_equal Core::Compression::Zlib, Command.parse(%w[--zc=zlib src/ dest]).options.compress_choice
    assert_equal 3, Command.parse(%w[--zl=3 src/ dest]).options.compress_level
  end

  # `--time-limit` is a deadline in whole minutes, the same one `--stop-after`
  # names, and it is kept (see the switch spec); a value of zero is refused.
  def test_time_limit_is_a_minutes_deadline
    assert_equal 5, Command.parse(%w[--time-limit=5 src/ dest]).stop_after
    error = assert_raises(UsageError) { Command.parse(%w[--time-limit=0 src/ dest]) }
    assert_includes error.message.to_s, "invalid --stop-after value: 0"
  end
end

require "./spec_helper"

# The switches read at parse time: what they set, and the combinations and
# protocol floors stock refuses with exit 1 before anything is spawned.
class SwitchOptionsTest < Minitest::Test
  # `--append` and `--append-verify` are one mode, and the last word wins.
  def test_append_modes_and_the_last_word_wins
    assert_equal Core::AppendMode::Append,
      Command.parse(%w[--append-verify --append src/ dest]).options.append
    assert_equal Core::AppendMode::Verify,
      Command.parse(%w[--append --append-verify src/ dest]).options.append
    assert_equal Core::AppendMode::Off,
      Command.parse(%w[--append --no-append src/ dest]).options.append
  end

  # The pairs stock refuses, whichever way round they are given.
  def test_append_refuses_the_pairs_stock_refuses_in_either_order
    %w[-W --whole-file --partial-dir=pd --delay-updates].each do |other|
      [%w[--append], %w[--append-verify]].each do |append|
        ["#{append[0]} #{other}", "#{other} #{append[0]}"].each do |line|
          error = assert_raises(UsageError) do
            Command.parse(line.split + %w[src/ dest])
          end
          assert_includes error.message.to_s, "--append cannot be used with"
        end
      end
    end
  end

  # `-W` and `--no-W` are judged by the state they leave, as stock does.
  def test_append_with_a_later_no_whole_file_is_accepted
    assert Command.parse(%w[--append -W --no-W src/ dest]).options.appending?
  end

  # `-U` carries access times from protocol 28, and a doubled `-U` also opens
  # files without reading their access time, as stock's parser settles it.
  def test_atimes_need_protocol_28_and_a_doubled_one_opens_noatime
    assert_equal 1, Command.parse(%w[-U src/ dest]).atimes_count
    assert_equal 0, Command.parse(%w[-U --no-U src/ dest]).atimes_count

    error = assert_raises(UsageError) { Command.parse(%w[-U --protocol=27 src/ dest]) }
    assert_includes error.message.to_s, "protocol 28"

    doubled = Command.parse(%w[-UU src/ dest])
    assert_equal 2, doubled.atimes_count
    assert doubled.options.open_noatime
    refute Command.parse(%w[-U src/ dest]).options.open_noatime
    refute Command.parse(%w[-UU --no-U src/ dest]).atimes_count.positive?
  end

  # `-y` is a basis search the peer must be able to name, from protocol 29.
  def test_fuzzy_needs_protocol_29
    assert_equal 1, Command.parse(%w[-y src/ dest]).options.fuzzy
    assert_equal 2, Command.parse(%w[-yy src/ dest]).options.fuzzy
    assert_equal 0, Command.parse(%w[-y --no-y src/ dest]).options.fuzzy

    error = assert_raises(UsageError) { Command.parse(%w[-y --protocol=28 src/ dest]) }
    assert_includes error.message.to_s, "--fuzzy needs a peer at protocol 29"
  end

  # `-E` and `--executability` set the flag the options record reads.
  def test_executability_is_a_flag
    assert Command.parse(%w[-E src/ dest]).options.executability
    assert Command.parse(%w[--executability src/ dest]).options.executability
  end

  # `--modify-window` takes a signed number, and `-@` is its short form.
  def test_modify_window_reads_a_signed_number
    assert_equal 2, Command.parse(%w[--modify-window=2 src/ dest]).options.modify_window
    assert_equal(-1, Command.parse(%w[-@-1 src/ dest]).options.modify_window)
    assert_equal 0, Command.parse(%w[-@ 0 src/ dest]).options.modify_window
    assert_nil Command.parse(%w[src/ dest]).options.modify_window
  end

  # `--super` and `--fake-super` describe opposite receiving sides, so the pair
  # is refused by name, whichever comes first.
  def test_super_and_fake_super_are_refused_together
    error = assert_raises(UsageError) { Command.parse(%w[--super --fake-super src/ dest]) }
    assert_includes error.message.to_s, "opposite receiving sides"
    refute Command.parse(%w[--super --no-super src/ dest]).options.super_user
    assert Command.parse(%w[--no-super --super src/ dest]).options.super_user
  end

  # `--usermap` and `--groupmap` take one spec each, and `--chown` is the pair
  # with `*` as the name, refused beside a map of the same kind.
  def test_usermap_groupmap_and_chown
    assert_equal "*:0", Command.parse(%w[--chown=0 src/ dest]).options.usermap
    assert_nil Command.parse(%w[--chown=0 src/ dest]).options.groupmap
    assert_equal "*:0", Command.parse(%w[--chown=:0 src/ dest]).options.groupmap
    options = Command.parse(%w[--chown=0:1 src/ dest]).options
    assert_equal "*:0", options.usermap
    assert_equal "*:1", options.groupmap
    assert_equal "0:1", Command.parse(%w[--usermap=0:1 src/ dest]).options.usermap.to_s
    assert_nil Command.parse(%w[--chown= src/ dest]).options.usermap

    error = assert_raises(UsageError) { Command.parse(%w[--usermap=0:0 --chown=0:0 src/ dest]) }
    assert_includes error.message.to_s, "--chown conflicts with prior --usermap."

    error = assert_raises(UsageError) { Command.parse(%w[--chown=0:0 --groupmap=0:0 src/ dest]) }
    assert_includes error.message.to_s, "--groupmap conflicts with prior --chown."

    error = assert_raises(UsageError) { Command.parse(%w[--usermap=0:0 --usermap=1:1 src/ dest]) }
    assert_includes error.message.to_s, "You can only specify --usermap once."

    error = assert_raises(UsageError) { Command.parse(%w[--chown=0:0 --chown=1:1 src/ dest]) }
    assert_includes error.message.to_s, "user-affecting --chown once"
  end

  # `--info` reads the words stock reads. Its unknown words are refused as stock
  # refuses them, and every word stock accepts is taken, with the levels this
  # port can act on carried into the options and the rest kept for the peer.
  def test_info_accepts_the_stock_words_and_refuses_unknown_ones
    error = assert_raises(UsageError) { Command.parse(%w[--info=bogus src/ dest]) }
    assert_includes error.message.to_s, %(Unknown --info item: "bogus")

    name = Command.parse(%w[--info=name src/ dest])
    assert_equal "NAME", name.options.info
    assert_equal 1, name.info_name_level
    assert Command.parse(%w[--info=progress2 src/ dest]).progress?
    assert_equal "ALL", Command.parse(%w[--info=all src/ dest]).options.info
    assert Command.parse(%w[--info=help src/ dest]).info_help?

    assert Command.parse(%w[--info=stats src/ dest]).stats?
    refute Command.parse(%w[--info=stats0 src/ dest]).stats?
    assert Command.parse(%w[--info=progress src/ dest]).progress?
    silent = Command.parse(["--info=name,none", "src/", "dest"])
    refute silent.stats?
    assert_equal "NONE", silent.options.info
    assert_nil silent.info_name_level.positive? ? "" : nil
    refute Command.parse(%w[--info=all0 src/ dest]).progress?
    Command.parse(["--info=flist0,copy0", "src/", "dest"])
  end

  # `--remove-source-files` is a session option now: the record says the sender
  # removes, and nothing else changes.
  def test_remove_source_files_is_an_option
    assert Command.parse(%w[--remove-source-files src/ dest]).options.removes_sources?
    refute Command.parse(%w[src/ dest]).options.removes_sources?
  end

  # `--remove-sent-files` is the other value of the same option, not an alias:
  # the word named last wins, as stock reads the two (measured both ways), and
  # neither has a `--no-` form.
  def test_remove_sent_files_is_the_other_removal_value
    assert_equal 2, Command.parse(%w[--remove-sent-files src/ dest]).options.remove_source_files
    refute Command.parse(%w[--remove-sent-files src/ dest]).options.modern_removal?
    assert_equal 1, Command.parse(%w[--remove-source-files src/ dest]).options.remove_source_files
    assert_equal 1, Command.parse(%w[--remove-sent-files --remove-source-files src/ dest]).options.remove_source_files
    assert_equal 2, Command.parse(%w[--remove-source-files --remove-sent-files src/ dest]).options.remove_source_files

    %w[--no-remove-sent-files --no-remove-source-files].each do |word|
      error = assert_raises(UsageError) { Command.parse([word, "src/", "dest"]) }
      assert_includes error.message.to_s, "unknown option"
    end
  end

  # `--debug` is taken for the forms that ask for no output: empty, NONE at any
  # level, and a word at level 0 (case does not matter). A later NONE, or a
  # level 0 for the same word, silences what came before it. Anything that
  # prints and an unknown word are refused.
  def test_debug_takes_only_the_forms_that_ask_for_no_output
    [
      ["--debug=NONE"], ["--debug=none"], ["--debug=NONE,NONE"], ["--debug=FLIST0"],
      ["--debug="], ["--debug=ALL0"], ["--debug=all00"], ["--debug=NONE1"],
      ["--debug=FLIST0,,ACL0"], ["--debug=FLIST2", "--debug=FLIST0"],
      ["--debug=FLIST2", "--debug=NONE"], ["--debug=ALL", "--debug=ALL0"],
    ].each do |words|
      Command.parse(words + ["src/", "dest"])
    end

    [
      ["--debug=ALL"], ["--debug=FLIST"], ["--debug=FLIST2"],
      ["--debug=FLIST0", "--debug=FLIST2"], ["--debug=FLIST0,ALL"],
      ["--debug=ALL", "--debug=FLIST0"],
    ].each do |words|
      error = assert_raises(UsageError) { Command.parse(words + ["src/", "dest"]) }
      assert_includes error.message.to_s, "--debug="
    end

    error = assert_raises(UsageError) { Command.parse(%w[--debug=BOGUS src/ dest]) }
    assert_includes error.message.to_s, %(Unknown --debug item: "BOGUS")
    assert_raises(UsageError) { Command.parse(%w[--debug=NAME0 src/ dest]) }
  end

  # The two batch recordings and the replay parse into the record; the pairs
  # that cannot mean anything, and a name the core does not hold, are refused by
  # name before anything is spawned.
  def test_batch_switches_parse_into_the_record
    assert_equal "b.batch", Command.parse(%w[--write-batch=b.batch src/ host:dest]).options.write_batch
    assert_equal "b.batch", Command.parse(%w[--only-write-batch=b.batch host:src/ dest]).options.only_write_batch
    assert_equal "b.batch", Command.parse(%w[--read-batch=b.batch dest]).options.read_batch
    assert Command.parse(%w[--read-batch=b.batch dest]).options.replaying?
  end

  def test_batch_conflicts_are_refused
    error = assert_raises(UsageError) do
      Command.parse(%w[--write-batch=b --read-batch=b dest])
    end
    assert_includes error.message.to_s, "cannot be used together"

    error = assert_raises(UsageError) { Command.parse(%w[--write-batch= src/ host:dest]) }
    assert_includes error.message.to_s, "batch file name is empty"
  end
end

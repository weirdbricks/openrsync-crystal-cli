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

  # `-U` carries access times from protocol 28, and a doubled `-U` is refused
  # by name (its other half is `--open-noatime`).
  def test_atimes_need_protocol_28_and_a_doubled_one_is_refused
    assert_equal 1, Command.parse(%w[-U src/ dest]).atimes_count
    assert_equal 0, Command.parse(%w[-U --no-U src/ dest]).atimes_count

    error = assert_raises(UsageError) { Command.parse(%w[-U --protocol=27 src/ dest]) }
    assert_includes error.message.to_s, "protocol 28"

    error = assert_raises(UsageError) { Command.parse(%w[-UU src/ dest]) }
    assert_includes error.message.to_s, "-UU is refused"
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
end

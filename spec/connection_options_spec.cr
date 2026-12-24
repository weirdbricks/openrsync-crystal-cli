require "./spec_helper"

# The two switches that change the *connection* rather than the transfer:
# `--secluded-args`/`-s`, which stops the remote command line and moves the rest
# of it onto the stream, and `--inc-recursive`, which asks for a file list that
# arrives in chunks during the transfer.
#
# Neither is decided here. The words are the core's
# (`ServerArgs.protected_arguments`), the letter and the session are the ssh
# transport's, and what a run really asks for is the core's own
# `ServerArgs.asks_for_inc_recurse?`. What argv owns is the flag, the protocol
# floor the letter needs, and the refusal when the protocol cannot carry it.
class ConnectionOptionTest < Minitest::Test
  include CLIHelpers

  # `-s` in a cluster and on its own are the same switch, and neither changes
  # anything else about the run: the letter is not a transfer option, so the
  # version this side announces stays where it was.
  def test_the_short_spelling_of_secluded_args_is_carried
    clustered = Command.parse(%w[-as src/ dest])
    separate = Command.parse(%w[-a -s src/ dest])

    [clustered, separate].each do |command|
      assert command.protect_args?
      assert command.options.recursive
      assert_equal 32, command.protocol
    end
  end

  # `--protect-args` is the spelling rsync kept as an alias, and both have to
  # mean exactly what `-s` means.
  def test_both_long_spellings_of_secluded_args_are_carried
    %w[--secluded-args --protect-args].each do |word|
      command = Command.parse(["-a", word, "src/", "dest"])

      assert command.protect_args?, word
      assert_equal ["src/", "dest"], command.operands
    end
  end

  # rsync 3.5.0 accepts `--no-secluded-args` (measured), and the state it names
  # is the one a run with no letter is in, so it is read and changes nothing.
  def test_the_negation_of_secluded_args_clears_it
    command = Command.parse(%w[-a --no-secluded-args src/ dest])

    refute command.protect_args?
    assert command.options.recursive
    assert_equal 32, command.protocol
  end

  # A `--no-` form is the state after it, not before it: the words are read in
  # order, so the last spelling of a flag is the one that stands.
  def test_a_later_negation_wins_over_an_earlier_letter
    command = Command.parse(%w[-s --no-secluded-args src/ dest])

    refute command.protect_args?
  end

  # Incremental recursion is asked for by default, as stock rsync asks for it:
  # the letter travels in the protocol-30 capability string, and the default
  # announcement (32, stock's) carries it. The switch changes nothing else.
  def test_inc_recursive_is_on_by_default
    command = Command.parse(%w[-a src/ dest])

    assert_equal 32, command.protocol
    assert command.inc_recurse_requested?
    assert command.inc_recurse?
  end

  # A default request is not a named one, so a lower `--protocol` drops it
  # without a word: no protocol floor is asked of a switch nobody gave.
  def test_a_default_request_is_dropped_silently_below_protocol_30
    command = Command.parse(%w[-a --protocol=27 src/ dest])

    assert command.inc_recurse_requested?
    refute command.inc_recurse?
    assert_equal 27, command.protocol
  end

  def test_inc_recursive_named_keeps_the_default_protocol
    command = Command.parse(%w[-a --inc-recursive src/ dest])

    assert_equal 32, command.protocol
    assert command.inc_recurse_requested?
    assert command.inc_recurse?
  end

  # The decision is the core's, not the CLI's: whatever it answers for these
  # options at this version is what the run does.
  def test_the_decision_is_the_cores_own_answer
    [%w[-a --inc-recursive], %w[-d --inc-recursive]].each do |words|
      command = Command.parse(words + %w[src/ dest])

      # The direction is not known until the two operands are classified, so
      # the CLI settles only the protocol half here; the transport narrows the
      # rest with the mode it is given. For these two shapes the sending side
      # keeps the letter, which is what the core answers for it.
      assert_equal OpenRsyncCrystalCore::ServerArgs.asks_for_inc_recurse?(
        command.options, command.protocol,
        OpenRsyncCrystalCore::TransferRole::Sender),
        command.options.inc_recurse?(command.protocol,
          OpenRsyncCrystalCore::TransferRole::Sender), words.join(" ")
    end
  end

  # A run the core disarms still announces the version that carries the letter,
  # because the request is the caller's and the protocol floor is the CLI's own
  # refusal. Which direction loses the letter is the core's asymmetric rule and
  # is settled by the transport with the mode it is given: for these options a
  # pull is answered with one list and a push keeps the letter.
  def test_a_run_the_core_disarms_still_announces_the_version
    run = Core::Options.new(recursive: true, del: Core::DeleteMode::Before)
    refute OpenRsyncCrystalCore::ServerArgs.asks_for_inc_recurse?(run, 31,
      OpenRsyncCrystalCore::TransferRole::Receiver)
    assert OpenRsyncCrystalCore::ServerArgs.asks_for_inc_recurse?(run, 31,
      OpenRsyncCrystalCore::TransferRole::Sender)

    [%w[-a --delete-before], %w[-d]].each do |words|
      command = Command.parse(words + %w[--inc-recursive src/ dest])

      assert_equal 32, command.protocol, words.join(" ")
      assert command.inc_recurse_requested?, words.join(" ")
      assert command.inc_recurse?, words.join(" ")
    end
  end

  def test_the_negation_of_inc_recursive_turns_it_off
    command = Command.parse(%w[-a --inc-recursive --no-inc-recursive src/ dest])

    refute command.inc_recurse_requested?
    refute command.inc_recurse?
    assert_equal 32, command.protocol
    assert_equal ["src/", "dest"], command.operands
  end

  # Below 30 there is no capability string for the letter to travel in, so the
  # request can only be honoured by dropping it. Stock rsync 3.5.0 drops it
  # silently there (measured: the same command line runs, exits 0 and writes no
  # `i`); this port refuses by name instead, before anything is spawned.
  def test_inc_recursive_below_the_protocol_that_carries_it_is_refused
    error = assert_raises(UsageError) do
      Command.parse(%w[-a --inc-recursive --protocol=27 src/ dest])
    end

    assert_includes error.message.to_s, "--inc-recursive"
    assert_includes error.message.to_s, "protocol 30 or higher"
  end

  def test_the_refusal_is_a_syntax_error_status
    status, output, diagnostics = run_cli(
      %w[-a --inc-recursive --protocol=29 src/ dest])

    assert_equal 1, status
    assert_empty output
    assert_includes diagnostics, "--inc-recursive needs a peer at protocol 30"
  end

  # `--inc-recurse` is not a rsync spelling at all (measured: "unknown option"),
  # and neither is `--no-inc-recurse`, so neither is invented here.
  def test_the_other_spelling_of_inc_recursive_is_unknown
    error = assert_raises(UsageError) { Command.parse(%w[--no-inc-recurse src/ dest]) }

    assert_includes error.message.to_s, "unknown option --no-inc-recurse"
  end
end

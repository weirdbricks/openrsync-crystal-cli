require "./spec_helper"

# `--secluded-args`/`-s` and `--inc-recursive` against a real stock `rsync
# --server`, driven through the `-e` stand-in the suite already uses.
#
# Neither switch shows up in the tree alone, so each is measured where it does:
# on the remote command line the peer is handed, and — for `-s` — on the first
# bytes of the connection, which is where the words the command line gave up
# actually travel. Both were measured off stock rsync 3.5.0 first, and the
# command lines and word lists below are what it produced.
class ConnectionInteropTest < Minitest::Test
  include CLIHelpers
  include TreeAssertions
  include InteropTrees

  # Stock rsync 3.5.0 hands its peer `rsync --server -slogDtpre.iLsfxCIvu` for a
  # push and `rsync --server --sender -slogDtpre.iLsfxCIvu` for a pull: the
  # command line stops right after the letter, and everything it would have
  # written next travels on the stream. This port writes the letter as its own
  # word, so the peer's command line ends at `-s` and names no path at all —
  # which is the assertion here: the sink is nowhere on it, and the sink is what
  # the transfer writes. The sink directory's own name holds a space, which is
  # one of the reasons the words travel raw instead.
  def test_a_secluded_push_stops_the_command_line_and_sends_the_words
    root = scratch_root
    source = File.join(root, "source")
    dest = File.join(root, "de st")
    Dir.mkdir_p(source)
    Dir.mkdir_p(dest)
    build_fixture(source)

    # Stock rsync 3.5.0's own first words for `-a -s`: the program's name, the
    # full stop and the destination, then the empty word that ends the list.
    # Everything after them is the version banner.
    expected = ["rsync", ".", dest]

    begin
      with_trees(WIRE_STAND_IN) do |_source, _dest, program|
        peer_wire(expected) do |wire, log|
          status, _, diagnostics = run_cli(
            ["-a", "-s", "-e", program, "#{source}/", "host:#{dest}"])

          assert_equal 0, status, diagnostics
          assert_same_tree source, dest
          argv = File.read(log).strip
          assert_includes argv, "--server"
          assert argv.ends_with?("-s"), argv
          refute_includes argv, dest
          assert_equal expected.map { |word| "#{word}\0" }.join + "\0", File.read(wire)
        end
      end
    ensure
      FileUtils.rm_rf(root)
    end
  end

  # The pull is the same shape with the source on the wire instead of the
  # destination: stock rsync 3.5.0 writes `rsync\0.\0<sources>/\0\0` for a pull
  # that asked for the option, and so does this port.
  def test_a_secluded_pull_sends_the_source_over_the_connection
    root = scratch_root
    source = File.join(root, "so urce")
    dest = File.join(root, "dest")
    Dir.mkdir_p(source)
    Dir.mkdir_p(dest)
    build_fixture(source)

    expected = ["rsync", ".", "#{source}/"]

    begin
      with_trees(WIRE_STAND_IN) do |_source, _dest, program|
        peer_wire(expected) do |wire, log|
          status, _, diagnostics = run_cli(
            ["-a", "-s", "-e", program, "host:#{source}/", dest])

          assert_equal 0, status, diagnostics
          assert_same_tree source, dest
          argv = File.read(log).strip
          assert_includes argv, "--sender"
          assert argv.ends_with?("-s"), argv
          refute_includes argv, source
          assert_equal expected.map { |word| "#{word}\0" }.join + "\0", File.read(wire)
        end
      end
    ensure
      FileUtils.rm_rf(root)
    end
  end

  # `--inc-recursive` travels as the `i` of the protocol-30 capability string,
  # which is the core's own spelling of it. Stock rsync 3.5.0 writes the letter
  # in its own cluster (`-e.iLsfxCIvu` to this port's `-e.ifxCv`); what both
  # ends agree on is the `i`, and the tree proves the chunked list was read and
  # written rather than merely asked for.
  def test_an_incremental_recursion_push_asks_for_the_chunked_list
    expected = "-#{Core::Session.capability_string(30, negotiate: true, inc_recurse: true)}"

    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--inc-recursive", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_includes File.read(log), expected
      end
    end
  end

  def test_an_incremental_recursion_pull_reads_the_chunked_list
    expected = "-#{Core::Session.capability_string(30, negotiate: true, inc_recurse: true)}"

    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--inc-recursive", "-e", program, "host:#{source}/", dest])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_includes File.read(log), expected
      end
    end
  end

  # The negated form names the single list every other run carries, so the `i`
  # is not in the capability string at all.
  def test_the_negation_asks_for_one_list
    inc = "-#{Core::Session.capability_string(30, negotiate: true, inc_recurse: true)}"

    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--protocol=30", "--inc-recursive", "--no-inc-recursive",
           "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        refute_includes File.read(log), inc
      end
    end
  end

  # A protocol that cannot carry the letter is refused before ssh is spawned, so
  # the peer never hears about a request this side could not have honoured.
  # (Stock rsync 3.5.0 drops the letter silently there — measured — which is a
  # transfer that is not the one the caller asked for.)
  def test_a_protocol_that_cannot_carry_it_spawns_nothing
    with_trees do |source, dest, program|
      peer_argv do |log|
        status, output, diagnostics = run_cli(
          ["-a", "--inc-recursive", "--protocol=27", "-e", program,
           "#{source}/", "host:#{dest}"])

        assert_equal 1, status
        assert_empty output
        assert_includes diagnostics, "--inc-recursive needs a peer at protocol 30"
        assert_empty File.read(log)
        assert_empty Dir.children(dest)
      end
    end
  end

  # A default run asks for the chunked list without a switch, as stock rsync
  # does: the default announcement (32) carries the letter, so the peer is asked
  # for it on the command line with no `--inc-recursive` given.
  def test_a_default_run_asks_for_the_chunked_list
    expected = "-#{Core::Session.capability_string(32, negotiate: true, inc_recurse: true)}"

    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_includes File.read(log), expected
      end
    end
  end

  # An untimed `--delete` is a delete during the transfer from protocol 30 on,
  # as stock settles it (its own command line says a bare `--delete`, which the
  # core spells as the timing it settles to).
  def test_a_default_delete_is_during_the_transfer
    with_trees do |source, dest, program|
      File.write(File.join(dest, "stale.txt"), "old\n")
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--delete", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        assert_includes File.read(log), "--delete-during"
        refute_includes File.read(log), "--delete-before"
      end
    end
  end

  # A stand-in whose stock peer announces protocol 27: the remote `rsync --server`
  # is given `--protocol=27`, which a stock server takes as its own version, so
  # the two ends settle below the 32 this port announces.
  PEER_AT_27 = STAND_IN.sub(
    "exec /bin/sh -c \"$*\"\n",
    "exec /bin/sh -c \"$(printf '%s' \"$*\" | sed 's/^rsync --server/rsync --protocol=27 --server/')\"\n")

  # A peer that announces less is not refused: the default run settles at 27 and
  # moves the same tree in both directions.
  def test_a_default_run_against_a_peer_at_27_moves_the_tree_both_ways
    with_trees(PEER_AT_27) do |source, dest, program|
      status, _, diagnostics = run_cli(["-a", "-e", program, "#{source}/", "host:#{dest}"])

      assert_equal 0, status, diagnostics
      assert_same_tree source, dest

      pulled = File.join(File.dirname(source), "pulled")
      Dir.mkdir_p(pulled)
      status, _, diagnostics = run_cli(["-a", "-e", program, "host:#{source}/", pulled])

      assert_equal 0, status, diagnostics
      assert_same_tree source, pulled
    end
  end

  # A named lower `--protocol` cannot carry the default request, so the request
  # is dropped and the run goes on: no refusal, and no letter on the command line.
  def test_a_named_lower_protocol_drops_the_default_request_quietly
    expected = "-#{Core::Session.capability_string(30, negotiate: true, inc_recurse: true)}"

    with_trees do |source, dest, program|
      peer_argv do |log|
        status, _, diagnostics = run_cli(
          ["-a", "--protocol=27", "-e", program, "#{source}/", "host:#{dest}"])

        assert_equal 0, status, diagnostics
        assert_same_tree source, dest
        refute_includes File.read(log), expected
      end
    end
  end
end

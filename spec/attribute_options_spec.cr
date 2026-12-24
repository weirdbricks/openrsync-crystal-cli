require "./spec_helper"

# The attribute switches: `-X`/`--xattrs`, its doubled form, `-A`/`--acls` and
# `--fake-super`. What is checked here is the mapping onto the core's options
# record, the protocol floor they imply and the one combination rsync itself
# refuses — all of it before anything is spawned.
class AttributeOptionsTest < Minitest::Test
  def test_a_flagless_line_carries_no_attributes
    options = Command.parse(%w[src/ dest]).options

    refute options.xattrs
    refute options.copy_all_xattrs
    refute options.acls
    refute options.fake_super
  end

  def test_the_short_and_long_spellings_of_xattrs_agree
    short = Command.parse(%w[-X src/ dest]).options
    long = Command.parse(%w[--xattrs src/ dest]).options

    [short, long].each do |options|
      assert options.xattrs
      refute options.copy_all_xattrs
    end
  end

  # rsync's doubled `-X` is the copy-all mode, which carries rsync's own
  # metadata names as ordinary data too. It implies `-X`, so a caller sets both
  # flags and the core reads the pair.
  def test_a_doubled_xattrs_copies_rsyncs_own_names_too
    {
      %w[-XX src/ dest],
      %w[-X -X src/ dest],
      %w[--xattrs --xattrs src/ dest],
    }.each do |words|
      options = Command.parse(words).options

      assert options.xattrs, words.inspect
      assert options.copy_all_xattrs, words.inspect
    end
  end

  # `--no-xattrs` is rsync's negation and means "not at all", so it clears a
  # count rather than decrementing it: `-XX --no-xattrs` carries nothing.
  def test_the_negation_clears_the_count
    options = Command.parse(%w[-XX --no-xattrs src/ dest]).options

    refute options.xattrs
    refute options.copy_all_xattrs
  end

  def test_acls_travel_as_a_flag
    assert Command.parse(%w[-A src/ dest]).options.acls
    assert Command.parse(%w[--acls src/ dest]).options.acls
    refute Command.parse(%w[-A --no-acls src/ dest]).options.acls
  end

  # `-A` implies `-p` in the core, because an ACL's mask is the mode's group
  # bits: a receiving peer that kept its own mode would leave the two
  # disagreeing. The parser hands over the flag and the record settles it.
  def test_acls_imply_preserved_permissions
    options = Command.parse(%w[-A src/ dest]).options

    refute options.preserve_perms
    assert options.preserve_perms?
  end

  def test_fake_super_is_a_flag_of_its_own
    assert Command.parse(%w[--fake-super src/ dest]).options.fake_super
    refute Command.parse(%w[--fake-super src/ dest]).options.xattrs
  end

  # Stock rsync 3.5.0 refuses the pair by name (measured: "--fake-super
  # conflicts with -XX", exit 1), and so does the core, so the caller is told
  # here — with both switches named — before a peer is spawned.
  def test_the_doubled_xattrs_conflicts_with_fake_super
    error = assert_raises(UsageError) do
      Command.parse(%w[-XX --fake-super src/ dest])
    end

    assert_includes error.message.to_s, "--fake-super conflicts with -XX"
  end

  # A single `-X` beside `--fake-super` is the combination rsync allows: the
  # doubled form is what contradicts it.
  def test_a_single_xattrs_beside_fake_super_is_allowed
    options = Command.parse(%w[-X --fake-super src/ dest]).options

    assert options.xattrs
    assert options.fake_super
    refute options.copy_all_xattrs
  end

  # An attribute block is written with the byte-reduced integers protocol 30
  # added, which the default announcement (32) carries, so a run that asks for
  # one keeps the default and needs no version of its own.
  def test_attributes_keep_the_default_protocol
    assert_equal 32, Command.parse(%w[-X src/ dest]).protocol
    assert_equal 32, Command.parse(%w[-A src/ dest]).protocol
  end

  def test_a_named_protocol_is_not_raised_by_attributes
    assert_equal 31, Command.parse(%w[-X --protocol=31 src/ dest]).protocol
  end

  # A caller that named a lower version is told rather than silently having its
  # choice overruled. rsync itself fails later, mid-handshake, with a protocol
  # error; the version is known here, so the answer comes before anything runs.
  def test_attributes_below_protocol_30_are_refused
    xattrs = assert_raises(UsageError) { Command.parse(%w[-X --protocol=27 src/ dest]) }
    acls = assert_raises(UsageError) { Command.parse(%w[-A --protocol=27 src/ dest]) }

    assert_includes xattrs.message.to_s, "-X"
    assert_includes xattrs.message.to_s, "30"
    assert_includes acls.message.to_s, "-A"
    assert_includes acls.message.to_s, "30"
  end

  # The switches cluster like every other short switch, and a doubled `-X` in a
  # cluster is still the copy-all form.
  def test_attribute_switches_cluster
    options = Command.parse(%w[-aAX src/ dest]).options

    assert options.recursive
    assert options.acls
    assert options.xattrs
    refute options.copy_all_xattrs

    assert Command.parse(%w[-aXX src/ dest]).options.copy_all_xattrs
  end

  # `--no-xattrs` and `--no-acls` are popt's own negations, which stock rsync
  # 3.5.0 accepts (measured); `--no-fake-super` is not, and this port follows
  # that split rather than inventing a negation rsync would refuse.
  def test_only_the_negations_rsync_knows_are_accepted
    refute Command.parse(%w[-X --no-xattrs src/ dest]).options.xattrs
    refute Command.parse(%w[-A --no-acls src/ dest]).options.acls

    error = assert_raises(UsageError) do
      Command.parse(%w[--fake-super --no-fake-super src/ dest])
    end

    assert_includes error.message.to_s, "unknown option --no-fake-super"
  end
end

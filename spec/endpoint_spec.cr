require "./spec_helper"

class EndpointTest < Minitest::Test
  # A colon after the first path separator is part of a local name, the same
  # test openrsync `main.c` uses, so a directory called `sub:x` stays local.
  def test_a_colon_after_a_separator_is_a_local_name
    endpoint = Endpoint.parse("dir/sub:x")

    assert endpoint.local?
    assert_nil endpoint.host
    assert_equal "dir/sub:x", endpoint.path
  end

  def test_a_plain_path_is_local
    endpoint = Endpoint.parse("./a:b")

    assert endpoint.local?
    assert_equal "./a:b", endpoint.path
  end

  def test_an_absolute_path_is_local
    endpoint = Endpoint.parse("/srv/data/")

    assert endpoint.local?
    assert_equal "/srv/data/", endpoint.path
  end

  def test_a_bare_name_is_local
    endpoint = Endpoint.parse("data")

    assert_equal "data", endpoint.path
  end

  def test_host_and_path_split_at_the_first_colon
    endpoint = Endpoint.parse("example.org:/srv/dest")

    assert endpoint.remote?
    assert_equal "example.org", endpoint.target
    assert_equal "/srv/dest", endpoint.path
  end

  def test_a_relative_remote_path_is_kept_as_written
    endpoint = Endpoint.parse("example.org:backup/2026")

    assert_equal "example.org", endpoint.target
    assert_equal "backup/2026", endpoint.path
  end

  # The user stays on the destination word: ssh and stock rsync both read it
  # there, so splitting it off and passing `-l` would be a second spelling of
  # the same thing.
  def test_a_user_stays_on_the_destination
    endpoint = Endpoint.parse("deploy@example.org:/srv/dest")

    assert_equal "deploy@example.org", endpoint.target
    assert_equal "/srv/dest", endpoint.path
  end

  # Everything after the colon is a remote word, so a colon or a space there is
  # the remote's business and must survive parsing.
  def test_a_remote_path_keeps_its_spaces_and_colons
    endpoint = Endpoint.parse("example.org:/srv/a dir:x")

    assert_equal "/srv/a dir:x", endpoint.path
  end

  def test_a_bracketed_address_is_remote
    endpoint = Endpoint.parse("[::1]:/srv/dest")

    assert_equal "::1", endpoint.target
    assert_equal "/srv/dest", endpoint.path
  end

  def test_a_bracketed_word_without_a_colon_is_local
    endpoint = Endpoint.parse("[notes]")

    assert endpoint.local?
    assert_equal "[notes]", endpoint.path
  end

  # `:path` is a remote end with no host of its own: the transfer gives it the
  # host the other operands name (`Transfer`), and refuses it when none does.
  def test_an_empty_host_is_a_remote_end_with_no_host
    endpoint = Endpoint.parse(":/srv/dest")

    assert endpoint.remote?
    assert_equal "", endpoint.target
    assert_equal "/srv/dest", endpoint.path
  end

  # `host:` names the login directory, which is `.` on the wire, as stock sends it.
  def test_an_empty_remote_path_is_the_login_directory
    endpoint = Endpoint.parse("example.org:")

    assert_equal "example.org", endpoint.target
    assert_equal ".", endpoint.path
  end

  def test_an_empty_operand_is_a_syntax_error
    assert_raises(UsageError) { Endpoint.parse("") }
  end

  # Daemon forms are refused by name rather than misread as a path on a host
  # called `example.org:`.
  def test_a_daemon_module_is_refused
    error = assert_raises(UsageError) { Endpoint.parse("example.org::module/path") }

    assert_includes error.message.to_s, "daemon mode is not supported"
  end

  # A module form with no host at all is still a daemon form, not an empty
  # host.
  def test_a_bare_daemon_module_is_refused
    error = assert_raises(UsageError) { Endpoint.parse("::module") }

    assert_includes error.message.to_s, "daemon mode is not supported"
  end

  def test_a_daemon_url_is_refused
    error = assert_raises(UsageError) { Endpoint.parse("rsync://example.org/module/path") }

    assert_includes error.message.to_s, "daemon mode is not supported"
  end

  def test_a_local_end_has_no_destination
    assert_raises(Exception) { Endpoint.parse("/srv/data").target }
  end
end

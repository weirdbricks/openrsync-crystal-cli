require "./spec_helper"

# The replay script's text, without a transfer: the words it is built from,
# the here-document, and what `sh` reads back from the quoted words.
class BatchScriptTest < Minitest::Test
  include InteropTrees

  Script = OpenRsyncCrystal::BatchScript

  def test_a_pull_script_names_the_batch_and_the_destination
    words = ["-a", "-e", "./rsh.sh", "--only-write-batch=O2", "h:/abs/src/", "d1/"]
    assert_equal "'rsync' '-a' '-e' './rsh.sh' --read-batch='O2' ${1:-'d1/'}\n",
      Script.text(words, "d1/", [] of String, "rsync")
  end

  # The filter switches leave the words; their rules go to the here-document,
  # and the batch switch is replaced where it stood.
  def test_filter_switches_move_into_a_here_document
    words = ["-av", "-e", "./rsh.sh", "--exclude=*.o", "--exclude-from=/dev/null",
             "--write-batch=sp ace/B", "src/", "h:/abs/d2/"]
    lines = ["- *.o"]
    assert_equal "'rsync' --filter='._-' '-av' '-e' './rsh.sh' --read-batch='sp ace/B' " \
                 "${1:-'/abs/d2/'} <<'#E#'\n- *.o\n#E#\n",
      Script.text(words, "/abs/d2/", lines, "rsync")
  end

  def test_a_split_batch_switch_stays_split
    words = ["-a", "--write-batch", "B3", "src/", "h:/d/"]
    assert_equal "'rsync' '-a' --read-batch 'B3' ${1:-'/d/'}\n",
      Script.text(words, "/d/", [] of String, "rsync")
  end

  def test_a_split_filter_takes_its_value_with_it
    words = ["-a", "--exclude", "x", "-f", "- y", "--files-from=list", "--files-from", "l2",
             "-F", "--write-batch=B", "src/", "d/"]
    assert_equal "'rsync' --filter='._-' '-a' '-F' --read-batch='B' ${1:-'d/'} <<'#E#'\n" \
                 "- x\n#E#\n",
      Script.text(words, "d/", ["- x"], "rsync")
  end

  # A cluster is kept whole with its value, as stock keeps it.
  def test_a_cluster_with_a_filter_letter_is_kept
    words = ["-avf", "- *.o", "--write-batch=B", "src/", "d/"]
    assert_equal "'rsync' --filter='._-' '-avf' '- *.o' --read-batch='B' ${1:-'d/'} <<'#E#'\n" \
                 "- *.o\n#E#\n",
      Script.text(words, "d/", ["- *.o"], "rsync")
  end

  # Everything after `--` is an operand; the `--` itself stays.
  def test_a_double_dash_is_kept_and_the_operands_are_not
    words = ["-a", "--write-batch=B", "--", "src/", "h:/d/"]
    assert_equal "'rsync' '-a' --read-batch='B' '--' ${1:-'/d/'}\n",
      Script.text(words, "/d/", [] of String, "rsync")
  end

  def test_a_name_with_quotes_spaces_and_dollars_is_quoted_for_sh
    words = ["--write-batch=it's $HOME `x` \"y\"", "src/", "d/"]
    assert_equal "'rsync' --read-batch='it'\\''s $HOME `x` \"y\"' ${1:-'d'\\''/'}\n",
      Script.text(words, "d'/", [] of String, "rsync")
  end

  def test_the_destination_is_the_path_with_the_host_taken_off
    assert_equal "/abs/d2/", Script.destination("h:/abs/d2/")
    assert_equal "", Script.destination("h:")
    assert_equal ".", Script.destination("h:.")
    assert_equal "d1/", Script.destination("d1/")
  end

  # Rules are written as stock writes them, the clear drops the rules before
  # it, and a dir-merge is written with its `:` type letter.
  def test_rules_are_written_in_order_after_a_clear
    rules = OpenRsyncCrystalCore::Rules.new
    rules.add("- a")
    rules.add("!")
    rules.add("-p /q/")
    rules.add("dir-merge /.rsync-filter")
    rules.add("exclude .rsync-filter")
    assert_equal ["-p /q/", ": /.rsync-filter", "- .rsync-filter"],
      Script.lines(rules.rules)
  end

  # A rule with a newline in it would put a line of its own into the script,
  # which could be the marker; it is refused before anything is written.
  def test_a_rule_with_a_newline_is_refused
    rules = OpenRsyncCrystalCore::Rules.new
    rules.add("- a\n#E#")
    error = assert_raises(OpenRsyncCrystalCore::FilterError) { Script.lines(rules.rules) }
    assert_includes error.message.to_s, "cannot write a filter rule containing a newline"
  end

  # The script is read by sh, so what matters is the argument vector it gives
  # the client: a stand-in `rsync` function prints each word NUL-terminated,
  # and an empty `$1` takes the destination the script names.
  def test_sh_reads_back_the_words_it_was_given
    name = "it's a\nbatch $x \"`y`\""
    words = ["-a", "--write-batch=#{name}", "--", "src/", "h:/abs/d2 '/"]
    text = Script.text(words, "/abs/d2 '/", [] of String, "rsync")

    root = scratch_root
    begin
      path = File.join(root, "script.sh")
      File.write(path, text)
      output = IO::Memory.new
      status = Process.run("sh",
        ["-c", %q(rsync() { for a; do printf '%s\0' "$a"; done; }; f=$2; set -- "$1"; . "$f"),
         "sh", "", path],
        output: output, error: STDERR).exit_code
      assert_equal 0, status
      assert_equal ["-a", "--read-batch=#{name}", "--", "/abs/d2 '/"],
        output.to_s.chomp('\0').split('\0')
    ensure
      FileUtils.rm_rf(root)
    end
  end
end

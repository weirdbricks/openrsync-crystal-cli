module OpenRsyncCrystal
  # The replay script `--write-batch` and `--only-write-batch` leave beside the
  # batch file: `FILE.sh`, which runs the same client with `--read-batch` on the
  # recording. It is written the way stock rsync 3.5.0 writes its own, from the
  # argument words as the user gave them, with one difference of substance: the
  # first word is the name this program was started under (`PROGRAM_NAME`), so
  # the script runs the client that recorded the batch.
  #
  # Every word is quoted for `sh`, so a name with a quote, a space, `$` or a
  # newline is read back as the name it was. The source operands are dropped,
  # the destination is the path the run writes to with the host taken off, and
  # the rule switches move their rules into a here-document that `--filter='._-'`
  # reads, as stock does.
  module BatchScript
    extend self

    # The first word of the script. A spec that runs the script sets it to a
    # name it can predict; a run uses the name it was started under.
    class_property client : String = PROGRAM_NAME

    # The marker that ends the here-document. A rule's text always starts with
    # its type letter, so a line of rule text cannot be this marker unless the
    # rule holds a newline, which is refused (see #lines).
    MARKER = "#E#"

    # Long switches that leave the words: the rule switches, whose rules go into
    # the here-document, and `--files-from`, whose names the batch already holds.
    REMOVED_LONG = ["filter", "exclude", "include", "exclude-from", "include-from",
                    "files-from"]

    # Batch switches the script names with `--read-batch` instead.
    BATCH_LONG = ["write-batch", "only-write-batch"]

    # The script for one run. *words* are the argument words as the user gave
    # them, *destination* is the path the run writes to, and *lines* is the rule
    # text for the here-document (see #lines). Without rules there is no
    # here-document and no `--filter`, as stock writes it.
    def text(words : Array(String), destination : String, lines : Array(String),
             client : String = self.client) : String
      parts = [quote(client)]
      parts << "--filter='._-'" unless lines.empty?
      parts.concat(tokens(words))
      parts << "${1:-#{quote(destination)}}"

      String.build do |io|
        io << parts.join(' ')
        if lines.empty?
          io << '\n'
        else
          io << " <<'" << MARKER << "'\n"
          lines.each { |line| io << line << '\n' }
          io << MARKER << '\n'
        end
      end
    end

    # The rule text the here-document holds, in the order the rules take effect:
    # a clear drops the rules before it, and a merge directive is not written,
    # because the rules of its file are in the list in its place. Each rule is
    # written as its type letter, its modifiers and a space, then its pattern,
    # as stock writes a rule. A rule with a newline in it cannot be written,
    # which stock also refuses, after it has written a broken script.
    def lines(rules : Array(Core::FilterRule)) : Array(String)
      kept = [] of String
      rules.each do |rule|
        if rule.type.clear?
          kept.clear
        elsif !rule.type.merge?
          kept << "#{rule.wire_command}#{rule.pattern}#{rule.wire_postfix}"
        end
      end

      if kept.any?(&.includes?('\n'))
        raise Core::FilterError.new(
          "cannot write a filter rule containing a newline to the batch replay script")
      end
      kept
    end

    # The path a remote or local destination names in the script: the path with
    # the host taken off, which stock writes as it is. A remote word with an
    # empty path (`host:`) is written as the empty string, not as `.`.
    def destination(word : String) : String
      endpoint = Endpoint.parse(word)
      return endpoint.path unless endpoint.remote?
      return "" if endpoint.path == "." && word.ends_with?(':')

      endpoint.path
    end

    # Writes the script to *path*. A new file is 0700 (less the umask, as any
    # new file is); an existing one keeps its mode and is replaced in place.
    def write(path : String, text : String) : Nil
      File.open(path, "w", 0o700, &.print(text))
    end

    # The words of the script after the client: each kept switch in its place,
    # quoted as stock quotes it. A batch switch becomes `--read-batch` with the
    # same name; a filter switch and its value are gone; any other word is kept,
    # with a value that its switch takes (the next word, or the rest of a
    # cluster) kept as well. Operands are dropped, and so is everything after the
    # `--` that ends the switches, apart from the `--` itself.
    private def tokens(words : Array(String)) : Array(String)
      result = [] of String
      index = 0
      operands_only = false
      while index < words.size
        word = words[index]
        index += 1

        if operands_only || word == "-" || !word.starts_with?('-')
          next
        elsif word == "--"
          operands_only = true
          result << quote(word)
        elsif word.starts_with?("--")
          index = long_tokens(word, words, index, result)
        elsif word == "-f"
          # The short filter with its value in the next word: both are gone.
          index += 1 if index < words.size
        else
          index = short_tokens(word, words, index, result)
        end
      end
      result
    end

    # One long switch, `--name` or `--name=value`.
    private def long_tokens(word : String, words : Array(String), index : Int32,
                            result : Array(String)) : Int32
      body = word[2..]
      equals = body.index('=')
      name = equals ? body[0...equals] : body
      inline = equals ? body[(equals + 1)..] : nil

      if REMOVED_LONG.includes?(name)
        return inline ? index : index + 1
      end

      if BATCH_LONG.includes?(name)
        if inline
          result << "--read-batch=#{quote(inline)}"
          return index
        end
        result << "--read-batch"
        return value_token(words, index, result)
      end

      if inline
        result << "--#{name}=#{quote(inline)}"
        return index
      end

      result << quote(word)
      return index unless takes_value?(name)

      value_token(words, index, result)
    end

    # One cluster of short switches. A value-taking letter ends the cluster: its
    # value is the rest of the word, or the next word when there is none.
    private def short_tokens(word : String, words : Array(String), index : Int32,
                             result : Array(String)) : Int32
      result << quote(word)
      position = 1
      while position < word.size
        key = Command::SHORT[word[position]]?
        position += 1
        next unless key && Command::VALUE_KEYS.includes?(key)

        return index if position < word.size

        return value_token(words, index, result)
      end
      index
    end

    # Keeps the next word as a value of the switch before it, quoted on its own.
    private def value_token(words : Array(String), index : Int32,
                            result : Array(String)) : Int32
      return index if index >= words.size

      result << quote(words[index])
      index + 1
    end

    # Whether a long switch with this name takes a value (not a `--no-` form).
    private def takes_value?(name : String) : Bool
      spec = Command::LONG[name]?
      return false if spec.nil?

      key, on = spec
      on && Command::VALUE_KEYS.includes?(key)
    end

    # One word as sh reads it back: single quotes, with each embedded quote
    # written as `'\''`.
    def quote(word : String) : String
      "'#{word.split("'").join("'\\''")}'"
    end
  end
end

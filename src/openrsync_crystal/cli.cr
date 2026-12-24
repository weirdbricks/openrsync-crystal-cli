module OpenRsyncCrystal
  # The command itself: parse, decide, transfer, and turn what happened into an
  # exit status.
  #
  # The statuses are rsync's, and openrsync's `extern.h` names the same ones:
  # a bad command line is 1, a protocol failure is 2, a transfer that could not
  # move everything is 23, and ssh's own failure keeps its 255. Anything else
  # the peer exited with is passed through unchanged, because it is the peer's
  # answer and not ours to reinterpret.
  module CLI
    extend self

    # Name used in diagnostics, the way `getprogname()` is used upstream.
    PROGRAM = "openrsync-crystal-cli"

    # `ERR_SYNTAX`: the command line does not parse.
    EXIT_SYNTAX = 1

    # `ERR_PROTOCOL`: the two ends could not speak to each other.
    EXIT_PROTOCOL = 2

    # `ERR_PARTIAL`: some entries could not be moved.
    EXIT_PARTIAL = Transfer::PARTIAL

    # ssh exits 255 when it could not establish a session at all.
    EXIT_SSH = 255

    def run(words : Array(String), output : IO = STDOUT, diagnostics : IO = STDERR) : Int32
      command = Command.parse(words)
      return help(output) if command.help?
      return version(output) if command.version?

      Transfer.new(command, output, diagnostics).run
    rescue ex : UsageError
      complain(diagnostics, ex.message)
      EXIT_SYNTAX
    rescue ex : ArgumentError
      # The ssh record validates its own words, and a bad one is still the
      # caller's command line.
      complain(diagnostics, ex.message)
      EXIT_SYNTAX
    rescue ex : OpenRsyncCrystalSsh::ConnectionFailure
      # Its message carries ssh's stderr, because that is where the reason is.
      diagnostics.puts "#{PROGRAM}: #{ex.message}"
      EXIT_SSH
    rescue ex : OpenRsyncCrystalSsh::RemoteFailure
      diagnostics.puts "#{PROGRAM}: #{ex.message}"
      ex.status
    rescue ex : Core::Error
      complain(diagnostics, ex.message)
      EXIT_PROTOCOL
    rescue ex : IO::Error
      # A local file the transfer opens, such as a `--files-from` list, that is
      # missing or unreadable (`File::Error` is one of these). Nothing was
      # spawned that could answer for it, so it is this side's failure.
      diagnostics.puts "#{PROGRAM}: #{ex.message}"
      EXIT_SYNTAX
    end

    private def help(output : IO) : Int32
      output.puts Usage.text
      0
    end

    private def version(output : IO) : Int32
      output.puts "#{PROGRAM} #{VERSION} (rsync protocol " \
                  "#{Core::Session::SUPPORTED_MIN}..#{Core::Session::SUPPORTED_MAX}, " \
                  "default #{Core::Session::DEFAULT_PROTOCOL})"
      0
    end

    private def complain(diagnostics : IO, message : String?) : Nil
      diagnostics.puts "#{PROGRAM}: #{message}"
      diagnostics.puts "Try '#{PROGRAM} --help' for a list of options."
    end
  end
end

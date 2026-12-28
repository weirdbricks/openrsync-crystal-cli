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

    # `RERR_SELECT`: a file the run has to open before it can start (here, the
    # replay script beside a batch file) could not be opened.
    EXIT_SELECT = 3

    # ssh exits 255 when it could not establish a session at all.
    EXIT_SSH = 255

    def run(words : Array(String), output : IO = STDOUT, diagnostics : IO = STDERR) : Int32
      command = Command.parse(words)
      answer(command, output) || Transfer.new(command, output, diagnostics, words).run
    rescue ex : ProtocolRangeError
      complain(diagnostics, ex.message)
      EXIT_PROTOCOL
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
      # Not a command-line mistake, so no "Try" line: the status is the one
      # stock gives the class the core raised, and a plain one is a protocol
      # failure as before.
      diagnostics.puts "#{PROGRAM}: #{ex.message}"
      core_status(ex)
    rescue ex : File::Error
      # A local file that could not be reached (rsync's RERR_FILEIO).
      diagnostics.puts "#{PROGRAM}: #{ex.message}"
      Core::Server::EXIT_FILEIO
    rescue ex : IO::Error
      # A local stream that failed once it was open, such as a `--files-from`
      # list that is a directory (measured: stock exits 12).
      diagnostics.puts "#{PROGRAM}: #{ex.message}"
      Core::Server::EXIT_STREAMIO
    end

    # The status a core error stands for, by its class: rsync's own code for
    # each refusal the core keeps apart, and the protocol's for everything else.
    def core_status(error : Core::Error) : Int32
      case error
      when Core::RefusedName, Core::Backup::Refused,
           Core::LocalFileError, Core::DestinationNotDirectory
        error.exit_status
      when Core::Rules::RuleFileError
        Core::Server::EXIT_FILEIO
      when Core::FilterError
        EXIT_SYNTAX
      when Core::StreamError
        Core::Server::EXIT_STREAMIO
      else
        EXIT_PROTOCOL
      end
    end

    # The status of a run that only prints about the command itself, or nil when
    # there is a transfer to do.
    private def answer(command : Command, output : IO) : Int32?
      return debug_help(output) if command.debug_help?
      return info_help(output) if command.info_help?
      return help(output) if command.help?

      version(output) if command.version?
    end

    private def help(output : IO) : Int32
      output.puts Usage.text
      0
    end

    private def debug_help(output : IO) : Int32
      output.puts Usage::DEBUG_TEXT
      0
    end

    private def info_help(output : IO) : Int32
      output.puts Usage::INFO_TEXT
      0
    end

    private def version(output : IO) : Int32
      output.puts "#{PROGRAM} #{VERSION} (rsync protocol " \
                  "#{Core::Session::SUPPORTED_MIN}..#{Core::Session::SUPPORTED_MAX}, " \
                  "default #{Command::DEFAULT_PROTOCOL})"
      0
    end

    private def complain(diagnostics : IO, message : String?) : Nil
      diagnostics.puts "#{PROGRAM}: #{message}"
      diagnostics.puts "Try '#{PROGRAM} --help' for a list of options."
    end
  end
end

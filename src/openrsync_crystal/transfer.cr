module OpenRsyncCrystal
  # Runs one transfer: decides which end is remote, which role that makes us,
  # and drives the core over the ssh transport.
  #
  # There are two ways to be remote -- a remote sink is a push and a remote
  # source is a pull -- and no third: the core is a client, so both ends being
  # local has no peer to talk to and is refused rather than emulated.
  class Transfer
    # Status rsync gives a transfer that could not move everything, which is
    # what a receiver counting failed entries reports.
    PARTIAL = 23

    # Status rsync gives a transfer where the only failures are files that
    # vanished before they could be transferred.
    VANISHED = 24

    # Status rsync gives a transfer whose only shortfall is deletions that
    # `--max-delete` held back.
    DELETE_LIMIT = 25

    # Status rsync gives a run that was stopped by a signal (`RERR_SIGNAL`).
    EXIT_SIGNAL = Core::Server::EXIT_SIGNAL

    # Status rsync gives a run whose peer stopped answering for `--timeout`
    # seconds (`RERR_TIMEOUT`).
    EXIT_TIMEOUT = 30

    # Status rsync gives a run that reached `--stop-after` or `--stop-at`: stock
    # calls it a timeout, `RERR_TIMEOUT`, and the run ends the way a signal ends it.
    EXIT_DEADLINE = EXIT_TIMEOUT

    # The signals that stop a run the way stock's do: the run ends, keeps or
    # removes its partial file as the core does for a closed connection, and
    # exits EXIT_SIGNAL.
    STOP_SIGNALS = [Signal::INT, Signal::TERM, Signal::HUP]

    # Stops the role of the transfer in progress, or nil while the connection is
    # still being set up. Set by the role's block, once it exists.
    @stop : Proc(Nil)? = nil

    # The role's name as stock prints it in its timeout line, set by #run.
    @role = "[Receiver]"

    # Whether a stop signal arrived during the transfer.
    @interrupted : Bool

    # The moment the run must stop by, from `--stop-after` or `--stop-at`, and
    # whether it was reached. `@finished` ends the timer once the run is over.
    @deadline : Time? = nil
    @deadline_hit = false
    @finished = false

    # *words* are the argument words as the user gave them, which the replay
    # script for a recording is written from (`BatchScript`).
    def initialize(@command : Command, @output : IO = STDOUT, @diagnostics : IO = STDERR,
                   @words : Array(String) = [] of String)
      @stats = Core::TransferStats.new
      @errors = 0_i64
      @vanished = false
      @delete_limit = false
      @interrupted = false
      @deadline = @command.deadline
    end

    def run : Int32
      return replay if @command.options.replaying?

      sources, sink = operands
      source_ends = sources.map { |word| Endpoint.parse(word) }
      sink_end = sink.try { |word| Endpoint.parse(word) }
      remote = source_ends.select(&.remote?)

      mode, host = mode_and_host(source_ends, sink_end, remote)
      check_name_list(host)
      source_ends = without_missing_args(mode, source_ends)
      names = names_for(source_ends.map(&.path), mode == :sender)
      if status = write_batch_script(sink)
        return status
      end
      # A listing has no sink, and what it would write there is never written:
      # the list-only option is set (`Command`), so the local side only prints.
      sink_path = sink_end.try(&.path) || "."

      started = Time.instant
      @role = mode == :sender ? "[sender]" : "[Receiver]"
      status =
        if source_ends.empty?
          # Every named source was missing and `--ignore-missing-args` asked for
          # that to be silence: rsync spawns nothing, moves nothing and exits 0
          # (measured), which is the whole point of the option.
          0
        elsif mode == :sender
          interruptible { push(host, sink_path, source_ends, names) }
        else
          interruptible { pull(host, source_ends.map(&.path), sink_path, names) }
        end
      report(started)
      status
    end

    # `--read-batch` replays a recording into one destination. The recording is
    # the sender, so there is no source, no peer and nothing spawned; the core's
    # batch reader and session feed a receiver, built here so the caller's own
    # output hooks take the replay's item lines as they do a live pull's. With a
    # destination named it writes there, and with none it writes the current
    # directory.
    private def replay : Int32
      if @command.operands.size > 1
        raise UsageError.new("--read-batch takes one destination and no source")
      end

      path = @command.options.read_batch.to_s
      sink = @command.operands.first? || "."
      # A name that is not there is stock's own file error; anything else that
      # is not a regular file is the core's to refuse, with its own words.
      unless File.exists?(path) || File.symlink?(path)
        @diagnostics.puts "#{CLI::PROGRAM}: [Receiver] Batch file #{path.inspect} " \
                          "open error: No such file or directory (2)"
        @diagnostics.puts "#{CLI::PROGRAM} error: error in file IO " \
                          "(code #{Core::Server::EXIT_FILEIO})"
        return Core::Server::EXIT_FILEIO
      end

      started = Time.instant
      status = interruptible { replay_into(path, sink) }
      report(started)
      status
    end

    private def replay_into(path : String, sink : String) : Int32
      reader = Core::Batch::Reader.open(path)
      options = line_options(reader.options(@command.options))
      arm_format_context(:receiver, [] of String, sink)
      session = Core::Batch.session(reader, options)
      receiver = Core::Receiver.new(session, options, sink, @command.rules, sources: nil)
      receiver.diagnostics = @diagnostics
      receiver.itemize_io = @output if own_lines?
      receiver.info_output = @output unless quiet?
      receiver.progress = Core::Progress.new(@output, level: @command.human_level) if @command.progress?
      receiver.listing_io = @output if options.list_only
      receiver.run
      @stats = receiver.stats
      @errors = receiver.errors
      @vanished = receiver.vanished?
      @delete_limit = receiver.delete_limit_reached?
      finish_status(0)
    end

    # `--write-batch` and `--only-write-batch` leave the replay script beside the
    # batch file, `FILE.sh`, as stock does. It is written before anything is
    # spawned, so a script that cannot be opened stops the run with stock's
    # status (3) and nothing else is written. A dry run has no batch name at
    # all (`Command#finish`), so it writes no script either.
    private def write_batch_script(sink : String?) : Int32?
      options = @command.options
      batch = options.write_batch || options.only_write_batch
      return unless batch

      path = "#{batch}.sh"
      lines = BatchScript.lines(@command.rules.rules)
      destination = sink ? BatchScript.destination(sink) : "."
      BatchScript.write(path, BatchScript.text(@words, destination, lines))
      nil
    rescue ex : File::Error
      reason = ex.os_error.try { |errno| "#{errno.message} (#{errno.value})" } || ex.message
      @diagnostics.puts "#{CLI::PROGRAM}: [Receiver] Batch file #{path.inspect} open error: #{reason}"
      @diagnostics.puts "#{CLI::PROGRAM} error: errors selecting input/output files, dirs " \
                        "(code #{CLI::EXIT_SELECT})"
      CLI::EXIT_SELECT
    end

    # The last operand is the sink and the rest are sources, as `fargs_parse()`
    # reads them. A remote sink makes us the sender; a remote source makes us
    # the receiver; two remote ends have no peer in between. A single operand is
    # a listing of the remote source, as stock rsync reads it, so it has no sink.
    private def operands : {Array(String), String?}
      words = @command.operands
      if words.empty?
        raise UsageError.new("a source and a destination are required")
      end
      return {words, nil} if words.size == 1

      {words[0..-2], words.last}
    end

    private def mode_and_host(source_ends : Array(Endpoint), sink_end : Endpoint?,
                              remote : Array(Endpoint)) : {Symbol, String}
      if sink_end.try(&.remote?) && !remote.empty?
        raise UsageError.new("both source and destination cannot be remote")
      end

      if sink_end && sink_end.remote?
        return {:sender, transfer_host([sink_end])}
      end

      if remote.empty?
        raise UsageError.new(
          "both ends are local, and this command has no local peer yet: name one " \
          "end as host:path to run it over ssh")
      end

      unless remote.size == source_ends.size
        raise UsageError.new("a pull cannot mix remote and local sources")
      end

      {:receiver, transfer_host(remote)}
    end

    # The host the transfer runs on, which is the first remote operand's. One
    # ssh command reaches one host, so every other remote operand has to name the
    # same one, or none: an operand with no host (`:path`) takes the host the
    # others name, as stock rsync reads it. A first operand with no host makes
    # the host empty, and then any operand that names one is refused.
    #
    # A transfer that names no host at all is refused here, before anything is
    # spawned. Stock rsync would hand ssh an empty host and fail there (exit
    # 255); the core refuses an empty host before it builds the command, so the
    # answer is the same refusal, with this command's usage status.
    private def transfer_host(ends : Array(Endpoint)) : String
      host = ends.first.target
      ends.each do |endpoint|
        next if endpoint.target.empty? || endpoint.target == host

        where = host.empty? ? "the first operand names no host" : "the transfer runs on #{host}"
        raise UsageError.new("different remote host: #{endpoint.target} (#{where})")
      end
      raise UsageError.new("empty remote host: no operand names a host") if host.empty?

      host
    end

    # `--ignore-missing-args` on a push is answered here rather than by the
    # core, because a push's sources are this machine's paths and the name has
    # to be gone before the list is built.
    #
    # The core's own form of "this name is missing" is an entry of mode 0, which
    # is `--delete-missing-args`'s deletion request: a stock receiver refuses one
    # it was not told to expect ("invalid file mode 00"), and rsync's plain
    # `--ignore-missing-args` never sends the name at all — measured, a push
    # whose every source is missing connects to nothing, moves nothing and exits
    # 0. So the name is dropped from the command line here, with the same rule
    # the core uses (`lstat`, so a dangling link is a name the transfer carries).
    #
    # A pull's sources are the peer's paths, so nothing is decided here: the peer
    # is told `--ignore-missing-args` and drops the name itself.
    private def without_missing_args(mode : Symbol,
                                     sources : Array(Endpoint)) : Array(Endpoint)
      return sources unless mode == :sender
      return sources unless @command.options.missing_args_ignored?
      return sources if @command.options.delete_missing_args

      # A name whose directory is not there (`no/such`, `gone/`) is kept: rsync's
      # sender cannot `change_dir` into it, which is an error (exit 23), not a missing name, and
      # the core answers for it (measured: `s/f no/such` ends 23 against stock;
      # `s/f gone` ends 0 on both).
      sources.select do |source|
        File.info?(source.path, follow_symlinks: false) ||
          !Core::LocalTree.unenterable_source(source.path).nil?
      end
    end

    # `--files-from` names are relative to one source directory, so the option
    # only makes sense with exactly one.
    #
    # A list this side opens is read here, late, which is how rsync treats it
    # too: the names are the file's, and the file may be standard input. A list
    # the *far end* opens is never read here at all — the peer reads it, so this
    # side hands over the source and no names (`Options#files_from_source`).
    #
    # `builds` says whether this side builds the list (a push) or forwards it to
    # the peer (a pull). Stock drops `#` and `;` lines from a list it builds and
    # sends a forwarded list as it is (measured: `# c` is a name on a pull).
    private def names_for(sources : Array(String),
                          builds : Bool) : Array(Core::FilesFrom::Name)?
      list = @command.files_from
      return if list.nil?
      raise UsageError.new("--files-from needs exactly one source") if sources.size != 1
      return if list.remote?

      Core::FilesFrom.read_file(list.path, @command.options.from_delimiter, comments: builds)
    rescue ex : File::Error
      # Stock's own words and status (1) for a list it cannot open.
      reason = ex.os_error.try(&.message) || ex.message
      raise UsageError.new("failed to open files-from file #{list.try(&.path)}: #{reason}")
    end

    # A `--files-from=[HOST:]FILE` prefix has to name this transfer's far end and
    # nothing else, which is rsync's own rule ("--files-from hostname is not the
    # same as the transfer hostname", exit 1). An empty prefix is the `:` shortcut
    # and names no host at all. Both ends of a transfer here are settled by now,
    # so the answer comes before anything is spawned — the core would refuse the
    # same pair deeper in, after the command line was built.
    private def check_name_list(host : String) : Nil
      list = @command.files_from
      return if list.nil? || !list.remote?

      prefix = list.host
      return if prefix.nil? || prefix.empty? || prefix == host

      raise UsageError.new(
        "--files-from=#{prefix}:#{list.path}: the host prefix is not the transfer " \
        "hostname #{host}")
    end

    # A push's lines are the sender's own, and the receiving peer says what each
    # name's change was: `-i` asks for `--log-format=%i` (`%i%I` for `-ii`), and
    # the core writes that from the format the options carry, so `-i` alone
    # names the default format. `--out-format` and `--log-file` need nothing
    # more here; the core prints the lines to this side's own output and log.
    private def push(host : String, sink : String, source_ends : Array(Endpoint),
                     names : Array(Core::FilesFrom::Name)?) : Int32
      if @command.item_lines? && @command.protocol < 29
        raise UsageError.new(
          "--protocol=#{@command.protocol} cannot itemize a push: the peer's change " \
          "flags travel from protocol 29")
      end

      options = line_options
      arm_format_context(:sender, source_ends.map(&.path), sink)
      outcome = SshTransport.connect(options, :sender,
        host: host, ssh: @command.ssh, sink: sink,
        verbose: @command.verbose, stderr_sink: @diagnostics,
        protocol: @command.protocol, inc_recurse: @command.inc_recurse?,
        protect_args: @command.protect_args?, timeout: handshake_timeout,
        on_transport: ->(transport : OpenRsyncCrystalSsh::Transport) {
          stop_connect(transport)
          announce_connection(transport)
        }) do |session|
        arm_timeout(session)
        sender = Core::Sender.new(session, options, source_ends.map(&.path),
          @command.rules, names)
        sender.diagnostics = @diagnostics
        sender.progress = Core::Progress.new(@output, level: @command.human_level) if @command.progress?
        sender.itemize_io = @output if own_lines?
        sender.info_output = @output unless quiet?
        sender.listing_io = @output if options.list_only
        @stop = -> { sender.stop }
        begin
          sender.run
          @stats = sender.stats
          @errors = sender.errors
          @vanished = !sender.vanished.zero?
        ensure
          show_peer_messages(session.wire)
        end
      end

      finish(outcome)
    end

    private def pull(host : String, remote_sources : Array(String), sink : String,
                     names : Array(Core::FilesFrom::Name)?) : Int32
      options = line_options
      arm_format_context(:receiver, remote_sources, sink)
      ordered = (!own_lines? || !quiet?) ? PullOutput.new(@output, created_root_line(options)) : nil
      outcome = SshTransport.connect(options, :receiver,
        host: host, ssh: @command.ssh, sources: remote_sources,
        verbose: @command.verbose, stderr_sink: @diagnostics,
        protocol: @command.protocol, inc_recurse: @command.inc_recurse?,
        protect_args: @command.protect_args?, timeout: handshake_timeout,
        on_transport: ->(transport : OpenRsyncCrystalSsh::Transport) {
          stop_connect(transport)
          announce_connection(transport)
        }) do |session|
        arm_timeout(session)
        receiver = Core::Receiver.new(session, options, sink, @command.rules, names, sources: remote_sources)
        receiver.diagnostics = @diagnostics
        receiver.itemize_io = ordered if own_lines? && ordered
        receiver.info_output = ordered if !quiet? && ordered
        if @command.progress? && ordered
          receiver.progress = Core::Progress.new(PullProgress.new(ordered),
            level: @command.human_level)
        elsif @command.progress?
          receiver.progress = Core::Progress.new(@output, level: @command.human_level)
        end
        receiver.listing_io = @output if options.list_only
        @stop = -> { receiver.stop }
        begin
          receiver.run
          @stats = receiver.stats
          @errors = receiver.errors
          @vanished = receiver.vanished?
          @delete_limit = receiver.delete_limit_reached?
        ensure
          ordered.try(&.finish)
          show_peer_messages(session.wire)
        end
      end

      finish(outcome)
    end

    # The format of the lines this run's own output takes: `--out-format` as
    # named, else `-i`'s default, else `%n%L` when `-v` or `--info=NAME` asks
    # for the names (a name and a link's target, which is what stock's verbose
    # client prints).
    private def line_options(options : Core::Options = @command.options) : Core::Options
      return options if options.out_format

      if @command.itemize?
        options.copy_with(out_format: Core::LogFile::DEFAULT_FORMAT)
      elsif names? || @command.info_name_level.positive?
        options.copy_with(out_format: NAMES_FORMAT)
      else
        options
      end
    end

    # Whether `-v` asks for the names of what moves, and the lines of this run's
    # own output are written at all: `-i`, `--out-format` or the names. `-q`
    # silences them, as stock's does, but not the log file, which takes the
    # lines whatever the verbosity (`Core::LogFile`).
    private def names? : Bool
      @command.verbose > 0
    end

    private def quiet? : Bool
      @command.verbose.negative?
    end

    private def own_lines? : Bool
      !quiet? && (@command.itemize? || !@command.out_format.nil? || names? ||
        @command.info_name_level.positive? || @command.info_deletion_level.positive?)
    end

    # Where `%U` and `%G` read the item's owner from, and which side's byte
    # overhead `%b` uses. The core format fillers take these from the run.
    private def arm_format_context(mode : Symbol, sources : Array(String),
                                   sink : String) : Nil
      roots = sources.map(&.rstrip('/'))
      receiver = mode == :receiver
      Core::LogFile::Format.stat_path = ->(line : Core::LogFile::Line) do
        candidates = [] of String
        base = sink.rstrip('/')
        if receiver && !base.empty?
          candidates << (line.name == "." ? base : File.join(base, line.name))
        end
        roots.each do |root|
          next if root.empty?

          candidates << (line.name == "." ? root : File.join(root, line.name))
          candidates << File.join(File.dirname(root), line.name)
        end
        candidates.find { |path| !File.info?(path, follow_symlinks: false).nil? }
      end
      Core::LogFile::Format.bytes_extra = mode == :sender ? 43_i64 : 40_i64
      Core::LogFile::Format.plain_deletions = @command.info_deletion_only?
    end

    # Stock's `-vv` line naming the remote command it is about to run, as the
    # transport built it (the ssh program, its options, the host and the remote
    # `rsync --server` words), with the count of words at the end.
    private def announce_connection(transport : OpenRsyncCrystalSsh::Transport) : Nil
      return unless @command.verbose > 1

      command = transport.command
      @output.puts "opening connection using: #{command.join(' ')}  (#{command.size} args)"
    rescue IO::Error
      # A closed output stream is not a reason to fail the transfer.
    end

    # ssh's status is the peer's own once a session was established, so it is
    # passed through; only the entries this side could not move turn a good
    # run into a partial one.
    private def finish(outcome : OpenRsyncCrystalSsh::Outcome) : Int32
      finish_status(outcome.status)
    end

    # The status a run that moved what it could ends with, with its closing line.
    private def finish_status(peer : Int32) : Int32
      status = settle(peer)
      report_closing(status) unless @interrupted
      status
    end

    # Runs one transfer with the stop signals trapped. The first signal asks the
    # role to stop, which ends its run through the error path a closed
    # connection takes, so the partial file is kept or removed as it is then,
    # and the run exits EXIT_SIGNAL whatever the peer made of it. A signal that
    # arrives while the connection is still being set up has no role to stop, so
    # the run is given up there. A second signal does not wait for the peer.
    private def interruptible(& : -> Int32) : Int32
      STOP_SIGNALS.each { |signal| signal.trap { interrupt } }
      watch_deadline
      begin
        status = yield
      rescue error : Exception
        # A peer that stopped answering for `--timeout` seconds ends the run
        # the way stock's does, with its own line and status.
        return report_timeout if timed_out?(error) && !@interrupted

        # Whatever the stop made the connection raise is the stop's, not a
        # failure of its own.
        raise error unless @interrupted

        status = stopped_status
      end
      return status unless @interrupted

      report_closing(stopped_status)
      stopped_status
    ensure
      @finished = true
      STOP_SIGNALS.each(&.reset)
    end

    # A stop that arrives while ssh is still being started or handshaking has no
    # role to stop yet, so it stops the connection: ssh is terminated, the
    # handshake's read ends and `interruptible` reports the run as interrupted,
    # with ssh reaped on the way out. The block that builds the role replaces
    # this stop with the role's own.
    private def stop_connect(transport : OpenRsyncCrystalSsh::Transport) : Nil
      @stop = -> { transport.terminate }
    end

    # Whether a read of the peer's stream gave up on its deadline. The wire
    # raises the timeout bare, or wrapped in a stream error that keeps it as its
    # cause, depending on which read it was.
    private def timed_out?(error : Exception) : Bool
      return true if error.is_a?(IO::TimeoutError)

      error.is_a?(Core::StreamError) && error.cause.is_a?(IO::TimeoutError)
    end

    # The two lines stock prints when `--timeout` expires: the role's own, and
    # the closing one with the status it exits with.
    private def report_timeout : Int32
      seconds = @command.options.timeout
      @diagnostics.puts "#{CLI::PROGRAM}: #{@role} io timeout after #{seconds} " \
                        "seconds -- exiting"
      @diagnostics.puts "#{CLI::PROGRAM} error: timeout in data send/receive " \
                        "(code #{EXIT_TIMEOUT})"
      EXIT_TIMEOUT
    rescue IO::Error
      # A closed diagnostic stream does not change the status.
      EXIT_TIMEOUT
    end

    # The bound on the handshake and the teardown. Stock's I/O timeout covers
    # the opening exchange too, so `--timeout` takes that bound when it is named;
    # without it the transport keeps its own.
    private def handshake_timeout : Time::Span
      seconds = @command.options.timeout
      seconds.positive? ? seconds.seconds : OpenRsyncCrystalSsh::Transport::DEFAULT_TIMEOUT
    end

    # The deadline `--timeout` asks for, applied to the peer's stream once the
    # session exists; the handshake keeps its own bound until then.
    private def arm_timeout(session : Core::Session) : Nil
      seconds = @command.options.timeout
      session.wire.timeout = seconds.positive? ? seconds.seconds : nil
    end

    # The status a stopped run ends with: the deadline's when it was the deadline
    # that stopped it, the signal's otherwise.
    private def stopped_status : Int32
      @deadline_hit ? EXIT_DEADLINE : EXIT_SIGNAL
    end

    # Starts the timer for `--stop-after` or `--stop-at`, if either named a
    # moment. When it comes, the run is stopped the way a signal stops it, after
    # stock's line saying so.
    private def watch_deadline : Nil
      limit = @deadline
      return unless limit

      spawn do
        wait = limit - Time.local
        sleep(wait) if wait > Time::Span.zero
        deadline_reached unless @finished
      end
    end

    private def deadline_reached : Nil
      return if @interrupted

      @interrupted = true
      @deadline_hit = true
      @diagnostics.puts "stopping at requested limit"
      if stop = @stop
        stop.call
      else
        report_closing(EXIT_DEADLINE)
        exit EXIT_DEADLINE
      end
    rescue IO::Error
      # A closed diagnostic stream does not change the status.
    end

    private def interrupt : Nil
      exit EXIT_SIGNAL if @interrupted

      @interrupted = true
      if stop = @stop
        stop.call
      else
        report_closing(EXIT_SIGNAL)
        exit EXIT_SIGNAL
      end
    end

    # The format `-v` alone writes: a name, and a link's ` -> target`.
    NAMES_FORMAT = "%n%L"

    # The item line stock prints for `./` when a pull has just created its
    # destination directory. The core omits that generator line, so it is
    # written here from the same format the run's other lines use.
    private def created_root_line(options : Core::Options) : String?
      return unless own_lines?

      format_text = options.out_format ||
                    (@command.itemize? ? Core::LogFile::DEFAULT_FORMAT : NAMES_FORMAT)
      format = Core::LogFile::Format.parse(format_text, "--out-format")
      line = Core::LogFile::Line.new(".", Core::FileEntry::FORMAT_DIR, 0_i64, 0_i64,
        nil, false, Core::Itemized.new(new_file: true, local_change: true), "recv")
      return unless Core::LogFile.named_in?(line, format)

      Core::LogFile.escaped(format.render(line))
    end

    # The receiving side's own lines, put in the order stock prints them: the
    # list header first, then the names it skips and the names it deletes, then
    # the item lines. A pull's generator prints its skipped and deleted names
    # while it scans, before the names of the files whose data it still has to
    # receive, which is not the order this side emits them.
    private class PullOutput < IO
      def initialize(@target : IO, @root_line : String? = nil)
        @line = IO::Memory.new
        @skips = [] of String
        @deletions = [] of String
        @rest = [] of String
        @done = false
        @passthrough = false
        @root_done = false
      end

      def write(slice : Bytes) : Nil
        if @passthrough
          @target.write(slice)
          return
        end
        slice.each do |byte|
          if byte == '\n'.ord
            take_line
          else
            @line.write_byte(byte)
          end
        end
      end

      def write_direct(slice : Bytes) : Nil
        @target.write(slice)
      end

      def read(slice : Bytes) : Int32
        raise IO::Error.new("write only")
      end

      def finish : Nil
        return if @done

        flush_all
        @done = true
      end

      # Emits what has been held back and lets later lines through as they
      # arrive, which is what a progress line needs: it comes after the names
      # already seen and must not jump ahead of them.
      def flush_all : Nil
        return if @done || @passthrough

        @passthrough = true
        take_line unless @line.empty?
        @skips.each { |line| @target.puts line }
        @deletions.each { |line| @target.puts line }
        @rest.each { |line| @target.puts line }
        @skips.clear
        @deletions.clear
        @rest.clear
      end

      private def take_line : Nil
        line = String.new(@line.to_slice)
        @line.clear
        if line.starts_with?("receiving ") || line.starts_with?("delta-transmission")
          @target.puts line
        elsif line.starts_with?("created directory")
          @target.puts line
          if !@root_done && (root = @root_line)
            @root_done = true
            @target.puts root
          end
        elsif line.starts_with?("skipping non-regular file")
          @skips << line
        elsif line.starts_with?("*deleting") || line.starts_with?("deleting ")
          @deletions << line
        else
          @rest << line
        end
      end
    end

    # The progress stream of a pull: it flushes the lines held back by
    # `PullOutput` before its first update, then writes straight through.
    private class PullProgress < IO
      def initialize(@ordered : PullOutput)
      end

      def write(slice : Bytes) : Nil
        @ordered.flush_all
        @ordered.write_direct(slice)
      end

      def read(slice : Bytes) : Int32
        raise IO::Error.new("write only")
      end
    end

    # Stock settles 23 over 24 over 25 when more than one applies (measured).
    private def settle(peer : Int32) : Int32
      return peer unless peer.zero?
      return PARTIAL unless @errors.zero?
      return VANISHED if @vanished
      return DELETE_LIMIT if @delete_limit

      0
    end

    # The line rsync closes an unsuccessful run with, after the errors it
    # printed. The status is the one the run exits with; a peer's own status
    # gets the same line, because it is the status this run ends on.
    private def report_closing(status : Int32) : Nil
      case status
      when PARTIAL
        @diagnostics.puts "#{CLI::PROGRAM} error: some files/attrs were not transferred " \
                          "(see previous errors) (code #{status})"
      when DELETE_LIMIT
        @diagnostics.puts "#{CLI::PROGRAM} error: the --max-delete limit stopped " \
                          "deletions (code #{status})"
      when EXIT_SIGNAL
        @diagnostics.puts "#{CLI::PROGRAM} error: received SIGINT, SIGTERM, or " \
                          "SIGHUP (code #{status})"
      when EXIT_DEADLINE
        @diagnostics.puts "#{CLI::PROGRAM} error: timeout in data send/receive " \
                          "(code #{status})"
      end
    rescue IO::Error
      # A closed diagnostic stream does not change the status.
    end

    # The peer's own error lines. Stock rsync sends its errors on its stderr from
    # protocol 29, where the ssh transport already shows them as they arrive,
    # and below that on the wire, which the core keeps without printing. So a
    # line found here came by the wire and is printed once here, escaped the
    # way the core escapes a name it writes: the peer's words are untrusted.
    #
    # Its info lines are not kept for this: the core hands each one to this
    # side's output as it arrives (`message_sink`), in stream order.
    private def show_peer_messages(wire : Core::Wire) : Nil
      wire.peer_messages.each do |frame|
        next unless frame.tag.error_xfer? || frame.tag.error? || frame.tag.warning?

        text = String.new(frame.payload).rstrip("\n")
        @diagnostics.puts Core::LogFile.escaped(text)
      end
    rescue IO::Error
      # A closed diagnostic stream is not worth failing the run for.
    end

    # `--stats` prints its block, and the two closing lines of a run that says
    # what it moved: `-v` asks for those lines as well, and `-q` for neither
    # (stock's `stats_log()` is verbose output).
    private def report(started : Time::Instant) : Nil
      @stats.report(@output, @command.human_level) if @command.stats?
      closing = @command.stats? || (names? && !quiet?)
      return unless closing

      @stats.summary(@output, Time.instant - started, @command.human_level)
    end
  end
end

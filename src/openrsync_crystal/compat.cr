# The pinned core shard (0.8.0) carries the protocol and the roles, but a few
# pieces the command line needs are not exposed there yet. These reopenings
# keep the fixes in this shard until the core carries them:
#
# * `--log-file` on a dry run records the item lines stock records (directories,
#   links and attribute-only changes), while leaving the transferred data lines
#   and deletions out, as stock does;
# * `--out-format` fills the three escapes the core leaves for later (`%b`,
#   `%U`, `%G`) from the run's own files;
# * `send_files failed to open` names the absolute path stock prints;
# * `--info` reaches the peer in the words stock forwards for each direction,
#   and FLIST asks for the list header.
module OpenRsyncCrystalCore
  class LogFile
    # Whether this log belongs to a dry run, whose lines are filtered as stock
    # filters them.
    property? dry_display : Bool = false

    def self.for_run(name : String?, format : String?, dry : Bool = false) : LogFile?
      return unless name

      name.to_slice.each_with_index do |byte, index|
        next unless byte < 0x20 || byte == 0x7f

        code = byte.to_s(16).rjust(2, '0')
        raise Error.new("--log-file holds a control byte (0x#{code}) at offset " \
                        "#{index}: #{name.inspect}")
      end

      log = open(name, format)
      log.items = true
      log.dry_display = dry
      log
    end

    def item(line : Line) : Nil
      return unless @items
      return if @dry_display && (line.deletion || line.itemized.transfer?)

      write(@format.render(line))
    end

    def deletion(line : Line) : Nil
      return unless @items
      return if @dry_display

      write(@format.render_deletion(line))
    end

    class Format
      # Where the run's own tree is, so `%U` and `%G` can be read off the item
      # the line describes.
      class_property stat_path : Proc(Line, String?)? = nil

      # The bytes stock counts around a file's length for `%b`: 40 on a pull
      # and 43 on a push for a non-empty file, four less for an empty one.
      class_property bytes_extra : Int64 = 40_i64

      # Whether a deletion line is written in stock's plain words
      # (`deleting NAME`) because only `--info=DEL` asked for it.
      class_property? plain_deletions : Bool = false

      EXTRA_ESCAPES = {'b', 'U', 'G'}

      def initialize(@source : String, label : String)
        @pieces = [] of Piece
        literal = IO::Memory.new
        chars = @source.chars
        index = 0
        while index < chars.size
          char = chars[index]
          if char == '%'
            index += 1
            raise refuse(label, "it ends with a lone %") if index >= chars.size

            escape = chars[index]
            unless FILLABLE.includes?(escape) || EXTRA_ESCAPES.includes?(escape)
              raise refuse(label, "%#{escape} is not an escape this port fills (#{ESCAPES})")
            end

            @pieces << literal.to_s unless literal.size.zero?
            literal.clear
            @pieces << escape
          else
            literal << char
          end
          index += 1
        end
        @pieces << literal.to_s unless literal.size.zero?
      end

      def render_deletion(line : Line) : String
        return "deleting #{escape('n', line)}" if Format.plain_deletions?
        return render(line) if has?('i')

        "deleting #{escape('n', line)}"
      end

      private def escape(letter : Char, line : Line) : String
        case letter
        when 'i' then line.deletion ? "*deleting  " : line.itemized.render(line.mode)
        when 'n' then directory?(line.mode) ? "#{line.name}/" : line.name
        when 'L' then link_of(line)
        when 'l' then line.length.to_s
        when 'M' then Timestamps.render(line.mtime).gsub(' ', '-')
        when 'o' then line.operation
        when 'p' then Process.pid.to_s
        when 't' then LogFile.timestring(Time.local)
        when 'B' then perm_string(line.mode)
        else          escape_extra(letter, line)
        end
      end

      private def escape_extra(letter : Char, line : Line) : String
        case letter
        when 'b' then bytes_text(line).to_s
        when 'U' then owner_text(line, true)
        when 'G' then owner_text(line, false)
        else          "%"
        end
      end

      private def bytes_text(line : Line) : Int64
        return 0_i64 unless (line.mode & FileEntry::FORMAT_MASK) == FileEntry::FORMAT_FILE
        return 0_i64 unless line.itemized.transfer?
        return Format.bytes_extra - 4 if line.length.zero?

        # Each extra 32 KiB literal token stock writes carries its own header.
        extra = Format.bytes_extra + 4 * ((line.length - 1) // 32768)
        line.length + extra
      end

      private def owner_text(line : Line, user : Bool) : String
        path = Format.stat_path.try(&.call(line))
        info = path.try { |found| File.info?(found, follow_symlinks: false) }
        return "0" unless info

        (user ? info.owner_id : info.group_id).to_s
      end
    end
  end

  module Delete
    def self.deletion_text(name : String, directory : Bool, format : LogFile::Format) : String
      return "deleting #{directory ? "#{name}/" : name}" if LogFile::Format.plain_deletions?
      return format.render(deletion_line(name, directory)) if format.has?('i') || format.has?('o')

      "deleting #{directory ? "#{name}/" : name}"
    end
  end

  class Receiver
    private def print_items(lines : Array(LogFile::Line)) : Nil
      io = @itemize_io
      log = @log
      return unless io || log
      io_format = LogFile::Format.parse(@options.out_format || LogFile::DEFAULT_FORMAT, "--out-format")

      lines.each do |line|
        next if LogFile::Format.plain_deletions? && !line.deletion

        io.try { |sink| sink.puts(LogFile.escaped(io_format.render(line))) } if LogFile.named_in?(line, io_format)
        log.try(&.item(line)) if log && LogFile.named_in?(line, log.format)
      end
    end
  end

  class Sender
    private def report_item(node : LocalTree::Node, flags : UInt16) : Nil
      return if LogFile::Format.plain_deletions?
      return unless @itemize_io || @log
      entry = node.entry
      preserving = @options.preserve_times && (!entry.symlink? || @session.protocol >= 30)
      if @session.protocol < 29
        itemized = Itemized.new(transfer: true, sent: true, unknown: true,
          preserving_times: preserving)
        line = LogFile::Line.new(name: entry.name, mode: entry.mode, length: entry.size,
          mtime: entry.mtime, link: nil, hard: false, itemized: itemized, operation: "send")
      else
        hard = (flags & ITEM_TRANSFER).zero? && (flags & 0x4000_u16) != 0 &&
               entry.hard_linked? && !entry.directory?
        itemized = Itemized.from_wire(flags, hard_link: hard, sent: true,
          preserving_times: preserving)
        link = hard ? @basis_name : (entry.symlink? ? entry.link : nil)
        line = LogFile::Line.new(name: entry.name, mode: entry.mode, length: entry.size,
          mtime: entry.mtime, link: link, hard: hard, itemized: itemized, operation: "send")
      end

      write_item(line)
    end

    private def report_unopened(path : String, errno : Errno) : Nil
      if errno == Errno::ENOENT
        @source_gone = true
        report_message(%(file has vanished: "#{path}"), IOTag::Info)
      else
        absolute = File.expand_path(path)
        report_message(
          %(rsync: [sender] send_files failed to open "#{absolute}": #{errno.message} (#{errno.value})),
          IOTag::ErrorXfer)
      end
    end

    private def announce_list : Nil
      return if @server || !@options.recursive
      return unless @options.verbose >= 1 || @options.info_level("FLIST") > 0

      @info_output.try(&.puts(@session.inc_recurse? ? "sending incremental file list" : "building file list ... done"))
    end
  end

  class Receiver
    private def announce_list : Nil
      return if @server || !@options.recursive
      return unless @options.verbose >= 1 || @options.info_level("FLIST") > 0

      @info_output.try(&.puts(@session.inc_recurse? ? "receiving incremental file list" : "receiving file list ... done"))
    end
  end

  module ServerArgs
    private def append_file_writing(args : Array(String), options : Options,
                                    receiver : Bool) : Nil
      unless receiver
        args << "--fsync" if options.fsync
        args << "--preallocate" if options.preallocate
      end
      args << "--open-noatime" if options.open_noatime

      if (info = options.info) && (value = peer_info(info, receiver))
        args << "--info=#{value}"
      end

      if (arg = options.max_alloc_arg) &&
         options.max_alloc != Session::DEFAULT_MAX_ALLOC
        reject_control!("--max-alloc value", arg)
        args << "--max-alloc=#{arg}"
      end
    end

    # The `--info` words stock forwards to the peer: a push sends everything
    # but the file-list, progress and removal reports, and a pull sends only
    # the words a sending peer acts on.
    private def peer_info(info : String, receiver : Bool) : String?
      kept = info.split(',').select do |word|
        name = word.match(/\A[A-Za-z]*/).try(&.[0]).to_s.upcase
        if receiver
          ["NAME", "MISC", "MOUNT", "REMOVE", "STATS", "SYMSAFE", "ALL", "NONE"].includes?(name)
        else
          !["FLIST", "PROGRESS", "REMOVE"].includes?(name)
        end
      end
      kept.join(',') unless kept.empty?
    end
  end
end

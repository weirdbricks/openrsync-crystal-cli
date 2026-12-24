module OpenRsyncCrystal
  # One operand of the command line: a local path, or a remote end that the
  # ssh transport reaches.
  #
  # A remote end is recognised the way openrsync `main.c`'s `fargs_is_remote()`
  # does it: a colon before the first path separator. That keeps `host:/a/b`
  # remote and `./a:b` a local name that happens to hold a colon, which is why
  # the colon cannot simply be searched for anywhere in the word.
  #
  # The path is never joined with the host here. Everything after the colon is
  # a remote word, quoted by the core before it reaches the remote login shell;
  # the host is a word for ssh, in our own argv, exec'd without a shell.
  struct Endpoint
    # The ssh destination as the caller wrote it, `host` or `user@host`, or nil
    # for a local path. Both stock rsync and ssh read the user from there, so
    # it is not split off.
    getter host : String?

    # The local path, or the remote path with the host taken off.
    getter path : String

    def initialize(@host : String?, @path : String)
    end

    def remote? : Bool
      !@host.nil?
    end

    def local? : Bool
      @host.nil?
    end

    # The ssh destination, for a remote end only.
    def target : String
      @host || raise "a local end has no destination"
    end

    # Parses one operand. Daemon forms are refused rather than misread: this
    # CLI drives a remote shell, so `rsync://` and `host::module` would
    # otherwise be taken for a path on a host named `host:`.
    #
    # A remote end with no host (`:path`) is an end with an empty host, which
    # the transfer settles from the other operands (`Transfer`), as stock rsync
    # does; an empty path (`host:`) is the remote login directory, which is `.`
    # on the wire, as stock sends it.
    def self.parse(word : String) : Endpoint
      raise UsageError.new("empty operand") if word.empty?

      if word.starts_with?("rsync://")
        raise UsageError.new("#{word}: rsync daemon mode is not supported")
      end

      if word.starts_with?('[') && (close = word.index(']'))
        return parse_bracketed(word, close)
      end

      stop = word.index(/[:\/]/)
      return Endpoint.new(nil, word) if stop.nil? || word[stop] == '/'

      host = word[0...stop]
      path = word[(stop + 1)..]
      if path.starts_with?(':')
        raise UsageError.new("#{word}: rsync daemon mode is not supported")
      end

      Endpoint.new(host, remote_path(path))
    end

    # `[::1]:/a/b`, where the brackets belong to the address and not to the
    # path: ssh takes the address without them. A word that merely starts with
    # a bracket and has no `]:` after it is a local name.
    private def self.parse_bracketed(word : String, close : Int32) : Endpoint
      return Endpoint.new(nil, word) unless word[close + 1]? == ':'

      host = word[1...close]
      Endpoint.new(host, remote_path(word[(close + 2)..]))
    end

    # The path a remote word names, with the empty one (`host:`) meaning the
    # login directory, which rsync sends as `.`.
    private def self.remote_path(path : String) : String
      path.empty? ? "." : path
    end
  end
end

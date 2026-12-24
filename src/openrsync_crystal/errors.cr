module OpenRsyncCrystal
  # Something the caller got wrong on the command line, which the CLI reports
  # on stderr with rsync's syntax-error status. It is deliberately not a core
  # error: nothing has been sent to a peer yet when one of these is raised, so
  # a caller can tell a bad command line from a failed transfer.
  class UsageError < Exception
  end

  # A `--protocol` number this port does not speak. It is named like any other
  # usage error, but it exits 2: stock rsync's answer to a version it cannot
  # speak is a protocol incompatibility, not a syntax error (measured at 19).
  class ProtocolRangeError < UsageError
  end
end

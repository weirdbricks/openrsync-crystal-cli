require "openrsync-crystal-core/openrsync_crystal_core"
require "openrsync-crystal-ssh/openrsync_crystal_ssh"

module OpenRsyncCrystal
  # The two names every file here reads most often, kept lexical so that a
  # `Core::Options` in this shard means what a `Core::Options` in the siblings'
  # specs means. This file has to load before the rest: `property` and
  # `record` expand where they are read, so they cannot wait for a constant
  # defined further down.
  alias Core = ::OpenRsyncCrystalCore
  alias SshTransport = ::OpenRsyncCrystalSsh::Transport
  alias SshOptions = ::OpenRsyncCrystalSsh::Options

  VERSION = "0.3.0"
end

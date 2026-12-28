require "./openrsync_crystal/namespace"
require "./openrsync_crystal/errors"
require "./openrsync_crystal/endpoint"
require "./openrsync_crystal/command"
require "./openrsync_crystal/batch_script"
require "./openrsync_crystal/transfer"
require "./openrsync_crystal/usage"
require "./openrsync_crystal/cli"
require "./openrsync_crystal/compat"

# The rsync-style command for the openrsync Crystal port: it parses the command
# line, decides which end is remote and drives the core's sender or receiver
# over the ssh transport.
#
# The three concerns stay in the shards that own them: the protocol and the
# remote `rsync --server` command line are the core's, the ssh invocation is
# `openrsync-crystal-ssh`'s, and argv is this shard's.
module OpenRsyncCrystal
end

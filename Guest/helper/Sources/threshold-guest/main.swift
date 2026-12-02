// threshold-guest: the guest helper, which runs as a systemd service inside the
// clean room.
//
// It listens on an AF_VSOCK port, sends Ready, and answers Screenshot and Act
// frames by calling xdotool and the screenshot tool under Xvfb. Nothing listens
// on the guest's network.
//
// Milestone 1, work item 4.

import Envelope

print("threshold-guest: not built yet (work item 4)")

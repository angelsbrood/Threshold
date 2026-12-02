// Envelope: framing for the narrow door, the virtio socket between Threshold
// and a clean room.
//
// Frames follow Reach's envelope shape: [u32 big-endian length][u8 type][JSON body],
// with a size cap, and unknown types are errors rather than skips. This target
// stays Foundation-only because the guest helper builds it for Linux.
//
// Milestone 1, work item 4.

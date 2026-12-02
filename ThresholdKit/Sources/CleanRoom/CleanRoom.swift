// CleanRoom: one disposable Linux VM per task.
//
// Clones the golden disk (APFS clonefile), boots it through Virtualization with
// EFI, virtio block storage on the clone, NAT networking, a virtio socket device
// and no graphics device. Waits for the guest helper's Ready frame, and on every
// exit path stops the VM and deletes the clone.
//
// Milestone 1, work item 3.

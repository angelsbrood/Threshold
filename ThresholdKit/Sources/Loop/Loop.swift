// Loop: orchestration for milestone 1.
//
// Threshold owns the loop. It keeps the history and composes one request per
// step from the brief, the history and the latest screenshot. It runs the
// returned action through the guest helper, and stops on the shop's checkout
// signal, on the model ending its turn, or at the step limit. It writes the
// request log and the frame log.
//
// Milestone 1, work items 6 and 7.

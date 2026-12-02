# Guest

The clean room's Linux image, and the helper that runs inside it.

- `helper/`: the guest helper, a Swift package built for aarch64 Linux with Swift's Static Linux SDK (`scripts/build.sh guest`). It depends only on ThresholdKit's `Envelope`.
- The cloud-init configuration and the golden image build are added at milestone 1, work item 2. They're built with `threshold-dev image build`, and this file records the build.

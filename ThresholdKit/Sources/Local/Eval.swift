import Foundation

/// What runs share with the evaluation (`Bench`, milestone 5, item 4): the sealed sets' canary,
/// which the local wire refuses in any request. A set's task commits to expected facts since
/// milestone 9, A4 (`Bench.SetExpected`), as a scenario's does.
public enum EvalSet {
    /// The canary every sealed test file carries, and no development file does (RESEARCH-M5
    /// section 7.1). Published on purpose, as BIG-bench's is, so a corpus can be filtered by it:
    /// a model that has seen a file holding it has seen the test.
    public static let canary = "THRESHOLD SEALED TEST SET. NOT FOR TRAINING. canary GUID \(canaryMark)"
    /// The canary's GUID alone, the part any copy of it holds.
    public static let canaryMark = "fa08ab35-d689-4c49-9109-e2eb192db375"
}

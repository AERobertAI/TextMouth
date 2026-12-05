/// Which kind of device this build runs on, for the sentences that name it
/// ("this Mac", "this iPhone"): the one platform flag. A test passes the kind it
/// wants to a function's `isPhone` instead, so both sentences are pinned on the Mac.
package enum ThisDevice {
    /// Whether this build is the iPhone's.
    package static let isPhone: Bool = {
        #if os(iOS)
        return true
        #else
        return false
        #endif
    }()
}

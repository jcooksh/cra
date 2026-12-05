#if os(Windows) || CRA_TEST_NATIVE_PAGE_HISTORY
struct SavedNativePageHistory {
    let base64: String
    let index: Int32

    init?(_ payload: [String: Any]?, incognito: Bool) {
        guard !incognito, let base64 = payload?["history"] as? String,
              !base64.isEmpty, !base64.utf8.contains(0),
              let position = payload?["index"] as? Int, position >= 0,
              let index = Int32(exactly: position) else { return nil }
        self.base64 = base64
        self.index = index
    }
}
#endif

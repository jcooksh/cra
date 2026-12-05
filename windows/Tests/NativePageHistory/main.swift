// Compile with SavedNativePageHistory.swift and -D CRA_TEST_NATIVE_PAGE_HISTORY.
let fixture: [String: Any] = ["history": "YWJjZA==", "index": 2]
let saved = SavedNativePageHistory(fixture, incognito: false)!
precondition(saved.base64 == "YWJjZA==" && saved.index == 2)
precondition(SavedNativePageHistory(fixture, incognito: true) == nil)
precondition(SavedNativePageHistory(nil, incognito: false) == nil)
precondition(SavedNativePageHistory(["history": "abc", "index": -1], incognito: false) == nil)
precondition(SavedNativePageHistory(["history": "abc", "index": Int(Int32.max) + 1], incognito: false) == nil)
precondition(SavedNativePageHistory(["history": "", "index": 0], incognito: false) == nil)
precondition(SavedNativePageHistory(["history": "ab\0c", "index": 0], incognito: false) == nil)
precondition(SavedNativePageHistory(["history": "abc", "index": "0"], incognito: false) == nil)
print("PASS saved Chromium history payload boundaries and private browsing")

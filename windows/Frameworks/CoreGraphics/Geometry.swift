// Swift Foundation for Windows already provides CoreGraphics' CGFloat, CGPoint,
// CGSize and CGRect with value semantics. Publish those same types to clients
// that import CoreGraphics, so geometry crosses module boundaries unchanged.
@_exported import Foundation

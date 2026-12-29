import Foundation

/// Source of agents. Each time it gives the full list of its agents; Store computes the difference.
public protocol Adapter: AnyObject {
  var id: String { get }
  var name: String { get }
  /// emit can be called from any thread
  func start(_ emit: @escaping ([Agent]) -> Void)
  func stop()
}
